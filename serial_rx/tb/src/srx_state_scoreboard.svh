// State scoreboard: the DUT's FSM state register, every cycle, against the
// MAS §6 FSM (its own srx_ref_model, stepped from the pins only), and the
// DUT's parity-checker output in every in-frame cycle (START to STOP)
// against the parity of the bits received so far in that frame (MAS §6.3:
// a running XOR, so a wrong toggle shows in the cycle after it, not only at
// the STOP verdict). It complements the pin scoreboard
// (srx_scoreboard), which can only see a state error once it changes done or
// out_byte: here a wrong transition is caught in the cycle it happens, also
// on paths where the outputs do not differ (a bad-parity frame followed by an
// idle line, a reset in mid-frame, a false start).
//
// Inputs: the pin agent's srx_cycle_item stream (in, reset) and the state
// agent's srx_state_item stream (state, odd_parity), paired by cycle number.
// For cycle c the model has been stepped with the pins of cycles < c, so its
// state is the one MAS §6 gives the register during cycle c; then it is
// stepped with the pins of cycle c. Checking starts after the first reset.
//
// State encoding: srx_state_e follows the MAS §6.1 order, and the checker
// modules' elaboration check (SRX_SVA_ENC) stops any run whose RTL encoding
// differs, so the two compare numerically.
//
// Known defects (docs/bugs.md): nothing here adapts to them. On the supplied
// RTL a bad-parity frame with a good stop bit leaves STOP for IDLE where MAS
// §6 gives WAIT_STOP (SRX-BUG-001; the message names the defect), and the
// START cycle that ignores D0 makes every frame one cycle longer than the
// model's (SRX-BUG-002): both are SRX_SSB_MISMATCH in the cycle they happen. The passing baseline is the
// reference-fixed RTL copy (scripts/fix_rtl.py, scripts/regress.sh).
class srx_state_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(srx_state_scoreboard)

  `uvm_analysis_imp_decl(_pins)
  `uvm_analysis_imp_decl(_state)
  uvm_analysis_imp_pins  #(srx_cycle_item, srx_state_scoreboard) pins_imp;
  uvm_analysis_imp_state #(srx_state_item, srx_state_scoreboard) state_imp;

  srx_cfg       cfg;
  srx_ref_model model;           // MAS §6 FSM
  bit           checking;        // the first reset has been stepped

  srx_cycle_item pins_q[$];
  srx_state_item state_q[$];

  longint unsigned n_checked, n_parity_checked, n_mismatch, n_bad_parity_stops;
  longint unsigned n_reset_cycles;
  longint unsigned max_reported = 10;   // SRX_SSB_MISMATCH lines printed (all are counted)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    pins_imp  = new("pins_imp", this);
    state_imp = new("state_imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    model = srx_ref_model::type_id::create("state_model");
  endfunction

  function void write_pins(srx_cycle_item t);
    pins_q.push_back(t);
    drain();
  endfunction

  function void write_state(srx_state_item t);
    state_q.push_back(t);
    drain();
  endfunction

  function void drain();
    while (pins_q.size() != 0 && state_q.size() != 0) begin
      srx_cycle_item p = pins_q.pop_front();
      srx_state_item s = state_q.pop_front();
      if (p.cycle != s.cycle)
        `uvm_fatal("SRX_SSB_SYNC", $sformatf("pin item cycle %0d paired with state item cycle %0d", p.cycle, s.cycle))
      check_cycle(p, s);
    end
  endfunction

  function void report_mismatch(string msg);
    n_mismatch++;
    if (n_mismatch <= max_reported) `uvm_error("SRX_SSB_MISMATCH", msg)
  endfunction

  function void check_cycle(srx_cycle_item p, srx_state_item s);
    srx_ref_model m = model;
    if (checking) begin
      n_checked++;
      if (!s.known)
        report_mismatch($sformatf("%s | unknown state or parity after the first reset", s.convert2string()));
      else if (int'(s.state) != int'(m.state)) begin
        if (m.bad_parity_stop)
          // MAS §6: a bad-parity frame with a good stop bit enters WAIT_STOP.
          report_mismatch($sformatf("%s | expected state %0d (%s) after a bad-parity frame%s", s.convert2string(),
                                    int'(m.state), m.state.name(),
                                    s.state == 3'(S_IDLE) ? " (SRX-BUG-001: STOP -> IDLE ignoring the parity)" : ""));
        else
          report_mismatch($sformatf("%s in=%0b reset=%0b | expected state %0d (%s)", s.convert2string(), p.in, p.reset,
                                    int'(m.state), m.state.name()));
      end
      if (m.bad_parity_stop) n_bad_parity_stops++;
      // MAS §6.3: in every cycle of a frame (START to STOP) the parity
      // checker's output is the parity of the frame's bits received before
      // that cycle; in STOP that is the verdict over the 8 data bits and the
      // parity bit (1 = odd = valid). Compared where the DUT is in the same
      // state as the model (a state difference is reported above).
      if (s.known && m.state inside {S_START, S_DATA, S_PARITY, S_STOP} && int'(s.state) == int'(m.state)) begin
        n_parity_checked++;
        if (s.odd_parity != m.ones[0])
          report_mismatch($sformatf("%s | parity checker says odd=%0b in %s, the frame's bits received so far have %0d ones",
                                    s.convert2string(), s.odd_parity, m.state.name(), m.ones));
      end
    end
    if (p.reset) n_reset_cycles++;
    model.step(p.reset, p.in);
    if (p.reset) checking = 1;
  endfunction

  function void check_phase(uvm_phase phase);
    if (pins_q.size() > 1 || state_q.size() > 1)
      `uvm_error("SRX_SSB_SYNC", $sformatf("unpaired items at the end: %0d pin, %0d state", pins_q.size(), state_q.size()))
    // Completion: at least one frame time per required frame was compared.
    // Only the first max_reported mismatches print a line; all are counted,
    // and the total is an error too, so a capped run cannot look cleaner.
    if (n_mismatch > max_reported)
      `uvm_error("SRX_SSB_MISMATCH", $sformatf("%0d mismatches in all; %0d after the first %0d were counted but not printed",
                                               n_mismatch, n_mismatch - max_reported, max_reported))
    // At least one frame length (11 cycles, DEC-1) compared per frame the
    // test requires.
    if (n_checked < 64'(11 * cfg.min_done_frames))
      `uvm_error("SRX_SSB_NOCHECK", $sformatf("only %0d cycles compared, need >= %0d", n_checked,
                                              11 * cfg.min_done_frames))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_SSB", $sformatf("checked=%0d parity_checked=%0d bad_parity_stops=%0d reset_cycles=%0d mismatches=%0d",
              n_checked, n_parity_checked, n_bad_parity_stops, n_reset_cycles, n_mismatch), UVM_NONE)
  endfunction
endclass
