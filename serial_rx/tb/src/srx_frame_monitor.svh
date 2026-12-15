// Frame-level monitor, layered on the pin monitor (srx_agent): it owns the
// only line framer (srx_line_framer) and turns the pin monitor's cycle items
// into two transaction streams for the pin-level coverage collectors, so no
// collector frames the line or classifies anything itself:
//   ap     one srx_frame_item per received frame (MAS §2.1, §4.4, §6: start
//          bit, 8 data bits LSB first, parity bit, stop bit)
//          -> srx_frame_coverage
//   ev_ap  one srx_line_event per cycle: the cycle's pins, and the reset,
//          WAIT_STOP-exit, hazard and out_byte-reading events the framer
//          found in it -> srx_coverage, srx_frame_coverage, srx_error_coverage
// Passive: it never touches the DUT, and it decides nothing; whether
// `done`/`out_byte` were right is the scoreboard's.
//
// Timing: the framer applies each cycle one cycle late (srx_line_framer
// header), so a frame item is published in the cycle after the stop bit,
// together with the done check made with that cycle's `done` pin, and every
// line event one cycle after its cycle. The last cycle of a run is published
// in extract_phase (framer flush).

// Second analysis export of a frame-level subscriber (srx_frame_coverage).
`uvm_analysis_imp_decl(_frame)

class srx_frame_item extends uvm_sequence_item;
  `uvm_object_utils(srx_frame_item)
  int unsigned                      step;        // framer step that ended the frame
  bit [7:0]                         data;        // data bits from the line, LSB first
  srx_line_framer::srx_outcome_e    outcome;     // valid / parity error / stop error / both
  srx_line_framer::srx_outcome_e    prev;        // outcome of the frame before
  srx_line_framer::srx_outcome_e    after;       // outcome before the hazard that preceded it, if any
  int unsigned                      gap;         // idle cycles before the start bit
  bit                               start_slot;  // line value in the START cycle (D0, DEC-1)
  srx_line_framer::srx_done_check_e done_check;  // outcome x done pin in the cycle after the stop bit
  bit [7:0]                         out_byte;    // out_byte pin in the cycle after the stop bit
  function new(string name = "srx_frame_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("step=%0d data=%02h outcome=%s gap=%0d done_check=%s out_byte=%02h",
                     step, data, outcome.name(), gap, done_check.name(), out_byte);
  endfunction
endclass

