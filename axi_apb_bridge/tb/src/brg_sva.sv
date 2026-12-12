`timescale 1ns/1ps
// Protocol and bridge-contract assertions, bound into axi2apb_bridge (the
// bind is at the end of this file, so compiling this file with the RTL is
// all a reuse needs) and connected to the DUT's own interface ports; no DUT
// internals are used. Failures are $error reports (waived symptoms
// $warning) with the assertion path (%m) and the sampled operands, so the
// checker needs no UVM (formal tools, another testbench). The UVM
// testbench compiles with +define+BRG_SVA_UVM (Makefile), which routes the
// same text to the UVM report server as UVM_ERROR (id BRG_SVA) /
// UVM_WARNING, so each test's error count includes it.
//
// Known defects (docs/bugs.md). Only the exact symptom of each defect is
// routed to known(); with its +waive_BRG_BUG_00n plusarg it becomes a counted
// warning (BRG_WAIVED_BRG_BUG_00n), otherwise an error. Every other failure of
// the same assertion stays an error:
//   001: PADDR equal to the unaligned AXI address (low bits not cleared);
//   002: a request accepted while another transaction is captured or presented;
//   003: AXI READY high during reset, and outputs not cleared at the first
//        reset edge (synchronous instead of asynchronous reset).
// (004, the 64-bit register lanes, has no assertion symptom; the plusarg is
// read only to keep the CTRL/TIMEOUT shadow below in step with the DUT.)
//
// Reset: ARESETn asserts asynchronously (MAS §4.1), so protocol properties use
// disable iff (!aresetn); reset behavior has its own properties (no disable).
// Multi-term consequents avoid "|=> (a || b)" (toolchain.md rule 6): they are
// written "|-> ##1 (...)" or with bitwise OR.
module brg_sva import brg_params_pkg::*; (
  input logic clk, aresetn,
  input logic [ADDR_W-1:0] awaddr, input logic awvalid, awready,
  input logic [DATA_W-1:0] wdata, input logic [STRB_W-1:0] wstrb, input logic wvalid, wready,
  input logic [1:0] bresp, input logic bvalid, bready,
  input logic [ADDR_W-1:0] araddr, input logic arvalid, arready,
  input logic [DATA_W-1:0] rdata, input logic [1:0] rresp, input logic rvalid, rready,
  input logic [ADDR_W-1:0] paddr, input logic psel, penable, pwrite,
  input logic [DATA_W-1:0] pwdata, prdata, input logic pready, pslverr
);
  localparam logic [1:0] RESP_EXOKAY = 2'b01;

  // +brg_sva_silent (checker-efficacy runs only, scripts/mutate.py): failures
  // are counted (BRG_SVA_SILENCED at the end of a run that completes) but not
  // reported, so a mutant run shows what the scoreboard catches on its own.
  bit          sva_silent = $test$plusargs("brg_sva_silent");
  int unsigned n_sva_silenced;
  function automatic void sva_fail(string msg);
    if (sva_silent) begin
      n_sva_silenced++;
      return;
    end
`ifdef BRG_SVA_UVM
    uvm_pkg::uvm_report_error("BRG_SVA", msg, uvm_pkg::UVM_NONE);
`else
    $error("BRG_SVA %s", msg);
`endif
  endfunction
  // Index 1..3 = BRG-BUG-001..003.
  bit          waived [1:4];
  int unsigned n_waived [1:3];
  initial begin
    waived[1] = $test$plusargs("waive_BRG_BUG_001");
    waived[2] = $test$plusargs("waive_BRG_BUG_002");
    waived[3] = $test$plusargs("waive_BRG_BUG_003");
    waived[4] = $test$plusargs("waive_BRG_BUG_004");
  end
  function automatic void known(int bug, string msg);
    string id = $sformatf("BRG_BUG_%03d", bug);
    if (waived[bug]) begin
      n_waived[bug]++;
`ifdef BRG_SVA_UVM
      uvm_pkg::uvm_report_warning({"BRG_WAIVED_", id}, msg, uvm_pkg::UVM_NONE);
`else
      $warning("BRG_WAIVED_%s %s", id, msg);
