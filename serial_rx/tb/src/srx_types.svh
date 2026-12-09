// Shared types, configuration object and the fatal-exit guard.

// FSM states of MAS §6 (diagram "Serial Data Receiver FSM"). Used by the
// reference model and by coverage; not taken from the RTL.
typedef enum int {S_IDLE, S_START, S_DATA, S_PARITY, S_STOP, S_WAIT_STOP} srx_state_e;

// Line-level observations published by the monitor's framer (srx_line_item).
// Frame outcome as judged from the line (MAS §6, §8.3).
typedef enum {OUT_VALID, OUT_PARITY_ERR, OUT_STOP_ERR, OUT_BOTH_ERR, OUT_NONE} srx_outcome_e;
// Where a reset lands (SRX-REQ-009). P_DONE is the IDLE cycle in which done
// is high for the frame just received; STOP is split by the stop-bit value.
typedef enum {P_IDLE, P_DONE, P_START, P_DATA, P_PARITY, P_STOP_HIGH, P_STOP_LOW, P_WAIT} srx_phase_e;
// Line events right after an invalid frame (SRX-REQ-006/007, D6).
typedef enum {H_PARITY_ERR_THEN_START, H_STOP_ERR_THEN_START, H_BOTH_ERR_THEN_START} srx_hazard_e;
// Line value over all cycles of one reset (SRX-REQ-009, MAS §10.3).
typedef enum {RL_STEADY_HIGH, RL_STEADY_LOW, RL_TOGGLED} srx_reset_line_e;
// Kind of line-level observation.
typedef enum {LE_FRAME, LE_WAIT, LE_RESET, LE_HAZARD} srx_line_kind_e;

class srx_cfg extends uvm_object;
  `uvm_object_utils(srx_cfg)
  virtual srx_if vif;
  // Completion check: a test that saw fewer valid frames fails.
  int unsigned min_done_frames = 1;
  function new(string name = "srx_cfg");
    super.new(name);
  endfunction
endclass

// Under this Verilator a UVM_FATAL (including the global timeout) ends the run
// through $finish with exit status 0. Turn it into $fatal so the run fails.
class srx_fatal_exit_catcher extends uvm_report_catcher;
  function new(string name = "srx_fatal_exit_catcher");
    super.new(name);
  endfunction
  function action_e catch();
    if (get_severity() == UVM_FATAL)
      $fatal(1, "UVM_FATAL [%s] %s", get_id(), get_message());
    return THROW;
  endfunction
endclass

// Weighted coin: `dist` weights are not honored by this Verilator.
function automatic bit srx_chance(int unsigned pct);
  return $urandom_range(99) < pct;
endfunction

// Odd parity bit for a byte: data plus parity bit carry an odd number of ones.
function automatic bit srx_odd_parity_bit(bit [7:0] d);
  return ~(^d);
endfunction
