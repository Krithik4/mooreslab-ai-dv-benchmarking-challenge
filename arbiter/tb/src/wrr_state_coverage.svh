// White-box functional coverage of the debug-visible state (MAS §14.1): the
// round-robin pointer, every credit counter and every weight register, as
// the passive state agent publishes them each edge (wrr_state_if,
// wrr_state_agent). The pin-level collectors see only the ports; this one
// shows which register movements the design itself went through.
//
// Every value sampled here is read from the DUT; there is no model and no
// expected value. The one illegal bin is a register value the MAS rules out
// whatever the inputs: a credit refilled above the largest quota, 2**PRIORITY_W
// (MAS §6.2, §15: a refill is prio + 1, and prio < 2**PRIORITY_W); it mirrors
// a_refill and the state scoreboard. Whether any other movement was right
// is the state scoreboard's (wrr_state_scoreboard) and the tier-2
// assertions' (wrr_select_sva, wrr_credit_sva, wrr_prio_sva) verdict. In
// particular the weight a refill used is read here from the credit the
// register took (credit = weight + 1), not reconstructed from the pins.
//
// Sampling: a movement is the change between two consecutive edges where
// neither sampled rst (reset values are wrr_reset_sva's and cg_reset's), from
// the first reset edge on, so power-up values (random in `make xinit`) are
// never sampled.
//
// Covergroups (closure targets in docs/testplan.md, "Coverage closure"):
//   cg_s_pointer  pointer position; how it moved: by one, by several,      ARB-REQ-003/004/005/006
//                 past N-1 back to the start (wrap); held
//   cg_s_credit   each credit change: a consume to 0 or above 0, a rise    ARB-REQ-007/008/011
//                 from 0 or over a leftover credit (refill), and the
//                 level a rise reached (weight 0, middle, the maximum)
//   cg_s_prio     each weight register change: new value class, up or     ARB-REQ-009/010
//                 down, and whether the same register had already changed
//                 since the last refill (a rewrite before the refill)
// Prints "FCOV <path>.<cg> samples=<n> pct=<p>" per covergroup once per run
// (report_phase, or pre_abort on an early end).
class wrr_state_coverage extends uvm_subscriber #(wrr_state_item);
  `uvm_component_utils(wrr_state_coverage)

  bit                    seen_reset;
  bit                    have_prev;
  logic [ID_BITS-1:0]    prev_pointer;
  logic [CREDIT_W-1:0]   prev_credit[N];
  logic [PRIORITY_W-1:0] prev_prio[N];
  bit                    written_since_refill[N];
  int unsigned           n_pointer, n_credit, n_prio;
  bit                    dumped;

  // ARB-REQ-003..006 (MAS §6.3, §8.1): the pointer register. Position; the
  // forward distance of a move (one: the winner was the requestor at the
  // pointer; several: a skip over requestors without request or credit);
  // a move that passes N-1 and starts again from 0; and a hold (a stall, a
  // refill or no request, D3/D5).
  covergroup cg_s_pointer with function sample(int unsigned s_ptr, int unsigned s_dist, bit s_wrap);
    cp_s_ptr : coverpoint s_ptr {
      bins zero   = {0};
      bins middle = {[1:N-2]};
      bins last   = {N-1};
    }
    cp_s_ptr_dist : coverpoint s_dist {
      bins hold    = {0};
      bins one     = {1};
      bins several = {[2:N-1]};
    }
    cp_s_ptr_wrap : coverpoint s_wrap iff (s_dist != 0) {
      bins forward = {0};
      bins wrap    = {1};
    }
    // A move, by its length, with and without passing N-1: a wrap by one
    // (winner N-1) and a wrap over a skip (a winner after the end of the scan).
    cp_s_move : coverpoint s_dist iff (s_dist != 0) {
      bins one     = {1};
      bins several = {[2:N-1]};
    }
    x_s_move_wrap : cross cp_s_move, cp_s_ptr_wrap;
  endgroup

  // ARB-REQ-007/008/011 (MAS §6.2, §7.1): a credit counter that changed.
  // kind: consumed to 0, consumed and still above 0, risen from 0 (refill of
  // a used-up credit), risen over a leftover credit (a refill replaces it).
  // level: the value a rise reached, i.e. the weight in force + 1, by weight
  // class (0, middle, the largest).
  covergroup cg_s_credit with function sample(int unsigned s_kind, int unsigned s_level, bit s_rise);
    cp_s_credit_kind : coverpoint s_kind {
      bins consume_to_zero  = {0};
      bins consume_above    = {1};
      bins rise_from_zero   = {2};
      bins rise_over_credit = {3};
    }
    cp_s_refill_level : coverpoint s_level iff (s_rise) {
      bins weight_zero = {1};
      bins weight_mid  = {[2:MAX_PRIO]};
      bins weight_max  = {MAX_PRIO + 1};
      // Above the largest quota: no weight gives it (MAS §6.2, §15).
      illegal_bins over_quota = {[MAX_PRIO + 2:$]};
    }
  endgroup

  // ARB-REQ-009/010 (MAS §6.1, §7.1, §14.2): a weight register that changed.
  // New value class, direction, and whether it had already changed since the
  // last refill (D4: only the value in force at the refill counts, so a
  // rewrite before it must leave no trace).
  covergroup cg_s_prio with function sample(int unsigned s_new, bit s_up, bit s_rewrite);
    cp_s_prio_new : coverpoint s_new {
      bins zero = {0};
      bins mid  = {[1:MAX_PRIO-1]};
      bins max  = {MAX_PRIO};
    }
    cp_s_prio_dir : coverpoint s_up {
      bins down = {0};
      bins up   = {1};
    }
    cp_s_prio_rewrite : coverpoint s_rewrite {
      bins first_write   = {0};
      bins rewrite_before_refill = {1};
    }
    // Each new weight class written first and as a rewrite before the refill.
    x_s_prio_rewrite : cross cp_s_prio_new, cp_s_prio_rewrite;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_s_pointer = new();
    cg_s_credit  = new();
    cg_s_prio    = new();
  endfunction

  function void write(wrr_state_item t);
    bit refilled = 0;
    if (!seen_reset && t.rst !== 1'b1) return;   // power-up values are not sampled
    seen_reset = 1;
    if (t.rst === 1'b1 || $isunknown(t.pointer)) begin
      have_prev = 0;                               // reset edges and the edge after them
      foreach (written_since_refill[i]) written_since_refill[i] = 0;
      return;
    end
    if (have_prev) begin
      int unsigned step = (int'(t.pointer) + N - int'(prev_pointer)) % N;
      cg_s_pointer.sample(int'(t.pointer), step, t.pointer < prev_pointer);
      n_pointer++;
      for (int i = 0; i < N; i++) begin
        if (t.credit[i] !== prev_credit[i] && !$isunknown(t.credit[i])) begin
          int unsigned o = int'(prev_credit[i]), c = int'(t.credit[i]);
          bit rise = c > o;
          int unsigned kind = rise ? (o == 0 ? 2 : 3) : (c == 0 ? 0 : 1);
          if (!rise && c + 1 != o) continue;       // not a consume or a rise: not binned
          // An illegal bin stops the run inside sample(): print the lines first.
          if (rise && c > MAX_PRIO + 1) fcov_dump();
          cg_s_credit.sample(kind, c, rise);
          n_credit++;
          if (rise) refilled = 1;
        end
      end
      for (int i = 0; i < N; i++)
        if (t.prio[i] !== prev_prio[i] && !$isunknown(t.prio[i])) begin
          cg_s_prio.sample(int'(t.prio[i]), t.prio[i] > prev_prio[i], written_since_refill[i]);
          n_prio++;
          written_since_refill[i] = 1;
        end
      if (refilled) foreach (written_since_refill[i]) written_since_refill[i] = 0;
    end
    prev_pointer = t.pointer;
    prev_credit  = t.credit;
    prev_prio    = t.prio;
    have_prev    = 1;
  endfunction

  function void report_phase(uvm_phase phase);
    fcov_dump();
  endfunction

  function void pre_abort();
    fcov_dump();
  endfunction

  function void fcov_dump();
    string p = get_full_name();
    if (dumped) return;
    dumped = 1;
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_s_pointer samples=%0d pct=%0.1f", p, n_pointer, cg_s_pointer.get_inst_coverage()), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_s_credit samples=%0d pct=%0.1f", p, n_credit, cg_s_credit.get_inst_coverage()), UVM_NONE)
    `uvm_info("WRR_COV", $sformatf("FCOV %s.cg_s_prio samples=%0d pct=%0.1f", p, n_prio, cg_s_prio.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
