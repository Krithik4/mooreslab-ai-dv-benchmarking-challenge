// Scoreboard. The bridge executes one transaction at a time (§2), so the APB
// transfers observed since the previous AXI response belong to the AXI
// transaction completing now. An AXI response is judged 1 ns after the clock
// edge that published it, once every monitor has published for that edge, so
// the pairing does not depend on the order the monitors run in (a timeout
// abort and a pre-accepted B/R can be seen at the same edge). Every completed
// AXI transaction is checked:
//   - which APB transfers happened (none for control block / DECERR; one write;
//     read then merged write for partial strobes; one read), their PADDR,
//     PWRITE, PWDATA (merge computed from the observed PRDATA), and wait/abort
//     timing against TIMEOUT (D3);
//   - BRESP/RRESP; RDATA for OKAY reads (PRDATA or register value) and for
//     PSLVERR reads (the PRDATA captured with PREADY, §6.2; D1);
//   - the error record in STATUS/ERR_ADDR/ERR_INFO, read back later, and
//     STATUS.BUSY = 1 (FD-1);
//   - single outstanding and write-first: no read accepted while a write is
//     captured or presented, and no write channel accepted while a read is
//     unanswered (monitor flags during_write / during_read, §2, §7.3, §8.2).
//
// Control-block accesses: the expectation is the spec beat (brg_model
// beat_read/beat_write, §5, §5.2, §9.2). The RTL decodes the exact AXI offset
// and uses lanes [31:0] only; that "RTL view" is computed here solely to
// recognize a defect signature, never as the expectation.
//
// Known defects are handled at the compare, never in the model, and only for
// their exact signature; each waived event is counted (summary line) and
// logged as BRG_WAIVED_*:
//   BRG-BUG-001 (+waive_BRG_BUG_001): PADDR equal to the unaligned AXI address;
//     an unaligned control-block access whose result is the RTL view instead
//     of the spec beat (a read returns the RTL view; a write takes effect as in
//     the RTL view, and the model follows it so later checks stay meaningful).
//   BRG-BUG-002 (+waive_BRG_BUG_002): a read accepted with a write presented
//     in the same cycle and no write channel captured before, or a write
//     channel accepted while a captured read waits in IDLE (no PSEL, no
//     response). Other overlaps stay mismatches.
//   BRG-BUG-004 (+waive_BRG_BUG_004): the same for an aligned access at
//     DATA_W = 64 (the registers in lanes 4-7 read as 0 and ignore writes).

