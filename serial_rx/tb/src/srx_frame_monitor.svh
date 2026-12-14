// Frame-level monitor: turns the pin monitor's cycle items into one frame
// transaction per received frame (MAS §2.1, §4.4, §6: start bit, 8 data bits
// LSB first, parity bit, stop bit), for frame-level consumers
// (srx_frame_coverage). It is layered on the pin monitor (srx_agent) and
// delimits frames with the env's shared line framer (srx_line_framer), so
// the framing rules exist once. Passive: it never touches the DUT, and it
// decides nothing; whether `done`/`out_byte` were right is the scoreboard's.
//
// Timing: the framer applies each cycle one cycle late (srx_line_framer
// header), so a frame item is published in the cycle after the stop bit,
// together with the done check made with that cycle's `done` pin. The last
// frame of a run is published in extract_phase (framer flush).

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
  bit                               start_slot;  // line value in the START slot (D11)
  srx_line_framer::srx_done_check_e done_check;  // outcome x done pin in the cycle after the stop bit
  bit                               done_known;  // outside an SRX-BUG-001 blind window (D8)
  bit [7:0]                         out_byte;    // out_byte pin in the cycle after the stop bit
  function new(string name = "srx_frame_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("step=%0d data=%02h outcome=%s gap=%0d done_check=%s known=%0b out_byte=%02h",
                     step, data, outcome.name(), gap, done_check.name(), done_known, out_byte);
  endfunction
endclass

class srx_frame_monitor extends uvm_monitor;
  `uvm_component_utils(srx_frame_monitor)
  uvm_analysis_imp #(srx_cycle_item, srx_frame_monitor) cyc_imp;   // from the pin monitor
  uvm_analysis_port #(srx_frame_item)                    ap;        // one item per frame
  srx_line_framer fr;            // shared; set by the env (own one if not)
  int unsigned    my_step;       // last framer step looked at
  int unsigned    n_frames, n_valid, n_parity_err, n_stop_err, n_both_err, n_unknown_done;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cyc_imp = new("cyc_imp", this);
    ap      = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (fr == null) fr = new();
  endfunction

  function void write(srx_cycle_item t);
    void'(fr.observe(t));
    take_step();
  endfunction

  function void extract_phase(uvm_phase phase);
    fr.flush();
    take_step();
  endfunction

  // Each framer step is looked at once, whichever framer user applied it.
  function void take_step();
    srx_frame_item f;
    if (fr.step_no == my_step) return;
    my_step = fr.step_no;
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
    f.done_known = fr.ev_done_known;
    f.out_byte   = fr.ev_out_byte;
    n_frames++;
    case (f.outcome)
      srx_line_framer::OUT_VALID:      n_valid++;
      srx_line_framer::OUT_PARITY_ERR: n_parity_err++;
      srx_line_framer::OUT_STOP_ERR:   n_stop_err++;
      srx_line_framer::OUT_BOTH_ERR:   n_both_err++;
      default: ;
    endcase
    if (!f.done_known) n_unknown_done++;
    ap.write(f);
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_FRAME_MON", $sformatf("frames=%0d valid=%0d parity_err=%0d stop_err=%0d both_err=%0d done_unknown=%0d",
              n_frames, n_valid, n_parity_err, n_stop_err, n_both_err, n_unknown_done), UVM_LOW)
  endfunction
endclass
