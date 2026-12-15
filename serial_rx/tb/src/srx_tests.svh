// Tests. Each run ends with a completion check: any UVM_ERROR/UVM_FATAL
// (scoreboard, assertions, illegal coverage bin), fewer valid frames than
// the test's minimum, or fewer of the test's target events than its
// check_events() requires makes the run exit nonzero. A test whose error or
// reset knob stopped working therefore fails, even if its good frames pass.
// Every test prints the requirements it targets (reqs());
// docs/testplan.md has the per-test table.

class srx_base_test extends uvm_test;
  `uvm_component_utils(srx_base_test)
  srx_env env;
  srx_cfg cfg;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Requirements this test targets, and the fewest valid frames (done
  // pulses) it must see to count as having checked anything.
  virtual function string reqs();
    return "";
  endfunction
  virtual function int unsigned min_frames();
    return 1;
  endfunction

  function void build_phase(uvm_phase phase);
    srx_fatal_exit_catcher fc = new();
    uvm_report_cb::add(null, fc);
    // Fault injection for the stimulus-contract check only (mutate.py E1).
    if ($test$plusargs("srx_drv_fault_edge"))
      srx_driver::type_id::set_type_override(srx_fault_driver::get_type());
    cfg = srx_cfg::type_id::create("cfg");
    if (!uvm_config_db#(virtual srx_if)::get(this, "", "vif", cfg.vif))
      `uvm_fatal("SRX_CFG", "no virtual interface")
    if (!uvm_config_db#(virtual srx_state_if)::get(this, "", "state_vif", cfg.state_vif))
      `uvm_fatal("SRX_CFG", "no state interface")
    if (!uvm_config_db#(virtual srx_dp_if)::get(this, "", "dp_vif", cfg.dp_vif))
      `uvm_fatal("SRX_CFG", "no datapath interface")
    cfg.min_done_frames = min_frames();
    uvm_config_db#(srx_cfg)::set(this, "*", "cfg", cfg);
    env = srx_env::type_id::create("env", this);
    uvm_top.set_timeout(20ms, 0);
  endfunction

  task run_phase(uvm_phase phase);
    srx_reset_seq rs = srx_reset_seq::type_id::create("rs");
    int unsigned seed;
    if ($value$plusargs("verilator+seed+%d", seed))
      `uvm_info("SRX_TEST", $sformatf("seed=%0d", seed), UVM_NONE)
    `uvm_info("SRX_TEST", $sformatf("%s reqs=%s min_frames=%0d", get_type_name(), reqs(), min_frames()), UVM_NONE)
    phase.raise_objection(this);
    rs.start(env.agent.sqr);
    body();
    #50ns;
    phase.drop_objection(this);
  endtask

  virtual task body();
  endtask

  // Target-event minimums (SRX_TEST_EVENTS): each test states how many of the
  // events it exists for must have happened, from the scoreboard's and the
  // coverage collector's counters.
  virtual function void check_events();
  endfunction
  function void need(string what, longint unsigned got, longint unsigned min);
    if (got < min)
      `uvm_error("SRX_TEST_EVENTS", $sformatf("%s: %0d seen, test needs >= %0d", what, got, min))
    else
      `uvm_info("SRX_TEST_EVENTS", $sformatf("%s: %0d (>= %0d)", what, got, min), UVM_NONE)
  endfunction
  function void check_phase(uvm_phase phase);
    check_events();
  endfunction

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n != 0) $fatal(1, "TEST FAILED: %s (%0d errors)", get_type_name(), n);
    `uvm_info("SRX_TEST", $sformatf("TEST PASSED: %s", get_type_name()), UVM_NONE)
  endfunction
endclass

// Smoke: ten good frames with gaps. Bring-up check.
class srx_smoke_test extends srx_base_test;
  `uvm_component_utils(srx_smoke_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "001,002,003,004,014,016,017"; endfunction
  function int unsigned min_frames(); return 10; endfunction
  task body();
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    s.n_frames = 10; s.b2b_pct = 0; s.random_slot = 0;
    s.start(env.agent.sqr);
  endtask
endclass

// MAS §17 example frames through the frame helper, with idle gaps.
class srx_spec_example_test extends srx_base_test;
  `uvm_component_utils(srx_spec_example_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "002,003,004,005,007,008"; endfunction
  function int unsigned min_frames(); return 3; endfunction
  function void check_events();
    need("bad-parity frames", env.sb.n_bad_parity_stops, 1);
  endfunction
  task body();
    srx_spec_example_seq s = srx_spec_example_seq::type_id::create("s");
    s.start(env.agent.sqr);
  endtask
endclass

// MAS §17 waveforms driven exactly as drawn (SRX-REQ-012, DEC-1): the
// receiver must deliver the bytes the waveforms label for the valid frames,
// 4b 62 then 4b (the second example's 0x62 fails parity), checked against
// that independent golden list (SRX_SB_GOLDEN) as well as cycle by cycle by
// the scoreboard. The supplied RTL receives a5 a5 b1 here (SRX-BUG-002).
class srx_spec_as_drawn_test extends srx_base_test;
  `uvm_component_utils(srx_spec_as_drawn_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "001,002,005,007,012"; endfunction
  function int unsigned min_frames(); return 3; endfunction
  task body();
    srx_spec_as_drawn_seq s = srx_spec_as_drawn_seq::type_id::create("s");
    string got = "";
    s.start(env.agent.sqr);
    foreach (env.sb.rx_bytes[i]) got = {got, $sformatf(" %02h", env.sb.rx_bytes[i])};
    `uvm_info("SRX_D1", $sformatf("MAS §17 as drawn: waveform labels 4b 62 / 4b; received:%s", got), UVM_NONE)
    // Under +srx_rtl_frame (alternative-reading runs) the drawn line is
    // framed differently by construction, so the labels do not apply.
    if (!srx_rtl_frame() && got != " 4b 62 4b")
      `uvm_error("SRX_SB_GOLDEN", $sformatf("MAS §17 frames as drawn: expected 4b 62 4b (waveform labels), received%s", got))
  endtask
endclass

// All 256 byte values, good parity, mixed gaps.
class srx_all_bytes_test extends srx_base_test;
  `uvm_component_utils(srx_all_bytes_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "003,004,008,010,014,016"; endfunction
  function int unsigned min_frames(); return 256; endfunction
  task body();
    srx_all_bytes_seq s = srx_all_bytes_seq::type_id::create("s");
    s.start(env.agent.sqr);
  endtask
endclass

// The corner data patterns in every outcome, then parity errors at 60%
// (outside the random range 0-40).
class srx_parity_error_test extends srx_base_test;
  `uvm_component_utils(srx_parity_error_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "003,005,006,007,015,018"; endfunction
  function int unsigned min_frames(); return 30; endfunction
  function void check_events();
    need("bad-parity frames", env.sb.n_bad_parity_stops, 60);
  endfunction
  task body();
    srx_corner_seq c = srx_corner_seq::type_id::create("c");
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    c.start(env.agent.sqr);
    s.n_frames = 150; s.bad_parity_pct = 60;
    s.start(env.agent.sqr);
  endtask
endclass

// Missing stop bits at 50% (outside 0-30), lengths 1-6, plus some parity errors.
class srx_stop_error_test extends srx_base_test;
  `uvm_component_utils(srx_stop_error_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "006,007,011,015,018"; endfunction
  function int unsigned min_frames(); return 30; endfunction
  function void check_events();
    need("completed WAIT_STOP exits", env.err_cov.n_wait, 40);
  endfunction
  task body();
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    s.n_frames = 150; s.bad_stop_pct = 50; s.bad_parity_pct = 15;
    s.start(env.agent.sqr);
  endtask
endclass

// Every frame back to back (100%, outside 0-90).
class srx_back_to_back_test extends srx_base_test;
  `uvm_component_utils(srx_back_to_back_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "008,013"; endfunction
  function int unsigned min_frames(); return 200; endfunction
  function void check_events();
    need("done pulses exactly one frame (11 cycles) apart", env.sb.n_done_period_min, 150);
  endfunction
  task body();
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    s.n_frames = 200; s.b2b_pct = 100;
    s.start(env.agent.sqr);
  endtask
endclass

// Directed resets in every phase, lengths and release values; then random
// frames cut by resets at 20% (outside 0-5).
class srx_reset_test extends srx_base_test;
  `uvm_component_utils(srx_reset_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "007,009,017"; endfunction
  function int unsigned min_frames(); return 100; endfunction
  int unsigned n_directed;   // reset releases from the directed part
  function void check_events();
    need("resets released (power-on reset excluded)", env.cov.n_reset, 60);
    need("resets released by the random part (reset_pct)", env.cov.n_reset - n_directed, 5);
  endfunction
  task body();
    srx_reset_phase_seq p = srx_reset_phase_seq::type_id::create("p");
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    p.start(env.agent.sqr);
    n_directed = env.cov.n_reset;
    s.n_frames = 100; s.reset_pct = 20; s.b2b_pct = 40; s.bad_parity_pct = 10; s.bad_stop_pct = 10;
    s.start(env.agent.sqr);
  endtask
endclass

// A start bit immediately after each kind of invalid frame (D6). The
// bad-parity case exposes SRX-BUG-001: this test passes on the
// reference-fixed RTL and fails on the supplied one.
class srx_invalid_b2b_test extends srx_base_test;
  `uvm_component_utils(srx_invalid_b2b_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "006,007,008,011"; endfunction
  // MAS §6 guarantees the 8 valid frames after a recovery; the 8 frames that
  // start right after a bad-parity frame are lost per spec (received only
  // by the defective RTL), so they do not count toward the minimum.
  function int unsigned min_frames(); return 8; endfunction
  function void check_events();
    need("start bits right after a bad-parity frame (MAS §6: ignored in WAIT_STOP)", env.sb.n_start_in_wait, 8);
    need("start bits right after an invalid frame", env.err_cov.n_hazard, 24);
  endfunction
  task body();
    srx_invalid_b2b_seq s = srx_invalid_b2b_seq::type_id::create("s");
    s.start(env.agent.sqr);
  endtask
endclass

// Long line breaks (40 low cycles) after each kind of frame, then recovery.
class srx_line_break_test extends srx_base_test;
  `uvm_component_utils(srx_line_break_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "006,007,011"; endfunction
  function int unsigned min_frames(); return 5; endfunction
  function void check_events();
    need("completed WAIT_STOP exits", env.err_cov.n_wait, 3);
  endfunction
  task body();
    srx_line_break_seq s = srx_line_break_seq::type_id::create("s");
    s.start(env.agent.sqr);
  endtask
endclass

// Random line bits (false starts, short breaks), then clean frames.
class srx_noise_test extends srx_base_test;
  `uvm_component_utils(srx_noise_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "001,006,007,011"; endfunction
  // The 20 frames after the noise are all valid; the noise adds more.
  function int unsigned min_frames(); return 20; endfunction
  function void check_events();
    need("completed WAIT_STOP exits", env.err_cov.n_wait, 10);
  endfunction
  task body();
    srx_noise_seq n = srx_noise_seq::type_id::create("n");
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    if (n.randomize() == 0) `uvm_fatal("SRX_RAND", "noise randomize failed")
    n.start(env.agent.sqr);
    s.n_frames = 20;
    s.start(env.agent.sqr);
  endtask
endclass

// Six segments of 80 frames, knobs drawn by randomize() within c_ranges
// (including starts right after invalid frames and mid-frame resets).
class srx_random_test extends srx_base_test;
  `uvm_component_utils(srx_random_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "001-018"; endfunction
  function int unsigned min_frames(); return 150; endfunction
  function void check_events();
    need("bad-parity frames", env.sb.n_bad_parity_stops, 10);
    need("completed WAIT_STOP exits", env.err_cov.n_wait, 10);
    need("back-to-back done pairs", env.sb.n_done_period_min, 10);
    need("start bits right after a bad-parity frame (MAS §6: ignored in WAIT_STOP)", env.sb.n_start_in_wait, 1);
    need("reset cycles (mid-frame resets included)", env.sb.n_resets, 10);
  endfunction
  task body();
    repeat (6) begin
      srx_frames_seq s = srx_frames_seq::type_id::create("s");
      s.n_frames = 80;
      if (s.randomize() == 0) `uvm_fatal("SRX_RAND", "knob randomize failed")
      s.start(env.agent.sqr);
    end
  endtask
endclass

// SRX-BUG-001 reproduction (make known-bug and the regression): must fail
// on the supplied RTL and pass on the reference-fixed RTL.
class srx_parity_b2b_test extends srx_base_test;
  `uvm_component_utils(srx_parity_b2b_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "007"; endfunction
  // MAS §6: the 0x11 frame is valid; on a fixed RTL the 0x4b frame is lost
  // only if it starts in WAIT_STOP, so at least the first frame must arrive.
  function int unsigned min_frames(); return 1; endfunction
  task body();
    srx_parity_b2b_seq s = srx_parity_b2b_seq::type_id::create("s");
    s.start(env.agent.sqr);
  endtask
endclass

// Reference-model self-test on hand-worked frames (no DUT comparison).
class srx_model_selftest extends srx_base_test;
  `uvm_component_utils(srx_model_selftest)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function string reqs(); return "model"; endfunction
  function int unsigned min_frames(); return 0; endfunction
  // Feed line bits; return the bit index where done rose, or -1.
  function int run_bits(srx_ref_model m, string bits, output bit [7:0] b);
    m.step(1'b1, 1'b1);
    foreach (bits[i]) begin
      m.step(1'b0, bits[i] == "1");
      if (m.exp_done) begin
        b = m.exp_byte;
        return i;
      end
    end
    return -1;
  endfunction
  // Feed line bits after one reset cycle (or with a reset cycle where the
  // string has 'r'); count done pulses, keep the last byte and its index.
  function int feed(srx_ref_model m, string bits, output bit [7:0] b, output int last);
    int n = 0;
    last = -1;
    m.step(1'b1, 1'b1);
    foreach (bits[i]) begin
      m.step(bits[i] == "r", bits[i] == "1");
      if (m.exp_done) begin
        n++; b = m.exp_byte; last = i;
      end
    end
    return n;
  endfunction
  // One model step against the MAS §6 arc it must take.
  function void arc(srx_ref_model m, bit rst, bit in, srx_state_e exp, string name);
    m.step(rst, in);
    if (m.state != exp)
      `uvm_error("SRX_MODEL_SELFTEST", $sformatf("arc %s: state %s, expected %s", name, m.state.name(), exp.name()))
    else n_arcs++;
  endfunction
  int unsigned n_arcs;
  task body();
    srx_ref_model m = srx_ref_model::type_id::create("m");
    int n, last;
    bit [7:0] b;
    int at;
    m.rtl_frame = 0;   // the known answers below are DEC-1; m2 checks +srx_rtl_frame
    // Frame layout (DEC-1): start 0, 8 data LSB first, parity, stop; the
    // start bit is index 0, D0 index 1, the stop bit index 10.
    // 0x4b = 0100_1011 -> data bits 1,1,0,1,0,0,1,0; four ones -> parity bit 1.
    at = run_bits(m, "01101001011", b);            // done on the stop bit, index 10
    if (at != 10 || b != 8'h4b) `uvm_error("SRX_MODEL_SELFTEST", $sformatf("0x4b: at=%0d byte=%02h", at, b))
    // Same frame with the parity bit flipped (0), good stop, idle: no done.
    at = run_bits(m, "0110100100111", b);
    if (at != -1) `uvm_error("SRX_MODEL_SELFTEST", "bad parity produced done")
    // Bad parity, good stop, then a 0 at once: the spec holds WAIT_STOP (D6/SRX-REQ-007).
    at = run_bits(m, "011010010010", b);
    if (at != -1 || m.state != S_WAIT_STOP)
      `uvm_error("SRX_MODEL_SELFTEST", $sformatf("bad parity then 0: state %s, not WAIT_STOP", m.state.name()))
    // Good parity but the stop bit missing for two cycles, then high: no done, back in IDLE.
    at = run_bits(m, "0110100101001", b);
    if (at != -1 || m.state != S_IDLE) `uvm_error("SRX_MODEL_SELFTEST", "missing stop not handled")
    // 0x00: no data ones, parity bit 1.
    at = run_bits(m, "00000000011", b);
    if (at != 10 || b != 8'h00) `uvm_error("SRX_MODEL_SELFTEST", $sformatf("0x00: at=%0d byte=%02h", at, b))
    // Back to back (MAS §12.1): 0x4b, then 0x00 starting on the next cycle:
    // two done pulses 11 cycles apart (one frame), the second carrying 0x00.
    n = feed(m, {"01101001011", "00000000011"}, b, last);
    if (n != 2 || last != 21 || b != 8'h00)
      `uvm_error("SRX_MODEL_SELFTEST", $sformatf("back to back: dones=%0d last=%0d byte=%02h", n, last, b))
    // Reset in the middle of DATA (MAS §10.2), then a whole 0x00 frame:
    // the cut frame gives no done, the new one does, 10 cycles after its start.
    n = feed(m, {"0110", "r", "00000000011"}, b, last);
    if (n != 1 || last != 15 || b != 8'h00)
      `uvm_error("SRX_MODEL_SELFTEST", $sformatf("reset mid-frame: dones=%0d last=%0d byte=%02h", n, last, b))
    // Bad parity, good stop, a start bit at once (ignored in WAIT_STOP),
    // then high (to IDLE) and a good 0x4b: exactly one done, for 0x4b.
    n = feed(m, {"01101001001", "0", "1", "01101001011"}, b, last);
    if (n != 1 || last != 23 || b != 8'h4b)
      `uvm_error("SRX_MODEL_SELFTEST", $sformatf("start in WAIT_STOP: dones=%0d last=%0d byte=%02h", n, last, b))
    // A frame with bad parity (data 0x55... sent LSB first, parity bit 0)
    // whose stop bit is missing for 40 cycles (a line break), then high, then
    // 0xff (eight ones, parity bit 1): one done, for 0xff.
    n = feed(m, {"0010101010", {40{"0"}}, "1", "01111111111"}, b, last);
    if (n != 1 || b != 8'hff)
      `uvm_error("SRX_MODEL_SELFTEST", $sformatf("line break: dones=%0d byte=%02h", n, b))
    // Every MAS §6 arc, one step at a time (state after each step). START
    // samples D0 (DEC-1), so DATA takes D1..D7: six holds, then PARITY.
    arc(m, 1, 1, S_IDLE, "reset -> IDLE");
    arc(m, 0, 1, S_IDLE, "IDLE hold (in == 1)");
    arc(m, 0, 0, S_START, "IDLE -> START (in == 0)");
    arc(m, 0, 1, S_DATA, "START -> DATA (D0 = 1 sampled)");
    for (int i = 0; i < 7; i++) arc(m, 0, 0, i < 6 ? S_DATA : S_PARITY, "DATA D1..D7 = 0, then PARITY");
    arc(m, 0, 0, S_STOP, "PARITY -> STOP (parity bit 0: one 1 in all, odd)");
    arc(m, 0, 1, S_IDLE, "STOP -> IDLE (in == 1, odd parity)");
    if (!m.exp_done || m.exp_byte != 8'h01) `uvm_error("SRX_MODEL_SELFTEST", $sformatf("arc STOP -> IDLE: done=%0b byte=%02h, expected 01", m.exp_done, m.exp_byte))
    arc(m, 0, 0, S_START, "IDLE -> START");
    arc(m, 0, 0, S_DATA, "START -> DATA (D0 = 0)");
    for (int i = 0; i < 7; i++) arc(m, 0, 0, i < 6 ? S_DATA : S_PARITY, "DATA, all zeros");
    arc(m, 0, 0, S_STOP, "PARITY -> STOP (parity bit 0: even)");
    arc(m, 0, 1, S_WAIT_STOP, "STOP -> WAIT_STOP (odd_parity == 0)");
    arc(m, 0, 0, S_WAIT_STOP, "WAIT_STOP hold (in == 0)");
    arc(m, 0, 1, S_IDLE, "WAIT_STOP -> IDLE (in == 1)");
    arc(m, 0, 0, S_START, "IDLE -> START");
    arc(m, 0, 0, S_DATA, "START -> DATA");
    for (int i = 0; i < 7; i++) arc(m, 0, 0, i < 6 ? S_DATA : S_PARITY, "DATA, all zeros");
    arc(m, 0, 1, S_STOP, "PARITY -> STOP (parity bit 1: odd)");
    arc(m, 0, 0, S_WAIT_STOP, "STOP -> WAIT_STOP (in == 0)");
    arc(m, 1, 0, S_IDLE, "reset from WAIT_STOP");
    if (n_arcs != 38) `uvm_error("SRX_MODEL_SELFTEST", $sformatf("%0d arcs passed, 38 expected", n_arcs))
    // The alternative reading (+srx_rtl_frame) on one known answer: with a
    // START slot after the start bit, 0x4b is done on index 11.
    begin
      srx_ref_model m2 = srx_ref_model::type_id::create("m2");
      m2.rtl_frame = 1;
      at = run_bits(m2, "001101001011", b);
      if (at != 11 || b != 8'h4b) `uvm_error("SRX_MODEL_SELFTEST", $sformatf("+srx_rtl_frame 0x4b: at=%0d byte=%02h", at, b))
    end
    `uvm_info("SRX_TEST", $sformatf("model self-test examples evaluated, %0d single-step arcs checked", n_arcs), UVM_NONE)
  endtask
endclass
