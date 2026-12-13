// State scoreboard: every cycle, compares the DUT's debug-visible state
// (MAS §14.1: pointer_r, credit_r[], prio_reg[], from wrr_state_agent) with
// the state of its own reference model, which it advances from the pins
// (wrr_agent's monitor). The pin scoreboard (wrr_scoreboard) sees a wrong
// credit, pointer or weight only when it changes a grant; this one sees it at
// the edge where it is written, and names the register (ARB-REQ-004, 005,
// 006, 007, 009, 012, 013; MAS §6.1-§6.3, §10.3).
//
// The model is a second wrr_ref_model instance (written from the MAS, never
// reading DUT state). For each cycle k the pin item gives the inputs the DUT
// acts on at edge k and the state item the state it holds before edge k:
// the model's state is compared first, then stepped with the inputs of k (or
// reset, if rst is high at k). Items are paired by their cycle number
// (both monitors count rising edges from time 0); a pair that does not match
// is a WRR_SSB_SYNC error. Nothing is compared before the first reset (the
// state is unknown) and compares use !==, so an X or Z is a mismatch.
//
// Cycles with rst high: as in wrr_scoreboard (which compares no outputs
// then), the state is not compared in a cycle whose edge samples rst high;
// the model is reset at that edge and the compare resumes at the next one,
// where the DUT must hold the reset values (MAS §10.3). Under the MAS's
// synchronous reset the DUT would still hold its old state in such a cycle;
// this DUT already shows the reset values there, because its reset is
// asynchronous (ARB-BUG-001, docs/bugs.md). Each such cycle is counted and
// printed in the summary (early_reset=), not hidden. A reset pulse between
// two edges (rst low at both) is compared like any other cycle, and fails
// here as WRR_SSB_MISMATCH (wrr_reset_glitch_test).
`uvm_analysis_imp_decl(_pins)
`uvm_analysis_imp_decl(_state)

class wrr_state_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(wrr_state_scoreboard)

  uvm_analysis_imp_pins  #(wrr_cycle_item, wrr_state_scoreboard) pins_imp;
  uvm_analysis_imp_state #(wrr_state_item, wrr_state_scoreboard) state_imp;
  wrr_cfg       cfg;
  wrr_ref_model model;
  wrr_cycle_item pin_q[$];
  wrr_state_item state_q[$];

  longint unsigned n_checked, n_mismatch, n_ptr_bad, n_credit_bad, n_prio_bad;
  longint unsigned n_rst_cycles, n_early_reset;   // rst-high cycles; of those, state already at reset values
  localparam int unsigned MAX_REPORTED = 10;
  string first_mismatch;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    pins_imp  = new("pins_imp", this);
    state_imp = new("state_imp", this);
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(wrr_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("WRR_CFG", "no wrr_cfg")
    model = wrr_ref_model::type_id::create("state_model");
  endfunction

  function void write_pins(wrr_cycle_item t);
    pin_q.push_back(t);
    drain();
  endfunction

  function void write_state(wrr_state_item s);
    state_q.push_back(s);
    drain();
  endfunction

  local function void drain();
    while (pin_q.size() != 0 && state_q.size() != 0) begin
      wrr_cycle_item t = pin_q.pop_front();
      wrr_state_item s = state_q.pop_front();
      if (t.cycle != s.cycle) begin
        `uvm_error("WRR_SSB_SYNC", $sformatf("pin item of cycle %0d paired with state item of cycle %0d",
                                             t.cycle, s.cycle))
        continue;
      end
      check_cycle(t, s);
    end
  endfunction

  local function void mismatch(string what, wrr_state_item s);
    n_mismatch++;
    if (n_mismatch == 1) first_mismatch = $sformatf("cyc=%0d %s", s.cycle, what);
    if (n_mismatch <= MAX_REPORTED)
      `uvm_error("WRR_SSB_MISMATCH", $sformatf("cyc=%0d %s", s.cycle, what))
  endfunction

  // The state equals the reset values (pointer 0, credits 1, weights 0) while
  // the model, before the reset edge, holds something else.
  local function bit early_reset(wrr_state_item s);
    bit at_reset = (s.pointer === '0), model_at_reset = (model.ptr == 0);
    for (int i = 0; i < N; i++) begin
      if (s.credit[i] !== CREDIT_W'(1) || s.prio[i] !== '0) at_reset = 0;
      if (model.credit[i] != 1 || model.prio[i] != 0) model_at_reset = 0;
    end
    return at_reset && !model_at_reset;
  endfunction

  local function void check_cycle(wrr_cycle_item t, wrr_state_item s);
    if (t.rst) begin
      if (model.valid) begin
        n_rst_cycles++;
        if (early_reset(s)) n_early_reset++;
      end
      model.reset();
      return;
    end
    if (model.valid) begin
      bit bad = 0;
      n_checked++;
      if (s.pointer !== ID_BITS'(model.ptr)) begin
        mismatch($sformatf("pointer_r=%0d expected %0d", s.pointer, model.ptr), s);
        n_ptr_bad++;
        bad = 1;
      end
      for (int i = 0; i < N; i++) begin
        if (s.credit[i] !== CREDIT_W'(model.credit[i])) begin
          mismatch($sformatf("credit_r[%0d]=%0d expected %0d", i, s.credit[i], model.credit[i]), s);
          n_credit_bad++;
          bad = 1;
        end
        if (s.prio[i] !== PRIORITY_W'(model.prio[i])) begin
          mismatch($sformatf("prio_reg[%0d]=%0d expected %0d", i, s.prio[i], model.prio[i]), s);
          n_prio_bad++;
          bad = 1;
        end
      end
      // After a divergence the model and the DUT no longer share state; the
      // model is kept on its own path (as in wrr_scoreboard), so every later
      // difference is counted against the spec, not against the DUT's past.
      if (bad && n_mismatch <= MAX_REPORTED)
        `uvm_info("WRR_SSB", $sformatf("inputs of that cycle: %s", t.convert2string()), UVM_NONE)
    end
    if (model.valid) model.step(t.req, t.ack, t.prio_upt, 32'(t.prio_id), 32'(t.prio));
  endfunction

  function void check_phase(uvm_phase phase);
    if (n_checked < 64'(cfg.min_checked_cycles))
      `uvm_error("WRR_SSB_NOCHECK",
        $sformatf("only %0d cycles of state compared, need >= %0d", n_checked, cfg.min_checked_cycles))
    // The run ends on an edge; at most one item of either kind can be unpaired.
    if (pin_q.size() > 1 || state_q.size() > 1)
      `uvm_error("WRR_SSB_SYNC", $sformatf("%0d pin and %0d state items left unpaired", pin_q.size(), state_q.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("WRR_SSB", $sformatf("checked=%0d mismatches=%0d (pointer %0d, credit %0d, prio %0d) rst_cycles=%0d early_reset=%0d",
              n_checked, n_mismatch, n_ptr_bad, n_credit_bad, n_prio_bad, n_rst_cycles, n_early_reset), UVM_NONE)
    if (n_mismatch > MAX_REPORTED)
      `uvm_error("WRR_SSB_MISMATCH", $sformatf("%0d further mismatches not printed (first: %s)",
                 n_mismatch - MAX_REPORTED, first_mismatch))
  endfunction
endclass
