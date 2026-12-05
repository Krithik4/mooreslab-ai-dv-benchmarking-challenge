// Toolchain probe: the UVM structure our environments will use.
// sequence -> sequencer -> driver -> virtual interface -> passive monitor ->
// analysis port -> scoreboard, with config_db, factory, objections, and an
// end-of-test error-count check. +BAD makes the scoreboard report a UVM_ERROR,
// +FATAL a UVM_FATAL; each run must exit nonzero.

interface pu_if (input logic clk);
  logic       v;
  logic [7:0] d;
endinterface

package pu_pkg;
  import uvm_pkg::*;
`ifndef UVM_MACROS_SVH
  `include "uvm_macros.svh"
`endif

  localparam int N_ITEMS = 20;

  class pu_item extends uvm_sequence_item;
    rand bit [7:0] d;
    constraint c_d { d < 100; }
    // No uvm_field_* automation macros: they expand into width-mismatched
    // code that floods -Wall; print/compare are written explicitly instead.
    `uvm_object_utils(pu_item)
    function new(string name = "pu_item");
      super.new(name);
    endfunction
    function string convert2string();
      return $sformatf("d=%0d", d);
    endfunction
  endclass

  class pu_seq extends uvm_sequence #(pu_item);
    `uvm_object_utils(pu_seq)
    function new(string name = "pu_seq");
      super.new(name);
    endfunction
    task body();
      repeat (N_ITEMS) begin
        pu_item it = pu_item::type_id::create("it");
        start_item(it);
        if (it.randomize() != 1) `uvm_fatal("RND", "randomize failed")
        finish_item(it);
      end
    endtask
  endclass

  class pu_drv extends uvm_driver #(pu_item);
    `uvm_component_utils(pu_drv)
    virtual pu_if vif;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual pu_if)::get(this, "", "vif", vif))
        `uvm_fatal("CFG", "no vif")
    endfunction
    task run_phase(uvm_phase phase);
      vif.v <= 0;
      forever begin
        seq_item_port.get_next_item(req);
        @(posedge vif.clk);
        vif.v <= 1;
        vif.d <= req.d;
        @(posedge vif.clk);
        vif.v <= 0;
        seq_item_port.item_done();
      end
    endtask
  endclass

  class pu_mon extends uvm_monitor;
    `uvm_component_utils(pu_mon)
    virtual pu_if vif;
    uvm_analysis_port #(pu_item) ap;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      ap = new("ap", this);
    endfunction
    function void build_phase(uvm_phase phase);
      if (!uvm_config_db#(virtual pu_if)::get(this, "", "vif", vif))
        `uvm_fatal("CFG", "no vif")
    endfunction
    task run_phase(uvm_phase phase);
      forever begin
        @(posedge vif.clk);
        if (vif.v) begin
          pu_item it = pu_item::type_id::create("obs");
          it.d = vif.d;
          ap.write(it);
        end
      end
    endtask
  endclass

  class pu_sb extends uvm_scoreboard;
    `uvm_component_utils(pu_sb)
    uvm_analysis_imp #(pu_item, pu_sb) imp;
    int n_seen;
    bit inject_bad;
    bit inject_fatal;
    function new(string name, uvm_component parent);
      super.new(name, parent);
      imp = new("imp", this);
    endfunction
    function void write(pu_item t);
      n_seen++;
      if (inject_fatal && n_seen == 3)
        `uvm_fatal("SB", "injected fatal")
      if (t.d >= 100 || (inject_bad && n_seen == 5))
        `uvm_error("SB", $sformatf("bad item d=%0d (#%0d)", t.d, n_seen))
    endfunction
    function void check_phase(uvm_phase phase);
      if (n_seen != N_ITEMS)
        `uvm_error("SB", $sformatf("expected %0d items, saw %0d", N_ITEMS, n_seen))
    endfunction
  endclass

  class pu_env extends uvm_env;
    `uvm_component_utils(pu_env)
    uvm_sequencer #(pu_item) sqr;
    pu_drv drv;
    pu_mon mon;
    pu_sb  sb;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
      sqr = uvm_sequencer#(pu_item)::type_id::create("sqr", this);
      drv = pu_drv::type_id::create("drv", this);
      mon = pu_mon::type_id::create("mon", this);
      sb  = pu_sb::type_id::create("sb", this);
      sb.inject_bad = $test$plusargs("BAD");
      sb.inject_fatal = $test$plusargs("FATAL");
    endfunction
    function void connect_phase(uvm_phase phase);
      drv.seq_item_port.connect(sqr.seq_item_export);
      mon.ap.connect(sb.imp);
    endfunction
  endclass

  // Under Verilator a UVM_FATAL ends the run through $finish, which exits 0.
  // Convert every UVM_FATAL (including UVM timeouts) into $fatal so the exit
  // status is nonzero.
  class fatal_exit_catcher extends uvm_report_catcher;
    function new(string name = "fatal_exit_catcher");
      super.new(name);
    endfunction
    function action_e catch();
      if (get_severity() == UVM_FATAL)
        $fatal(1, "UVM_FATAL [%s] %s", get_id(), get_message());
      return THROW;
    endfunction
  endclass

  class pu_test extends uvm_test;
    `uvm_component_utils(pu_test)
    pu_env env;
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    function void build_phase(uvm_phase phase);
      fatal_exit_catcher fc = new();
      uvm_report_cb::add(null, fc);
      env = pu_env::type_id::create("env", this);
    endfunction
    task run_phase(uvm_phase phase);
      pu_seq s = pu_seq::type_id::create("s");
      phase.raise_objection(this);
      s.start(env.sqr);
      #20;
      phase.drop_objection(this);
    endtask
    function void report_phase(uvm_phase phase);
      uvm_report_server rs = uvm_report_server::get_server();
      int n_err = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
      if (n_err != 0) $fatal(1, "PROBE uvm: FAIL (%0d errors)", n_err);
      $display("PROBE uvm: PASS");
    endfunction
  endclass
endpackage

module probe_uvm;
  import uvm_pkg::*;
  logic clk;
  initial clk = 0;
  always #5 clk = ~clk;
  pu_if vif (clk);
  initial begin
    uvm_config_db#(virtual pu_if)::set(null, "uvm_test_top.env.*", "vif", vif);
    run_test("pu_test");
  end
endmodule
