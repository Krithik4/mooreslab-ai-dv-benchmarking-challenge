// Scoreboard. The bridge executes one transaction at a time (§2), so the APB
// transfers observed since the previous AXI response belong to the AXI
// transaction completing now. Every completed AXI transaction is checked:
//   - which APB transfers happened (none for control block / DECERR; one write;
//     read then merged write for partial strobes; one read), their PADDR,
//     PWRITE, PWDATA (merge computed from the observed PRDATA), and wait/abort
//     timing against TIMEOUT (D3);
//   - BRESP/RRESP, and RDATA for OKAY reads (PRDATA or register value);
//   - the error record in STATUS/ERR_ADDR/ERR_INFO, read back later;
//   - write-first ordering: no read accepted while a write is captured or
//     presented (monitor flag during_write, §7.3, §8.2).
//
// Known defects are handled at the compare, never in the model, and only for
// their exact signature; each waived event is counted (summary line) and
// logged as BRG_WAIVED_*:
//   BRG-BUG-001 (+waive_BRG_BUG_001): PADDR equal to the unaligned AXI address;
//     an unaligned control-block access, which the RTL decodes as a reserved
//     offset (a read returns 0, a write is dropped) instead of the aligned
//     register (§5): the model is not updated by such a write, and such a read
//     may return 0.
//   BRG-BUG-002 (+waive_BRG_BUG_002): a read accepted during a write.

`uvm_analysis_imp_decl(_axi)
`uvm_analysis_imp_decl(_apb)
`uvm_analysis_imp_decl(_rst)

class brg_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(brg_scoreboard)

  uvm_analysis_imp_axi #(brg_axi_item, brg_scoreboard) axi_imp;
  uvm_analysis_imp_apb #(brg_apb_item, brg_scoreboard) apb_imp;
  uvm_analysis_imp_rst #(bit, brg_scoreboard)          rst_imp;
  brg_cfg      cfg;
  brg_model    model;
  brg_coverage cov;
  brg_apb_item apb_q[$];
  bit          waive001, waive002;
  longint unsigned n_txn, n_apb, n_mismatch, n_waived001, n_waived002, n_resets, n_aborts;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    axi_imp = new("axi_imp", this);
    apb_imp = new("apb_imp", this);
    rst_imp = new("rst_imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(brg_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("BRG_CFG", "no brg_cfg")
    model = brg_model::type_id::create("model");
    waive001 = brg_waivers::on("BRG_BUG_001");
    waive002 = brg_waivers::on("BRG_BUG_002");
  endfunction

  function void waived(int bug, string what, brg_axi_item t);
    if (bug == 1) n_waived001++; else n_waived002++;
    `uvm_warning($sformatf("BRG_WAIVED_BRG_BUG_%03d", bug), $sformatf("%s | %s", what, t.convert2string()))
  endfunction

  function void write_rst(bit b);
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

  function void write_axi(brg_axi_item t);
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

    // Write-first (§7.3, §8.2): a read accepted during a write.
    if (!is_wr && t.during_write) begin
      if (waive002) waived(2, "read accepted while a write was captured or presented", t);
      else fail("read accepted while a write was captured or presented (write-first)", t);
    end
    if (brg_model::is_ctrl(t.addr)) begin
      // Control block (§9): no APB traffic, always OKAY (§8.1).
      bit unaligned = (t.addr[LSB_W-1:0] != 0);
      n_exp_ops = 0;
      if (DATA_W != 32) begin
        // D5: the 64-bit lane mapping of the 32-bit registers is not specified;
        // no test accesses the control block in a 64-bit build.
        fail("control-block access in a DATA_W=64 build (not modelled, testplan D5)", t);
      end else begin
        logic [11:0] off = 12'(brg_model::aligned(t.addr));
        if (is_wr) begin
          if (unaligned && waive001) waived(1, "unaligned control-block write (dropped by the RTL decode)", t);
          else model.csr_write(off, 32'(t.data), 4'(t.strb));
        end else begin
          exp_rdata = DATA_W'(model.csr_read(off)); chk_rdata = 1;
          if (unaligned && waive001 && t.data == '0 && exp_rdata != '0) begin
            waived(1, "unaligned control-block read returned 0 (RTL decode)", t);
            chk_rdata = 0;
          end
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
        if (is_wr && full && !p0.aborted && p0.wdata != t.data)
          fail($sformatf("PWDATA %h, expected %h", p0.wdata, t.data), t);
        if (p0.aborted) begin
          exp_resp = RESP_SLVERR; n_exp_ops = 1; outcome = "timeout";
          model.record_error(t.addr, is_wr, 0, 0, 1);
        end else if (p0.slverr) begin
          exp_resp = RESP_SLVERR; n_exp_ops = 1; outcome = "slverr";
          model.record_error(t.addr, is_wr, 1, 0, 0);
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
            if (!p1.aborted && p1.wdata != merged)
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
    if (!is_wr && exp_resp == RESP_OKAY && chk_rdata) begin
      logic [DATA_W-1:0] got = t.data;
      // D4: STATUS.BUSY is not compared.
      if (brg_model::is_ctrl(t.addr) && 12'(brg_model::aligned(t.addr)) == OFF_STATUS) got[0] = 1'b0;
      if (got != exp_rdata) fail($sformatf("RDATA %h, expected %h", t.data, exp_rdata), t);
    end
    if (cov != null) cov.sample_txn(t, ops, outcome, model);
  endfunction

  function void check_phase(uvm_phase phase);
    if (n_txn < 64'(cfg.min_axi_txns))
      `uvm_error("BRG_SB_NOCHECK", $sformatf("only %0d AXI transactions checked, need >= %0d", n_txn, cfg.min_axi_txns))
    if (apb_q.size() != 0)
      `uvm_error("BRG_SB_NOCHECK", $sformatf("%0d APB transfers without an AXI response", apb_q.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("BRG_SB", $sformatf("checked=%0d apb=%0d aborts=%0d resets=%0d waived001=%0d waived002=%0d mismatches=%0d",
              n_txn, n_apb, n_aborts, n_resets, n_waived001, n_waived002, n_mismatch), UVM_NONE)
  endfunction
endclass