`uvm_analysis_imp_decl(_axi)
`uvm_analysis_imp_decl(_apb)
`uvm_analysis_imp_decl(_rst)

class brg_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(brg_scoreboard)

  uvm_analysis_imp_axi #(brg_axi_item, brg_scoreboard) axi_imp;
  uvm_analysis_imp_apb #(brg_apb_item, brg_scoreboard) apb_imp;
  uvm_analysis_imp_rst #(bit, brg_scoreboard)          rst_imp;
  // Each AXI transaction again, once it has been checked (last_ok and
  // last_csr_waived describe it). Coverage subscribes here, so it never
  // sees a transaction before the scoreboard has judged it.
  uvm_analysis_port #(brg_axi_item)                    checked_ap;
  brg_cfg      cfg;
  brg_model    model;
  brg_apb_item apb_q[$];
  brg_axi_item axi_pend[$];        // responses published at the current edge, judged 1 ns later
  bit          waive001, waive002, waive004;
  bit          slverr_rdata;      // D1: compare RDATA of PSLVERR reads
  longint unsigned n_txn, n_apb, n_mismatch, n_waived001, n_waived002, n_waived004, n_resets, n_aborts;
  // Result of the transaction just checked (coverage samples only transactions
  // that matched their expectation, and reads the model state they used).
  bit          last_ok;
  bit          last_csr_waived;   // control-block data of this transaction was waived
  longint unsigned mismatch_before;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    axi_imp = new("axi_imp", this);
    apb_imp = new("apb_imp", this);
    rst_imp = new("rst_imp", this);
    checked_ap = new("checked_ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(brg_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("BRG_CFG", "no brg_cfg")
    model = brg_model::type_id::create("model");
    waive001 = brg_waivers::on("BRG_BUG_001");
    waive002 = brg_waivers::on("BRG_BUG_002");
    waive004 = brg_waivers::on("BRG_BUG_004");
    // D1 (open question to the spec owner): RDATA of a PSLVERR read is
    // compared by default (§6.2); +brg_no_slverr_rdata follows the §11
    // checklist reading ("PRDATA captured only on successful APB completion")
    // and leaves it unchecked.
    slverr_rdata = !$test$plusargs("brg_no_slverr_rdata");
    if (!slverr_rdata) `uvm_info("BRG_SB", "D1: RDATA of PSLVERR reads not compared (+brg_no_slverr_rdata)", UVM_NONE)
  endfunction

  function bit waive_on(int bug);
    return bug == 1 ? waive001 : bug == 2 ? waive002 : waive004;
  endfunction

  function void waived(int bug, string what, brg_axi_item t);
    if (bug == 1) n_waived001++; else if (bug == 2) n_waived002++; else n_waived004++;
    `uvm_warning($sformatf("BRG_WAIVED_BRG_BUG_%03d", bug), $sformatf("%s | %s", what, t.convert2string()))
  endfunction

  // AXI responses wait for the APB monitor of the same edge (see header).
  function void write_axi(brg_axi_item t);
    axi_pend.push_back(t);
  endfunction

  function void drain();
    while (axi_pend.size() != 0) check_axi(axi_pend.pop_front());
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      wait (axi_pend.size() != 0);
      #1ns;
      drain();
    end
  endtask

  function void write_rst(bit b);
    drain();   // responses before the reset edge are judged against the pre-reset state
    model.reset();
    apb_q.delete();
    n_resets++;
  endfunction

  function void write_apb(brg_apb_item t);
    apb_q.push_back(t);
    n_apb++;
  endfunction

  function void fail(string what, brg_axi_item t);
    n_mismatch++;
    `uvm_error("BRG_SB_MISMATCH", $sformatf("%s | %s", what, t.convert2string()))
  endfunction

  // PADDR must be the aligned AXI address (§5). Under waiver 001 only the
  // exact defect signature (PADDR equal to the unaligned address) is counted.
  function void check_paddr(brg_apb_item p, brg_axi_item t);
    logic [ADDR_W-1:0] exp = brg_model::aligned(t.addr);
    if (p.addr == exp) return;
    if (waive001 && p.addr == t.addr) begin
      waived(1, $sformatf("PADDR %08h is the unaligned address", p.addr), t);
      return;
    end
    fail($sformatf("PADDR %08h, expected %08h", p.addr, exp), t);
  endfunction

  // Wait-state/timeout rule (D3): with TO_EN=1 the bridge tolerates TO_CYCLES
  // low-PREADY cycles and aborts on the next one; with TO_EN=0 it never aborts.
  // The model predicts, from CTRL/TIMEOUT and the PREADY-low cycles seen,
  // whether and where the transfer must have been abandoned; the observed
  // transfer is compared with that prediction.
  function void check_timing(brg_apb_item p, brg_axi_item t);
    int unsigned limit = 32'(model.to_cycles);
    bit exp_abort = model.ctrl_to_en && p.waits > limit;
    if (p.aborted != exp_abort)
      fail($sformatf("APB transfer %s after %0d wait cycles, expected %s (TO_EN=%0b TIMEOUT=%0d)",
                     p.aborted ? "abandoned" : "completed", p.waits, exp_abort ? "a timeout" : "completion",
                     model.ctrl_to_en, limit), t);
    else if (p.aborted && p.waits != limit + 1)
      fail($sformatf("timeout after %0d wait cycles, expected %0d", p.waits, limit + 1), t);
    n_aborts += p.aborted;
  endfunction

  function void check_axi(brg_axi_item t);
    brg_apb_item ops[$] = apb_q;
    logic [1:0]  exp_resp = RESP_OKAY;
    logic [DATA_W-1:0] exp_rdata = '0;
    bit          chk_rdata = 0;   // explicit flag: no X in this two-state simulator
    bit          is_wr = (t.kind == AXI_WRITE);
    bit          full  = (t.strb == '1);
    int unsigned n_exp_ops;
    string       outcome = "okay";
    apb_q.delete();
    n_txn++;
    mismatch_before = n_mismatch;
    last_csr_waived = 0;

    // Write-first (§7.3, §8.2): a read accepted during a write. The waiver
    // covers only the BRG-BUG-002 signature (monitor overlap_odd = 0): a read
    // accepted with the write merely presented, or a write channel accepted
    // while the read waits in IDLE. Any other overlap is a mismatch.
    if (!is_wr && t.during_write) begin
      if (waive002 && !t.overlap_odd) waived(2, "read accepted while a write was presented in the same cycle", t);
      else fail("read accepted while a write was captured or presented (write-first)", t);
    end
    if (is_wr && t.during_read) begin
      if (waive002 && !t.overlap_odd) waived(2, "write channel accepted while a captured read waited in IDLE", t);
      else fail("write channel accepted while a read was unanswered (single outstanding)", t);
    end
    if (brg_model::is_ctrl(t.addr)) begin
      // Control block (§9): no APB traffic, always OKAY (§8.1).
      logic [11:0] off = 12'(t.addr);
      int bug = (t.addr[LSB_W-1:0] != 0) ? 1 : 4;   // which defect a difference would be
      n_exp_ops = 0;
      if (is_wr) begin
        brg_model spec_m = new(), rtl_m = new();
        spec_m.copy_from(model); rtl_m.copy_from(model);
        spec_m.beat_write(off, t.data, t.strb);
        rtl_m.csr_write(off, 32'(t.data), 4'(t.strb));        // RTL view (signature only)
        if (!spec_m.same_rw(rtl_m) && waive_on(bug)) begin
          waived(bug, $sformatf("control-block write took effect as in the RTL decode (CTRL=%0h TIMEOUT=%0h, spec CTRL=%0h TIMEOUT=%0h)",
                                {rtl_m.ctrl_to_en, rtl_m.ctrl_enable}, rtl_m.to_cycles,
                                {spec_m.ctrl_to_en, spec_m.ctrl_enable}, spec_m.to_cycles), t);
          model.copy_from(rtl_m); last_csr_waived = 1;
        end else begin
          model.copy_from(spec_m);
        end
      end else begin
        exp_rdata = model.beat_read(off); chk_rdata = 1;
        if (t.resp == RESP_OKAY && t.data != exp_rdata && waive_on(bug) &&
            t.data == DATA_W'(model.csr_read(off))) begin
          waived(bug, $sformatf("control-block read returned the RTL decode %h, spec beat %h", t.data, exp_rdata), t);
          chk_rdata = 0; last_csr_waived = 1;
        end
      end
      outcome = "csr";
    end else if (!model.ctrl_enable) begin
      // Disabled bridge: DECERR, no APB transfer (§8.1, §9.3).
      n_exp_ops = 0;
      exp_resp  = RESP_DECERR;
      model.record_error(t.addr, is_wr, 0, 1, 0);
      outcome = "decerr";
    end else begin
      n_exp_ops = (is_wr && !full) ? 2 : 1;
      if (ops.size() == 0) begin
        fail("no APB transfer for an APB-window access", t);
      end else begin
        brg_apb_item p0 = ops[0];
        check_paddr(p0, t);
        check_timing(p0, t);
        if (p0.write != (is_wr && full)) fail($sformatf("first APB transfer PWRITE=%0b", p0.write), t);
        // PWDATA is held through ACCESS, also when the transfer is abandoned.
        if (is_wr && full && p0.wdata != t.data)
          fail($sformatf("PWDATA %h, expected %h", p0.wdata, t.data), t);
        if (p0.aborted) begin
          exp_resp = RESP_SLVERR; n_exp_ops = 1; outcome = "timeout";
          model.record_error(t.addr, is_wr, 0, 0, 1);
        end else if (p0.slverr) begin
          exp_resp = RESP_SLVERR; n_exp_ops = 1; outcome = "slverr";
          model.record_error(t.addr, is_wr, 1, 0, 0);
          // §6.2: with PREADY the bridge captures PRDATA and PSLVERR and
          // returns RDATA (D1: compared for PSLVERR reads too, unless
          // +brg_no_slverr_rdata selects the §11 reading).
          if (!is_wr && slverr_rdata) begin exp_rdata = p0.rdata; chk_rdata = 1; end
        end else if (!is_wr) begin
          exp_rdata = p0.rdata; chk_rdata = 1;
        end else if (!full) begin
          // Read-modify-write: write leg carries the merge (§5.1).
          if (ops.size() < 2) fail("partial write: APB write leg missing", t);
          else begin
            brg_apb_item p1 = ops[1];
            logic [DATA_W-1:0] merged = brg_merge(p0.rdata, t.data, t.strb);
            check_paddr(p1, t);
            check_timing(p1, t);
            if (!p1.write) fail("partial write: second APB transfer is not a write", t);
            if (p1.wdata != merged)
              fail($sformatf("RMW PWDATA %h, expected merge %h", p1.wdata, merged), t);
            if (p1.aborted) begin
              exp_resp = RESP_SLVERR; outcome = "timeout";
              model.record_error(t.addr, 1, 0, 0, 1);
            end else if (p1.slverr) begin
              exp_resp = RESP_SLVERR; outcome = "slverr";
              model.record_error(t.addr, 1, 1, 0, 0);
            end
          end
        end
      end
    end

    if (ops.size() != n_exp_ops)
      fail($sformatf("%0d APB transfers, expected %0d", ops.size(), n_exp_ops), t);
    if (t.resp != exp_resp)
      fail($sformatf("response %0d, expected %0d", t.resp, exp_resp), t);
    if (!is_wr && t.resp == exp_resp && chk_rdata && t.data != exp_rdata)
      fail($sformatf("RDATA %h, expected %h", t.data, exp_rdata), t);
    last_ok = (n_mismatch == mismatch_before);
    checked_ap.write(t);
  endfunction

  function void check_phase(uvm_phase phase);
    drain();
    if (n_txn < 64'(cfg.min_axi_txns))
      `uvm_error("BRG_SB_NOCHECK", $sformatf("only %0d AXI transactions checked, need >= %0d", n_txn, cfg.min_axi_txns))
    if (apb_q.size() != 0)
      `uvm_error("BRG_SB_NOCHECK", $sformatf("%0d APB transfers without an AXI response", apb_q.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("BRG_SB", $sformatf("checked=%0d apb=%0d aborts=%0d resets=%0d waived001=%0d waived002=%0d waived004=%0d mismatches=%0d",
              n_txn, n_apb, n_aborts, n_resets, n_waived001, n_waived002, n_waived004, n_mismatch), UVM_NONE)
  endfunction
endclass
