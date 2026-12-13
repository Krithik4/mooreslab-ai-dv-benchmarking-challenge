// Shared types, configuration object and the fatal-exit guard.

typedef enum bit [1:0] {
  ACK_ON_GRANT,  // ack exactly when a grant is visible (normal consumer)
  ACK_NEVER,     // withhold ack: grant must be held (stall)
  ACK_ALWAYS     // ack even with no grant (MAS §16.2 "illegal_ack" case)
} wrr_ack_mode_e;

class wrr_cfg extends uvm_object;
  `uvm_object_utils(wrr_cfg)
  virtual wrr_if       vif;
  virtual wrr_state_if state_vif;   // debug-visible state (wrr_state_agent)
  // End-of-test completion check: a test that compared fewer cycles fails.
  int unsigned min_checked_cycles = 20;
  function new(string name = "wrr_cfg");
    super.new(name);
  endfunction
endclass

// Under this Verilator a UVM_FATAL (including the global timeout) ends the run
// through $finish with exit status 0. Turn it into $fatal so the run fails.
class wrr_fatal_exit_catcher extends uvm_report_catcher;
  function new(string name = "wrr_fatal_exit_catcher");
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

// Weighted coin: `dist` weights are not honored by this Verilator, so
// weighted stimulus choices use explicit $urandom_range draws.
function automatic bit wrr_chance(int unsigned pct);
  return $urandom_range(99) < pct;
endfunction