`endif
    end else sva_fail({msg, " (", id, ")"});
  endfunction

  // ------------------------------------------------------- bookkeeping
  // aw_done / w_done: that channel of the current write has been accepted
  // (cleared by the B handshake). rd_busy: a read accepted, R not yet taken.
  // aw_lat / ar_lat: the accepted addresses.
  wire aw_hs = awvalid && awready, w_hs = wvalid && wready, ar_hs = arvalid && arready;
  wire b_hs = bvalid && bready, r_hs = rvalid && rready;
  logic aw_done, w_done, rd_busy;
  logic [ADDR_W-1:0] aw_lat, ar_lat;
  logic [DATA_W-1:0] w_data_lat;
  logic [STRB_W-1:0] w_strb_lat;
  always_ff @(posedge clk) begin
    if (!aresetn) begin
      aw_done <= 0; w_done <= 0; rd_busy <= 0;
    end else begin
      if (aw_hs) begin aw_done <= 1; aw_lat <= awaddr; end
      if (w_hs)  begin w_done <= 1; w_data_lat <= wdata; w_strb_lat <= wstrb; end
      if (b_hs) begin aw_done <= 0; w_done <= 0; end
      if (ar_hs) begin rd_busy <= 1; ar_lat <= araddr; end
      if (r_hs)  rd_busy <= 0;
    end
  end
  wire wr_busy  = aw_done || w_done;
  wire wr_ready = aw_done && w_done;     // both write channels captured
  function automatic logic [ADDR_W-1:0] aligned(logic [ADDR_W-1:0] a);
    return a & ~ADDR_W'(STRB_W - 1);
  endfunction
  // PADDR candidates: an APB write belongs to the captured write; an APB read
  // is either the captured read or the read leg of a read-modify-write of the
  // captured write, which exists only for a partial WSTRB (§5.1). Which one is
  // the scoreboard's job (it pairs each APB transfer with its AXI
  // transaction); here PADDR must be one of them.
  wire wr_partial  = (w_strb_lat != '1);
  wire paddr_is_wr = wr_ready && paddr == aligned(aw_lat);
  wire paddr_is_rmw_rd = !pwrite && wr_ready && wr_partial && paddr == aligned(aw_lat);
  wire paddr_is_rd = !pwrite && rd_busy && paddr == aligned(ar_lat);
  wire paddr_raw   = (wr_ready && paddr == aw_lat && (pwrite || wr_partial)) || (!pwrite && rd_busy && paddr == ar_lat);

  // CTRL.TO_EN and TIMEOUT as programmed over AXI (§9.3, §9.4), updated when
  // a control-block write is answered OKAY. The spec's lane placement is used
  // (FD-2); where the RTL's decode differs (BRG-BUG-001 unaligned offset,
  // BRG-BUG-004 lanes 4-7 at DATA_W = 64) and that defect is waived, the
  // shadow follows the RTL, exactly as the scoreboard model does.
  logic        sh_to_en, sh_en;
  logic [15:0] sh_to;
  function automatic logic [17:0] csr_rw_apply(logic [17:0] cur, logic [11:0] off, logic [31:0] d, logic [3:0] s);
    // cur = {TO_EN, ENABLE, TIMEOUT}
    logic [31:0] w;
    logic [17:0] r = cur;
    if (off == 12'h004) begin
      w = {30'd0, cur[17], cur[16]};
      for (int b = 0; b < 4; b++) if (s[b]) w[8*b +: 8] = d[8*b +: 8];
      r[17] = w[1]; r[16] = w[0];
    end else if (off == 12'h008) begin
      w = {16'd0, cur[15:0]};
      for (int b = 0; b < 4; b++) if (s[b]) w[8*b +: 8] = d[8*b +: 8];
      r[15:0] = w[15:0];
    end
    return r;
  endfunction
  always_ff @(posedge clk) begin
    if (!aresetn) begin
      sh_to_en <= 0; sh_en <= 1; sh_to <= 16'h1000;
    end else if (b_hs && bresp == 2'b00 && aw_lat < APB_BASE) begin
      logic [17:0] cur, spec_r, rtl_r;
      logic [11:0] base;
      cur = {sh_to_en, sh_en, sh_to};
      base = 12'(aligned(aw_lat));
      spec_r = cur;
      for (int i = 0; i < DATA_W / 32; i++)
        spec_r = csr_rw_apply(spec_r, base + 12'(4 * i), w_data_lat[32*i +: 32], w_strb_lat[4*i +: 4]);
      rtl_r = csr_rw_apply(cur, aw_lat[11:0], w_data_lat[31:0], w_strb_lat[3:0]);
      if (spec_r != rtl_r && waived[(aw_lat[LSB_W-1:0] != 0) ? 1 : 4]) {sh_to_en, sh_en, sh_to} <= rtl_r;
      else {sh_to_en, sh_en, sh_to} <= spec_r;
    end
  end
  // Wait cycles of the current APB transfer (restarted at SETUP).
  int unsigned wait_cnt;
  always_ff @(posedge clk) begin
    if (!aresetn || (psel && !penable)) wait_cnt <= 0;
    else if (psel && penable && !pready) wait_cnt <= wait_cnt + 1;
  end
  // Rising edges since reset release (FD-3): rel_edges is 0 at the first edge
  // that samples ARESETn high and saturates at 15. `released`: at least
  // RELEASE_MAX edges have passed, so the bridge must be out of reset.
  localparam int unsigned RELEASE_MAX = 3;
  int unsigned rel_edges;
  always_ff @(posedge clk) begin
    if (!aresetn) rel_edges <= 0;
    else if (rel_edges < 15) rel_edges <= rel_edges + 1;
  end
  wire released = rel_edges >= RELEASE_MAX;

  // -------------------------------------------------- AXI4-Lite (requester side)
  // BRG-REQ-001 (AXI handshake rules, AMBA AXI A3.2.1; MAS §11): once the
  // master raises AWVALID/WVALID/ARVALID it keeps it, with a stable payload,
  // until the bridge's READY. These check the stimulus (the testbench's AXI
  // driver, or any master the bridge is reused with): a violation would make
  // the bridge's captured values ambiguous.
  // Cover: aw_stall=, w_stall=, ar_stall= in BRG_SVA_COVER.
  a_aw_stable: assert property (@(posedge clk) disable iff (!aresetn)
      awvalid && !awready |=> awvalid && $stable(awaddr))
    else sva_fail($sformatf("%m: AWVALID dropped or AWADDR changed before AWREADY (now AWVALID=%0b AWADDR=%h)",
                            $sampled(awvalid), $sampled(awaddr)));
  a_w_stable: assert property (@(posedge clk) disable iff (!aresetn)
      wvalid && !wready |=> wvalid && $stable(wdata) && $stable(wstrb))
    else sva_fail($sformatf("%m: WVALID dropped or WDATA/WSTRB changed before WREADY (now WVALID=%0b WSTRB=%h)",
                            $sampled(wvalid), $sampled(wstrb)));
  a_ar_stable: assert property (@(posedge clk) disable iff (!aresetn)
      arvalid && !arready |=> arvalid && $stable(araddr))
    else sva_fail($sformatf("%m: ARVALID dropped or ARADDR changed before ARREADY (now ARVALID=%0b ARADDR=%h)",
                            $sampled(arvalid), $sampled(araddr)));

  // -------------------------------------------------- AXI4-Lite (completer)
  // BRG-REQ-001 (AXI handshake rules; MAS §11): a response stays valid with a
  // stable payload until accepted.
  a_bvalid_hold: assert property (@(posedge clk) disable iff (!aresetn)
      bvalid && !bready |=> bvalid && $stable(bresp))
    else sva_fail($sformatf("%m: BVALID=%0b BRESP %0d->%0d before BREADY", $sampled(bvalid), $past(bresp), $sampled(bresp)));
  a_rvalid_hold: assert property (@(posedge clk) disable iff (!aresetn)
      rvalid && !rready |=> rvalid && $stable(rdata) && $stable(rresp))
    else sva_fail($sformatf("%m: RVALID=%0b RDATA %h->%h RRESP %0d->%0d before RREADY", $sampled(rvalid),
                            $past(rdata), $sampled(rdata), $past(rresp), $sampled(rresp)));

  // BRG-REQ-002/012: a write response only after BOTH the AW and the W of
  // that write were accepted; a read response only after its AR.
  a_b_after_aw_and_w: assert property (@(posedge clk) disable iff (!aresetn) bvalid |-> wr_ready)
    else sva_fail($sformatf("%m: BVALID with aw_done=%0b w_done=%0b", $sampled(aw_done), $sampled(w_done)));
  a_r_after_ar: assert property (@(posedge clk) disable iff (!aresetn) rvalid |-> rd_busy)
    else sva_fail($sformatf("%m: RVALID with no read accepted"));

  // BRG-REQ-001: AXI4-Lite has no exclusive access, so never EXOKAY.
  a_no_exokay_b: assert property (@(posedge clk) disable iff (!aresetn) bvalid |-> bresp != RESP_EXOKAY)
    else sva_fail($sformatf("%m: BRESP=EXOKAY"));
  a_no_exokay_r: assert property (@(posedge clk) disable iff (!aresetn) rvalid |-> rresp != RESP_EXOKAY)
    else sva_fail($sformatf("%m: RRESP=EXOKAY"));

  // BRG-REQ-007/009 (§5.1, §8.1, §11 "PSLVERR maps to SLVERR"): an APB
  // transfer that completes with PSLVERR ends its AXI transaction with
  // SLVERR at once: B or R with SLVERR within 2 cycles. On the read leg of a
  // partial write this also means the write leg is not performed (it would
  // need SETUP and ACCESS before BVALID). Failure: no SLVERR response in
  // that window. Cover: c_pslverr.
  a_pslverr_slverr: assert property (@(posedge clk) disable iff (!aresetn)
      psel && penable && pready && pslverr |-> ##[1:2] ((bvalid & (bresp == RESP_SLVERR)) | (rvalid & (rresp == RESP_SLVERR))))
    else sva_fail($sformatf("%m: APB transfer at %08h ended with PSLVERR without a SLVERR response (BVALID=%0b BRESP=%0d RVALID=%0b RRESP=%0d)",
                            $past(paddr), $sampled(bvalid), $sampled(bresp), $sampled(rvalid), $sampled(rresp)));
  // BRG-REQ-008 (§8.1, §9.3, §11 "decode errors return DECERR without
  // issuing APB"): DECERR answers exactly the APB-window accesses made while
  // CTRL.ENABLE = 0 (sh_en, as programmed over AXI); a_apb_enabled checks
  // that no APB transfer starts meanwhile. The response belongs to the
  // captured write (aw_lat) or read (ar_lat). Failure: DECERR for a
  // control-block access or with the bridge enabled, or another response to
  // an APB-window access while disabled. Cover: c_decerr_b, c_decerr_r.
  wire wr_decerr_due = (aw_lat >= ADDR_W'(APB_BASE)) && !sh_en;
  wire rd_decerr_due = (ar_lat >= ADDR_W'(APB_BASE)) && !sh_en;
  a_decerr_b: assert property (@(posedge clk) disable iff (!aresetn)
      bvalid |-> ((bresp == RESP_DECERR) == wr_decerr_due))
    else sva_fail($sformatf("%m: BRESP=%0d for a write to %08h with CTRL.ENABLE=%0b (DECERR expected: %0b)",
                            $sampled(bresp), $sampled(aw_lat), $sampled(sh_en), $sampled(wr_decerr_due)));
  a_decerr_r: assert property (@(posedge clk) disable iff (!aresetn)
      rvalid |-> ((rresp == RESP_DECERR) == rd_decerr_due))
    else sva_fail($sformatf("%m: RRESP=%0d for a read of %08h with CTRL.ENABLE=%0b (DECERR expected: %0b)",
                            $sampled(rresp), $sampled(ar_lat), $sampled(sh_en), $sampled(rd_decerr_due)));
  // BRG-REQ-003/008 (§8.1, §9.1): an APB-window access made while enabled is
  // carried out on APB. wr_apb_seen / rd_apb_seen record an APB SETUP for
  // the captured write (PADDR is its address; BRG-BUG-001 may leave the
  // low bits set) or read since it was captured. Failure: an OKAY or
  // SLVERR response to such an access with no APB transfer (the response
  // skipped the bus). Cover: c_write_routed, c_read_routed.
  logic wr_apb_seen, rd_apb_seen;
  always_ff @(posedge clk) begin
    if (!aresetn || b_hs) wr_apb_seen <= 0;
    else if (psel && !penable && wr_ready && (paddr == aligned(aw_lat) || paddr == aw_lat)) wr_apb_seen <= 1;
    if (!aresetn || r_hs) rd_apb_seen <= 0;
    else if (psel && !penable && !pwrite && rd_busy && (paddr == aligned(ar_lat) || paddr == ar_lat)) rd_apb_seen <= 1;
  end
  wire wr_apb_due = (aw_lat >= ADDR_W'(APB_BASE)) && sh_en;
  wire rd_apb_due = (ar_lat >= ADDR_W'(APB_BASE)) && sh_en;
  a_apb_routed_b: assert property (@(posedge clk) disable iff (!aresetn)
      bvalid && wr_apb_due |-> wr_apb_seen)
    else sva_fail($sformatf("%m: BRESP=%0d for an enabled write to %08h with no APB transfer",
                            $sampled(bresp), $sampled(aw_lat)));
  a_apb_routed_r: assert property (@(posedge clk) disable iff (!aresetn)
      rvalid && rd_apb_due |-> rd_apb_seen)
    else sva_fail($sformatf("%m: RRESP=%0d for an enabled read of %08h with no APB transfer",
                            $sampled(rresp), $sampled(ar_lat)));
  c_write_routed: cover property (@(posedge clk) disable iff (!aresetn) bvalid && wr_apb_due && wr_apb_seen);
  c_read_routed:  cover property (@(posedge clk) disable iff (!aresetn) rvalid && rd_apb_due && rd_apb_seen);

  // BRG-REQ-001/004 (AXI A3.2.1, IHI0024 §3): no X or Z on a control
  // signal out of reset, nor on the payload a VALID or PSEL qualifies.
  // The simulator used here is two-state, so these fire only on a four-state one;
  // `make xinit` covers random power-up values instead. Failure: the
  // offending signal is printed. Cover: the handshake covers above.
  a_ctrl_no_x: assert property (@(posedge clk) disable iff (!aresetn)
      !$isunknown({awready, wready, arready, bvalid, rvalid, psel, penable}))
    else sva_fail($sformatf("%m: X/Z on AWREADY=%b WREADY=%b ARREADY=%b BVALID=%b RVALID=%b PSEL=%b PENABLE=%b",
                            $sampled(awready), $sampled(wready), $sampled(arready), $sampled(bvalid),
                            $sampled(rvalid), $sampled(psel), $sampled(penable)));
  a_b_no_x: assert property (@(posedge clk) disable iff (!aresetn) bvalid |-> !$isunknown(bresp))
    else sva_fail($sformatf("%m: X/Z on BRESP=%b", $sampled(bresp)));
  a_r_no_x: assert property (@(posedge clk) disable iff (!aresetn) rvalid |-> !$isunknown({rresp, rdata}))
    else sva_fail($sformatf("%m: X/Z on RRESP=%b RDATA=%h", $sampled(rresp), $sampled(rdata)));
  a_apb_no_x: assert property (@(posedge clk) disable iff (!aresetn)
      psel |-> !$isunknown({paddr, pwrite}) && (!pwrite || !$isunknown(pwdata)))
    else sva_fail($sformatf("%m: X/Z on PADDR=%h PWRITE=%b PWDATA=%h", $sampled(paddr), $sampled(pwrite), $sampled(pwdata)));

  c_pslverr:  cover property (@(posedge clk) disable iff (!aresetn) psel && penable && pready && pslverr);
  c_decerr_b: cover property (@(posedge clk) disable iff (!aresetn) bvalid && wr_decerr_due);
  c_decerr_r: cover property (@(posedge clk) disable iff (!aresetn) rvalid && rd_decerr_due);

  // BRG-REQ-002 (§2, §5.1, §11): single outstanding transaction.
  // a_one_aw / a_one_w / a_one_ar. Intent: a channel already captured is not
  // accepted again before its response handshake. Failure: a second
  // AW/W/AR handshake while aw_done / w_done / rd_busy (the address is
  // printed). Cover: c_aw_done, c_w_done, c_rd_busy (a channel held captured).
  a_one_aw: assert property (@(posedge clk) disable iff (!aresetn) aw_done |-> !aw_hs)
    else sva_fail($sformatf("%m: second AW accepted (AWADDR=%08h) before BRESP", $sampled(awaddr)));
  a_one_w: assert property (@(posedge clk) disable iff (!aresetn) w_done |-> !w_hs)
    else sva_fail($sformatf("%m: second W accepted before BRESP"));
  a_one_ar: assert property (@(posedge clk) disable iff (!aresetn) rd_busy |-> !ar_hs)
    else sva_fail($sformatf("%m: second AR accepted (ARADDR=%08h) before RRESP", $sampled(araddr)));
  // ... and no write channel is accepted while a read is in progress.
  // BRG-BUG-002 symptom, the only one routed to known(2): the RTL's IDLE
  // AWREADY/WREADY ignore a captured read, so a write channel is accepted
  // while the read waits in IDLE: no APB transfer and no response on the
  // buses (the cycle after the AR handshake, or after a write served first).
  // A write accepted while the read is being served (PSEL or a response
  // presented) is an error even with the waiver.
  wire bridge_quiet = !psel && !bvalid && !rvalid;
  a_no_write_during_read: assert property (@(posedge clk) disable iff (!aresetn) rd_busy |-> !(aw_hs || w_hs))
    else begin
      if ($sampled(bridge_quiet))
        known(2, $sformatf("%m: write channel accepted (AW=%0b W=%0b) while a captured read waits in IDLE",
                           $sampled(aw_hs), $sampled(w_hs)));
      else
        sva_fail($sformatf("%m: write channel accepted (AW=%0b W=%0b) while a read is in progress",
                           $sampled(aw_hs), $sampled(w_hs)));
    end
  // BRG-REQ-003 (§7.3, §8.2, Fig. 3a): write-first. A read is not accepted
  // while a write is in progress or presented in the same cycle. BRG-BUG-002
  // symptom, the only one routed to known(2): ARREADY ignores AWVALID/WVALID
  // of the same cycle, so the read is accepted with a write presented but no
  // write channel captured before. A read accepted after a write channel was
  // captured is an error even with the waiver.
  a_write_first: assert property (@(posedge clk) disable iff (!aresetn)
      ar_hs |-> !(wr_busy || awvalid || wvalid))
    else begin
      if (!$sampled(wr_busy))
        known(2, $sformatf("%m: read accepted (ARADDR=%08h) with a write presented in the same cycle (AWVALID=%0b WVALID=%0b)",
                           $sampled(araddr), $sampled(awvalid), $sampled(wvalid)));
      else
        sva_fail($sformatf("%m: read accepted (ARADDR=%08h) with a write channel already captured (aw_done=%0b w_done=%0b)",
                           $sampled(araddr), $sampled(aw_done), $sampled(w_done)));
    end
  // a_no_apb_while_responding. Intent (§7.3 FSM): the bridge starts no APB
  // transfer while an AXI response is presented, since one transaction is
  // in flight at a time. Failure: PSEL with BVALID or RVALID (both printed).
  // Cover: c_b_backpressure, c_r_backpressure (a response held presented).
  a_no_apb_while_responding: assert property (@(posedge clk) disable iff (!aresetn)
      (bvalid || rvalid) |-> !psel)
    else sva_fail($sformatf("%m: PSEL with BVALID=%0b RVALID=%0b", $sampled(bvalid), $sampled(rvalid)));

  // BRG-REQ-018 (§7.3 IDLE, Fig. 3a "ARREADY is pre-asserted"): in IDLE the
  // READYs are asserted by storage availability, without waiting for VALID.
  // Intent: with nothing captured and no APB transfer or response under way,
  // AWREADY and WREADY are high, and ARREADY is high unless a write is
  // presented in the same cycle (write-first lets the bridge hold it low).
  // With one write channel captured, the other channel's READY is high and
  // the captured one's is low ("deasserting that channel's READY as each is
  // accepted"). Failure: a READY low (or high) in such a cycle. Cover:
  // c_idle_ready, c_aw_only_waiting, c_w_only_waiting.
  // The first RELEASE_MAX edges after reset release are excluded: there the
  // bridge may still be leaving reset through its synchronizer (FD-3,
  // a_release_ready).
  wire idle_clean = !wr_busy && !rd_busy && !bvalid && !rvalid && !psel;
  a_ready_idle: assert property (@(posedge clk) disable iff (!aresetn)
      idle_clean && released |-> awready && wready && (arready || awvalid || wvalid))
    else sva_fail($sformatf("%m: idle with AWREADY=%0b WREADY=%0b ARREADY=%0b (AWVALID=%0b WVALID=%0b)",
                            $sampled(awready), $sampled(wready), $sampled(arready), $sampled(awvalid), $sampled(wvalid)));
  a_ready_after_aw: assert property (@(posedge clk) disable iff (!aresetn)
      aw_done && !w_done && !rd_busy |-> wready && !awready && !arready)
    else sva_fail($sformatf("%m: AW captured, W not: WREADY=%0b AWREADY=%0b ARREADY=%0b",
                            $sampled(wready), $sampled(awready), $sampled(arready)));
  a_ready_after_w: assert property (@(posedge clk) disable iff (!aresetn)
      w_done && !aw_done && !rd_busy |-> awready && !wready && !arready)
    else sva_fail($sformatf("%m: W captured, AW not: AWREADY=%0b WREADY=%0b ARREADY=%0b",
                            $sampled(awready), $sampled(wready), $sampled(arready)));
  c_idle_ready:      cover property (@(posedge clk) disable iff (!aresetn) idle_clean && !awvalid && !wvalid && !arvalid);
  c_aw_only_waiting: cover property (@(posedge clk) disable iff (!aresetn) aw_done && !w_done && !rd_busy && !wvalid);
  c_w_only_waiting:  cover property (@(posedge clk) disable iff (!aresetn) w_done && !aw_done && !rd_busy && !awvalid);

  // BRG-REQ-002/009 (§7.3 FSM): bounded progress. When a request is fully
  // captured and the bridge is otherwise free (no APB transfer, no response
  // presented, no other transaction pending), an APB SETUP follows in the
  // next cycle, or the response within 2 cycles (control block: one CSR
  // access cycle; DECERR: directly) ...
  wire wr_waiting = wr_ready && !rd_busy && !psel && !bvalid && !rvalid;
  wire rd_waiting = rd_busy && !wr_ready && !psel && !bvalid && !rvalid;
  a_write_starts: assert property (@(posedge clk) disable iff (!aresetn)
      wr_waiting |-> ##[1:2] (psel | bvalid))
    else sva_fail($sformatf("%m: captured write produced neither APB SETUP nor BVALID within 2 cycles"));
  a_read_starts: assert property (@(posedge clk) disable iff (!aresetn)
      rd_waiting |-> ##[1:2] (psel | rvalid))
    else sva_fail($sformatf("%m: captured read produced neither APB SETUP nor RVALID within 2 cycles"));
  // ... and a completed final APB transfer (a write, or a read that is not
  // the read leg of a read-modify-write) is answered on AXI within 2 cycles.
  a_apb_done_responds: assert property (@(posedge clk) disable iff (!aresetn)
      psel && penable && pready && (pwrite || !wr_ready) |-> ##[1:2] (bvalid | rvalid))
    else sva_fail($sformatf("%m: APB transfer at %08h completed without an AXI response", $past(paddr)));

  // ------------------------------------------------------ APB3 (requester)
  // BRG-REQ-004 (IHI0024 ch.3; MAS §6, §7.3).
  // a_penable_needs_psel. Intent: PENABLE is only asserted inside a selected
  // transfer (IHI0024 §3.1). Failure: PENABLE with PSEL low (PADDR printed).
  // Cover: c_apb_access.
  a_penable_needs_psel: assert property (@(posedge clk) disable iff (!aresetn) penable |-> psel)
    else sva_fail($sformatf("%m: PENABLE without PSEL (PADDR=%08h)", $sampled(paddr)));
  // a_access_after_setup. Intent: ACCESS is only entered from SETUP, never
  // IDLE -> ACCESS (IHI0024 §3.1, Fig. 3-1). Failure: PENABLE rose without a
  // SETUP cycle before it. Cover: c_apb_access, cg_apb_fsm SETUP->ACCESS.
  a_access_after_setup: assert property (@(posedge clk) disable iff (!aresetn)
      $rose(penable) |-> $past(psel && !penable))
    else sva_fail($sformatf("%m: PENABLE rose without a SETUP cycle (previous PSEL=%0b)", $past(psel)));
  // a_setup_to_access. Intent: SETUP lasts exactly one cycle and is followed
  // by ACCESS (IHI0024 §3.1). Failure: the cycle after SETUP is not
  // PSEL && PENABLE. Cover: c_apb_setup.
  a_setup_to_access: assert property (@(posedge clk) disable iff (!aresetn)
      psel && !penable |=> psel && penable)
    else sva_fail($sformatf("%m: SETUP not followed by ACCESS (PSEL=%0b PENABLE=%0b)", $sampled(psel), $sampled(penable)));
  // a_setup_stable. Intent: PADDR, PWRITE and (for writes) PWDATA do not
  // change from SETUP into ACCESS (IHI0024 §3.1, MAS §6). Failure: either
  // value changed (old and new printed). Cover: c_apb_setup.
  a_setup_stable: assert property (@(posedge clk) disable iff (!aresetn)
      psel && !penable |-> ##1 ($stable(paddr) && $stable(pwrite) && (!pwrite || $stable(pwdata))))
    else sva_fail($sformatf("%m: SETUP->ACCESS PADDR %08h->%08h PWRITE %0b->%0b",
                            $past(paddr), $sampled(paddr), $past(pwrite), $sampled(pwrite)));
  // Wait states hold every control; the only exit without PREADY is a
  // timeout abort (PSEL low), which a_abort_is_slverr requires to end in
  // SLVERR (the scoreboard checks the exact cycle against TIMEOUT).
  a_wait_stable: assert property (@(posedge clk) disable iff (!aresetn)
      psel && penable && !pready |-> ##1 (!psel || (penable && $stable(paddr) && $stable(pwrite) && (!pwrite || $stable(pwdata)))))
    else sva_fail($sformatf("%m: wait state: PSEL=%0b PENABLE=%0b PADDR %08h->%08h",
                            $sampled(psel), $sampled(penable), $past(paddr), $sampled(paddr)));
  // BRG-REQ-009 (§8.1, §9.3, §9.4, D3): a transfer is abandoned only with
  // CTRL.TO_EN = 1, and exactly after TIMEOUT + 1 wait cycles.
  a_abort_when_armed: assert property (@(posedge clk) disable iff (!aresetn)
      (psel && penable && !pready) ##1 !psel |-> sh_to_en && wait_cnt == 32'(sh_to) + 1)
    else sva_fail($sformatf("%m: APB transfer abandoned after %0d wait cycles with TO_EN=%0b TIMEOUT=%0d (expected TO_EN=1 and %0d waits)",
                            $sampled(wait_cnt), $sampled(sh_to_en), $sampled(sh_to), 32'($sampled(sh_to)) + 1));
  // The other direction (MAS §8.1, §9.4): with CTRL.TO_EN = 1, a transfer
  // still waiting after TIMEOUT wait cycles is abandoned at the next edge
  // (TIMEOUT + 1 waits in all, matching a_abort_when_armed). Failure: PSEL
  // still high one cycle after the last allowed wait. Cover: c_abort_due.
  a_abort_must_fire: assert property (@(posedge clk) disable iff (!aresetn)
      psel && penable && !pready && sh_to_en && wait_cnt == 32'(sh_to) |=> !psel)
    else sva_fail($sformatf("%m: TO_EN=1, TIMEOUT=%0d: transfer not abandoned after %0d wait cycles (PSEL=%0b PREADY=%0b)",
                            $past(sh_to), $past(wait_cnt) + 1, $sampled(psel), $sampled(pready)));
  a_abort_is_slverr: assert property (@(posedge clk) disable iff (!aresetn)
      (psel && penable && !pready) ##1 !psel |-> ##[0:1] ((bvalid & (bresp == RESP_SLVERR)) | (rvalid & (rresp == RESP_SLVERR))))
    else sva_fail($sformatf("%m: APB transfer abandoned without a SLVERR response (BVALID=%0b BRESP=%0d RVALID=%0b RRESP=%0d)",
                            $sampled(bvalid), $sampled(bresp), $sampled(rvalid), $sampled(rresp)));
  // a_access_ends. Intent: a transfer that completes (PREADY high in
  // ACCESS) leaves ACCESS at the next edge: back-to-back transfers go
  // through SETUP again (IHI0024 §3.1, MAS §7.3). Failure: PENABLE still
  // high the cycle after completion. Cover: c_apb_complete.
  a_access_ends: assert property (@(posedge clk) disable iff (!aresetn)
      psel && penable && pready |=> !penable)
    else sva_fail($sformatf("%m: PENABLE held after a completed transfer"));
  // BRG-REQ-006 (§5): PADDR is the transaction's address with the low
  // log2(DATA_W/8) bits cleared. The exact BRG-BUG-001 symptom (PADDR equal
  // to a captured unaligned address) is routed to known(1); anything else is
  // an error.
  a_paddr: assert property (@(posedge clk) disable iff (!aresetn)
      psel |-> (pwrite ? paddr_is_wr : (paddr_is_rmw_rd || paddr_is_rd)))
    else begin
      if ($sampled(paddr_raw))
        known(1, $sformatf("%m: PADDR=%08h is the unaligned AXI address (AW %08h, AR %08h)",
                           $sampled(paddr), $sampled(aw_lat), $sampled(ar_lat)));
      else
        sva_fail($sformatf("%m: PADDR=%08h PWRITE=%0b matches no captured transaction (AW %08h valid=%0b, AR %08h valid=%0b)",
                           $sampled(paddr), $sampled(pwrite), aligned($sampled(aw_lat)), $sampled(wr_ready),
                           aligned($sampled(ar_lat)), $sampled(rd_busy)));
    end

  // BRG-REQ-012 (§9.3 CTRL.ENABLE): with the bridge disabled no APB
  // transfer starts (an APB-window access answers DECERR instead, which the
  // scoreboard checks). sh_en follows CTRL.ENABLE as written over AXI.
  // Failure: a SETUP phase while ENABLE = 0. Cover: c_apb_setup_disabled
  // (an access while disabled) and c_apb_setup.
  a_apb_enabled: assert property (@(posedge clk) disable iff (!aresetn)
      psel && !penable |-> sh_en)
    else sva_fail($sformatf("%m: APB SETUP (PADDR=%08h) with CTRL.ENABLE = 0", $sampled(paddr)));
  // BRG-REQ-007 (§9.1): the control block (offsets below APB_BASE) is
  // answered inside the bridge; only the APB window reaches APB. Failure:
  // PSEL with PADDR below APB_BASE. Cover: c_csr_access (a control-block
  // access the bridge must keep off APB).
  a_apb_window: assert property (@(posedge clk) disable iff (!aresetn)
      psel |-> paddr >= ADDR_W'(APB_BASE))
    else sva_fail($sformatf("%m: APB transfer to PADDR=%08h, inside the control block (below %08h)",
                            $sampled(paddr), APB_BASE));

  // ------------------------------------------------------------------ reset
  // edge_seen: at least one clock edge has passed, so $past() below refers
  // to a sampled value. At the very first edge $past() has no history, and
  // with random power-up state (make xinit) its register holds a random
  // value, which could make the first edge look like a held reset.
  bit edge_seen = 1'b0;
  always @(posedge clk) edge_seen <= 1'b1;
  // BRG-REQ-013 (§4.1): while ARESETn is low, AWREADY/WREADY/ARREADY are 0.
  // BRG-BUG-003 symptom, the only one routed to known(3): the RTL drives the
  // READYs from the IDLE state, so once its synchronous reset has taken
  // effect all three are 1; at the first reset edge (or the first edge of
  // the run) they still show the state before reset. Any other READY
  // pattern later in a held reset is an error even with the waiver.
  a_reset_ready_low: assert property (@(posedge clk) !aresetn |-> !(awready || wready || arready))
    else begin
      if (!edge_seen || $past(aresetn) || ($sampled(awready) && $sampled(wready) && $sampled(arready)))
        known(3, $sformatf("%m: during reset AWREADY=%0b WREADY=%0b ARREADY=%0b",
                           $sampled(awready), $sampled(wready), $sampled(arready)));
      else
        sva_fail($sformatf("%m: reset held, READYs neither all low nor the IDLE pattern: AWREADY=%0b WREADY=%0b ARREADY=%0b",
                           $sampled(awready), $sampled(wready), $sampled(arready)));
    end
  // FD-3 (§4.1 "reset release is passed through a two-flop synchronizer so
  // the FSM leaves reset on a clean rising ACLK edge"): the MAS gives no
  // cycle count, so the bound is RELEASE_MAX = 3 edges after the first edge
  // that samples ARESETn high (two synchronizer flops plus the FSM edge).
  // Intent: by then the idle bridge asserts a READY (§4.1 "re-asserted in
  // IDLE after release"), so a request presented after release is accepted
  // within the bound. Failure: no READY in that window. Cover: c_release,
  // release= counter. A reset that re-asserts inside the window cancels the
  // attempt (disable iff); its own release starts a new one.
  a_release_ready: assert property (@(posedge clk) disable iff (!aresetn)
      edge_seen && aresetn && rel_edges == 0 |-> ##[0:RELEASE_MAX] (awready | wready | arready))
    else sva_fail($sformatf("%m: no AWREADY/WREADY/ARREADY within %0d edges of reset release", RELEASE_MAX));
  c_release: cover property (@(posedge clk) edge_seen && aresetn && rel_edges == 0);
  // Reset asserts asynchronously: at the first edge that samples ARESETn low,
  // VALIDs and PSEL/PENABLE must already be 0. A synchronous reset leaves
  // them as they were until that edge (BRG-BUG-003).
  a_reset_first_edge: assert property (@(posedge clk)
      edge_seen && !aresetn && $past(aresetn) |-> !(bvalid || rvalid || psel || penable))
    else known(3, $sformatf("%m: at the first reset edge BVALID=%0b RVALID=%0b PSEL=%0b PENABLE=%0b",
                            $sampled(bvalid), $sampled(rvalid), $sampled(psel), $sampled(penable)));
  // From the second reset edge on, every reset implementation has cleared
  // them: a failure here is not BRG-BUG-003. MAS §4.1 lists the full reset
  // values of the outputs: "PSEL = 0, PENABLE = 0, PWRITE = 0, PADDR = 0,
  // PWDATA = 0", "BVALID = 0, RVALID = 0".
  a_reset_held: assert property (@(posedge clk)
      edge_seen && !aresetn && $past(!aresetn) |-> !(bvalid || rvalid || psel || penable || pwrite) && paddr == '0 && pwdata == '0)
    else sva_fail($sformatf("%m: reset held: BVALID=%0b RVALID=%0b PSEL=%0b PENABLE=%0b PWRITE=%0b PADDR=%h PWDATA=%h",
                            $sampled(bvalid), $sampled(rvalid), $sampled(psel), $sampled(penable),
                            $sampled(pwrite), $sampled(paddr), $sampled(pwdata)));
  // Event-based check of the asynchronous assertion (§4.1 "forced into its
  // reset state immediately"): 1 ns after ARESETn falls, between clock edges.
  int unsigned n_async_resets;
  always @(negedge aresetn) begin
    #1ns;
    n_async_resets++;
    if (!aresetn && (awready || wready || arready || bvalid || rvalid || psel || penable))
      known(3, $sformatf("a_reset_async: 1 ns after ARESETn fell AWREADY=%0b WREADY=%0b ARREADY=%0b BVALID=%0b RVALID=%0b PSEL=%0b PENABLE=%0b",
                         awready, wready, arready, bvalid, rvalid, psel, penable));
  end

  // --------------------------------------------------------- §10 latency
  // a_latency_wr / a_latency_rd. Intent (MAS §10, normative): with one
  // transaction outstanding, the response VALID rises exactly
  //   4 + 2 x (partial WSTRB: the read-modify-write read leg) + APB waits
  // cycles after acceptance (a write is accepted in the cycle its later
  // channel, AW or W, is handshaken; a read at AR). §10 adds one cycle per
  // cycle of response back-pressure (BREADY/RREADY low): a_latency_bp checks
  // that the response handshake of a checked transaction comes exactly
  // that many cycles after the predicted VALID, i.e. back-pressure delays
  // the transaction by one cycle per stall cycle and by nothing more.
  // The expected value comes from the spec inputs (the WSTRB of the
  // request) and the waits the APB completer inserted; the DUT's own
  // transfer count is not used. Checked for every APB-window transaction
  // with the bridge enabled. Not checked, and counted (lat_skipped=): a
  // control-block or disabled access (no APB transfer: §10 gives no
  // figure), a transfer ended by a timeout or by PSLVERR (the error path:
  // a failed read leg ends a partial write without its write leg, and §10
  // gives only the error-free figure), and a transaction accepted
  // while another was in flight, or overlapped by one (the exact
  // BRG-BUG-002 symptom; one outstanding transaction is the formula's
  // premise). Failure: VALID earlier or later than predicted; the message
  // gives both. Cover: lat_wr= / lat_rd= / lat_rmw= counters, c_lat_rmw.
  int unsigned lw_cnt, lw_waits, lr_cnt, lr_waits;
  bit          lw_on, lw_skip, lw_part, lr_on, lr_skip;
  logic [ADDR_W-1:0] lw_addr;
  logic [STRB_W-1:0] lw_strb;
  int unsigned n_lat_wr, n_lat_rd, n_lat_rmw, n_lat_skip;
  // a_latency_bp state, per channel: armed at the VALID edge of a checked
  // transaction; cnt = cycles since acceptance, exp = the §10 figure
  // without back-pressure, stall = edges with VALID && !READY so far.
  bit          bb_on, rb_on;
  int unsigned bb_cnt, bb_exp, bb_stall, rb_cnt, rb_exp, rb_stall, n_lat_bp;
  function automatic void bp_check(string ch, int unsigned cnt, int unsigned exp, int unsigned stall);
    n_lat_bp++;
    if (cnt != exp + stall)
      sva_fail($sformatf("a_latency_bp: %s handshake %0d cycles after acceptance; MAS §10 gives %0d (%0d + %0d back-pressure cycles)",
                         ch, cnt, exp + stall, exp, stall));
  endfunction
  wire acc_w  = (aw_hs || aw_done) && (w_hs || w_done) && !(aw_done && w_done);
  wire [ADDR_W-1:0] acc_w_addr = aw_hs ? awaddr : aw_lat;
  wire [STRB_W-1:0] acc_w_strb = w_hs ? wstrb : w_strb_lat;
  wire apb_wait  = psel && penable && !pready;
  wire apb_err   = psel && penable && pready && pslverr;   // error path: §10 gives no figure
  logic        bvalid_q, rvalid_q, wait_q;
  always_ff @(posedge clk) begin
    if (!aresetn) begin
      lw_on <= 0; lr_on <= 0; bvalid_q <= 0; rvalid_q <= 0; wait_q <= 0; bb_on <= 0; rb_on <= 0;
    end else begin
      // ---- back-pressure term (armed below at the VALID edge)
      if (bb_on) begin
        if (!bvalid) bb_on <= 0;                     // dropped unaccepted: a_bvalid_hold reports it
        else if (b_hs) begin bb_on <= 0; bp_check("B", bb_cnt + 1, bb_exp, bb_stall); end
        else begin bb_cnt <= bb_cnt + 1; bb_stall <= bb_stall + 1; end
      end
      if (rb_on) begin
        if (!rvalid) rb_on <= 0;                     // dropped unaccepted: a_rvalid_hold reports it
        else if (r_hs) begin rb_on <= 0; bp_check("R", rb_cnt + 1, rb_exp, rb_stall); end
        else begin rb_cnt <= rb_cnt + 1; rb_stall <= rb_stall + 1; end
      end
      bvalid_q <= bvalid; rvalid_q <= rvalid; wait_q <= apb_wait;
      // ---- write
      if (acc_w) begin
        lw_on <= 1; lw_cnt <= 0; lw_waits <= 0;
        lw_part <= (acc_w_strb != '1); lw_addr <= acc_w_addr; lw_strb <= acc_w_strb;
        lw_skip <= (acc_w_addr < ADDR_W'(APB_BASE)) || !sh_en || rd_busy || ar_hs;
      end else if (lw_on) begin
        lw_cnt <= lw_cnt + 1;
        if (apb_wait) lw_waits <= lw_waits + 1;
        if (ar_hs || (wait_q && !psel) || apb_err) lw_skip <= 1;   // overlap, timeout abort, PSLVERR
      end
      if (lw_on && bvalid && !bvalid_q) begin
        lw_on <= 0;
        if (lw_skip || (wait_q && !psel)) n_lat_skip++;
        else begin
          n_lat_wr++; if (lw_part) n_lat_rmw++;
          if (lw_cnt + 1 != 4 + (lw_part ? 2 : 0) + lw_waits)
            sva_fail($sformatf("%m: a_latency_wr: write addr=%08h WSTRB=%h: BVALID %0d cycles after it was accepted; MAS §10 gives %0d (4%s + %0d APB waits)",
                               lw_addr, lw_strb, lw_cnt + 1, 4 + (lw_part ? 2 : 0) + lw_waits, lw_part ? " + 2 for the partial-write read leg" : "", lw_waits));
          if (b_hs) bp_check("B", lw_cnt + 1, 4 + (lw_part ? 2 : 0) + lw_waits, 0);
          else begin bb_on <= 1; bb_cnt <= lw_cnt + 1; bb_exp <= 4 + (lw_part ? 2 : 0) + lw_waits; bb_stall <= 1; end
        end
      end
      // ---- read
      if (ar_hs) begin
        lr_on <= 1; lr_cnt <= 0; lr_waits <= 0;
        lr_skip <= (araddr < ADDR_W'(APB_BASE)) || !sh_en || wr_busy || aw_hs || w_hs;
      end else if (lr_on) begin
        lr_cnt <= lr_cnt + 1;
        if (apb_wait) lr_waits <= lr_waits + 1;
        if (aw_hs || w_hs || (wait_q && !psel) || apb_err) lr_skip <= 1;
      end
      if (lr_on && rvalid && !rvalid_q) begin
        lr_on <= 0;
        if (lr_skip || (wait_q && !psel)) n_lat_skip++;
        else begin
          n_lat_rd++;
          if (lr_cnt + 1 != 4 + lr_waits)
            sva_fail($sformatf("%m: a_latency_rd: RVALID %0d cycles after the read was accepted; MAS §10 gives %0d (4 + %0d APB waits)",
                               lr_cnt + 1, 4 + lr_waits, lr_waits));
          if (r_hs) bp_check("R", lr_cnt + 1, 4 + lr_waits, 0);
          else begin rb_on <= 1; rb_cnt <= lr_cnt + 1; rb_exp <= 4 + lr_waits; rb_stall <= 1; end
        end
      end
    end
  end
  final $display("BRG_LATENCY lat_wr=%0d lat_rd=%0d lat_rmw=%0d lat_skipped=%0d lat_bp=%0d", n_lat_wr, n_lat_rd, n_lat_rmw, n_lat_skip, n_lat_bp);

  // ------------------------------------------------- antecedent coverage
  // One cover per assertion antecedent (plus handshakes), so no implication
  // passes vacuously unnoticed. Cover action blocks are not executed by this
  // tool; the same conditions are counted and printed in BRG_SVA_COVER.
  c_b_hs:           cover property (@(posedge clk) disable iff (!aresetn) b_hs);
  c_r_hs:           cover property (@(posedge clk) disable iff (!aresetn) r_hs);
  c_b_backpressure: cover property (@(posedge clk) disable iff (!aresetn) bvalid && !bready);
  c_r_backpressure: cover property (@(posedge clk) disable iff (!aresetn) rvalid && !rready);
  c_aw_done:        cover property (@(posedge clk) disable iff (!aresetn) aw_done && !w_done);
  c_w_done:         cover property (@(posedge clk) disable iff (!aresetn) w_done && !aw_done);
  c_rd_busy:        cover property (@(posedge clk) disable iff (!aresetn) rd_busy);
  c_ar_hs:          cover property (@(posedge clk) disable iff (!aresetn) ar_hs);
  c_write_waiting:  cover property (@(posedge clk) disable iff (!aresetn) wr_waiting);
  c_read_waiting:   cover property (@(posedge clk) disable iff (!aresetn) rd_waiting);
  c_apb_setup:      cover property (@(posedge clk) disable iff (!aresetn) psel && !penable);
  c_apb_access:     cover property (@(posedge clk) disable iff (!aresetn) $rose(penable));
  c_apb_wait:       cover property (@(posedge clk) disable iff (!aresetn) psel && penable && !pready);
  c_apb_complete:   cover property (@(posedge clk) disable iff (!aresetn) psel && penable && pready);
  c_apb_final:      cover property (@(posedge clk) disable iff (!aresetn) psel && penable && pready && (pwrite || !wr_ready));
  c_apb_abort:      cover property (@(posedge clk) disable iff (!aresetn) (psel && penable && !pready) ##1 !psel);
  c_ar_with_write:  cover property (@(posedge clk) disable iff (!aresetn) arvalid && (wr_busy || awvalid || wvalid));
  c_reset:          cover property (@(posedge clk) !aresetn);
  c_reset_first:    cover property (@(posedge clk) !aresetn && $past(aresetn));
  c_reset_held:     cover property (@(posedge clk) !aresetn && $past(!aresetn));
  // Handshakes and stalls of the request channels (antecedents of the
  // a_*_stable / acceptance checks), the timeout that must fire
  // (a_abort_must_fire), and accesses the bridge must keep off APB
  // (a_apb_enabled, a_apb_window).
  c_lat_rmw:        cover property (@(posedge clk) disable iff (!aresetn) lw_on && bvalid && !bvalid_q && lw_part && !lw_skip);
  c_aw_hs:          cover property (@(posedge clk) disable iff (!aresetn) aw_hs);
  c_w_hs:           cover property (@(posedge clk) disable iff (!aresetn) w_hs);
  c_aw_stall:       cover property (@(posedge clk) disable iff (!aresetn) awvalid && !awready);
  c_w_stall:        cover property (@(posedge clk) disable iff (!aresetn) wvalid && !wready);
  c_ar_stall:       cover property (@(posedge clk) disable iff (!aresetn) arvalid && !arready);
  c_abort_due:      cover property (@(posedge clk) disable iff (!aresetn) psel && penable && !pready && sh_to_en && wait_cnt == 32'(sh_to));
  c_apb_setup_disabled: cover property (@(posedge clk) disable iff (!aresetn) !sh_en && ((aw_hs && awaddr >= ADDR_W'(APB_BASE)) || (ar_hs && araddr >= ADDR_W'(APB_BASE))));
  c_csr_access:     cover property (@(posedge clk) disable iff (!aresetn) (aw_hs && awaddr < ADDR_W'(APB_BASE)) || (ar_hs && araddr < ADDR_W'(APB_BASE)));

  int unsigned n_b_hs, n_r_hs, n_b_bp, n_r_bp, n_aw_only, n_w_only, n_rd_busy, n_ar_hs, n_wr_cap, n_rd_cap,
               n_setup, n_access, n_wait, n_complete, n_final, n_abort, n_ar_with_write,
               n_reset_cycles, n_reset_first, n_reset_held, n_aw_stall, n_w_stall, n_ar_stall;
  logic prev_wr_ready, prev_rd_busy, prev_aresetn, prev_wait, prev_penable;
  always @(posedge clk) begin
    prev_aresetn <= aresetn;
    if (!aresetn) begin
      n_reset_cycles <= n_reset_cycles + 1;
      if (prev_aresetn) n_reset_first <= n_reset_first + 1;
      else              n_reset_held  <= n_reset_held + 1;
      prev_wr_ready <= 0; prev_rd_busy <= 0; prev_wait <= 0; prev_penable <= 0;
    end else begin
      prev_wr_ready <= wr_ready; prev_rd_busy <= rd_busy;
      prev_wait <= psel && penable && !pready; prev_penable <= penable;
      if (b_hs) n_b_hs <= n_b_hs + 1;
      if (r_hs) n_r_hs <= n_r_hs + 1;
      if (bvalid && !bready) n_b_bp <= n_b_bp + 1;
      if (rvalid && !rready) n_r_bp <= n_r_bp + 1;
      if (aw_done && !w_done) n_aw_only <= n_aw_only + 1;
      if (w_done && !aw_done) n_w_only <= n_w_only + 1;
      if (rd_busy) n_rd_busy <= n_rd_busy + 1;
      if (ar_hs) n_ar_hs <= n_ar_hs + 1;
      if (wr_waiting) n_wr_cap <= n_wr_cap + 1;
      if (rd_waiting) n_rd_cap <= n_rd_cap + 1;
      if (psel && !penable) n_setup <= n_setup + 1;
      if (penable && !prev_penable) n_access <= n_access + 1;
      if (psel && penable && !pready) n_wait <= n_wait + 1;
      if (psel && penable && pready) n_complete <= n_complete + 1;
      if (psel && penable && pready && (pwrite || !wr_ready)) n_final <= n_final + 1;
      if (prev_wait && !psel) n_abort <= n_abort + 1;
      if (arvalid && (wr_busy || awvalid || wvalid)) n_ar_with_write <= n_ar_with_write + 1;
      if (awvalid && !awready) n_aw_stall <= n_aw_stall + 1;
      if (wvalid && !wready)   n_w_stall  <= n_w_stall + 1;
      if (arvalid && !arready) n_ar_stall <= n_ar_stall + 1;
    end
  end
  // One literal format string: this tool mangles a concatenated one.
  final if (sva_silent) $display("BRG_SVA_SILENCED failures=%0d (+brg_sva_silent: assertion failures counted, not reported)", n_sva_silenced);
  final $display("BRG_SVA_COVER b_hs=%0d r_hs=%0d b_backpressure=%0d r_backpressure=%0d aw_only=%0d w_only=%0d rd_busy=%0d ar_hs=%0d write_waiting=%0d read_waiting=%0d apb_setup=%0d apb_access=%0d apb_wait=%0d apb_complete=%0d apb_final=%0d apb_abort=%0d ar_with_write=%0d reset_cycles=%0d reset_first=%0d reset_held=%0d async_resets=%0d aw_stall=%0d w_stall=%0d ar_stall=%0d waived001=%0d waived002=%0d waived003=%0d",
                 n_b_hs, n_r_hs, n_b_bp, n_r_bp, n_aw_only, n_w_only, n_rd_busy, n_ar_hs, n_wr_cap, n_rd_cap,
                 n_setup, n_access, n_wait, n_complete, n_final, n_abort, n_ar_with_write,
                 n_reset_cycles, n_reset_first, n_reset_held, n_async_resets, n_aw_stall, n_w_stall, n_ar_stall, n_waived[1], n_waived[2], n_waived[3]);
endmodule

// Bound to the DUT and connected through its own interface ports: every
// instance of axi2apb_bridge is checked, whatever testbench instantiates
// it. The RTL is not edited.
bind axi2apb_bridge brg_sva u_sva (
  .clk(axi4_lite.ACLK), .aresetn(axi4_lite.ARESETn),
  .awaddr(axi4_lite.AWADDR), .awvalid(axi4_lite.AWVALID), .awready(axi4_lite.AWREADY),
  .wdata(axi4_lite.WDATA), .wstrb(axi4_lite.WSTRB), .wvalid(axi4_lite.WVALID), .wready(axi4_lite.WREADY),
  .bresp(axi4_lite.BRESP), .bvalid(axi4_lite.BVALID), .bready(axi4_lite.BREADY),
  .araddr(axi4_lite.ARADDR), .arvalid(axi4_lite.ARVALID), .arready(axi4_lite.ARREADY),
  .rdata(axi4_lite.RDATA), .rresp(axi4_lite.RRESP), .rvalid(axi4_lite.RVALID), .rready(axi4_lite.RREADY),
  .paddr(apb3.PADDR), .psel(apb3.PSEL), .penable(apb3.PENABLE), .pwrite(apb3.PWRITE),
  .pwdata(apb3.PWDATA), .prdata(apb3.PRDATA), .pready(apb3.PREADY), .pslverr(apb3.PSLVERR)
);
