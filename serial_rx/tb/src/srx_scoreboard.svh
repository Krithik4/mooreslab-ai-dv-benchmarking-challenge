// Scoreboard: every cycle, done must equal the model's prediction, and on a
// done cycle out_byte must equal the received byte (SRX-REQ-002..011).
// out_byte outside done cycles (D2, FD-4): the MAS draws it as don't-care
// there (§17 hatching, §5.2 "after successful reception"), but §7.1 says it is
// "latched when STOP bit is verified". The scoreboard counts every cycle in
// which out_byte moves away from the last byte delivered with done
// (out_byte_moves=, reported in every run). With +srx_strict_out_byte the
// §7.1 reading is enforced: each such move is an SRX_SB_OUT_BYTE error.
//
// Known-defect handling (SRX-BUG-001, docs/bugs.md, decision D7). The model
// is the spec FSM and is never altered by the waiver. The defect's signature
// is: the model just took STOP -> WAIT_STOP on a bad-parity frame with a good
// stop bit (MAS §6), and the very next line bit is a start bit, which the
// spec's WAIT_STOP ignores but the RTL (already in IDLE) accepts.
//
// With +waive_SRX_BUG_001 the waiver is self-retiring: at the signature the
// scoreboard starts a second model, `alt`, that follows the RTL's behavior
// (IDLE before that bit, and again at every later signature on its own
// path, as the RTL does), and steps both. Both models are stepped from the
// line only; nothing is ever copied into the spec model. From then on each
// cycle is checked against both hypotheses:
//   - only `alt` matches the pins: the DUT showed the defect. Counted as
//     waived (SRX_WAIVED_BUG_001, waived_bug001=). The DUT is now at another
//     frame position than MAS §6, so it must match `alt` (alt_followed, cycles
//     counted in followed_cycles=) until the spec model, still stepping on its
//     own, starts the same frame (or a reset). A further signature on that
//     path is a further waived use.
//   - only the spec model matches: the DUT followed MAS §6 here, so the
//     waiver was not needed (SRX_BUG001_NOT_SEEN, bug001_spec=). Once the RTL
//     is fixed this count replaces waived_bug001, which then stays 0.
//   - both match until the two models start the same frame (or a reset):
//     the outputs could not tell them apart (bug001_undecided=). Ending
//     earlier, at the same FSM state, is not enough: both can wait in
//     WAIT_STOP with different rejected bits in their shift registers.
//   - neither matches: SRX_SB_MISMATCH against the spec model.
// Without the plusarg the spec model alone is used and any divergence fails.
// +srx_rtl_fixed (used by the fix check on the corrected RTL): any waived
// cycle is an error (SRX_SB_WAIVER), so the waiver provably goes unused once
// the RTL follows MAS §6.
//
// Latency (FD-2, FD-5): the §6 FSM gives done 12 cycles after the start bit
// (a_latency). MAS §5.4, §9.2, §12.1 and §12.2 state 10. With
// +srx_strict_latency the spec-literal 10 is enforced: every done whose
// frame's start bit was not exactly 10 cycles earlier is an SRX_SB_LATENCY
// error. The regression runs it as a tracked expected failure, so the
// spec-literal reading stays visible until the spec owner rules.
class srx_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(srx_scoreboard)

  uvm_analysis_imp #(srx_cycle_item, srx_scoreboard) imp;
  srx_cfg       cfg;
  srx_ref_model model;           // MAS §6 FSM
  srx_ref_model alt;             // RTL-behavior hypothesis after the signature
  bit           alt_active;
  bit           alt_followed;    // the DUT showed the defect: checked against alt until both models start the same frame
  bit           checking;        // set once the first reset has been processed
  bit           waive_bug001;
  bit           bug001_window;   // the previous edge was a bad-parity STOP (spec model)
  bit           alt_window;      // the same, on the alt model's path

  bit [7:0]     rx_bytes[$];     // every byte received (done cycles), in order
  bit           strict_out_byte; // +srx_strict_out_byte: out_byte must hold between dones (§7.1)
  bit           strict_latency;  // +srx_strict_latency: done exactly 10 cycles after the start bit (§5.4)
  bit           rtl_fixed;       // +srx_rtl_fixed: a waived cycle is an error
  longint unsigned start_cycle;  // cycle of the current frame's start bit (spec model)
  bit [7:0]     last_byte;       // byte delivered with the last done
  bit           have_byte;

  longint unsigned n_checked, n_done, n_mismatch, n_resets, n_bad_parity_stops;
  longint unsigned n_bug001_windows, n_waived_bug001, n_bug001_spec, n_bug001_undecided, n_followed;
  longint unsigned n_out_byte_moves;
  longint unsigned n_ob_checked, n_ob_held, n_ob_shreg;   // out_byte between dones (D2)
  // After a rejected frame (STOP with stop bit 0 or bad parity) the shift
  // register holds that frame's 8 bits; §8.3/§13.3 "discarded" means not
  // delivered, and the MAS says nothing clears the register. Until the next
  // start bit, out_byte must be the delivered byte (§7.1) or those 8 bits.
  bit              rej_valid;
  bit [7:0]        rej_shreg;
  bit              alt_rej_valid;  // the same for the RTL-path model (alt)
  bit [7:0]        alt_rej_shreg;
  longint unsigned n_ob_rejected;
  longint unsigned n_ob_alt_blind;   // undecided SRX-BUG-001 cycles where the RTL-path model defines no bits

  // Bits of out_byte the shift-register reading defines: the top fbits.
  function bit shreg_match(srx_ref_model m, bit [7:0] ob);
    bit [7:0] mask = m.fbits == 0 ? 8'h00 : 8'hFF << (8 - m.fbits);
    return ((ob ^ m.shreg) & mask) == 0;
  endfunction
  bit [7:0]        delivered;    // byte delivered with the last done (§7.1 reading)
  longint unsigned n_done_period_min;   // done exactly 12 cycles after the previous one
  longint unsigned last_done_cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    model = srx_ref_model::type_id::create("model");
    alt   = srx_ref_model::type_id::create("alt");
    waive_bug001 = $test$plusargs("waive_SRX_BUG_001");
    strict_out_byte = $test$plusargs("srx_strict_out_byte");
    strict_latency  = $test$plusargs("srx_strict_latency");
    rtl_fixed       = $test$plusargs("srx_rtl_fixed");
    model.strict_start = $test$plusargs("srx_strict_start");   // FD-6 alternative (srx_ref_model)
    alt.strict_start   = model.strict_start;
    if (waive_bug001)
      `uvm_warning("SRX_WAIVER", "known-defect waiver SRX-BUG-001 active at the compare (docs/bugs.md)")
  endfunction

  // The model of the path the DUT is on: MAS §6, or alt after a waived divergence.
  function srx_ref_model path();
    return alt_followed ? alt : model;
  endfunction

  function bit outputs_match(srx_ref_model m, srx_cycle_item t);
    return t.done == m.exp_done && (!t.done || t.out_byte == m.exp_byte);
  endfunction

  function void write(srx_cycle_item t);
    // 1) Outputs seen at this edge were produced by the previous edge.
    if (checking) begin
      bit spec_ok = outputs_match(path(), t);
      n_checked++;
      if (alt_followed) n_followed++;
      else if (alt_active) begin
        bit alt_ok = outputs_match(alt, t);
        if (alt_ok && !spec_ok) begin
          n_waived_bug001++;
          `uvm_warning("SRX_WAIVED_BUG_001",
            $sformatf("%s | DUT accepted the start bit right after a bad-parity frame (MAS §6 holds WAIT_STOP): SRX-BUG-001, waived",
                      t.convert2string()))
          alt_followed = 1;
          spec_ok = 1;
        end else if (spec_ok && !alt_ok) begin
          n_bug001_spec++;
          `uvm_info("SRX_BUG001_NOT_SEEN",
            $sformatf("cyc=%0d DUT followed MAS §6 after a bad-parity frame: SRX-BUG-001 not shown, waiver not needed here",
                      t.cycle), UVM_LOW)
          alt_active = 0;
        end else if (!spec_ok && !alt_ok) begin
          alt_active = 0;
        end
      end
      if (!spec_ok) begin
        n_mismatch++;
        `uvm_error("SRX_SB_MISMATCH",
          $sformatf("%s | expected done=%0b out_byte=%02h (model state %s)",
                    t.convert2string(), path().exp_done, path().exp_byte, path().state.name()))
      end
      // D2: out_byte between done pulses, predicted from the spec on every
      // cycle once defined. The MAS gives two readings: §7.1 "out_byte
      // latched when STOP bit is verified" (it holds the delivered byte) and
      // §4/§4.2, whose block diagram drives out_byte from the shift register
      // that "forms the 8-bit output byte" (it shows the shift register, fed
      // LSB first during DATA, §7.1). Under the shift-register reading only
      // the bits shifted in the current frame are defined: the MAS does not
      // say whether the register is cleared at a start bit or at reset, so
      // the top fbits bits are compared and the rest are free. After a
      // rejected frame ("data is discarded", §8.3: not delivered) the
      // register still holds that frame's 8 bits until the next start bit,
      // so out_byte must be the delivered byte or those bits (rej_shreg);
      // after a reset with no byte delivered yet nothing is defined until
      // the next frame shifts. Either reading
      // is accepted by default; any other value is an error. Checked whenever
      // at least one bit of the current frame was shifted (fbits > 0), and in
      // the rejected-frame window once a byte was delivered. Under
      // the SRX-BUG-001 waiver the RTL-path model is accepted too.
      if (!t.done && !t.reset) begin
        srx_ref_model p = path();
        // A model with no bits shifted defines no shift-register value, so it
        // matches nothing (fbits == 0 is "skip", never "match").
        bit sr_ok   = p.fbits != 0 && shreg_match(p, t.out_byte);
        bit held_ok = have_byte && t.out_byte == delivered;
        // Rejected-frame window (model in WAIT_STOP or IDLE, nothing shifted
        // since): out_byte must be the delivered byte or the rejected frame's
        // 8 bits (rej_shreg), and nothing else.
        // Each model has its own rejected-frame register (rej_* for MAS §6,
        // alt_rej_* for the RTL-path model).
        bit p_rej_valid = alt_followed ? alt_rej_valid : rej_valid;
        bit [7:0] p_rej_shreg = alt_followed ? alt_rej_shreg : rej_shreg;
        bit rej_win = p_rej_valid && p.fbits == 0 && p.state inside {S_WAIT_STOP, S_IDLE};
        // Undecided SRX-BUG-001 window (alt_active, not yet followed): the
        // RTL-path model's prediction is accepted too, but only a value it
        // defines: its shifted bits, or its own rejected frame's 8 bits. While
        // it defines none (its frame has just started: START, or DATA before
        // the first shift) the two hypotheses cannot both be tested, so the
        // cycle is not counted as checked (alt_blind=).
        bit undecided = alt_active && !alt_followed;
        bit alt_rej_win = undecided && alt_rej_valid && alt.fbits == 0 && alt.state inside {S_WAIT_STOP, S_IDLE};
        bit alt_blind = undecided && alt.fbits == 0 && !alt_rej_win;
        if (undecided && alt.fbits != 0 && shreg_match(alt, t.out_byte)) sr_ok = 1;
        if (alt_rej_win && t.out_byte == alt_rej_shreg) sr_ok = 1;
        if (rej_win && t.out_byte == p_rej_shreg) sr_ok = 1;
        if (alt_blind && !held_ok && !sr_ok) n_ob_alt_blind++;
        else if (p.fbits != 0 || (rej_win && have_byte)) begin
          n_ob_checked++;
          if (rej_win) n_ob_rejected++;
          if (held_ok) n_ob_held++;
          else if (sr_ok) n_ob_shreg++;
          else begin
            n_mismatch++;
            `uvm_error("SRX_SB_OUT_BYTE_VALUE",
              $sformatf("%s | out_byte is neither the byte delivered with the last done (%s, MAS §7.1) nor the shift register (top %0d bits of %02h, MAS §4.2/§7.1; model state %s%s%s)",
                        t.convert2string(), have_byte ? $sformatf("%02h", delivered) : "none since reset",
                        p.fbits, p.shreg, p.state.name(),
                        alt_active ? $sformatf(", RTL-path model %s fbits=%0d shreg=%02h", alt.state.name(), alt.fbits, alt.shreg) : "",
                        rej_win ? $sformatf("; rejected-frame window, rejected bits %02h", p_rej_shreg) : ""))
          end
        end
      end
      if (t.done) begin
        // The predicted byte, not the DUT's: a wrong done byte is reported
        // once above and cannot become the reference for the held check.
        // (After a waived SRX-BUG-001 cycle: the followed path's byte.)
        delivered = path().exp_byte;
        if (n_done != 0 && t.cycle - last_done_cycle == 12) n_done_period_min++;
        if (strict_latency && t.cycle - start_cycle != 10)
          `uvm_error("SRX_SB_LATENCY",
            $sformatf("%s | done %0d cycles after the start bit; MAS §5.4/§9.2/§12.2 state 10 (+srx_strict_latency, FD-2)",
                      t.convert2string(), t.cycle - start_cycle))
        last_done_cycle = t.cycle;
        n_done++;
        rx_bytes.push_back(t.out_byte);
        last_byte = t.out_byte;
        have_byte = 1;
      end else if (have_byte && !t.reset && t.out_byte != last_byte) begin
        // D2/FD-4 characterization: out_byte left the delivered byte.
        n_out_byte_moves++;
        if (strict_out_byte)
          `uvm_error("SRX_SB_OUT_BYTE",
            $sformatf("%s | out_byte left %02h, the byte delivered with the last done (MAS §7.1 'latched', +srx_strict_out_byte)",
                      t.convert2string(), last_byte))
        last_byte = t.out_byte;
      end
    end
    // 2) SRX-BUG-001 signature, before the models take this bit.
    if (alt_active && alt_window && !t.reset && !t.in && alt.state == S_WAIT_STOP) begin
      alt.state = S_IDLE;
      if (alt_followed) begin
        n_bug001_windows++;
        n_waived_bug001++;
        `uvm_warning("SRX_WAIVED_BUG_001",
          $sformatf("%s | start bit right after another bad-parity frame on the followed path: SRX-BUG-001, waived",
                    t.convert2string()))
      end
    end
    if (!alt_followed && bug001_window && !t.reset && !t.in && model.state == S_WAIT_STOP) begin
      n_bug001_windows++;
      if (waive_bug001 && !alt_active) begin
        alt.copy_state(model);
        alt.state = S_IDLE;
        // The RTL path left the bad-parity frame for IDLE: its register still
        // holds that frame's bits, as on the spec path.
        alt_rej_valid = rej_valid;
        alt_rej_shreg = rej_shreg;
        alt_active = 1;
        alt_window = 0;
      end
    end
    // 3) Advance the models with the inputs the DUT samples at this edge.
    begin
      srx_ref_model p = path();
      bit was_stop = !t.reset && model.state == S_STOP;
      bit alt_was_stop = !t.reset && alt.state == S_STOP;
      if (!t.reset && p.state == S_IDLE && !t.in) start_cycle = t.cycle;
      model.step(t.reset, t.in);
      if (alt_active) alt.step(t.reset, t.in);
      // Rejected-frame register of each model: set when STOP goes to
      // WAIT_STOP, cleared when the next frame starts or at reset.
      if (t.reset || model.state inside {S_START, S_DATA}) rej_valid = 0;
      if (was_stop && model.state == S_WAIT_STOP) begin rej_valid = 1; rej_shreg = model.shreg; end
      if (alt_active) begin
        if (t.reset || alt.state inside {S_START, S_DATA}) alt_rej_valid = 0;
        if (alt_was_stop && alt.state == S_WAIT_STOP) begin alt_rej_valid = 1; alt_rej_shreg = alt.shreg; end
      end
      n_bad_parity_stops += p.bad_parity_stop;
    end
    bug001_window = model.bad_parity_stop;
    if (alt_active) begin
      alt_window = alt.bad_parity_stop;
      // The second hypothesis ends where both models start the same frame
      // (or at a reset): before that, even in the same FSM state (both in
      // WAIT_STOP, say), their shift registers can hold different rejected
      // bits, and the D2 out_byte check needs both.
      if (t.reset || (model.same_state(alt) && model.state == S_START)) begin
        if (!alt_followed) n_bug001_undecided++;
        alt_active = 0;
        alt_followed = 0;
      end
    end
    if (t.reset) begin
      // A reset ends the delivered byte's lifetime (the receiver restarts,
      // §10.3), so the next out_byte value is not counted as a move.
      have_byte = 0;
      n_resets++;
      checking = 1;
    end
  endfunction

  function void check_phase(uvm_phase phase);
    // End of test: the stimulus must have drained. A frame still in START,
    // DATA, PARITY or STOP was cut off, so its outcome was never checked.
    if (path().state inside {S_START, S_DATA, S_PARITY, S_STOP})
      `uvm_error("SRX_SB_DRAIN", $sformatf("test ended with a frame in flight (model state %s)", path().state.name()))
    // An SRX-BUG-001 window still open at the end could not be decided.
    if (alt_active && !alt_followed) n_bug001_undecided++;
    alt_active = 0;
    // Waiver budget: a waived cycle needs a signature seen on the line.
    if (rtl_fixed && n_waived_bug001 != 0)
      `uvm_error("SRX_SB_WAIVER", $sformatf("waived_bug001=%0d on an RTL declared fixed (+srx_rtl_fixed): the waiver hid a divergence",
                                            n_waived_bug001))
    if (n_waived_bug001 > n_bug001_windows)
      `uvm_error("SRX_SB_WAIVER", $sformatf("waived_bug001=%0d exceeds the %0d SRX-BUG-001 signatures seen",
                                            n_waived_bug001, n_bug001_windows))
    if (n_done < 64'(cfg.min_done_frames))
      `uvm_error("SRX_SB_NOCHECK",
        $sformatf("only %0d frames received, need >= %0d", n_done, cfg.min_done_frames))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_SB", $sformatf("checked=%0d done=%0d resets=%0d bad_parity_stops=%0d bug001_windows=%0d waived_bug001=%0d bug001_spec=%0d bug001_undecided=%0d followed_cycles=%0d out_byte_moves=%0d out_byte_checked=%0d (held=%0d shreg=%0d rejected_window=%0d) out_byte_alt_blind=%0d done_period_min=%0d mismatches=%0d",
              n_checked, n_done, n_resets, n_bad_parity_stops, n_bug001_windows, n_waived_bug001,
              n_bug001_spec, n_bug001_undecided, n_followed, n_out_byte_moves, n_ob_checked, n_ob_held, n_ob_shreg, n_ob_rejected,
              n_ob_alt_blind, n_done_period_min, n_mismatch), UVM_NONE)
  endfunction
endclass
