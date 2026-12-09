// Active agent for the serial line: sequencer, driver, passive monitor.

class srx_driver extends uvm_driver #(srx_bit_item);
  `uvm_component_utils(srx_driver)
  virtual srx_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    srx_cfg cfg;
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    vif = cfg.vif;
  endfunction

  // One item per clock cycle. The next item is fetched at the falling edge,
  // half a cycle after the previous one was taken, so a sequence that is
  // still sending always has it ready (back-to-back frames keep their exact
  // timing). With no item pending, the line returns to idle high (MAS §2.1,
  // "line idles high") for exactly that cycle, with reset low, or held high
  // if the last item was inside a reset run (SRX_DRV_IDLE_IN_RESET).
  task run_phase(uvm_phase phase);
    // Defined values from time 0 (reset asserted, line idle high): a
    // clocking-block drive only takes effect at the first clock edge, which
    // would leave both pins undriven (X in a 4-state simulator) until then.
    vif.reset = 1'b1;
    vif.in    = 1'b1;
    vif.drv_cb.reset <= 1'b1;
    vif.drv_cb.in    <= 1'b1;
    forever begin
      @(negedge vif.clk);
      seq_item_port.try_next_item(req);
      @(vif.drv_cb);
      if (req == null) begin
        // Inside a reset run (the last item drove reset), a stalled
        // sequence keeps reset asserted instead of releasing it for one
        // cycle, which would split one reset into two; warned and counted.
        if (last_reset) begin
          n_reset_holds++;
          `uvm_warning("SRX_DRV_IDLE_IN_RESET",
            "no item ready inside a reset run: reset held high for this cycle (sequence stalled mid-reset)")
        end
        vif.drv_cb.reset <= last_reset;
        vif.drv_cb.in    <= 1'b1;
        n_idle_cycles++;
        // A sequence that stalls inside a frame gets a forced high bit in
        // the middle of it, which silently changes the frame it meant to send.
        if (fpos inside {[1:10]}) begin
          n_mid_frame_fills++;
          `uvm_warning("SRX_DRV_IDLE_FILL",
            $sformatf("no item ready at bit %0d of a frame: the line was driven idle high (sequence stalled mid-frame)", fpos))
        end
        track(1'b0, 1'b1);
      end else begin
        vif.drv_cb.reset <= req.reset;
        vif.drv_cb.in    <= req.in;
        last_reset = req.reset;
        track(req.reset, req.in);
        seq_item_port.item_done();
      end
    end
  endtask

  longint unsigned n_idle_cycles;   // cycles driven idle because no item was pending
  longint unsigned n_mid_frame_fills;   // of those, inside a frame (warned)
  longint unsigned n_reset_holds;       // of those, inside a reset run (reset kept high, warned)
  bit              last_reset = 1'b0;   // reset level of the last item driven (none yet: low)
  // Position in the frame being driven: 0 between frames, 1 after the start
  // bit, ... 10 after the parity bit, 11 at the stop bit (stays 11 while
  // the stop bit is held low). Only used for the mid-frame warning.
  int unsigned fpos;
  function void track(bit rst, bit in);
    if (rst)            fpos = 0;
    else if (fpos == 0) fpos = in ? 0 : 1;
    else if (fpos < 11) fpos++;
    else                fpos = in ? 0 : 11;
  endfunction

  // Starvation counter: cycles the sequence did not supply an item (the
  // line idled high). Back-to-back stimulus relies on this staying low
  // inside a sequence; reported so a timing change is visible. Expected
  // value: 4 per run, the cycles of the test's final 50 ns drain (after the
  // last item), so a larger count means a sequence stalled mid-stream.
  // Idle cycles keep the reset level of the last item: a sequence sends a
  // multi-cycle reset as consecutive items; if it stalls inside one, the
  // reset is held (mid_reset= counts it) rather than split in two.
  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_DRV", $sformatf("idle_cycles_no_item=%0d mid_frame=%0d mid_reset=%0d", n_idle_cycles, n_mid_frame_fills, n_reset_holds), UVM_LOW)
  endfunction
endclass

// Monitor-side framer: rebuilds line-level transactions from the sampled
// pins (in, reset; done and out_byte only recorded). It frames the line as
// MAS §6 describes it (start bit, START slot, 8 data bits LSB first, parity,
// stop; after a stop error the line must return high before a new start bit
// counts). It never reads the reference model or a DUT internal, and it
// predicts nothing: done is recorded as seen, not expected. The scoreboard's
// model reads the same line on its own; srx_env compares their frame counts
// at the end of every test (SRX_COV_XCHECK).
class srx_line_framer extends uvm_object;
  `uvm_object_utils(srx_line_framer)
  srx_state_e   f_state;
  bit           f_valid;          // a reset has been seen
  bit           strict_wait_stop; // MAS §6: bad parity waits in WAIT_STOP; 0 only under +waive_SRX_BUG_001
  int unsigned  f_nbits;
  bit [7:0]     f_shreg;
  bit           f_par;            // XOR of data + parity bits (1 = odd = valid)
  bit           f_just_done;      // this cycle follows a valid stop bit
  int unsigned  idle_run, gap_before, wait_len;
  bit           start_slot;
  srx_outcome_e prev_outcome = OUT_NONE, last_outcome = OUT_NONE, wait_cause = OUT_NONE;
  bit [7:0]     frame_data;
  bit           pending_outcome;  // frame just ended: publish with next cycle's done
  srx_phase_e   reset_phase;
  int unsigned  reset_nbits;
  srx_outcome_e reset_wcause = OUT_NONE;
  int unsigned  reset_len;
  bit           in_reset;
  bit           reset_saw0, reset_saw1;
  srx_outcome_e after_hazard = OUT_NONE, last_after_hazard = OUT_NONE;
  // Frames as judged from the line (cross-checked by srx_env against the model).
  int unsigned  n_f_ended, n_f_valid, n_f_bad_parity;

  function new(string name = "srx_line_framer");
    super.new(name);
    strict_wait_stop = !$test$plusargs("waive_SRX_BUG_001");
  endfunction

  function srx_phase_e phase_of(bit in);
    case (f_state)
      S_IDLE:   return f_just_done ? P_DONE : P_IDLE;
      S_START:  return P_START;
      S_DATA:   return P_DATA;
      S_PARITY: return P_PARITY;
      S_STOP:   return in ? P_STOP_HIGH : P_STOP_LOW;
      default:  return P_WAIT;
    endcase
  endfunction

  function srx_line_item new_item(srx_line_kind_e k, longint unsigned cyc);
    srx_line_item e = srx_line_item::type_id::create("e");
    e.kind = k;
    e.cycle = cyc;
    e.outcome = OUT_NONE; e.prev = OUT_NONE; e.after_hazard = OUT_NONE;
    e.cause = OUT_NONE; e.wcause = OUT_NONE;
    return e;
  endfunction

  // One sampled cycle in; the line-level items it completes out.
  function void step(srx_cycle_item t, ref srx_line_item q[$]);
    srx_state_e s;
    bit was_just_done;
    // A frame that ended at the previous edge: done appears now.
    if (pending_outcome) begin
      srx_line_item e = new_item(LE_FRAME, t.cycle);
      e.data = frame_data; e.outcome = last_outcome; e.prev = prev_outcome;
      e.gap = gap_before; e.start_slot = start_slot; e.after_hazard = last_after_hazard;
      e.done = t.done; e.out_byte = t.out_byte;
      q.push_back(e);
      prev_outcome = last_outcome;
      pending_outcome = 0;
    end
    if (t.reset) begin
      if (!in_reset) begin
        reset_phase  = phase_of(t.in);
        reset_nbits  = f_nbits;
        reset_wcause = wait_cause;
        reset_len = 0;
        reset_saw0 = 0; reset_saw1 = 0;
      end
      if (t.in) reset_saw1 = 1; else reset_saw0 = 1;
      in_reset = 1;
      reset_len++;
      f_state = S_IDLE; f_just_done = 0;
      idle_run = 0; prev_outcome = OUT_NONE; after_hazard = OUT_NONE;
      return;
    end
    if (in_reset) begin
      if (f_valid) begin   // the power-on reset has no phase to report
        srx_line_item e = new_item(LE_RESET, t.cycle);
        e.phase = reset_phase; e.rst_len = reset_len; e.release_line = t.in;
        e.during = (reset_saw0 && reset_saw1) ? RL_TOGGLED : reset_saw1 ? RL_STEADY_HIGH : RL_STEADY_LOW;
        e.nbits = reset_nbits; e.wcause = reset_wcause;
        q.push_back(e);
      end
      f_valid = 1;
      in_reset = 0;
    end
    if (!f_valid) return;
    s = f_state;
    was_just_done = f_just_done;
    f_just_done = 0;
    case (s)
      S_IDLE: begin
        if (!t.in) begin
          gap_before = idle_run;
          f_state = S_START;
          after_hazard = OUT_NONE;
        end else idle_run++;
      end
      S_START: begin
        start_slot = t.in;
        f_nbits = 0; f_par = 0;
        f_state = S_DATA;
      end
      S_DATA: begin
        f_shreg = {t.in, f_shreg[7:1]};
        f_par ^= t.in;
        f_nbits++;
        if (f_nbits == 8) f_state = S_PARITY;
      end
      S_PARITY: begin
        f_par ^= t.in;
        f_state = S_STOP;
      end
      S_STOP: begin
        frame_data = f_shreg;
        last_after_hazard = after_hazard;
        if (f_par && t.in)       last_outcome = OUT_VALID;
        else if (!f_par && t.in) last_outcome = OUT_PARITY_ERR;
        else if (f_par)          last_outcome = OUT_STOP_ERR;
        else                     last_outcome = OUT_BOTH_ERR;
        pending_outcome = 1;
        idle_run = 0;
        n_f_ended++;
        n_f_valid      += (last_outcome == OUT_VALID);
        n_f_bad_parity += (last_outcome == OUT_PARITY_ERR);
        if (last_outcome == OUT_VALID) begin
          f_state = S_IDLE;
          f_just_done = 1;
        end else if (last_outcome == OUT_PARITY_ERR && !strict_wait_stop) begin
          f_state = S_IDLE;            // SRX-BUG-001 waived: the RTL's edge
        end else begin               // stop error, or bad parity (MAS §6, D7)
          f_state = S_WAIT_STOP;
          wait_cause = last_outcome;
          wait_len = 0;
        end
      end
      default: begin   // S_WAIT_STOP
        wait_len++;
        if (t.in) begin
          srx_line_item e = new_item(LE_WAIT, t.cycle);
          e.wait_len = wait_len; e.cause = wait_cause;
          q.push_back(e);
          f_state = S_IDLE;
          idle_run = 0;
        end
      end
    endcase
    // A start bit right after a bad-parity frame (the cycle after its stop
    // bit: the SRX-BUG-001 case), or in the first IDLE cycle after leaving
    // WAIT_STOP on a stop error. Under MAS §6 (no waiver) the framer waits in
    // WAIT_STOP at that cycle; under the waiver it is in IDLE; the line event
    // is the same.
    if ((s == S_IDLE && !t.in && gap_before == 0 && !was_just_done && prev_outcome == OUT_PARITY_ERR) ||
        (s == S_WAIT_STOP && !t.in && wait_len == 1 && wait_cause == OUT_PARITY_ERR)) begin
      srx_line_item e = new_item(LE_HAZARD, t.cycle);
      e.hazard = H_PARITY_ERR_THEN_START;
      q.push_back(e);
    end
    if (s == S_IDLE && !t.in && gap_before == 0 && !was_just_done &&
        (prev_outcome == OUT_STOP_ERR || prev_outcome == OUT_BOTH_ERR)) begin
      srx_line_item e = new_item(LE_HAZARD, t.cycle);
      e.hazard = (prev_outcome == OUT_STOP_ERR) ? H_STOP_ERR_THEN_START : H_BOTH_ERR_THEN_START;
      q.push_back(e);
      after_hazard = prev_outcome;
    end
  endfunction