// One cycle as the framer classified it (fields mirror the framer's ev_*).
class srx_line_event extends uvm_sequence_item;
  `uvm_object_utils(srx_line_event)
  int unsigned                      step;
  // cg_cycle: done pin this cycle and last cycle, reset pin (after the first reset)
  bit                               cycle, done, prev_done, reset;
  // cg_reset: a reset was released (power-on reset excluded)
  bit                               reset_ev;
  srx_line_framer::srx_phase_e      reset_phase;
  int unsigned                      reset_len, reset_nbits;
  bit                               reset_line;
  srx_line_framer::srx_reset_line_e reset_during;
  srx_line_framer::srx_outcome_e    reset_wcause;
  // cg_wait: WAIT_STOP exited
  bit                               wait_ev;
  int unsigned                      wait_len;
  srx_line_framer::srx_outcome_e    wait_cause;
  bit                               wait_done;
  // cg_hazard: a start bit right after an invalid frame
  bit                               hazard_ev;
  srx_line_framer::srx_hazard_e     hazard;
  // cg_ob: out_byte on a non-done cycle against the MAS readings
  bit                               ob_ev;
  srx_line_framer::srx_ob_reading_e ob_reading;
  srx_line_framer::srx_ob_window_e  ob_window;
  int unsigned                      ob_fbits;
  function new(string name = "srx_line_event");
    super.new(name);
  endfunction
endclass

class srx_frame_monitor extends uvm_monitor;
  `uvm_component_utils(srx_frame_monitor)
  uvm_analysis_imp #(srx_cycle_item, srx_frame_monitor) cyc_imp;   // from the pin monitor
  uvm_analysis_port #(srx_frame_item)                    ap;        // one item per frame
  uvm_analysis_port #(srx_line_event)                    ev_ap;     // one item per cycle
  srx_line_framer fr;            // the only framer
  int unsigned    my_step;       // last framer step looked at
  int unsigned    n_frames, n_valid, n_parity_err, n_stop_err, n_both_err;
  // out_byte readings on non-done cycles; their sum and split must equal the
  // scoreboard's out_byte_checked= (held=, shreg= = shreg + rejected bits,
  // rejected_window=) on the same run, two derivations of the same cycles.
  int unsigned    n_ob, n_ob_held, n_ob_shreg, n_ob_rejected, n_ob_other, n_ob_rwin;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cyc_imp = new("cyc_imp", this);
    ap      = new("ap", this);
    ev_ap   = new("ev_ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    fr = new();
  endfunction

  function void write(srx_cycle_item t);
    void'(fr.observe(t));
    take_step();
  endfunction

  function void extract_phase(uvm_phase phase);
    fr.flush();
    take_step();
  endfunction

  // Each framer step is published once.
  function void take_step();
    srx_frame_item f;
    if (fr.step_no == my_step) return;
    my_step = fr.step_no;
    publish_event();
    if (!fr.ev_frame) return;
    f = srx_frame_item::type_id::create("f");
    f.step       = fr.step_no;
    f.data       = fr.ev_data;
    f.outcome    = fr.ev_outcome;
    f.prev       = fr.ev_prev;
    f.after      = fr.ev_after;
    f.gap        = fr.ev_gap;
    f.start_slot = fr.ev_start_slot;
    f.done_check = fr.ev_done;
    f.out_byte   = fr.ev_out_byte;
    n_frames++;
    case (f.outcome)
      srx_line_framer::OUT_VALID:      n_valid++;
      srx_line_framer::OUT_PARITY_ERR: n_parity_err++;
      srx_line_framer::OUT_STOP_ERR:   n_stop_err++;
      srx_line_framer::OUT_BOTH_ERR:   n_both_err++;
      default: ;
    endcase
    ap.write(f);
  endfunction

  function void publish_event();
    srx_line_event e = srx_line_event::type_id::create("e");
    e.step         = fr.step_no;
    e.cycle        = fr.ev_cycle;
    e.done         = fr.ev_cyc_done;
    e.prev_done    = fr.ev_cyc_prev_done;
    e.reset        = fr.ev_cyc_reset;
    e.reset_ev     = fr.ev_reset;
    e.reset_phase  = fr.ev_reset_phase;
    e.reset_len    = fr.ev_reset_len;
    e.reset_nbits  = fr.ev_reset_nbits;
    e.reset_line   = fr.ev_reset_line;
    e.reset_during = fr.ev_reset_during;
    e.reset_wcause = fr.ev_reset_wcause;
    e.wait_ev      = fr.ev_wait;
    e.wait_len     = fr.ev_wait_len;
    e.wait_cause   = fr.ev_wait_cause;
    e.wait_done    = fr.ev_wait_done;
    e.hazard_ev    = fr.ev_hazard;
    e.hazard       = fr.ev_hazard_kind;
    e.ob_ev        = fr.ev_ob;
    e.ob_reading   = fr.ev_ob_reading;
    e.ob_window    = fr.ev_ob_window;
    e.ob_fbits     = fr.ev_ob_fbits;
    if (e.ob_ev) begin
      n_ob++;
      if (e.ob_window == srx_line_framer::W_REJECTED) n_ob_rwin++;
      case (e.ob_reading)
        srx_line_framer::OB_HELD:     n_ob_held++;
        srx_line_framer::OB_SHREG:    n_ob_shreg++;
        srx_line_framer::OB_REJECTED: n_ob_rejected++;
        default:                      n_ob_other++;
      endcase
    end
    ev_ap.write(e);
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_FRAME_MON", $sformatf("frames=%0d valid=%0d parity_err=%0d stop_err=%0d both_err=%0d",
              n_frames, n_valid, n_parity_err, n_stop_err, n_both_err), UVM_LOW)
    `uvm_info("SRX_FRAME_MON", $sformatf("out_byte between dones: checked=%0d held=%0d shreg=%0d rejected_bits=%0d other=%0d rejected_window=%0d",
              n_ob, n_ob_held, n_ob_shreg, n_ob_rejected, n_ob_other, n_ob_rwin), UVM_LOW)
  endfunction
endclass
