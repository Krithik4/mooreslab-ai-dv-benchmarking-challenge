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

// Spec readings (testplan decisions DEC-1 and DEC-2). By default
// every checker, the reference model, the line framer and the stimulus use
// the reading that satisfies the MAS I/O statements:
//   frame timing  a one-cycle start bit, D0 in the next cycle (the START
//                 cycle), done 10 cycles after the start bit (MAS §5.4,
//                 §9.2, §12.2, §17 waveforms);
//   out_byte      latched when the stop bit is verified and held between
//                 done pulses (MAS §7.1, §5.2).
// Two plusargs select the alternative readings the supplied RTL follows,
// for the alternative-reading runs of scripts/regress.sh only (they show
// that SRX-BUG-002 and SRX-BUG-003 are exactly those readings):
//   +srx_rtl_frame  a START cycle that does not look at the line, so a
//                   frame is 12 line cycles (start, START slot, 8 data,
//                   parity, stop) and done comes 11 cycles after the start bit
//   +srx_ob_shreg   out_byte is the shift register between done pulses
//                   (MAS §4.2 block diagram)
function automatic bit srx_rtl_frame();
  return $test$plusargs("srx_rtl_frame");
endfunction
function automatic bit srx_ob_shreg();
  return $test$plusargs("srx_ob_shreg");
endfunction

// Weighted coin: `dist` weights are not honored by this Verilator.
function automatic bit srx_chance(int unsigned pct);
  return $urandom_range(99) < pct;
endfunction

// Odd parity bit for a byte: data plus parity bit carry an odd number of ones.
function automatic bit srx_odd_parity_bit(bit [7:0] d);
  return ~(^d);
endfunction
