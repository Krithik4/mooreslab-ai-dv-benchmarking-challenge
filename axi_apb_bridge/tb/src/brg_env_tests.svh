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
    apb.mon.ap.connect(cov.apb_imp);
    sb.cov = cov;
  endfunction
endclass

// ---------------------------------------------------------------------- tests
// Each test states the requirements it targets (printed at start) and how many
// AXI transactions it must see checked. The completion check: any
// UVM_ERROR/UVM_FATAL (scoreboard, monitors, assertions) or fewer checked
// transactions than required exits nonzero. Tests that need the control block
// are DATA_W=32 only (testplan D5): in a DATA_W=64 build they stop with
// BRG_NA instead of passing, and the regression lists them as N/A.

class brg_base_test extends uvm_test;
  `uvm_component_utils(brg_base_test)
  brg_env          env;
  brg_cfg          cfg;
  brg_apb_resp_cfg rcfg;
  virtual brg_rst_if rst;
  int unsigned     issued;     // transactions issued by run_seq()

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string reqs(); return ""; endfunction
  virtual function bit needs_csr(); return 0; endfunction
  // Required checked transactions; default: every issued one.
  virtual function int unsigned min_txns(); return issued; endfunction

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

  task run_seq(brg_base_seq s);
    s.rcfg = rcfg;
    s.start(env.axi.sqr);
    issued += s.n_sent;
  endtask

  task run_phase(uvm_phase phase);
    int unsigned seed;
    if ($value$plusargs("verilator+seed+%d", seed))
      `uvm_info("BRG_TEST", $sformatf("seed=%0d", seed), UVM_NONE)
    `uvm_info("BRG_TEST", $sformatf("config DATA_W=%0d reqs: %s", DATA_W, reqs()), UVM_NONE)
    if (needs_csr() && DATA_W != 32)
      `uvm_fatal("BRG_NA", $sformatf("%s needs the control block: not applicable at DATA_W=%0d (testplan D5)",
                                     get_type_name(), DATA_W))
    phase.raise_objection(this);
    rst.pulse(3);
    body();
    env.axi.drv.drain();
    repeat (5) @(posedge rst.clk);
    cfg.min_axi_txns = min_txns();
    `uvm_info("BRG_TEST", $sformatf("issued=%0d min_checked=%0d", issued, cfg.min_axi_txns), UVM_NONE)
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
  function string reqs(); return "REQ-001 REQ-004 REQ-006 REQ-007"; endfunction
  task body();
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    t.n = 20; t.partial_pct = 0; t.max_delay = 0; t.ready_first_pct = 0;
    run_seq(t);
  endtask
endclass

class brg_csr_test extends brg_base_test;
  `uvm_component_utils(brg_csr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-011"; endfunction
  function bit needs_csr(); return 1; endfunction
  task body();
    brg_csr_seq s = brg_csr_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_apb_rw_test extends brg_base_test;
  `uvm_component_utils(brg_apb_rw_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-001 REQ-004 REQ-006 REQ-007 REQ-012"; endfunction
  task body();
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    rcfg.wait_max = 3; rcfg.noisy_pct = 30;
    t.n = 300; t.partial_pct = 0;
    run_seq(t);
  endtask
endclass

class brg_partial_write_test extends brg_base_test;
  `uvm_component_utils(brg_partial_write_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-005"; endfunction
  task body();
    brg_partial_seq p = brg_partial_seq::type_id::create("p");
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    run_seq(p);
    t.n = 200; t.write_pct = 70; t.partial_pct = 80;
    run_seq(t);
  endtask
endclass

class brg_error_test extends brg_base_test;
  `uvm_component_utils(brg_error_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-008 REQ-010 REQ-014"; endfunction
  function bit needs_csr(); return 1; endfunction
  task body();
    brg_error_seq e = brg_error_seq::type_id::create("e");
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    run_seq(e);
    rcfg.slverr_pct = 25; rcfg.noisy_pct = 20;
    t.n = 200; t.csr_pct = 10;
    run_seq(t);
  endtask
endclass

// The APB-window part of the error test, for DATA_W=64 builds (no CSRs).
class brg_apb_error_test extends brg_base_test;
  `uvm_component_utils(brg_apb_error_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-008"; endfunction
  task body();
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    rcfg.slverr_pct = 30; rcfg.noisy_pct = 30; rcfg.wait_max = 3;
    t.n = 200; t.partial_pct = 50;
    run_seq(t);
  endtask
endclass

class brg_timeout_test extends brg_base_test;
  `uvm_component_utils(brg_timeout_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-009 REQ-014"; endfunction
  function bit needs_csr(); return 1; endfunction
  task body();
    brg_timeout_seq s = brg_timeout_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_timeout_max_test extends brg_base_test;
  `uvm_component_utils(brg_timeout_max_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-009 (TIMEOUT=0xFFFF)"; endfunction
  function bit needs_csr(); return 1; endfunction
  task body();
    brg_timeout_max_seq s = brg_timeout_max_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_order_test extends brg_base_test;
  `uvm_component_utils(brg_order_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-001 REQ-002 REQ-012"; endfunction
  task body();
    brg_order_seq s = brg_order_seq::type_id::create("s");
    rcfg.wait_max = 2;
    run_seq(s);
  endtask
endclass

// Resets in the middle of random traffic (§4.1, §8.2). Transactions cut by a
// reset are not checked, so at least half of the issued ones must be.
class brg_reset_test extends brg_base_test;
  `uvm_component_utils(brg_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-013 REQ-015"; endfunction
  function int unsigned min_txns(); return issued / 2; endfunction
  task body();
    rcfg.wait_max = 6;
    repeat (6) begin
      brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
      t.n = 40; t.max_delay = 4;
      fork
        run_seq(t);
        begin
          repeat ($urandom_range(30, 120)) @(posedge rst.clk);
          rst.pulse($urandom_range(1, 3), $urandom_range(1));
        end
      join
    end
  endtask
endclass

// Reset at each phase of one write (cg_reset): idle, after AW only, once the
// write is captured, in APB SETUP, in a wait state, in ACCESS with PREADY,
// and while BVALID waits for BREADY. The reset is triggered by the bus state
// seen at a clock edge (tap), not by a cycle count, and asserts 1 ns (even
// phases) or 4 ns (odd phases) after that edge. Each reset is followed by a
// read that must complete and be checked.
class brg_reset_phase_test extends brg_base_test;
  `uvm_component_utils(brg_reset_phase_test)
  typedef enum {PH_IDLE, PH_AW_ONLY, PH_CAPTURED, PH_SETUP, PH_WAIT, PH_ACCESS, PH_RESPONSE} ph_e;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-013 REQ-015"; endfunction
  function int unsigned min_txns(); return 7; endfunction

  // True at an edge where the bus shows phase p of the write.
  function bit at_phase(ph_e p);
    virtual brg_tap_if t = cfg.tap;
    case (p)
      PH_AW_ONLY:  return t.mon_cb.awvalid && t.mon_cb.awready && !t.mon_cb.wvalid;
      PH_CAPTURED: return t.mon_cb.wvalid && t.mon_cb.wready;
      PH_SETUP:    return t.mon_cb.psel && !t.mon_cb.penable;
      PH_WAIT:     return t.mon_cb.psel && t.mon_cb.penable && !t.mon_cb.pready;
      PH_ACCESS:   return t.mon_cb.psel && t.mon_cb.penable && t.mon_cb.pready;
      PH_RESPONSE: return t.mon_cb.bvalid && !t.mon_cb.bready;
      default:     return 1;
    endcase
  endfunction

  task reset_at(ph_e p);
    int unsigned n = 0;
    do begin @(cfg.tap.mon_cb); n++; end while (!at_phase(p) && n < 100);
    if (n >= 100) `uvm_error("BRG_TEST", $sformatf("phase %s never reached", p.name()))
    if (p % 2) #4ns; else #1ns;
    rst.aresetn = 0;
    repeat (2) @(posedge rst.clk);
    #1ns rst.aresetn = 1;
  endtask

  task body();
    for (int i = PH_IDLE; i <= PH_RESPONSE; i++) begin
      ph_e p = ph_e'(i);
      brg_one_read_seq r = brg_one_read_seq::type_id::create("r");
      if (p == PH_IDLE) reset_at(p);
      else begin
        brg_one_write_seq w = brg_one_write_seq::type_id::create("w");
        w.addr = APB_BASE + 32'h700;
        w.w_dly = (p == PH_AW_ONLY) ? 8 : 0;           // W late: AW alone is captured
        w.resp_dly = (p == PH_RESPONSE) ? 20 : 0;      // BVALID held waiting for BREADY
        rcfg.add_plan((p == PH_WAIT) ? 10 : (p == PH_ACCESS) ? 2 : 0);
        fork
          run_seq(w);
          reset_at(p);
        join
        rcfg.plans.delete();
      end
      `uvm_info("BRG_TEST", $sformatf("reset in phase %s", p.name()), UVM_NONE)
      repeat (3) @(posedge rst.clk);
      r.addr = APB_BASE + 32'h704;
      run_seq(r);
      env.axi.drv.drain();     // the next reset must land in the next write, not in this read
    end
  endtask
endclass

// Reset restores CTRL/TIMEOUT and clears the error record (§4.1, §9).
class brg_reset_csr_test extends brg_base_test;
  `uvm_component_utils(brg_reset_csr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-011 REQ-013 REQ-014"; endfunction
  function bit needs_csr(); return 1; endfunction
  task body();
    brg_base_seq s = brg_base_seq::type_id::create("s");
    s.rcfg = rcfg;
    s.start(env.axi.sqr);
    s.csr_write(OFF_TIMEOUT, 32'h0000_0007);
    s.csr_write(OFF_CTRL, 32'h0000_0002);                   // disabled, TO_EN=1
    s.read(APB_BASE + 32'h10);                              // DECERR: error record set
    s.read_all_csrs();
    env.axi.drv.drain();
    rst.pulse(2);
    s.read_all_csrs();                                      // reset values again
    s.read(APB_BASE + 32'h10);                              // enabled again: OKAY
    issued += s.n_sent;
  endtask
endclass

// Constrained-random: traffic knobs, APB responder knobs and the CTRL/TIMEOUT
// programming are all randomized per round.
class brg_random_test extends brg_base_test;
  `uvm_component_utils(brg_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-001..REQ-012 REQ-014"; endfunction
  task body();
    repeat (5) begin
      brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
      if (DATA_W == 32) begin
        brg_base_seq c = brg_base_seq::type_id::create("c");
        c.rcfg = rcfg;
        c.start(env.axi.sqr);
        c.csr_write(OFF_TIMEOUT, $urandom_range(0, 1) ? $urandom_range(0, 12) : $urandom_range(13, 60));
        c.csr_write(OFF_CTRL, {30'd0, 1'($urandom_range(0, 3) != 0), 1'($urandom_range(0, 7) != 0)});
        issued += c.n_sent;
      end
      rcfg.wait_max = $urandom_range(0, 5); rcfg.long_pct = $urandom_range(0, 10);
      rcfg.slverr_pct = $urandom_range(0, 20); rcfg.noisy_pct = $urandom_range(0, 30);
      t.n = 120; t.write_pct = $urandom_range(20, 80); t.partial_pct = $urandom_range(0, 60);
      t.unaligned_pct = $urandom_range(0, 20); t.race_pct = $urandom_range(0, 20);
      t.csr_pct = (DATA_W == 32) ? $urandom_range(0, 10) : 0; t.max_delay = $urandom_range(0, 5);
      t.ready_first_pct = $urandom_range(0, 60);
      `uvm_info("BRG_TEST", $sformatf("round: wait_max=%0d long=%0d slverr=%0d noisy=%0d write=%0d partial=%0d unaligned=%0d race=%0d csr=%0d delay=%0d ready_first=%0d",
                rcfg.wait_max, rcfg.long_pct, rcfg.slverr_pct, rcfg.noisy_pct, t.write_pct, t.partial_pct,
                t.unaligned_pct, t.race_pct, t.csr_pct, t.max_delay, t.ready_first_pct), UVM_NONE)
      run_seq(t);
    end
  endtask
endclass

// Known-defect reproductions (run without the matching waiver).
class brg_unaligned_test extends brg_base_test;
  `uvm_component_utils(brg_unaligned_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-006 (BRG-BUG-001)"; endfunction
  task body();
    brg_unaligned_seq s = brg_unaligned_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_unaligned_csr_test extends brg_base_test;
  `uvm_component_utils(brg_unaligned_csr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-006 REQ-011 (BRG-BUG-001, control block)"; endfunction
  function bit needs_csr(); return 1; endfunction
  task body();
    brg_unaligned_csr_seq s = brg_unaligned_csr_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_write_first_test extends brg_base_test;
  `uvm_component_utils(brg_write_first_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-002 REQ-003 (BRG-BUG-002)"; endfunction
  task body();
    brg_race_seq s = brg_race_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

// Reset outputs: the initial reset of every test already exercises it; this
// test adds an asynchronous assertion in the middle of a read.
class brg_reset_outputs_test extends brg_base_test;
  `uvm_component_utils(brg_reset_outputs_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "REQ-013 (BRG-BUG-003)"; endfunction
  function int unsigned min_txns(); return 0; endfunction
  task body();
    brg_one_read_seq s = brg_one_read_seq::type_id::create("s");
    s.addr = APB_BASE + 32'h600;
    rcfg.add_plan(20);
    fork
      run_seq(s);
      begin repeat (6) @(posedge rst.clk); rst.pulse(2, 1); end
    join
  endtask
endclass