endclass

class srx_monitor extends uvm_monitor;
  `uvm_component_utils(srx_monitor)
  virtual srx_if vif;
  uvm_analysis_port #(srx_cycle_item) ap;       // every cycle (scoreboard)
  uvm_analysis_port #(srx_line_item)  line_ap;  // frames, waits, resets, hazards (coverage)
  srx_line_framer framer;
  longint unsigned n_cycles;
  bit seen_reset;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap      = new("ap", this);
    line_ap = new("line_ap", this);
    framer  = srx_line_framer::type_id::create("framer");
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_MON", $sformatf("cycles_sampled=%0d", n_cycles), UVM_LOW)
  endfunction

  function void build_phase(uvm_phase phase);
    srx_cfg cfg;
    if (!uvm_config_db#(srx_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("SRX_CFG", "no srx_cfg")
    vif = cfg.vif;
  endfunction

  // Passive: reads pins only, one item per rising edge.
  task run_phase(uvm_phase phase);
    forever begin
      srx_cycle_item t;
      @(vif.mon_cb);
      t = srx_cycle_item::type_id::create("t");
      t.cycle    = n_cycles++;
      t.reset    = vif.mon_cb.reset;
      t.in       = vif.mon_cb.in;
      t.done     = vif.mon_cb.done;
      t.out_byte = vif.mon_cb.out_byte;
      // 4-state simulators: an unknown output after reset is an error (the
      // item fields are 2-state, so X would otherwise read as 0). Always 0
      // under the 2-state Verilator flow (toolchain.md).
      if (seen_reset && !vif.mon_cb.reset && $isunknown({vif.mon_cb.done, vif.mon_cb.out_byte}))
        `uvm_error("SRX_MON_X", $sformatf("cyc=%0d unknown output: done=%b out_byte=%b",
                                          t.cycle, vif.mon_cb.done, vif.mon_cb.out_byte))
      if (vif.mon_cb.reset === 1'b1) seen_reset = 1;
      ap.write(t);
      begin
        srx_line_item q[$];
        framer.step(t, q);
        foreach (q[i]) line_ap.write(q[i]);
      end
    end
  endtask
endclass

class srx_agent extends uvm_agent;
  `uvm_component_utils(srx_agent)
  uvm_sequencer #(srx_bit_item) sqr;
  srx_driver  drv;
  srx_monitor mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Active (default): sequencer, driver and monitor. Passive (uvm_config_db
  // "is_active" = UVM_PASSIVE, e.g. when the receiver sits behind a real
  // transmitter at system level): the monitor only, so the scoreboard and
  // coverage still work on someone else's stimulus. In passive mode nothing
  // here drives `in` or `reset`: an external driver must drive both from
  // time 0 (and apply a reset first), or the scoreboard never starts
  // checking (it waits for the first reset) and the run ends with too few
  // checked frames.
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    mon = srx_monitor::type_id::create("mon", this);
    if (get_is_active() == UVM_ACTIVE) begin
      sqr = uvm_sequencer#(srx_bit_item)::type_id::create("sqr", this);
      drv = srx_driver::type_id::create("drv", this);
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    if (get_is_active() == UVM_ACTIVE)
      drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass
