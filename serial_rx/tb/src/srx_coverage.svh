// Functional coverage. Frames are delimited from the observed line with a
// private instance of the spec FSM (inputs only); outcomes are taken from the
// observed done/out_byte pins.
class srx_coverage extends uvm_subscriber #(srx_cycle_item);
  `uvm_component_utils(srx_coverage)

  typedef enum {OUT_VALID, OUT_PARITY_ERR, OUT_STOP_ERR, OUT_BOTH_ERR} srx_outcome_e;

  srx_ref_model fsm;
  srx_state_e   prev_state;
  int unsigned  idle_run;        // IDLE cycles before the current start bit
  int unsigned  gap_before;      // idle gap captured at start detection
  bit           start_slot;      // line value during the START cycle
  int unsigned  wait_len;        // cycles spent in WAIT_STOP
  bit           frame_parity_ok, frame_stop_ok;
  bit [7:0]     frame_data;
  bit           pending_outcome; // frame just ended: sample with next cycle's done

  covergroup cg_frame with function sample(bit [7:0] s_data, srx_outcome_e s_out,
                                           int unsigned s_gap, bit s_start_slot, bit s_done_seen);
    // SRX-REQ-003: every byte value received.
    cp_data : coverpoint s_data iff (s_out == OUT_VALID) {
      bins values[] = {[0:255]};
    }
    cp_data_class : coverpoint s_data {
      bins zero = {8'h00};
      bins ones = {8'hFF};
      bins alt_55 = {8'h55};
      bins alt_aa = {8'hAA};
      bins other = {[8'h01:8'h54], [8'h56:8'hA9], [8'hAB:8'hFE]};
    }
    // SRX-REQ-005/006: outcome classes.
    cp_outcome : coverpoint s_out {
      bins valid      = {OUT_VALID};
      bins parity_err = {OUT_PARITY_ERR};
      bins stop_err   = {OUT_STOP_ERR};
      bins both_err   = {OUT_BOTH_ERR};
    }
    // SRX-REQ-008: back-to-back frames and idle gaps.
    cp_gap : coverpoint s_gap {
      bins back_to_back = {0};
      bins one   = {1};
      bins short_gap = {[2:4]};
      bins long_gap  = {[5:$]};
    }
    cp_start_slot : coverpoint s_start_slot;   // SRX-REQ-010: START cycle not examined
    cp_done_seen : coverpoint s_done_seen {
      bins no_done = {0};
      bins done    = {1};
    }
    x_outcome_gap : cross cp_outcome, cp_gap;
    x_class_outcome : cross cp_data_class, cp_outcome;
    x_slot_outcome : cross cp_start_slot, cp_outcome;
  endgroup

  // SRX-REQ-006: duration of the missing-stop wait.
  covergroup cg_wait with function sample(int unsigned s_len);
    cp_len : coverpoint s_len {
      bins one    = {1};
      bins few    = {[2:3]};
      bins many   = {[4:$]};
    }
  endgroup

  // SRX-REQ-009: reset in every FSM phase.
  covergroup cg_reset with function sample(srx_state_e s_phase);
    cp_phase : coverpoint s_phase {
      bins idle      = {S_IDLE};
      bins start     = {S_START};
      bins data      = {S_DATA};
      bins parity    = {S_PARITY};
      bins stop      = {S_STOP};
      bins wait_stop = {S_WAIT_STOP};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_frame = new();
    cg_wait  = new();
    cg_reset = new();
  endfunction

  function void build_phase(uvm_phase phase);
    fsm = srx_ref_model::type_id::create("cov_fsm");
    fsm.waive_bug001 = $test$plusargs("waive_SRX_BUG_001");
  endfunction

  function void write(srx_cycle_item t);
    srx_state_e s;
    if (pending_outcome) begin
      srx_outcome_e o;
      if (frame_parity_ok && frame_stop_ok) o = OUT_VALID;
      else if (!frame_parity_ok && frame_stop_ok) o = OUT_PARITY_ERR;
      else if (frame_parity_ok) o = OUT_STOP_ERR;
      else o = OUT_BOTH_ERR;
      cg_frame.sample(frame_data, o, gap_before, start_slot, t.done);
      pending_outcome = 0;
    end
    if (t.reset) begin
      if (fsm.valid) cg_reset.sample(fsm.state);
      fsm.step(1'b1, t.in);
      prev_state = S_IDLE;
      idle_run = 0;
      return;
    end
    if (!fsm.valid) return;
    s = fsm.state;
    case (s)
      S_IDLE:  if (!t.in) gap_before = idle_run; else idle_run++;
      S_START: start_slot = t.in;
      S_PARITY: frame_parity_ok = ((fsm.ones + t.in) % 2 == 1);
      S_STOP: begin
        frame_stop_ok = t.in;
        frame_data = fsm.shreg;
        pending_outcome = 1;
        wait_len = 0;
      end
      S_WAIT_STOP: begin
        wait_len++;
        if (t.in) cg_wait.sample(wait_len);
      end
      default: ;
    endcase
    fsm.step(1'b0, t.in);
    if (fsm.state == S_IDLE && s != S_IDLE) idle_run = 0;
    prev_state = s;
  endfunction

  function void report_phase(uvm_phase phase);
    real c_frame, c_wait, c_reset;
    c_frame = cg_frame.get_inst_coverage();
    c_wait  = cg_wait.get_inst_coverage();
    c_reset = cg_reset.get_inst_coverage();
    `uvm_info("SRX_COV", $sformatf("cg_frame=%0.1f%% cg_wait=%0.1f%% cg_reset=%0.1f%%",
              c_frame, c_wait, c_reset), UVM_NONE)
  endfunction
endclass
