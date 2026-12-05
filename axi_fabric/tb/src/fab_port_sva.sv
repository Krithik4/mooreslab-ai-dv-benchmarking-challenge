`timescale 1ns/1ps
// AXI4 handshake rules (IHI0022G A3.2.1, A3.2.2) on one fabric port, both
// directions: once VALID is high it stays high, with stable payload, until
// READY. On a subordinate port the fabric drives B and R; on a manager port it
// drives AW, W and AR, which also must address that manager's window (§6) and
// carry a zero-extended 7-bit ID (§10). Failures are UVM_ERRORs (FAB_SVA).
module fab_port_sva #(parameter bit IS_MGR = 0, parameter int PORT = 0) (fab_axi_if p);
  import fab_params_pkg::*;
  function automatic void sva_fail(string msg);
    uvm_pkg::uvm_report_error("FAB_SVA", $sformatf("%s[%0d] %s", IS_MGR ? "M" : "S", PORT, msg), uvm_pkg::UVM_NONE);
  endfunction

  a_aw_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.awvalid && !p.awready) |=> (p.awvalid && $stable(p.awaddr) && $stable(p.awid) && $stable(p.awlen) &&
                                     $stable(p.awsize) && $stable(p.awburst)))
    else sva_fail("a_aw_hold: AW changed before AWREADY");
  a_w_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.wvalid && !p.wready) |=> (p.wvalid && $stable(p.wdata) && $stable(p.wstrb) && $stable(p.wlast)))
    else sva_fail("a_w_hold: W changed before WREADY");
  a_ar_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.arvalid && !p.arready) |=> (p.arvalid && $stable(p.araddr) && $stable(p.arid) && $stable(p.arlen) &&
                                     $stable(p.arsize) && $stable(p.arburst)))
    else sva_fail("a_ar_hold: AR changed before ARREADY");
  a_b_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.bvalid && !p.bready) |=> (p.bvalid && $stable(p.bid) && $stable(p.bresp)))
    else sva_fail("a_b_hold: B changed before BREADY");
  a_r_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.rvalid && !p.rready) |=> (p.rvalid && $stable(p.rid) && $stable(p.rdata) && $stable(p.rresp) && $stable(p.rlast)))
    else sva_fail("a_r_hold: R changed before RREADY");
  // §5.4: while reset is asserted all VALID outputs are low (checked at the
  // fabric-driven side of each port).
  a_reset_quiet: assert property (@(posedge p.clk)
      p.rst |-> (IS_MGR ? !(p.awvalid || p.wvalid || p.arvalid) : !(p.bvalid || p.rvalid)))
    else sva_fail("a_reset_quiet: VALID asserted during reset");
  if (IS_MGR) begin : g_mgr
    a_aw_window: assert property (@(posedge p.clk) disable iff (p.rst) p.awvalid |-> win_of(p.awaddr) == PORT)
      else sva_fail($sformatf("a_aw_window: AWADDR %010h outside this manager's window", p.awaddr));
    a_ar_window: assert property (@(posedge p.clk) disable iff (p.rst) p.arvalid |-> win_of(p.araddr) == PORT)
      else sva_fail($sformatf("a_ar_window: ARADDR %010h outside this manager's window", p.araddr));
    a_id_extend: assert property (@(posedge p.clk) disable iff (p.rst)
        (p.awvalid |-> p.awid[M_ID_W-1:7] == '0) and (p.arvalid |-> p.arid[M_ID_W-1:7] == '0))
      else sva_fail("a_id_extend: manager ID not zero-extended from 7 bits");
  end

  int unsigned n_stall_aw, n_stall_w, n_stall_r, n_stall_b;
  always @(posedge p.clk) if (!p.rst) begin
    if (p.awvalid && !p.awready) n_stall_aw <= n_stall_aw + 1;
    if (p.wvalid && !p.wready)   n_stall_w  <= n_stall_w + 1;
    if (p.rvalid && !p.rready)   n_stall_r  <= n_stall_r + 1;
    if (p.bvalid && !p.bready)   n_stall_b  <= n_stall_b + 1;
  end
  final $display("FAB_SVA_COVER %s[%0d] aw_stall=%0d w_stall=%0d r_stall=%0d b_stall=%0d",
                 IS_MGR ? "M" : "S", PORT, n_stall_aw, n_stall_w, n_stall_r, n_stall_b);
endmodule
