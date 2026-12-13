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
    if (!uvm_config_db#(virtual wrr_state_if)::get(this, "", "state_vif", cfg.state_vif))
      `uvm_fatal("WRR_CFG", "no state interface")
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

  // Pass rule. Two run modes exist only to show that something fails, and
  // never pass, whatever happens in the run:
  //   +wrr_sva_silent   checker-efficacy runs (scripts/mutate.py): assertion
  //                     failures are counted, not reported;
  //   +wrr_alt_fd2..5   the tracked expected-failure runs of the alternative
  //                     MAS readings (scripts/regress.sh).
  // They end through $fatal like a failing test, so a stray plusarg turns a
  // run red instead of green; the scripts expect a nonzero exit for them and
  // judge them by their log signature (WRR_SB_MISMATCH).
  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    string mode = "";
    if ($test$plusargs("wrr_sva_silent")) mode = {mode, " +wrr_sva_silent"};
    foreach (ALT_PLUSARGS[i]) if ($test$plusargs(ALT_PLUSARGS[i])) mode = {mode, " +", ALT_PLUSARGS[i]};
    if (n != 0) $fatal(1, "TEST FAILED: %s (%0d errors)", get_type_name(), n);
    if (mode != "") $fatal(1, "TEST NOT PASSED: %s ran with%s, a mode that never passes (no errors were reported)",
                           get_type_name(), mode);
    `uvm_info("WRR_TEST", $sformatf("TEST PASSED: %s%s", get_type_name(),
              $test$plusargs("wrr_d6_dontcare") ? " (D6 don't-care: gnt_id not checked on no-grant cycles)" : ""), UVM_NONE)
  endfunction
  static const string ALT_PLUSARGS[4] = '{"wrr_alt_fd2", "wrr_alt_fd3", "wrr_alt_fd4", "wrr_alt_fd5"};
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

// +wrr_scenario=<letters> (A-E, any subset, e.g. +wrr_scenario=BD) picks
// the §17 scenarios to run; the default is all five, which is what the
// regression runs. Shared by the two §17 tests below.
virtual class wrr_spec_base_test extends wrr_base_test;
  string scn = "ABCDE";
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  // Non-reset cycles each scenario drives, A..E (the completion check).
  pure virtual function int unsigned scn_cycles(bit [2:0] k);
  function void build_phase(uvm_phase phase);
    string arg;
    if ($value$plusargs("wrr_scenario=%s", arg)) begin
      if (arg.len() == 0) `uvm_fatal("WRR_SCN", "+wrr_scenario= names no scenario")
      foreach (arg[k])
        if (arg[k] < "A" || arg[k] > "E") `uvm_fatal("WRR_SCN", $sformatf("+wrr_scenario=%s: only the letters A-E", arg))
      scn = arg;
    end
    super.build_phase(phase);
    `uvm_info("WRR_SCN", $sformatf("§17 scenarios run: %s", scn), UVM_NONE)
  endfunction
  function bit sel(int k);
    foreach (scn[j]) if (scn[j] == byte'("A" + k)) return 1;
    return 0;
  endfunction
  function int unsigned min_checked();
    int unsigned n = 0;
    for (int k = 0; k < 5; k++) if (sel(k)) n += scn_cycles(3'(k));
    return n;
  endfunction
endclass

// MAS §17 scenarios A-E under the §6-§8 rules (D1): pass/fail from the
// scoreboard and every assertion, like any other test.
class wrr_spec_scenario_test extends wrr_spec_base_test;
  `uvm_component_utils(wrr_spec_scenario_test)
  function string reqs(); return "003-007,009,010,012"; endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function int unsigned scn_cycles(bit [2:0] k);
    int unsigned c[5] = '{20, 35, 21, 47, 44};
    return c[k];
  endfunction
  task body();
    wrr_spec_scenario_seq s = wrr_spec_scenario_seq::type_id::create("s");
    s.scn = scn;
    s.start(env.agent.sqr);
  endtask
endclass

// Records gnt_id (-1: no grant) of every non-reset cycle, and where each
// stretch of non-reset cycles after a reset starts (FD-1 as-drawn check).
class wrr_fd1_recorder extends uvm_subscriber #(wrr_cycle_item);
  `uvm_component_utils(wrr_fd1_recorder)
  int ids[$];
  int seg_start[$];
  bit seen_rst, in_rst;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void write(wrr_cycle_item t);
    if (t.rst) begin seen_rst = 1; in_rst = 1; return; end
    if (!seen_rst) return;
    if (in_rst) begin seg_start.push_back(ids.size()); in_rst = 0; end
    ids.push_back(t.gnt_w != '0 ? int'(t.gnt_id) : -1);
  endfunction
endclass

// FD-1 characterization: the selected §17 tables driven as drawn. For each
// table: the gnt_id column as printed, the observed gnt_id per row plus one
// more row, and how many rows agree as printed (same cycle) or when the
// table is read one cycle later. The observed rows are the characterized
// result under §6-§8 (identical in the reference model, so the scoreboard
// and assertions pass them); if they ever change, WRR_FD1_CHANGED fails the
// run, like the other tracked deviations. Needs requestors 0..3: on N < 4
// it drives nothing and says so (WRR_FD1 not applicable).
class wrr_spec_as_drawn_test extends wrr_spec_base_test;
  `uvm_component_utils(wrr_spec_as_drawn_test)
  wrr_fd1_recorder rec;
  function string reqs(); return "003,004,007,009"; endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function int unsigned scn_cycles(bit [2:0] k);
    int unsigned c[5] = '{8, 7, 3, 8, 5};
    return N >= 4 ? c[k] : 0;
  endfunction
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    rec = wrr_fd1_recorder::type_id::create("rec", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    env.agent.mon.ap.connect(rec.analysis_export);
  endfunction
  task body();
    wrr_spec_as_drawn_seq s = wrr_spec_as_drawn_seq::type_id::create("s");
    if (N < 4) begin
      `uvm_info("WRR_FD1", $sformatf("not applicable on N=%0d: the §17 tables need requestors 0..3; nothing driven", N), UVM_NONE)
      return;
    end
    s.scn = scn;
    s.start(env.agent.sqr);
  endtask

  static function string id_str(int v);
    return v < 0 ? "-" : $sformatf("%0d", v);
  endfunction

  function void check_phase(uvm_phase phase);
    string names[5] = '{"A", "B", "C", "D", "E"};
    int setup[5]    = '{3, 3, 0, 3, 0};          // weight-write cycles before row 0
    int rows[5]     = '{4, 3, 2, 4, 4};          // rows in the §17 table
    int s17[5][4]   = '{'{1, 2, -1, 1}, '{0, 0, 2, 0}, '{0, 1, 0, 0}, '{1, 0, 2, 1}, '{1, 2, 0, 0}};
    int chr[5][5]   = '{'{1, 1, 2, -1, 1}, '{0, 0, 0, 2, 0}, '{0, 1, 1, 0, 0},
                        '{0, 0, 1, 2, 2}, '{0, 0, 1, 1, 2}};
    int seg = 0;
    if (N < 4) return;
    if (rec.seg_start.size() != scn.len()) begin
      `uvm_error("WRR_FD1_CHANGED", $sformatf("expected %0d stretches after a reset, saw %0d", scn.len(), rec.seg_start.size()))
      return;
    end
    foreach (names[j]) begin
      int base, same = 0, later = 0;
      bit changed = 0;
      string stated = "", seen = "";
      if (!sel(j)) continue;
      base = rec.seg_start[seg++] + setup[j];
      if (base + rows[j] >= rec.ids.size()) begin
        `uvm_error("WRR_FD1_CHANGED", $sformatf("scenario %s: too few recorded cycles", names[j]))
        continue;
      end
      for (int k = 0; k <= rows[j]; k++) begin
        int o = rec.ids[base + k];
        if (o != chr[j][k]) changed = 1;
        seen = {seen, " ", id_str(o)};
        if (k < rows[j]) begin
          stated = {stated, " ", id_str(s17[j][k])};
          same  += (s17[j][k] == o);
          later += (s17[j][k] == rec.ids[base + k + 1]);
        end
      end
      `uvm_info("WRR_FD1", $sformatf("scenario %s as drawn: §17 gnt_id%s | observed%s (last: one extra row) | rows agreeing as printed %0d/%0d, read one cycle later %0d/%0d",
                names[j], stated, seen, same, rows[j], later, rows[j]), UVM_NONE)
      if (changed)
        `uvm_error("WRR_FD1_CHANGED", $sformatf("scenario %s: observed gnt_id rows differ from the characterized result (testplan FD-1)", names[j]))
    end
  endfunction
endclass

// Weight patterns with every requestor active and every grant consumed, so
// each round grants requestor i exactly weight[i] + 1 times (ARB-REQ-011, 018).
// Patterns 0-2 are fixed boundary patterns; the rest are drawn from the seed:
// the heavy requestor of pattern 3, the random weights of pattern 4, and the
// stride and offset of the sparse mask, so each seed runs different weights.
class wrr_weights_test extends wrr_base_test;
  `uvm_component_utils(wrr_weights_test)
  function string reqs(); return "003,011,018,019"; endfunction
  function int unsigned min_checked();
    return 6 * 3 * N * (MAX_PRIO + 2);
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  int unsigned heavy;
  task run_pattern(int unsigned kind, bit [N-1:0] mask);
    wrr_set_weights_seq w = wrr_set_weights_seq::type_id::create("w");
    wrr_traffic_seq t = wrr_traffic_seq::type_id::create("t");
    for (int i = 0; i < N; i++)
      case (kind)
        0: w.weights[i] = 0;
        1: w.weights[i] = MAX_PRIO;
        2: w.weights[i] = i % (MAX_PRIO + 1);
        3: w.weights[i] = (i == heavy) ? MAX_PRIO : 0;
        // Middle and highest weights only, no weight 0: rounds where only
        // those two classes use their whole quota (cg_round_mix mid_max).
        5: w.weights[i] = (i % 2 == 1 || MAX_PRIO < 2) ? MAX_PRIO : MAX_PRIO / 2;
        default: w.weights[i] = $urandom_range(MAX_PRIO);
      endcase
    w.start(env.agent.sqr);
    t.cycles = 3 * N * (MAX_PRIO + 2); t.idle_pct = 0; t.all_req_pct = 100; t.req_mask = mask;
    t.stall_pct = 0; t.ack_always_pct = 0; t.upt_pct = 0; t.hold_req_pct = 100;
    t.start(env.agent.sqr);
  endtask
  task body();
    bit [N-1:0] sparse = '0;
    int unsigned stride = $urandom_range(4, 2);
    int unsigned offset = $urandom_range(((stride < N) ? stride : N) - 1);   // mask never empty
    heavy = $urandom_range(N - 1);
    for (int i = offset; i < N; i += stride) sparse[i] = 1'b1;
    `uvm_info("WRR_TEST", $sformatf("seed-drawn: heavy=%0d sparse stride=%0d offset=%0d", heavy, stride, offset), UVM_NONE)
    for (int k = 0; k <= 5; k++) run_pattern(k, '1);
    run_pattern(4, sparse);
    // The longest waits, for the lowest, middle and highest weight (x_fair_weight).
    for (int k = 0; k < 6; k++) begin
      wrr_long_wait_seq r = wrr_long_wait_seq::type_id::create("r");
      r.target      = heavy;
      r.wait_weight = (k % 3 == 0) ? 0 : (k % 3 == 1) ? MAX_PRIO / 2 : MAX_PRIO;
      r.near_bound  = (k < 3);
      r.start(env.agent.sqr);
    end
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
    wrr_stall_end_seq ends = wrr_stall_end_seq::type_id::create("ends");
    // Outside the random ranges (stall 0-60, ack_always 0-10).
    t.cycles = 2000; t.stall_pct = 85; t.ack_always_pct = 20;
    t.start(env.agent.sqr);
    // Long stalls with a single requestor (N/2), which nothing else
    // competes with: cg_temporal stall length x population "one".
    solo.cycles = 500; solo.req_mask = '0; solo.req_mask[N / 2] = 1'b1;
    solo.all_req_pct = 100; solo.idle_pct = 0; solo.hold_req_pct = 100;
    solo.stall_pct = 85; solo.ack_always_pct = 0; solo.upt_pct = 5;
    solo.start(env.agent.sqr);
    // Every way a stall can end, at every length class, alone and with
    // competitors (x_stall_end_pop, x_stall_len_end).
    ends.start(env.agent.sqr);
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

// Synchronous resets in the middle of traffic (ARB-REQ-012; ARB-REQ-013 at the
// first edge that samples rst: a_reset_is_sync and the state scoreboard). Each traffic
// segment programs weights (upt 20%), so every reset clears non-default
// weights; the resets coincide with requests, ack and prio_upt, which the
// reset must override (a_reset_values, scoreboard).
class wrr_reset_test extends wrr_base_test;
  `uvm_component_utils(wrr_reset_test)
  function string reqs(); return "012,013"; endfunction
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

// Several segments, each with its knobs randomized under wrr_traffic_seq::c_ranges,
// including rst_pct (0-2%): resets land at random points of the traffic, with
// whatever req/ack/update the cycle carries (ARB-REQ-012). At most 30 reset
// cycles per segment (rst_budget), which min_checked allows for.
class wrr_random_test extends wrr_base_test;
  `uvm_component_utils(wrr_random_test)
  function string reqs(); return "001-012,016,018,019"; endfunction
  function int unsigned min_checked();
    return 8 * (500 - 30);
  endfunction
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  int unsigned n_rst;
  task body();
    repeat (8) begin
      wrr_traffic_seq t = wrr_traffic_seq::type_id::create("t");
      t.cycles = 500;
      if (t.randomize() == 0) `uvm_fatal("WRR_RAND", "traffic knob randomization failed")
      t.start(env.agent.sqr);
      n_rst += t.n_rst;
    end
    `uvm_info("WRR_TEST", $sformatf("random resets: %0d cycles", n_rst), UVM_NONE)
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
