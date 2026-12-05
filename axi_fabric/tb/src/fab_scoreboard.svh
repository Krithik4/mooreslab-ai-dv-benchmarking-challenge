`uvm_analysis_imp_decl(_init)
`uvm_analysis_imp_decl(_mreq)

// Scoreboard: an end-to-end model of the fabric written from the MAS and the
// AXI4 burst rules, independent of how the fabric converts bursts inside.
//
// Initiator side (per completed transaction on a subordinate port):
//   - routing outcome: unmapped address -> DECERR on every beat / on B (§6);
//     error page -> SLVERR passed through (§8.4); otherwise OKAY;
//   - read data: every beat's valid byte lanes (A3.4.3, port width §5.1)
//     equal the reference memory (§9 "byte-for-byte correct");
//   - writes with OKAY update the reference memory with the strobed lanes;
//   - RLAST/WLAST exactly on the last beat; ID returned unchanged (§10).
// Manager side (per request accepted on a manager port):
//   - address inside that manager's window (§6); ID = zero-extended
//     {source port, original ID} (§10); burst does not cross 4 KB (A3.4.1).
class fab_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(fab_scoreboard)
  uvm_analysis_imp_init #(fab_txn, fab_scoreboard) init_imp;
  uvm_analysis_imp_mreq #(fab_txn, fab_scoreboard) mreq_imp;
  fab_cfg  cfg;
  fab_mem  mem;          // only for the SLVERR pages (configuration, not data)
  fab_coverage cov;
  logic [7:0] ref_mem [logic [ADDR_W-1:0]];
  longint unsigned n_txn, n_beats, n_mgr_req, n_decerr, n_slverr, n_mismatch, n_waived;
  bit waive[1:4];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    init_imp = new("init_imp", this);
    mreq_imp = new("mreq_imp", this);
  endfunction
  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(fab_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("FAB_CFG", "no fab_cfg")
    for (int b = 1; b <= 4; b++) waive[b] = fab_waived(b);
  endfunction

  // Unwritten bytes: the same address function the memory model uses (the
  // TB initializes memory this way; it is stimulus, not DUT behavior).
  function logic [7:0] ref_rd(logic [ADDR_W-1:0] a);
    if (ref_mem.exists(a)) return ref_mem[a];
    return a[7:0] ^ a[15:8] ^ a[23:16] ^ 8'hA5;
  endfunction

  function void fail(string msg, fab_txn t);
    n_mismatch++;
    `uvm_error("FAB_SB_MISMATCH", $sformatf("%s | %s", msg, t.convert2string()))
  endfunction

  function void known(int bug, string msg, fab_txn t);
    if (waive[bug]) begin
      n_waived++;
      `uvm_warning($sformatf("FAB_WAIVED_BUG_%03d", bug), $sformatf("%s | %s", msg, t.convert2string()))
    end else fail($sformatf("%s (FAB-BUG-%03d)", msg, bug), t);
  endfunction

  function void write_init(fab_txn t);
    int dwb = S_DW[t.port] / 8;
    int win = win_of(t.addr);
    bit is_err = (win >= 0) && mem.is_err(t.addr);
    logic [1:0] exp_resp = (win < 0) ? 2'b11 : is_err ? 2'b10 : 2'b00;
    int beats = int'(t.len) + 1;
    n_txn++;
    `uvm_info("FAB_SB", $sformatf("complete %s resp0=%0d", t.convert2string(), t.resp[0]), UVM_HIGH)
    if (t.id[M_ID_W-1:S_ID_W] != '0) fail($sformatf("returned ID %0h wider than the %0d-bit subordinate ID", t.id, S_ID_W), t);
    if (!t.last_ok) fail("LAST not on the final beat", t);
    if (t.b_early >= 0) begin
      string m = $sformatf("B response after %0d of %0d W beats (must follow the last W, A3.3.1)", t.b_early, beats);
      if (exp_resp == 2'b11) known(1, {"DECERR ", m}, t); else fail(m, t);
    end
    if (t.is_write) begin
      if (t.resp[0] != exp_resp) fail($sformatf("BRESP %0d, expected %0d", t.resp[0], exp_resp), t);
      if (exp_resp == 2'b00)
        for (int i = 0; i < beats; i++) begin
          logic [ADDR_W-1:0] a = fab_burst::beat_addr(t.addr, t.size, t.len, t.burst, i);
          logic [ADDR_W-1:0] base = a & ~ADDR_W'(dwb - 1);
          for (int j = 0; j < dwb; j++) if (t.strb[i][j]) ref_mem[base + j] = t.data[i][j*8 +: 8];
        end
    end else begin
      if (t.data.size() != beats) fail($sformatf("%0d R beats, expected %0d", t.data.size(), beats), t);
      for (int i = 0; i < t.data.size() && i < beats; i++) begin
        logic [ADDR_W-1:0] a = fab_burst::beat_addr(t.addr, t.size, t.len, t.burst, i);
        logic [ADDR_W-1:0] base = a & ~ADDR_W'(dwb - 1);
        logic [MAX_SB-1:0] ln = fab_burst::lanes(a, t.size, dwb);
        n_beats++;
        if (t.resp[i] != exp_resp) begin
          fail($sformatf("RRESP %0d on beat %0d, expected %0d", t.resp[i], i, exp_resp), t);
          break;
        end
        if (exp_resp == 2'b00)
          for (int j = 0; j < dwb; j++) if (ln[j] && t.data[i][j*8 +: 8] != ref_rd(base + j)) begin
            string m = $sformatf("beat %0d lane %0d (addr %010h) = %02h, expected %02h", i, j, base + j,
                                 t.data[i][j*8 +: 8], ref_rd(base + j));
            // §9: non-modifiable FIXED/WRAP on an adapted port must be byte-exact.
            if (dwb < 64 && t.burst != 2'b01) known(2, {"adapted-port FIXED/WRAP data: ", m}, t);
            else fail(m, t);
            i = beats;   // one report per transaction
            break;
          end
      end
    end
    if (exp_resp == 2'b11) n_decerr++;
    if (exp_resp == 2'b10) n_slverr++;
    if (cov != null) cov.sample_init(t, win, exp_resp);
  endfunction

  function void write_mreq(fab_txn t);
    int win = win_of(t.addr);
    longint unsigned bytes = (longint'(t.len) + 1) << t.size;
    int src = int'(t.id[S_ID_W +: 3]);
    int own_port, own_id;
    n_mgr_req++;
    `uvm_info("FAB_SB", $sformatf("request  %s", t.convert2string()), UVM_HIGH)
    if (win != t.port) fail($sformatf("request routed to manager %0d, address belongs to %0d", t.port, win), t);
    fab_region_owner(t.addr, own_port, own_id);
    if (t.id[M_ID_W-1:S_ID_W + 3] != '0 || src >= S_COUNT)
      fail($sformatf("manager-side ID %0h is not zero-extended {port, id}", t.id), t);
    else if (src != own_port || int'(t.id[S_ID_W-1:0]) != own_id)
      fail($sformatf("manager-side ID %0h, expected {port %0d, id %0h} of the issuer", t.id, own_port, own_id), t);
    // A3.4.1: the bytes touched run from the size-aligned start address.
    if (t.burst == 2'b01 && ((t.addr & ~ADDR_W'((1 << t.size) - 1)) % 4096) + bytes > 4096)
      fail("INCR burst crosses a 4 KB boundary", t);
    if (cov != null) cov.sample_mgr(t, src);
  endfunction

  function void check_phase(uvm_phase phase);
    if (n_txn < 64'(cfg.min_txns))
      `uvm_error("FAB_SB_NOCHECK", $sformatf("only %0d transactions checked, need >= %0d", n_txn, cfg.min_txns))
  endfunction
  function void report_phase(uvm_phase phase);
    `uvm_info("FAB_SB", $sformatf("checked=%0d read_beats=%0d mgr_requests=%0d decerr=%0d slverr=%0d waived=%0d mismatches=%0d",
              n_txn, n_beats, n_mgr_req, n_decerr, n_slverr, n_waived, n_mismatch), UVM_NONE)
  endfunction
endclass
