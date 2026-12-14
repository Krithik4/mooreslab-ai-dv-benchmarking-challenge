// Shared types, configuration object and the fatal-exit guard.

// FSM states of MAS §6 (diagram "Serial Data Receiver FSM"). Used by the
// reference model and by coverage; not taken from the RTL.
typedef enum int {S_IDLE, S_START, S_DATA, S_PARITY, S_STOP, S_WAIT_STOP} srx_state_e;

class srx_cfg extends uvm_object;
  `uvm_object_utils(srx_cfg)
  virtual srx_if vif;
  virtual srx_state_if state_vif;   // DUT internals for the state agent (tb_top)
  virtual srx_dp_if    dp_vif;      // DUT datapath internals for the datapath agent (tb_top)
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
    if (get_severity() == UVM_FATAL) begin
      uvm_root::get().m_do_pre_abort();   // components print their end-of-run data (FCOV lines)
      $fatal(1, "UVM_FATAL [%s] %s", get_id(), get_message());
    end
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
