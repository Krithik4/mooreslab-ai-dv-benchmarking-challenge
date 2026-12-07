// Tests. Each run ends with a completion check: any UVM_ERROR/UVM_FATAL,
// or too few compared cycles, makes the simulator exit nonzero.

class wrr_base_test extends uvm_test;
  `uvm_component_utils(wrr_base_test)
  wrr_env env;
  wrr_cfg cfg;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    wrr_fatal_exit_catcher fc = new();
    uvm_report_cb::add(null, fc);
    cfg = wrr_cfg::type_id::create("cfg");
    if (!uvm_config_db#(virtual wrr_if)::get(this, "", "vif", cfg.vif))
      `uvm_fatal("WRR_CFG", "no virtual interface")
    cfg.min_checked_cycles = min_checked();
    uvm_config_db#(wrr_cfg)::set(this, "*", "cfg", cfg);
    env = wrr_env::type_id::create("env", this);
    uvm_top.set_timeout(20ms, 0);
  endfunction

  task run_phase(uvm_phase phase);
    wrr_reset_seq rs = wrr_reset_seq::type_id::create("rs");
    int unsigned seed;
    if ($value$plusargs("verilator+seed+%d", seed))
      `uvm_info("WRR_TEST", $sformatf("seed=%0d", seed), UVM_NONE)
    `uvm_info("WRR_TEST", $sformatf("config N=%0d PRIORITY_W=%0d CREDIT_W=%0d", N, PRIORITY_W, CREDIT_W), UVM_NONE)
    `uvm_info("WRR_TEST", $sformatf("requirements ARB-REQ %s (docs/testplan.md)", reqs()), UVM_NONE)
    phase.raise_objection(this);
    rs.start(env.agent.sqr);
    body();
    #50ns;   // let the monitor publish the last driven cycles
    phase.drop_objection(this);
  endtask

  virtual task body();
  endtask

  // Requirements this test targets, printed in every log. The Tests column of
  // the requirements table in docs/testplan.md is the inverse of these lists.
  virtual function string reqs();
    return "";
  endfunction

  // Completion check: the scoreboard must compare at least this many
  // non-reset cycles, i.e. every cycle the test's stimulus drives outside reset.
  virtual function int unsigned min_checked();
    return 20;
  endfunction

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n != 0) $fatal(1, "TEST FAILED: %s (%0d errors)", get_type_name(), n);
    `uvm_info("WRR_TEST", $sformatf("TEST PASSED: %s", get_type_name()), UVM_NONE)
  endfunction
endclass

// Strict round-robin with all weights 0 (reset default), every requestor active.
class wrr_smoke_test extends wrr_base_test;
  `uvm_component_utils(wrr_smoke_test)
  function string reqs(); return "001-005,007,008,016"; endfunction
  function int unsigned min_checked();
    return 4 * N;
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    wrr_traffic_seq t = wrr_traffic_seq::type_id::create("t");
    t.cycles = 4 * N; t.idle_pct = 0; t.all_req_pct = 100; t.stall_pct = 0;
    t.ack_always_pct = 0; t.upt_pct = 0; t.hold_req_pct = 100;
    t.start(env.agent.sqr);
  endtask
endclass

class wrr_spec_scenario_test extends wrr_base_test;
  `uvm_component_utils(wrr_spec_scenario_test)
  function string reqs(); return "003-007,009,010,012"; endfunction
  function int unsigned min_checked();
    return 150;
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    wrr_spec_scenario_seq s = wrr_spec_scenario_seq::type_id::create("s");
    s.start(env.agent.sqr);
  endtask
endclass

