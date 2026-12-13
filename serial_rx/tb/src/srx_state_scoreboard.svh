// State scoreboard: the DUT's FSM state register, every cycle, against the
// MAS §6 FSM (its own srx_ref_model, stepped from the pins only), and the
// DUT's parity-checker output in every STOP cycle against the parity of the
// received data + parity bits (MAS §6.3). It complements the pin scoreboard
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
// Known defect SRX-BUG-001 (docs/bugs.md, D7), with +waive_SRX_BUG_001 only.
// The signature is exact and visible here: the path model just took STOP ->
// WAIT_STOP on a bad-parity frame with a good stop bit (bad_parity_stop), and
// the DUT state is IDLE. Then
//   - the use is counted (waived_bug001=) and a second model, `alt`, starts
//     from the path model with the RTL's IDLE; the DUT must match `alt`
//     until both models are in the same state (followed_cycles=). A further
//     signature on that path is a further counted use. The spec model is
//     never altered.
//   - if instead the DUT is in WAIT_STOP, it followed MAS §6: counted as
//     bug001_spec=, nothing waived.
// Any other difference is SRX_SSB_MISMATCH. Without the plusarg the spec
// model alone is used. +srx_rtl_fixed: any waived use is an error.
class srx_state_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(srx_state_scoreboard)

  `uvm_analysis_imp_decl(_pins)
  `uvm_analysis_imp_decl(_state)
  uvm_analysis_imp_pins  #(srx_cycle_item, srx_state_scoreboard) pins_imp;
  uvm_analysis_imp_state #(srx_state_item, srx_state_scoreboard) state_imp;

  srx_cfg       cfg;
  srx_ref_model model;           // MAS §6 FSM
  srx_ref_model alt;             // RTL path after a waived SRX-BUG-001 signature
  bit           following;       // comparing against alt
  bit           checking;        // the first reset has been stepped
  bit           waive_bug001, rtl_fixed;

  srx_cycle_item pins_q[$];
  srx_state_item state_q[$];

  longint unsigned n_checked, n_parity_checked, n_mismatch, n_bad_parity_stops;
  longint unsigned n_waived_bug001, n_bug001_spec, n_followed, n_reset_cycles;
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
    alt   = srx_ref_model::type_id::create("state_alt");
    waive_bug001 = $test$plusargs("waive_SRX_BUG_001");
    rtl_fixed    = $test$plusargs("srx_rtl_fixed");
    // The spec reading in force (FD-6 alternative under +srx_strict_start),
    // as in the pin scoreboard.
    model.strict_start = $test$plusargs("srx_strict_start");
    alt.strict_start   = model.strict_start;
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
    srx_ref_model m;
    if (checking) begin
      m = following ? alt : model;
      n_checked++;
      if (following) n_followed++;
      if (!s.known)
        report_mismatch($sformatf("%s | unknown state or parity after the first reset", s.convert2string()));
      else if (int'(s.state) != int'(m.state)) begin
        if (m.bad_parity_stop) begin
          // SRX-BUG-001 signature cycle: MAS §6 is in WAIT_STOP.
          if (waive_bug001 && s.state == 3'(S_IDLE)) begin
            n_waived_bug001++;
            `uvm_warning("SRX_WAIVED_BUG_001", $sformatf("%s | DUT in IDLE after a bad-parity frame (MAS §6: WAIT_STOP): SRX-BUG-001, waived",
                                                         s.convert2string()))
            if (!following) alt.copy_state(model);
            alt.state = S_IDLE;          // the RTL path: STOP -> IDLE on a high stop bit
            following = 1;
            m = alt;
          end else
            report_mismatch($sformatf("%s | expected state %0d (%s) after a bad-parity frame%s", s.convert2string(),
                                      int'(m.state), m.state.name(), s.state == 3'(S_IDLE) ? " (SRX-BUG-001)" : ""));
        end else
          report_mismatch($sformatf("%s in=%0b reset=%0b | expected state %0d (%s)", s.convert2string(), p.in, p.reset,
                                    int'(m.state), m.state.name()));
      end else if (m.bad_parity_stop && waive_bug001)
        n_bug001_spec++;                 // the DUT followed MAS §6 at the signature
      if (m.bad_parity_stop) n_bad_parity_stops++;
      // MAS §6.3: in the STOP cycle the parity checker's verdict is the
      // parity of the 8 data bits and the parity bit (1 = odd = valid).
      if (s.known && m.state == S_STOP && int'(s.state) == int'(S_STOP)) begin
        n_parity_checked++;
        if (s.odd_parity != m.ones[0])
          report_mismatch($sformatf("%s | parity checker says odd=%0b, data+parity bits received have %0d ones",
                                    s.convert2string(), s.odd_parity, m.ones));
      end
    end
    if (p.reset) n_reset_cycles++;
    model.step(p.reset, p.in);
    if (following) begin
      alt.step(p.reset, p.in);
      if (alt.same_state(model)) following = 0;
    end
    if (p.reset) checking = 1;
  endfunction

  function void check_phase(uvm_phase phase);
    if (pins_q.size() > 1 || state_q.size() > 1)
      `uvm_error("SRX_SSB_SYNC", $sformatf("unpaired items at the end: %0d pin, %0d state", pins_q.size(), state_q.size()))
    if (rtl_fixed && n_waived_bug001 != 0)
      `uvm_error("SRX_SSB_WAIVER", $sformatf("waived_bug001=%0d on an RTL declared fixed (+srx_rtl_fixed)", n_waived_bug001))
    if (n_waived_bug001 > n_bad_parity_stops)
      `uvm_error("SRX_SSB_WAIVER", $sformatf("waived_bug001=%0d exceeds the %0d bad-parity stops seen", n_waived_bug001, n_bad_parity_stops))
    // Completion: at least one frame time per required frame was compared.
    if (n_checked < 64'(12 * cfg.min_done_frames))
      `uvm_error("SRX_SSB_NOCHECK", $sformatf("only %0d cycles compared, need >= %0d", n_checked, 12 * cfg.min_done_frames))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_SSB", $sformatf("checked=%0d parity_checked=%0d bad_parity_stops=%0d waived_bug001=%0d bug001_spec=%0d followed_cycles=%0d reset_cycles=%0d mismatches=%0d",
              n_checked, n_parity_checked, n_bad_parity_stops, n_waived_bug001, n_bug001_spec, n_followed,
              n_reset_cycles, n_mismatch), UVM_NONE)
  endfunction
endclass
