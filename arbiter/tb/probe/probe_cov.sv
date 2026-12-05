// Toolchain probe: covergroup semantics of the installed Verilator.
// Each check pins down observed behavior, so a tool change is noticed.
// +ILLEGAL samples an illegal bin; that run must exit nonzero.

module probe_cov;
  logic [7:0] a;

  covergroup cg_partial;   // 1 of 4 bins hit -> 25%
    cp : coverpoint a { bins b0 = {1}; bins b1 = {2}; bins b2 = {3}; bins b3 = {4}; }
  endgroup
  covergroup cg_cross;     // 2 + 2 point bins, 3 of 4 cross bins
    p : coverpoint a[0];
    q : coverpoint a[1];
    x : cross p, q;
  endgroup
  covergroup cg_illegal;
    cp : coverpoint a { bins ok = {[1:9]}; illegal_bins bad = {0}; }
  endgroup

  cg_partial cp_i = new();
  cg_cross   cx_i = new();
  cg_illegal il_i = new();

  task automatic check(string what, real got, real exp);
    if (got < exp - 0.05 || got > exp + 0.05)
      $fatal(1, "PROBE cov: %s = %0.1f, expected %0.1f", what, got, exp);
    $display("PROBE cov: %-40s %5.1f (expected %5.1f)", what, got, exp);
  endtask

  // Tool bug (Verilator 5.053): passing a covergroup method result directly
  // as a task argument gives "internal fault"; copy it into a variable first.
  real r;

  initial begin
    a = 1; cp_i.sample();
    a = 0; cx_i.sample();
    a = 1; cx_i.sample();
    a = 2; cx_i.sample();
    a = 5; il_i.sample();
    r = cp_i.get_inst_coverage();
    check("partial get_inst_coverage", r, 25.0);
    // IEEE 1800 19.11 averages coverpoints/crosses ((100+100+75)/3 = 91.7);
    // this Verilator weights by bin count (7 of 8 bins = 87.5).
    r = cx_i.get_inst_coverage();
    check("cross get_inst_coverage (bin-weighted)", r, 87.5);
    // Type-level get_coverage() is not implemented: always 0 here.
    r = cp_i.get_coverage();
    check("partial get_coverage (type-level)", r, 0.0);
    if ($test$plusargs("ILLEGAL")) begin
      a = 0; il_i.sample();
    end
    $display("PROBE cov: PASS");
    $finish;
  end
endmodule
