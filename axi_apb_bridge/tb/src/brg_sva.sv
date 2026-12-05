`timescale 1ns/1ps
// Protocol and bridge-contract assertions on the tap (the DUT ports are
// interfaces, so tb_top instantiates this checker on the tapped signals).
// Failures are UVM_ERRORs (id BRG_SVA). Three checks map to known defects and
// honor their waiver plusargs (docs/bugs.md); waived failures are counted.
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
  function automatic void sva_fail(string msg);
    uvm_pkg::uvm_report_error("BRG_SVA", msg, uvm_pkg::UVM_NONE);
  endfunction
  // Index 1..3 = BRG-BUG-001..003.
  bit          waived [1:3];
  int unsigned n_waived [1:3];
  initial begin
    waived[1] = $test$plusargs("waive_BRG_BUG_001");
    waived[2] = $test$plusargs("waive_BRG_BUG_002");
    waived[3] = $test$plusargs("waive_BRG_BUG_003");
  end
  // Known-defect checks: error, or counted warning under the waiver.
  function automatic void known(int bug, string msg);
    string id = $sformatf("BRG_BUG_%03d", bug);
    if (waived[bug]) begin
      n_waived[bug]++;
      uvm_pkg::uvm_report_warning({"BRG_WAIVED_", id}, msg, uvm_pkg::UVM_NONE);
    end else sva_fail({msg, " (", id, ")"});
  endfunction

  // Bookkeeping: a write is in progress from its first AW/W handshake until
  // its B handshake; a read from AR until R.
  logic wr_busy, rd_busy;
  always_ff @(posedge clk) begin
    if (!aresetn) begin
      wr_busy <= 0; rd_busy <= 0;
    end else begin
      if ((awvalid && awready) || (wvalid && wready)) wr_busy <= 1;
      if (bvalid && bready) wr_busy <= 0;
      if (arvalid && arready) rd_busy <= 1;
      if (rvalid && rready) rd_busy <= 0;
    end
  end

  // ---------------------------------------------------- AXI4-Lite (completer side)
  // BRG-REQ-001 (AXI handshake rules; MAS §11): a response stays valid and
  // stable until accepted.
  a_bvalid_hold: assert property (@(posedge clk) disable iff (!aresetn)
      (bvalid && !bready) |=> (bvalid && $stable(bresp)))
    else sva_fail("a_bvalid_hold: BVALID/BRESP changed before BREADY");
  a_rvalid_hold: assert property (@(posedge clk) disable iff (!aresetn)
      (rvalid && !rready) |=> (rvalid && $stable(rdata) && $stable(rresp)))
    else sva_fail("a_rvalid_hold: RVALID/RDATA/RRESP changed before RREADY");
  // BRG-REQ-002 (§2, §8.2): one outstanding transaction; no response without a request.
  a_no_b_without_write: assert property (@(posedge clk) disable iff (!aresetn) bvalid |-> wr_busy)
    else sva_fail("a_no_b_without_write: BVALID with no write in progress");
  a_no_r_without_read: assert property (@(posedge clk) disable iff (!aresetn) rvalid |-> rd_busy)
    else sva_fail("a_no_r_without_read: RVALID with no read in progress");
  a_single_write: assert property (@(posedge clk) disable iff (!aresetn) bvalid |-> (!awready && !wready))
    else sva_fail("a_single_write: new write accepted while a response is pending");
  a_no_apb_while_responding: assert property (@(posedge clk) disable iff (!aresetn)
      (bvalid || rvalid) |-> !psel)
    else sva_fail("a_no_apb_while_responding: APB active while an AXI response is pending");
  // BRG-REQ-003 (§7.3, §8.2, Fig. 3a): write-first. A read is not accepted
  // while a write is in progress or being presented in the same cycle.
  a_write_first: assert property (@(posedge clk) disable iff (!aresetn)
      (arvalid && arready) |-> !(wr_busy || awvalid || wvalid))
    else known(2, "a_write_first: read accepted while a write is pending");

  // ---------------------------------------------------------------- APB3 (requester)
  // BRG-REQ-004 (IHI0024 ch.3; MAS §6, §7.3): SETUP then ACCESS, stable controls.
  a_penable_needs_psel: assert property (@(posedge clk) disable iff (!aresetn) penable |-> psel)
    else sva_fail("a_penable_needs_psel: PENABLE without PSEL");
  a_setup_to_access: assert property (@(posedge clk) disable iff (!aresetn)
      (psel && !penable) |=> (psel && penable))
    else sva_fail("a_setup_to_access: SETUP not followed by ACCESS");
  a_setup_stable: assert property (@(posedge clk) disable iff (!aresetn)
      (psel && !penable) |=> ($stable(paddr) && $stable(pwrite) && (!pwrite || $stable(pwdata))))
    else sva_fail("a_setup_stable: PADDR/PWRITE/PWDATA changed from SETUP to ACCESS");
  // During wait states the controls hold, unless the bridge abandons the
  // transfer on timeout (PSEL drops; timing checked by the scoreboard).
  a_wait_stable: assert property (@(posedge clk) disable iff (!aresetn)
      (psel && penable && !pready) |-> ##1 (!psel || (penable && $stable(paddr) && $stable(pwrite) && (!pwrite || $stable(pwdata)))))
    else sva_fail("a_wait_stable: controls changed during an APB wait state");
  a_access_ends: assert property (@(posedge clk) disable iff (!aresetn)
      (psel && penable && pready) |=> !penable)
    else sva_fail("a_access_ends: PENABLE held after a completed transfer");
  // BRG-REQ-006 (§5): PADDR is word aligned (low log2(DATA_W/8) bits zero).
  a_paddr_aligned: assert property (@(posedge clk) disable iff (!aresetn)
      psel |-> (paddr[LSB_W-1:0] == '0))
    else known(1, $sformatf("a_paddr_aligned: PADDR=%08h", paddr));

  // ---------------------------------------------------------------------- reset
  // BRG-REQ-013 (§4.1): while ARESETn is low every VALID/READY output and
  // PSEL/PENABLE are 0 (reset asserts asynchronously).
  a_reset_outputs: assert property (@(posedge clk)
      !aresetn |-> !(awready || wready || arready || bvalid || rvalid || psel || penable))
    else known(3,
               $sformatf("a_reset_outputs: during reset AWREADY=%0b WREADY=%0b ARREADY=%0b BVALID=%0b RVALID=%0b PSEL=%0b",
                         awready, wready, arready, bvalid, rvalid, psel));

  // ------------------------------------------------- antecedent coverage
  // Cover action blocks are not executed by this tool; antecedents are also
  // counted by clocked counters and printed at the end of passing runs.
  c_b_backpressure: cover property (@(posedge clk) disable iff (!aresetn) bvalid && !bready);
  c_r_backpressure: cover property (@(posedge clk) disable iff (!aresetn) rvalid && !rready);
  c_apb_wait:       cover property (@(posedge clk) disable iff (!aresetn) psel && penable && !pready);
  c_apb_abort:      cover property (@(posedge clk) disable iff (!aresetn) psel && penable && !pready ##1 !psel);
  c_ar_with_write:  cover property (@(posedge clk) disable iff (!aresetn) arvalid && (wr_busy || awvalid || wvalid));
  int unsigned n_b_bp, n_r_bp, n_wait, n_setup, n_ar_with_write, n_reset_cycles;
  always @(posedge clk) begin
    if (!aresetn) n_reset_cycles <= n_reset_cycles + 1;
    else begin
      if (bvalid && !bready) n_b_bp <= n_b_bp + 1;
      if (rvalid && !rready) n_r_bp <= n_r_bp + 1;
      if (psel && penable && !pready) n_wait <= n_wait + 1;
      if (psel && !penable) n_setup <= n_setup + 1;
      if (arvalid && (wr_busy || awvalid || wvalid)) n_ar_with_write <= n_ar_with_write + 1;
    end
  end
  final $display("BRG_SVA_COVER b_backpressure=%0d r_backpressure=%0d apb_setup=%0d apb_wait=%0d ar_with_write=%0d reset_cycles=%0d waived001=%0d waived002=%0d waived003=%0d",
                 n_b_bp, n_r_bp, n_setup, n_wait, n_ar_with_write, n_reset_cycles, n_waived[1], n_waived[2], n_waived[3]);
endmodule
