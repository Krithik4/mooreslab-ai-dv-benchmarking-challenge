class brg_env extends uvm_env;
  `uvm_component_utils(brg_env)
  brg_axi_agent  axi;
  brg_apb_agent  apb;
  brg_scoreboard sb;
  brg_coverage   cov;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    axi = brg_axi_agent::type_id::create("axi", this);
    apb = brg_apb_agent::type_id::create("apb", this);
    sb  = brg_scoreboard::type_id::create("sb", this);
    cov = brg_coverage::type_id::create("cov", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    axi.mon.ap.connect(sb.axi_imp);
    axi.mon.rst_ap.connect(sb.rst_imp);
    apb.mon.ap.connect(sb.apb_imp);
    sb.cov = cov;
  endfunction
endclass

// ---------------------------------------------------------------------- tests
// Each run ends with a completion check: any UVM_ERROR/UVM_FATAL (scoreboard,
// monitors, assertions) or too few checked transactions exits nonzero.

class brg_base_test extends uvm_test;
  `uvm_component_utils(brg_base_test)
  brg_env          env;
  brg_cfg          cfg;
  brg_apb_resp_cfg rcfg;
  virtual brg_rst_if rst;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    brg_fatal_exit_catcher fc = new();
    uvm_report_cb::add(null, fc);
    cfg = brg_cfg::type_id::create("cfg");
    if (!uvm_config_db#(virtual axi4lite_if #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)))::get(this, "", "axi_vif", cfg.axi_vif) ||
        !uvm_config_db#(virtual apb3_if #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)))::get(this, "", "apb_vif", cfg.apb_vif) ||
        !uvm_config_db#(virtual brg_tap_if)::get(this, "", "tap", cfg.tap) ||
        !uvm_config_db#(virtual brg_rst_if)::get(this, "", "rst", rst))
      `uvm_fatal("BRG_CFG", "missing virtual interface")
    rcfg = brg_apb_resp_cfg::type_id::create("rcfg");
    uvm_config_db#(brg_cfg)::set(this, "*", "cfg", cfg);
    uvm_config_db#(brg_apb_resp_cfg)::set(this, "*", "rcfg", rcfg);
    env = brg_env::type_id::create("env", this);
    uvm_top.set_timeout(20ms, 0);
  endfunction

  task run_phase(uvm_phase phase);
    int unsigned seed;
    if ($value$plusargs("verilator+seed+%d", seed))
      `uvm_info("BRG_TEST", $sformatf("seed=%0d", seed), UVM_NONE)
    `uvm_info("BRG_TEST", $sformatf("config DATA_W=%0d", DATA_W), UVM_NONE)
    phase.raise_objection(this);
    rst.pulse(3);
    body();
    repeat (5) @(posedge rst.clk);
    phase.drop_objection(this);
  endtask

  virtual task body();
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n != 0) $fatal(1, "TEST FAILED: %s (%0d errors)", get_type_name(), n);
    `uvm_info("BRG_TEST", $sformatf("TEST PASSED: %s", get_type_name()), UVM_NONE)
  endfunction
endclass

class brg_smoke_test extends brg_base_test;
  `uvm_component_utils(brg_smoke_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_base_seq s = brg_base_seq::type_id::create("s");
    s.start(env.axi.sqr);
    begin
      brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
      t.n = 20; t.partial_pct = 0; t.max_delay = 0;
      t.start(env.axi.sqr);
    end
  endtask
endclass

class brg_csr_test extends brg_base_test;
  `uvm_component_utils(brg_csr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_csr_seq s = brg_csr_seq::type_id::create("s");
    if (DATA_W != 32) begin
      `uvm_info("BRG_TEST", "control block checks run at DATA_W=32 only (testplan D5)", UVM_NONE)
      cfg.min_axi_txns = 0;
      return;
    end
    s.start(env.axi.sqr);
  endtask
endclass

class brg_apb_rw_test extends brg_base_test;
  `uvm_component_utils(brg_apb_rw_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    rcfg.wait_max = 3;
    t.n = 300; t.partial_pct = 0;
    t.start(env.axi.sqr);
  endtask
endclass

class brg_partial_write_test extends brg_base_test;
  `uvm_component_utils(brg_partial_write_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_partial_seq p = brg_partial_seq::type_id::create("p");
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    p.start(env.axi.sqr);
    t.n = 200; t.write_pct = 70; t.partial_pct = 80;
    t.start(env.axi.sqr);
  endtask
endclass

class brg_error_test extends brg_base_test;
  `uvm_component_utils(brg_error_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_error_seq e = brg_error_seq::type_id::create("e");
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    if (DATA_W != 32) cfg.min_axi_txns = 0;
    if (DATA_W == 32) begin
      e.rcfg = rcfg;
      e.start(env.axi.sqr);
    end
    rcfg.slverr_pct = 25;
    t.n = 200; t.csr_pct = (DATA_W == 32) ? 10 : 0;
    t.start(env.axi.sqr);
  endtask
endclass

class brg_timeout_test extends brg_base_test;
  `uvm_component_utils(brg_timeout_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_timeout_seq s = brg_timeout_seq::type_id::create("s");
    if (DATA_W != 32) begin
      `uvm_info("BRG_TEST", "TIMEOUT programming needs the control block: DATA_W=32 only (D5)", UVM_NONE)
      cfg.min_axi_txns = 0;
      return;
    end
    s.rcfg = rcfg;
    s.start(env.axi.sqr);
  endtask
endclass

class brg_order_test extends brg_base_test;
  `uvm_component_utils(brg_order_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_order_seq s = brg_order_seq::type_id::create("s");
    rcfg.wait_max = 2;
    s.start(env.axi.sqr);
  endtask
endclass

// Resets in the middle of transactions (§4.1, §8.2): traffic and reset race.
class brg_reset_test extends brg_base_test;
  `uvm_component_utils(brg_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    rcfg.wait_max = 6;
    repeat (6) begin
      brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
      t.n = 40; t.max_delay = 4;
      fork
        t.start(env.axi.sqr);
        begin
          repeat ($urandom_range(30, 120)) @(posedge rst.clk);
          rst.pulse($urandom_range(1, 3), $urandom_range(1));
        end
      join_any
      wait fork;
    end
  endtask
endclass

class brg_random_test extends brg_base_test;
  `uvm_component_utils(brg_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    repeat (5) begin
      brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
      rcfg.wait_max = $urandom_range(0, 5); rcfg.long_pct = $urandom_range(0, 10);
      rcfg.slverr_pct = $urandom_range(0, 20);
      t.n = 120; t.write_pct = $urandom_range(20, 80); t.partial_pct = $urandom_range(0, 60);
      t.unaligned_pct = $urandom_range(0, 20); t.race_pct = $urandom_range(0, 20);
      t.csr_pct = (DATA_W == 32) ? $urandom_range(0, 10) : 0; t.max_delay = $urandom_range(0, 5);
      t.start(env.axi.sqr);
    end
  endtask
endclass

// Known-defect reproductions (run without the matching waiver).
class brg_unaligned_test extends brg_base_test;
  `uvm_component_utils(brg_unaligned_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_unaligned_seq s = brg_unaligned_seq::type_id::create("s");
    s.start(env.axi.sqr);
  endtask
endclass

class brg_write_first_test extends brg_base_test;
  `uvm_component_utils(brg_write_first_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_race_seq s = brg_race_seq::type_id::create("s");
    s.start(env.axi.sqr);
  endtask
endclass

// Reset outputs: the initial reset of every test already exercises it; this
// test adds an asynchronous assertion in the middle of a read.
class brg_reset_outputs_test extends brg_base_test;
  `uvm_component_utils(brg_reset_outputs_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    brg_one_read_seq s = brg_one_read_seq::type_id::create("s");
    s.addr = APB_BASE + 32'h600;
    rcfg.add_plan(20);
    fork
      s.start(env.axi.sqr);
      begin repeat (6) @(posedge rst.clk); rst.pulse(2, 1); end
    join
    cfg.min_axi_txns = 0;
  endtask
endclass
