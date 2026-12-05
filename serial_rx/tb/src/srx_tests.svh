// Tests. Each run ends with a completion check: any UVM_ERROR/UVM_FATAL
// (scoreboard, assertions) or too few received frames makes the run exit nonzero.

class srx_base_test extends uvm_test;
  `uvm_component_utils(srx_base_test)
  srx_env env;
  srx_cfg cfg;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    srx_fatal_exit_catcher fc = new();
    uvm_report_cb::add(null, fc);
    cfg = srx_cfg::type_id::create("cfg");
    if (!uvm_config_db#(virtual srx_if)::get(this, "", "vif", cfg.vif))
      `uvm_fatal("SRX_CFG", "no virtual interface")
    uvm_config_db#(srx_cfg)::set(this, "*", "cfg", cfg);
    env = srx_env::type_id::create("env", this);
    uvm_top.set_timeout(20ms, 0);
  endfunction

  task run_phase(uvm_phase phase);
    srx_reset_seq rs = srx_reset_seq::type_id::create("rs");
    int unsigned seed;
    if ($value$plusargs("verilator+seed+%d", seed))
      `uvm_info("SRX_TEST", $sformatf("seed=%0d", seed), UVM_NONE)
    phase.raise_objection(this);
    rs.start(env.agent.sqr);
    body();
    #50ns;
    phase.drop_objection(this);
  endtask

  virtual task body();
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n != 0) $fatal(1, "TEST FAILED: %s (%0d errors)", get_type_name(), n);
    `uvm_info("SRX_TEST", $sformatf("TEST PASSED: %s", get_type_name()), UVM_NONE)
  endfunction
endclass

class srx_smoke_test extends srx_base_test;
  `uvm_component_utils(srx_smoke_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    s.n_frames = 10; s.b2b_pct = 0; s.random_slot = 0;
    s.start(env.agent.sqr);
  endtask
endclass

class srx_spec_example_test extends srx_base_test;
  `uvm_component_utils(srx_spec_example_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    srx_spec_example_seq s = srx_spec_example_seq::type_id::create("s");
    s.start(env.agent.sqr);
  endtask
endclass

// SRX-REQ-003: all 256 byte values, good parity.
class srx_all_bytes_test extends srx_base_test;
  `uvm_component_utils(srx_all_bytes_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    srx_all_bytes_seq s = srx_all_bytes_seq::type_id::create("s");
    cfg.min_done_frames = 256;
    s.start(env.agent.sqr);
  endtask
endclass

// SRX-REQ-005: parity errors mixed with good frames.
class srx_parity_error_test extends srx_base_test;
  `uvm_component_utils(srx_parity_error_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    s.n_frames = 150; s.bad_parity_pct = 40;
    s.start(env.agent.sqr);
  endtask
endclass

// SRX-REQ-006: missing stop bits of several lengths, recovery afterwards.
class srx_stop_error_test extends srx_base_test;
  `uvm_component_utils(srx_stop_error_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    s.n_frames = 150; s.bad_stop_pct = 40; s.bad_parity_pct = 15;
    s.start(env.agent.sqr);
  endtask
endclass

// SRX-REQ-008: back-to-back frames (no idle between stop and next start).
class srx_back_to_back_test extends srx_base_test;
  `uvm_component_utils(srx_back_to_back_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    s.n_frames = 200; s.b2b_pct = 90;
    s.start(env.agent.sqr);
  endtask
endclass

// SRX-REQ-009: reset in each FSM phase.
class srx_reset_test extends srx_base_test;
  `uvm_component_utils(srx_reset_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    srx_reset_phase_seq s = srx_reset_phase_seq::type_id::create("s");
    s.start(env.agent.sqr);
  endtask
endclass

// Random line bits (false starts, breaks), then clean frames to prove recovery.
class srx_noise_test extends srx_base_test;
  `uvm_component_utils(srx_noise_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    srx_noise_seq n = srx_noise_seq::type_id::create("n");
    srx_frames_seq s = srx_frames_seq::type_id::create("s");
    n.start(env.agent.sqr);
    s.n_frames = 20;
    s.start(env.agent.sqr);
  endtask
endclass

class srx_random_test extends srx_base_test;
  `uvm_component_utils(srx_random_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task body();
    repeat (6) begin
      srx_frames_seq s = srx_frames_seq::type_id::create("s");
      s.n_frames = 80; s.bad_parity_pct = $urandom_range(0, 40);
      s.bad_stop_pct = $urandom_range(0, 30); s.b2b_pct = $urandom_range(0, 90);
      s.start(env.agent.sqr);
    end
  endtask
endclass

// Expected-defect reproduction (SRX-BUG-001), excluded from the regression.
class srx_parity_b2b_test extends srx_base_test;
  `uvm_component_utils(srx_parity_b2b_test)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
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
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    cfg.min_done_frames = 0;
  endfunction
  // Feed line bits; return the cycle index (after the last bit) where done rose, or -1.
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
  task body();
    srx_ref_model m = srx_ref_model::type_id::create("m");
    bit [7:0] b;
    int at;
    // Frame layout: start 0, START slot, 8 data LSB first, parity, stop.
    // 0x4b = 0100_1011 -> data bits 1,1,0,1,0,0,1,0; four ones -> parity bit 1.
    at = run_bits(m, "001101001011", b);           // done on the stop bit, index 11
    if (at != 11 || b != 8'h4b) `uvm_error("SRX_MODEL_SELFTEST", $sformatf("0x4b: at=%0d byte=%02h", at, b))
    // Same frame with the parity bit flipped (0), good stop, idle: no done.
    at = run_bits(m, "00110100100111", b);
    if (at != -1) `uvm_error("SRX_MODEL_SELFTEST", "bad parity produced done")
    // Good parity but the stop bit missing for two cycles, then high: no done, back in IDLE.
    at = run_bits(m, "00110100101001", b);
    if (at != -1 || m.state != S_IDLE) `uvm_error("SRX_MODEL_SELFTEST", "missing stop not handled")
    // 0x00: no data ones, parity bit 1.
    at = run_bits(m, "000000000011", b);
    if (at != 11 || b != 8'h00) `uvm_error("SRX_MODEL_SELFTEST", $sformatf("0x00: at=%0d byte=%02h", at, b))
    `uvm_info("SRX_TEST", "model self-test examples evaluated", UVM_NONE)
  endtask
endclass
