// Toolchain probe: SystemVerilog features we plan to rely on, outside UVM.
// Exercises interface + clocking block, class randomization with constraints,
// a concurrent assertion, a cover property, and a covergroup with bins,
// illegal_bins and a cross. +BAD drives a value the assertion must reject;
// the run is then expected to exit nonzero.

interface probe_if (input logic clk);
  logic       rst;
  logic       v;
  logic [7:0] a;
  // Tool false positive (Verilator 5.053): clocking-block outputs as unused.
  /* verilator lint_off UNUSEDSIGNAL */
  clocking cb @(posedge clk);
    default input #1step output #0;
    output v, a;
  endclocking
  /* verilator lint_on UNUSEDSIGNAL */
endinterface

// Tool false positive (Verilator 5.053): rand fields read after randomize() reported unused.
/* verilator lint_off UNUSEDSIGNAL */
class probe_pkt;
  rand bit [7:0] a;
  rand bit [3:0] w;
  constraint c_a { a inside {[10:20]}; }
  constraint c_w { w != 0; }
endclass
/* verilator lint_on UNUSEDSIGNAL */

module probe_features;
  logic clk;
  initial clk = 0;
  always #5 clk = ~clk;

  probe_if pif (clk);

  // Covergroup-internal lint false positives are waived in ../waivers.vlt.
  covergroup cg @(posedge clk iff (!pif.rst && pif.v));
    cp_a : coverpoint pif.a {
      bins lo = {[10:14]};
      bins hi = {[15:20]};
      illegal_bins zero = {0};
    }
    cp_w : coverpoint pif.a[0];
    x_aw : cross cp_a, cp_w;
  endgroup
  cg cg_i = new();

  a_range : assert property (@(posedge clk) disable iff (pif.rst)
                             pif.v |-> pif.a inside {[10:20]})
    else $error("a_range: a=%0d outside [10:20]", pif.a);

  c_b2b : cover property (@(posedge clk) disable iff (pif.rst) pif.v ##1 pif.v);

  int n_c_b2b;
  always @(posedge clk) if (!pif.rst && pif.v && $past(pif.v)) n_c_b2b <= n_c_b2b + 1;

  initial begin
    if ($test$plusargs("trace")) begin
      $dumpfile("build/probe_features.vcd");
      $dumpvars(0, probe_features);
    end
  end

  initial begin
    probe_pkt p;
    p = new();
    pif.rst = 1;
    pif.cb.v <= 0;
    pif.cb.a <= 0;
    repeat (2) @(posedge clk);
    pif.rst = 0;
    repeat (40) begin
      if (p.randomize() != 1) $fatal(1, "randomize failed");
      if (!(p.a inside {[10:20]}) || p.w == 0) $fatal(1, "constraint violated a=%0d w=%0d", p.a, p.w);
      @(pif.cb);
      pif.cb.v <= 1;
      pif.cb.a <= p.a;
    end
    if ($test$plusargs("BAD")) begin
      @(pif.cb);
      pif.cb.a <= 8'd99;   // violates a_range
    end
    @(pif.cb);
    pif.cb.v <= 0;
    repeat (3) @(posedge clk);
    $display("PROBE features: coverage=%0.1f%% b2b=%0d", cg_i.get_inst_coverage(), n_c_b2b);
    if (cg_i.get_inst_coverage() < 100.0) $fatal(1, "covergroup did not reach 100%%");
    $display("PROBE features: PASS");
    $finish;
  end
endmodule
