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
    // Scoreboard-alone efficacy runs (+brg_sva_silent, scripts/mutate.py)
    // leave out the coverage collector as well: its illegal bins are checks
    // too, and a hit stops the simulation (Verilator $stop) before the
    // scoreboard has compared that transaction.
    if (!$test$plusargs("brg_sva_silent"))
      cov = brg_coverage::type_id::create("cov", this);
  endfunction
  // The coverage collector takes AXI transactions from the scoreboard's
  // checked_ap, after each has been checked (an analysis port calls its
  // subscribers in name order, not connect order, so subscribing both to the
  // monitor would not guarantee that); APB transfers and resets come from
  // the monitors.
  function void connect_phase(uvm_phase phase);
    axi.mon.ap.connect(sb.axi_imp);
    axi.mon.rst_ap.connect(sb.rst_imp);
    apb.mon.ap.connect(sb.apb_imp);
    if (cov != null) begin
      sb.checked_ap.connect(cov.axi_imp);
      axi.mon.rst_ap.connect(cov.rst_imp);
      apb.mon.ap.connect(cov.apb_imp);
      cov.sb = sb;
    end
  endfunction
endclass

// ---------------------------------------------------------------------- tests
// Each test states the requirements it targets (printed at start) and how many
// AXI transactions it must see checked. The completion check: any
// UVM_ERROR/UVM_FATAL (scoreboard, monitors, assertions) or fewer checked
// transactions than required exits nonzero. Every test runs at both data
// widths; at DATA_W = 64 the register accesses follow the spec's lane
// placement (testplan FD-2, brg_base_seq::csr_write / csr_program).

class brg_base_test extends uvm_test;
  `uvm_component_utils(brg_base_test)
  brg_env          env;
  brg_cfg          cfg;
  brg_apb_resp_cfg rcfg;
  brg_apb_mem      apb_mem;    // the APB peripheral's memory (shared, preloadable)
  virtual brg_rst_if rst;
  int unsigned     issued;     // transactions issued by run_seq()

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Requirements this test exercises (BRG-REQ-nnn numbers; testplan table).
  virtual function string reqs(); return ""; endfunction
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
    apb_mem = brg_apb_mem::type_id::create("apb_mem");
    uvm_config_db#(brg_cfg)::set(this, "*", "cfg", cfg);
    uvm_config_db#(brg_apb_resp_cfg)::set(this, "*", "rcfg", rcfg);
    uvm_config_db#(brg_apb_mem)::set(this, "*", "apb_mem", apb_mem);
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
    `uvm_info("BRG_TEST", $sformatf("config DATA_W=%0d requirements BRG-REQ %s (docs/testplan.md)", DATA_W, reqs()), UVM_NONE)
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
  function string reqs(); return "001,004,006,010,017"; endfunction
  task body();
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    t.n = 20; t.partial_pct = 0; t.max_delay = 0; t.ready_first_pct = 0;
    run_seq(t);
  endtask
endclass

