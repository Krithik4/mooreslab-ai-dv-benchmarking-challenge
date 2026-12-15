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
  // "line idles high") with reset low, for exactly that cycle.
  task run_phase(uvm_phase phase);
    // Defined values from time 0 (reset asserted, line idle high): a
    // clocking-block drive only takes effect at the first clock edge, which
    // would leave both pins undriven (X in a 4-state simulator) until then.
    vif.reset = 1'b1;
    vif.in    = 1'b1;
    vif.drv_cb.reset <= 1'b1;
    vif.drv_cb.in    <= 1'b1;
    inject_faults();
    forever begin
      @(negedge vif.clk);
      seq_item_port.try_next_item(req);
      @(vif.drv_cb);
      if (req == null) begin
        // An idle fill right after a reset cycle keeps reset high, so a
        // sequence that stalls inside a multi-cycle reset never ends it early.
        vif.drv_cb.reset <= last_rst;
        vif.drv_cb.in    <= 1'b1;
        n_idle_cycles++;
        // A sequence that stalls inside a frame gets a forced high bit in
        // the middle of it, which silently changes the frame it meant to send.
        // After a reset cycle the fill holds reset (above) and warns.
        if (last_rst) begin
          n_mid_frame_fills++;
          `uvm_warning("SRX_DRV_IDLE_FILL",
            "no item ready right after a reset cycle: reset held high (sequence stalled inside a reset)")
        end
        if (fpos inside {[1:stop_pos + 1]}) begin
          n_mid_frame_fills++;
          `uvm_error("SRX_DRV_IDLE_FILL",
            $sformatf("no item ready at bit %0d of a frame: the line was driven idle high (sequence stalled mid-frame), so the frame sent is not the one the sequence meant", fpos))
        end
        track(last_rst, 1'b1);
      end else begin
        vif.drv_cb.reset <= req.reset;
        vif.drv_cb.in    <= req.in;
        track(req.reset, req.in);
        seq_item_port.item_done();
      end
    end
  endtask

  // Hook for fault injection; the production driver injects nothing.
  // srx_fault_driver (below) overrides it, swapped in by factory override.
  virtual task inject_faults();
  endtask

  longint unsigned n_idle_cycles;   // cycles driven idle because no item was pending
  longint unsigned n_mid_frame_fills;   // of those, inside a frame (warned)
  // Position in the frame being driven, counted after each driven bit: 0
  // between frames, 1 after the start bit, 2..9 after data bits 0..7, 10
  // after the parity bit (DEC-1 frame; one more for the START slot under
  // +srx_rtl_frame, so the stop bit is then at 11). A high stop bit ends the
  // frame (back to 0); a low one is held as STOP_POS + 1 while the line stays
  // low (a missing stop bit), and the line rising ends it. A stall is
  // mid-frame from 1 to STOP_POS, and at STOP_POS + 1 (a fill would end the
  // hold). Only used for the mid-frame error.
  int unsigned fpos;
  int unsigned stop_pos = srx_rtl_frame() ? 11 : 10;   // fpos when the stop bit is next
  bit          last_in = 1'b1;
  bit          last_rst = 1'b1;   // the driver starts in reset (time 0)
  function void track(bit rst, bit in);
    last_in  = in;
    last_rst = rst;
    if (rst)                   fpos = 0;
    else if (fpos == 0)        fpos = in ? 0 : 1;
    else if (fpos < stop_pos)  fpos++;
    else                       fpos = in ? 0 : stop_pos + 1;   // stop bit, or a held-low stop
  endfunction

  // Starvation counter: cycles the sequence did not supply an item (the
  // line idled high). Back-to-back stimulus relies on this staying low
  // inside a sequence; reported so a timing change is visible. Expected
  // value: 4 per run, the cycles of the test's final 50 ns drain (after the
  // last item), so a larger count means a sequence stalled mid-stream.
  // Idle cycles drive the line high and keep reset as it was: low between
  // frames, high if the last driven cycle was a reset (warned,
  // SRX_DRV_IDLE_FILL, and counted in mid_frame).
  function void report_phase(uvm_phase phase);
    `uvm_info("SRX_DRV", $sformatf("idle_cycles_no_item=%0d mid_frame=%0d", n_idle_cycles, n_mid_frame_fills), UVM_LOW)
  endfunction
endclass

// Fault-injecting driver, used only to prove the stimulus-contract checker
// (srx_env_sva) fires: changes `in` once exactly at a rising edge, breaking
// the srx_if timing contract. Not part of any regression run: the base test
// installs it by factory override only under +srx_drv_fault_edge
// (scripts/mutate.py, check E1).
class srx_fault_driver extends srx_driver;
  `uvm_component_utils(srx_fault_driver)
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  task inject_faults();
    fork begin
      repeat (40) @(posedge vif.clk);
      vif.in = ~vif.in;
    end join_none
  endtask
endclass

class srx_monitor extends uvm_monitor;
  `uvm_component_utils(srx_monitor)
  virtual srx_if vif;
  uvm_analysis_port #(srx_cycle_item) ap;
  longint unsigned n_cycles;
  bit seen_reset;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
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
      // The inputs too: an X on in or reset would read as 0 in the 2-state
      // item and be checked as a real 0.
      if (seen_reset && $isunknown({vif.mon_cb.in, vif.mon_cb.reset}))
        `uvm_error("SRX_MON_X", $sformatf("cyc=%0d unknown input: in=%b reset=%b",
                                          t.cycle, vif.mon_cb.in, vif.mon_cb.reset))
      if (vif.mon_cb.reset === 1'b1) seen_reset = 1;
      ap.write(t);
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