// Weight patterns with every requestor active and every grant consumed, so
// each round grants requestor i exactly weight[i] + 1 times (ARB-REQ-011, 018).
class wrr_weights_test extends wrr_base_test;
  `uvm_component_utils(wrr_weights_test)
  function string reqs(); return "003,011,018,019"; endfunction
  function int unsigned min_checked();
    return 6 * 3 * N * (MAX_PRIO + 2);
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task run_pattern(int unsigned kind, bit [N-1:0] mask);
    wrr_set_weights_seq w = wrr_set_weights_seq::type_id::create("w");
    wrr_traffic_seq t = wrr_traffic_seq::type_id::create("t");
    for (int i = 0; i < N; i++)
      case (kind)
        0: w.weights[i] = 0;
        1: w.weights[i] = MAX_PRIO;
        2: w.weights[i] = i % (MAX_PRIO + 1);
        3: w.weights[i] = (i == 1) ? MAX_PRIO : 0;
        default: w.weights[i] = $urandom_range(MAX_PRIO);
      endcase
    w.start(env.agent.sqr);
    t.cycles = 3 * N * (MAX_PRIO + 2); t.idle_pct = 0; t.all_req_pct = 100; t.req_mask = mask;
    t.stall_pct = 0; t.ack_always_pct = 0; t.upt_pct = 0; t.hold_req_pct = 100;
    t.start(env.agent.sqr);
  endtask
  task body();
    bit [N-1:0] sparse = '0;
    for (int i = 0; i < N; i += 3) sparse[i] = 1'b1;
    for (int k = 0; k <= 4; k++) run_pattern(k, '1);
    run_pattern(4, sparse);
  endtask
endclass

class wrr_ack_stall_test extends wrr_base_test;
  `uvm_component_utils(wrr_ack_stall_test)
  function string reqs(); return "006"; endfunction
  function int unsigned min_checked();
    return 2500;
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    wrr_traffic_seq t = wrr_traffic_seq::type_id::create("t");
    wrr_traffic_seq solo = wrr_traffic_seq::type_id::create("solo");
    // Outside the random ranges (stall 0-60, ack_always 0-10).
    t.cycles = 2000; t.stall_pct = 85; t.ack_always_pct = 20;
    t.start(env.agent.sqr);
    // Long stalls with a single requestor (N/2), which nothing else
    // competes with: cg_temporal stall length x population "one".
    solo.cycles = 500; solo.req_mask = '0; solo.req_mask[N / 2] = 1'b1;
    solo.all_req_pct = 100; solo.idle_pct = 0; solo.hold_req_pct = 100;
    solo.stall_pct = 85; solo.ack_always_pct = 0; solo.upt_pct = 5;
    solo.start(env.agent.sqr);
  endtask
endclass

class wrr_prio_update_test extends wrr_base_test;
  `uvm_component_utils(wrr_prio_update_test)
  function string reqs(); return "009,010"; endfunction
  function int unsigned min_checked();
    return 3000;
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    wrr_traffic_seq t = wrr_traffic_seq::type_id::create("t");
    // Outside the random ranges (upt 0-30, idle 0-20).
    t.cycles = 3000; t.upt_pct = 75; t.idle_pct = 30; t.stall_pct = 25;
    t.start(env.agent.sqr);
  endtask
endclass

// Requests change every cycle, including while a grant is held unacked:
// first sparse (2%), then dense (98%), both outside the random range 5-95.
class wrr_req_churn_test extends wrr_base_test;
  `uvm_component_utils(wrr_req_churn_test)
  function string reqs(); return "002,003,006,019"; endfunction
  function int unsigned min_checked();
    return 2000;
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    int unsigned pcts[2] = '{2, 98};
    foreach (pcts[k]) begin
      wrr_traffic_seq t = wrr_traffic_seq::type_id::create("t");
      t.cycles = 1000; t.hold_req_pct = 0; t.req_pct = pcts[k]; t.stall_pct = 35;
      t.idle_pct = 0; t.all_req_pct = 0;
      t.start(env.agent.sqr);
    end
  endtask
endclass

// Synchronous resets in the middle of traffic (ARB-REQ-012). Each traffic
// segment programs weights (upt 20%), so every reset clears non-default
// weights; the resets coincide with requests, ack and prio_upt, which the
// reset must override (a_reset_values, scoreboard).
class wrr_reset_test extends wrr_base_test;
  `uvm_component_utils(wrr_reset_test)
  function string reqs(); return "012"; endfunction
  function int unsigned min_checked();
    return 4 * 200;
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    for (int k = 0; k < 4; k++) begin
      wrr_traffic_seq t = wrr_traffic_seq::type_id::create("t");
      wrr_reset_seq rs = wrr_reset_seq::type_id::create("rs");
      t.cycles = 200 + 37 * k; t.upt_pct = 20;
      t.start(env.agent.sqr);
      rs.cycles     = 1 + k;
      rs.req_during = (k % 2 == 1) ? '1 : '0;
      // Segment 2: ack with no request pending (x_reset_traffic_ack.idle).
      rs.ack_during = (k % 2 == 1 || k == 2) ? ACK_ALWAYS : ACK_NEVER;
      rs.upt_during = (k >= 2);
      rs.upt_id     = (k == 2) ? N - 1 : 0;
      rs.start(env.agent.sqr);
    end
  endtask
endclass

// Several segments, each with its knobs randomized under wrr_traffic_seq::c_ranges.
class wrr_random_test extends wrr_base_test;
  `uvm_component_utils(wrr_random_test)
  function string reqs(); return "001-012,014-016,018,019"; endfunction
  function int unsigned min_checked();
    return 8 * 500;
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    repeat (8) begin
      wrr_traffic_seq t = wrr_traffic_seq::type_id::create("t");
      t.cycles = 500;
      if (t.randomize() == 0) `uvm_fatal("WRR_RAND", "traffic knob randomization failed")
      t.start(env.agent.sqr);
    end
  endtask
endclass

// ARB-REQ-010/D4 in the grant order: a weight written in the refill cycle
// must set the next round's quota: raised to MAX_PRIO for the first, middle
// and last requestor, and lowered from MAX_PRIO to 0 for the middle one.
class wrr_refill_update_test extends wrr_base_test;
  `uvm_component_utils(wrr_refill_update_test)
  function string reqs(); return "010,011,018"; endfunction
  function int unsigned min_checked();
    return 4 * (3 * N + 2 * MAX_PRIO + 3);
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    int unsigned targets[4] = '{0, N / 2, N - 1, N / 2};
    int unsigned values[4]  = '{MAX_PRIO, MAX_PRIO, MAX_PRIO, 0};
    foreach (targets[k]) begin
      wrr_refill_update_seq s = wrr_refill_update_seq::type_id::create("s");
      s.target = targets[k];
      s.value  = values[k];
      s.start(env.agent.sqr);
    end
  endtask
endclass

// ARB-REQ-013: a reset pulse that never overlaps a rising edge must be
// ignored by a synchronous reset. Traffic first moves pointer and credits
// away from their reset values, so an asynchronous reset becomes visible.
class wrr_reset_glitch_test extends wrr_base_test;
  `uvm_component_utils(wrr_reset_glitch_test)
  function string reqs(); return "013"; endfunction
  function int unsigned min_checked();
    return 4 * N;
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    wrr_reset_glitch_seq s = wrr_reset_glitch_seq::type_id::create("s");
    s.start(env.agent.sqr);
  endtask
endclass

// Reference-model self-test on hand-computed examples (no DUT comparison).
class wrr_model_selftest extends wrr_base_test;
  `uvm_component_utils(wrr_model_selftest)
  function string reqs(); return "model"; endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void expect_seq(string name, wrr_ref_model m, bit [N-1:0] r, bit ack, int exp[]);
    foreach (exp[c]) begin
      int unsigned idx;
      bit f = m.select(r, idx);
      int got = f ? int'(idx) : -1;
      if (got != exp[c])
        `uvm_error("WRR_MODEL_SELFTEST", $sformatf("%s cycle %0d: model grants %0d, hand result %0d", name, c, got, exp[c]))
      m.step(r, ack, 0, 0, 0);
    end
  endfunction

  task body();
    wrr_ref_model m = wrr_ref_model::type_id::create("m");
    localparam int K = (N < 4) ? N : 4;    // requestors used by ex1
    bit [N-1:0] r4 = N'((1 << K) - 1), r01 = 'h3, r1 = 'h2;
    int ex1[] = new[2 * (K + 1)];
    // Ex1: K requestors (4, or N if fewer), weights 0, credits 1:
    // 0..K-1, refill, 0..K-1, refill.
    foreach (ex1[k]) ex1[k] = (k % (K + 1) == K) ? -1 : k % (K + 1);
    m.reset();
    expect_seq("ex1", m, r4, 1, ex1);
    // Ex2: weight #0 = 2, #1 = 0 -> per round #0 gets 3 grants, #1 gets 1.
    // The refill leaves the pointer at 1 (D5), so round 2 starts with #1.
    m.reset();
    m.step('0, 0, 1, 0, 2);   // idle cycle with update: refill uses the new weight (D4)
    expect_seq("ex2", m, r01, 1, '{0, 1, 0, 0, -1, 1, 0, 0, 0, -1});
    // Ex3: no ack -> the grant is held and nothing is consumed (D3).
    m.reset();
    expect_seq("ex3", m, r1, 0, '{1, 1, 1, 1});
    if (m.credit[1] != 1 || m.ptr != 0)
      `uvm_error("WRR_MODEL_SELFTEST", "ex3: state changed without ack")
    // Ex4: an update in a refill cycle reaches that refill (D4).
    m.reset();
    m.step('0, 0, 1, 0, 5);
    if (m.credit[0] != 6) `uvm_error("WRR_MODEL_SELFTEST", $sformatf("ex4: credit=%0d, want 6", m.credit[0]))
    `uvm_info("WRR_TEST", "model self-test examples evaluated", UVM_NONE)
  endtask

  function int unsigned min_checked();
    return 0;   // no DUT comparison in this test
  endfunction
endclass