class brg_csr_test extends brg_base_test;
  `uvm_component_utils(brg_csr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "006,011"; endfunction
  task body();
    brg_csr_seq s = brg_csr_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_apb_rw_test extends brg_base_test;
  `uvm_component_utils(brg_apb_rw_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "001,004,006,010,012,016,017"; endfunction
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
  function string reqs(); return "005,017"; endfunction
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
  function string reqs(); return "007,008,010,014,016"; endfunction
  task body();
    brg_error_seq e = brg_error_seq::type_id::create("e");
    brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
    run_seq(e);
    rcfg.slverr_pct = 25; rcfg.noisy_pct = 20;
    t.n = 200; t.csr_pct = 10;
    run_seq(t);
  endtask
endclass

// Random PSLVERR on full and partial accesses, with PSLVERR/PRDATA noise in
// wait states (the APB-window error paths under random traffic).
class brg_apb_error_test extends brg_base_test;
  `uvm_component_utils(brg_apb_error_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "005,007,016"; endfunction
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
  function string reqs(); return "009,014"; endfunction
  task body();
    brg_timeout_seq s = brg_timeout_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_timeout_max_test extends brg_base_test;
  `uvm_component_utils(brg_timeout_max_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "009"; endfunction
  task body();
    brg_timeout_max_seq s = brg_timeout_max_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_order_test extends brg_base_test;
  `uvm_component_utils(brg_order_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "001,002,012,018"; endfunction
  task body();
    brg_order_seq s = brg_order_seq::type_id::create("s");
    rcfg.wait_max = 2;
    run_seq(s);
  endtask
endclass

// Resets in the middle of random traffic (§4.1, §8.2). Transactions cut by a
// reset are not checked, so at least half of the issued ones must be.
// Each round first programs CTRL (TO_EN, ENABLE) and TIMEOUT, so resets also
// land while the timeout is armed or the bridge is disabled; the reset must
// restore both (§4.1).
class brg_reset_test extends brg_base_test;
  `uvm_component_utils(brg_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "013,015"; endfunction
  function int unsigned min_txns(); return issued / 2; endfunction
  task body();
    rcfg.wait_max = 6; rcfg.long_pct = 5;
    for (int round = 0; round < 6; round++) begin
      brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
      brg_base_seq c = brg_base_seq::type_id::create("c");
      c.rcfg = rcfg;
      c.start(env.axi.sqr);
      // Rounds 0-5 cycle through: enabled, timeout armed (small TIMEOUT),
      // disabled, disabled with timeout armed, then two random settings.
      c.csr_program(OFF_TIMEOUT, $urandom_range(2, 8));
      c.csr_program(OFF_CTRL, round == 0 ? 32'h1 : round == 1 ? 32'h3 : round == 2 ? 32'h0 :
                              round == 3 ? 32'h2 : 32'($urandom_range(0, 3)));
      issued += c.n_sent;
      t.n = 40; t.max_delay = 4; t.csr_pct = 5;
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
// and while BVALID waits for BREADY; then once a read is captured, and once in
// the read leg of a partial write (RMW, §5.1). The reset is triggered by the bus state
// seen at a clock edge (tap), not by a cycle count, and asserts 1 ns (even
// phases) or 4 ns (odd phases) after that edge. Each reset is followed by a
// read that must complete and be checked.
class brg_reset_phase_test extends brg_base_test;
  `uvm_component_utils(brg_reset_phase_test)
  typedef enum {PH_IDLE, PH_AW_ONLY, PH_CAPTURED, PH_SETUP, PH_WAIT, PH_ACCESS, PH_RESPONSE, PH_RD_CAPTURED,
                PH_RMW_READ} ph_e;
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "013,015"; endfunction
  function int unsigned min_txns(); return 9; endfunction   // one checked read per phase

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
      PH_RD_CAPTURED: return t.mon_cb.arvalid && t.mon_cb.arready;   // read accepted, no APB yet
      PH_RMW_READ: return t.mon_cb.psel && t.mon_cb.penable && !t.mon_cb.pwrite;  // RMW read leg in ACCESS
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
    for (int i = PH_IDLE; i <= PH_RMW_READ; i++) begin
      ph_e p = ph_e'(i);
      brg_one_read_seq r = brg_one_read_seq::type_id::create("r");
      if (p == PH_IDLE) reset_at(p);
      else if (p == PH_RD_CAPTURED) begin
        brg_one_read_seq r0 = brg_one_read_seq::type_id::create("r0");
        r0.addr = APB_BASE + 32'h708;
        fork
          run_seq(r0);
          reset_at(p);
        join
      end else begin
        brg_one_write_seq w = brg_one_write_seq::type_id::create("w");
        w.addr = APB_BASE + 32'h700;
        w.w_dly = (p == PH_AW_ONLY) ? 8 : 0;           // W late: AW alone is captured
        w.resp_dly = (p == PH_RESPONSE) ? 20 : 0;      // BVALID held waiting for BREADY
        if (p == PH_RMW_READ) w.strb = STRB_W'(1);     // one byte: read leg first
        rcfg.add_plan((p == PH_WAIT || p == PH_RMW_READ) ? 10 : (p == PH_ACCESS) ? 2 : 0);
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
  function string reqs(); return "008,011,013,014"; endfunction
  task body();
    brg_base_seq s = brg_base_seq::type_id::create("s");
    s.rcfg = rcfg;
    s.start(env.axi.sqr);
    s.csr_program(OFF_TIMEOUT, 32'h0000_0007);
    s.csr_program(OFF_CTRL, 32'h0000_0002);                 // disabled, TO_EN=1
    s.read(APB_BASE + 32'h10);                              // DECERR: error record set
    s.read_all_csrs();
    env.axi.drv.drain();
    rst.pulse(2);
    s.read_all_csrs();                                      // reset values again
    s.read(APB_BASE + 32'h10);                              // enabled again: OKAY
    issued += s.n_sent;
  endtask
endclass

// Per-round knobs of brg_random_test, solved by randomize() under the
// constraints below. TIMEOUT is drawn from a class (small, the 13..60 range
// that random wait states reach, the reset default 0x1000, the maximum
// 0xFFFF, or 0), so every cg_timeout value class occurs. `dist` weights are
// not honored by this tool, so the class is a uniform rand selector.
class brg_round_knobs extends uvm_object;
  `uvm_object_utils(brg_round_knobs)
  rand int unsigned wait_max, long_pct, slverr_pct, noisy_pct;
  rand int unsigned write_pct, partial_pct, unaligned_pct, race_pct, csr_pct, max_delay, ready_first_pct;
  rand bit          to_en, enable;
  rand int unsigned to_class;     // 0: 1..12, 1: 13..60, 2: 0x1000, 3: 0xFFFF, 4: 0
  rand logic [15:0] timeout;
  constraint c_apb    { wait_max <= 5; long_pct <= 10; slverr_pct <= 20; noisy_pct <= 30; }
  constraint c_axi    { write_pct inside {[20:80]}; partial_pct <= 60; unaligned_pct <= 20; race_pct <= 20;
                        csr_pct <= 10; max_delay <= 5; ready_first_pct <= 60; }
  constraint c_to     { to_class <= 4;
                        (to_class == 0) -> timeout inside {[1:12]};
                        (to_class == 1) -> timeout inside {[13:60]};
                        (to_class == 2) -> timeout == 16'h1000;
                        (to_class == 3) -> timeout == 16'hFFFF;
                        (to_class == 4) -> timeout == 0; }
  function new(string name = "brg_round_knobs");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("wait_max=%0d long=%0d slverr=%0d noisy=%0d write=%0d partial=%0d unaligned=%0d race=%0d csr=%0d delay=%0d ready_first=%0d CTRL.TO_EN=%0b CTRL.ENABLE=%0b TIMEOUT=%0d",
                     wait_max, long_pct, slverr_pct, noisy_pct, write_pct, partial_pct, unaligned_pct,
                     race_pct, csr_pct, max_delay, ready_first_pct, to_en, enable, timeout);
  endfunction
endclass

// Constrained-random: traffic knobs, APB responder knobs and the CTRL/TIMEOUT
// programming are all randomized per round (brg_round_knobs; ENABLE = 0 in
// about one round in four so DECERR traffic occurs; TO_EN = 1 in three of four).
class brg_random_test extends brg_base_test;
  `uvm_component_utils(brg_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "001-012,014,016,017"; endfunction
  task body();
    brg_round_knobs k = brg_round_knobs::type_id::create("k");
    repeat (6) begin
      brg_traffic_seq t = brg_traffic_seq::type_id::create("t");
      brg_base_seq c = brg_base_seq::type_id::create("c");
      if (!k.randomize()) `uvm_fatal("BRG_TEST", "knob randomization failed")
      // ENABLE and TO_EN mix (a `dist` weight would be ignored by this tool).
      k.enable = brg_chance(75); k.to_en = brg_chance(75);
      c.rcfg = rcfg;
      c.start(env.axi.sqr);
      c.csr_program(OFF_TIMEOUT, 32'(k.timeout));
      c.csr_program(OFF_CTRL, {30'd0, k.to_en, k.enable});
      issued += c.n_sent;
      rcfg.wait_max = k.wait_max; rcfg.long_pct = k.long_pct;
      rcfg.slverr_pct = k.slverr_pct; rcfg.noisy_pct = k.noisy_pct;
      t.n = 120; t.write_pct = k.write_pct; t.partial_pct = k.partial_pct;
      t.unaligned_pct = k.unaligned_pct; t.race_pct = k.race_pct;
      t.csr_pct = k.csr_pct; t.max_delay = k.max_delay; t.ready_first_pct = k.ready_first_pct;
      `uvm_info("BRG_TEST", {"round: ", k.convert2string()}, UVM_NONE)
      run_seq(t);
    end
    // Leave the bridge enabled with the default timeout.
    begin
      brg_base_seq c = brg_base_seq::type_id::create("c");
      c.rcfg = rcfg;
      c.start(env.axi.sqr);
      c.csr_program(OFF_CTRL, 32'h1);
      c.csr_program(OFF_TIMEOUT, 32'h1000);
      issued += c.n_sent;
    end
  endtask
endclass

// Known-defect reproductions (run without the matching waiver).
class brg_unaligned_test extends brg_base_test;
  `uvm_component_utils(brg_unaligned_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "006"; endfunction
  task body();
    brg_unaligned_seq s = brg_unaligned_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_unaligned_csr_test extends brg_base_test;
  `uvm_component_utils(brg_unaligned_csr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "006,011"; endfunction
  task body();
    brg_unaligned_csr_seq s = brg_unaligned_csr_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

// BRG-BUG-004 (DATA_W = 64): the registers in lanes 4-7 as the spec places them.
class brg_csr_lanes_test extends brg_base_test;
  `uvm_component_utils(brg_csr_lanes_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "008,011"; endfunction
  task body();
    brg_csr_lanes_seq s = brg_csr_lanes_seq::type_id::create("s");
    run_seq(s);
  endtask
endclass

class brg_write_first_test extends brg_base_test;
  `uvm_component_utils(brg_write_first_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function string reqs(); return "002,003"; endfunction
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
  function string reqs(); return "013"; endfunction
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
