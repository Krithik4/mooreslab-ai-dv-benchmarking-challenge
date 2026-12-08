`timescale 1ns/1ps
// Protocol and bridge-contract assertions, bound into axi2apb_bridge (the
// bind is at the end of tb_top.sv) and connected to the DUT's own interface
// ports; no DUT internals are used. Failures are UVM_ERRORs (id BRG_SVA) with
// the assertion path (%m) and the sampled operands. Reuse without UVM (formal
// tools, another testbench): compile with +define+BRG_SVA_STANDALONE and
// failures become $error, waived symptoms $warning.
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
`ifdef BRG_SVA_STANDALONE
    $error("BRG_SVA %s", msg);
`else
    uvm_pkg::uvm_report_error("BRG_SVA", msg, uvm_pkg::UVM_NONE);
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
`ifdef BRG_SVA_STANDALONE
      $warning("BRG_WAIVED_%s %s", id, msg);
`else
      uvm_pkg::uvm_report_warning({"BRG_WAIVED_", id}, msg, uvm_pkg::UVM_NONE);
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

  // BRG-REQ-002 (§2, §5.1, §11): single outstanding transaction. A channel
  // already captured is not accepted again before the response ...
  a_one_aw: assert property (@(posedge clk) disable iff (!aresetn) aw_done |-> !aw_hs)
    else sva_fail($sformatf("%m: second AW accepted (AWADDR=%08h) before BRESP", $sampled(awaddr)));
  a_one_w: assert property (@(posedge clk) disable iff (!aresetn) w_done |-> !w_hs)
    else sva_fail($sformatf("%m: second W accepted before BRESP"));
  a_one_ar: assert property (@(posedge clk) disable iff (!aresetn) rd_busy |-> !ar_hs)
    else sva_fail($sformatf("%m: second AR accepted (ARADDR=%08h) before RRESP", $sampled(araddr)));
  // ... and no write channel is accepted while a read is in progress.
  a_no_write_during_read: assert property (@(posedge clk) disable iff (!aresetn) rd_busy |-> !(aw_hs || w_hs))
    else known(2, $sformatf("%m: write channel accepted (AW=%0b W=%0b) while a read is in progress",
                            $sampled(aw_hs), $sampled(w_hs)));
  // BRG-REQ-003 (§7.3, §8.2, Fig. 3a): write-first. A read is not accepted
  // while a write is in progress or presented in the same cycle.
  a_write_first: assert property (@(posedge clk) disable iff (!aresetn)
      ar_hs |-> !(wr_busy || awvalid || wvalid))
    else known(2, $sformatf("%m: read accepted (ARADDR=%08h) with aw_done=%0b w_done=%0b AWVALID=%0b WVALID=%0b",
                            $sampled(araddr), $sampled(aw_done), $sampled(w_done), $sampled(awvalid), $sampled(wvalid)));
  a_no_apb_while_responding: assert property (@(posedge clk) disable iff (!aresetn)
      (bvalid || rvalid) |-> !psel)
    else sva_fail($sformatf("%m: PSEL with BVALID=%0b RVALID=%0b", $sampled(bvalid), $sampled(rvalid)));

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
  a_penable_needs_psel: assert property (@(posedge clk) disable iff (!aresetn) penable |-> psel)
    else sva_fail($sformatf("%m: PENABLE without PSEL (PADDR=%08h)", $sampled(paddr)));
  // ACCESS is only entered from SETUP (no IDLE -> ACCESS).
  a_access_after_setup: assert property (@(posedge clk) disable iff (!aresetn)
      $rose(penable) |-> $past(psel && !penable))
    else sva_fail($sformatf("%m: PENABLE rose without a SETUP cycle (previous PSEL=%0b)", $past(psel)));
  a_setup_to_access: assert property (@(posedge clk) disable iff (!aresetn)
      psel && !penable |=> psel && penable)
    else sva_fail($sformatf("%m: SETUP not followed by ACCESS (PSEL=%0b PENABLE=%0b)", $sampled(psel), $sampled(penable)));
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
  a_abort_is_slverr: assert property (@(posedge clk) disable iff (!aresetn)
      (psel && penable && !pready) ##1 !psel |-> ##[0:1] ((bvalid & (bresp == RESP_SLVERR)) | (rvalid & (rresp == RESP_SLVERR))))
    else sva_fail($sformatf("%m: APB transfer abandoned without a SLVERR response (BVALID=%0b BRESP=%0d RVALID=%0b RRESP=%0d)",
                            $sampled(bvalid), $sampled(bresp), $sampled(rvalid), $sampled(rresp)));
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

  // ------------------------------------------------------------------ reset
  // BRG-REQ-013 (§4.1): while ARESETn is low, AWREADY/WREADY/ARREADY are 0.
  // (The RTL drives them from the IDLE state: BRG-BUG-003.)
  a_reset_ready_low: assert property (@(posedge clk) !aresetn |-> !(awready || wready || arready))
    else known(3, $sformatf("%m: during reset AWREADY=%0b WREADY=%0b ARREADY=%0b",
                            $sampled(awready), $sampled(wready), $sampled(arready)));
  // Reset asserts asynchronously: at the first edge that samples ARESETn low,
  // VALIDs and PSEL/PENABLE must already be 0. A synchronous reset leaves
  // them as they were until that edge (BRG-BUG-003).
  a_reset_first_edge: assert property (@(posedge clk)
      !aresetn && $past(aresetn) |-> !(bvalid || rvalid || psel || penable))
    else known(3, $sformatf("%m: at the first reset edge BVALID=%0b RVALID=%0b PSEL=%0b PENABLE=%0b",
                            $sampled(bvalid), $sampled(rvalid), $sampled(psel), $sampled(penable)));
  // From the second reset edge on, every reset implementation has cleared
  // them: a failure here is not BRG-BUG-003. MAS §4.1 lists the full reset
  // values of the outputs: "PSEL = 0, PENABLE = 0, PWRITE = 0, PADDR = 0,
  // PWDATA = 0", "BVALID = 0, RVALID = 0".
  a_reset_held: assert property (@(posedge clk)
      !aresetn && $past(!aresetn) |-> !(bvalid || rvalid || psel || penable || pwrite) && paddr == '0 && pwdata == '0)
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
