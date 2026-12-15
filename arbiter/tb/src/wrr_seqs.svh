// Sequence library. Every item is one clock cycle of pin stimulus.

class wrr_base_seq extends uvm_sequence #(wrr_stim_item);
  `uvm_object_utils(wrr_base_seq)
  function new(string name = "wrr_base_seq");
    super.new(name);
  endfunction

  // Apply one cycle of directed stimulus.
  task send(bit [N-1:0] req_vec, wrr_ack_mode_e ack_mode = ACK_ON_GRANT,
            bit upt = 0, int unsigned upt_id = 0, int unsigned upt_val = 0,
            bit rst = 0, bit rst_glitch = 0);
    wrr_stim_item it = wrr_stim_item::type_id::create("it");
    start_item(it);
    it.req_vec    = req_vec;
    it.ack_mode   = ack_mode;
    it.upt        = upt;
    it.upt_id     = ID_BITS'(upt_id);
    it.upt_val    = PRIORITY_W'(upt_val);
    it.rst        = rst;
    it.rst_glitch = rst_glitch;
    finish_item(it);
  endtask

  task idle(int unsigned cycles);
    repeat (cycles) send('0, ACK_NEVER);
  endtask

  // A weight value from the MAS examples, limited to this build's PRIORITY_W.
  function int unsigned w(int unsigned v);
    return (v > MAX_PRIO) ? MAX_PRIO : v;
  endfunction
endclass

// Synchronous reset held for `cycles` edges (MAS §10.3). The other inputs
// can be active during reset (ARB-REQ-012: reset must win over all of them).
class wrr_reset_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_reset_seq)
  int unsigned   cycles = 2;
  bit [N-1:0]    req_during = '0;
  wrr_ack_mode_e ack_during = ACK_NEVER;
  bit            upt_during = 0;      // drive prio_upt (to requestor upt_id) in every reset cycle
  int unsigned   upt_id = 0;
  function new(string name = "wrr_reset_seq");
    super.new(name);
  endfunction
  task body();
    repeat (cycles) send(req_during, ack_during, upt_during, upt_id, MAX_PRIO, 1);
  endtask
endclass

// Program weights through the update port (MAS §6.1, §11.1).
class wrr_set_weights_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_set_weights_seq)
  int unsigned weights[N];
  function new(string name = "wrr_set_weights_seq");
    super.new(name);
  endfunction
  task body();
    for (int i = 0; i < N; i++) send('0, ACK_NEVER, 1, i, weights[i]);
  endtask
endclass

// ARB-REQ-019, the longest waits: a requestor (target) that has just used its
// only credit waits until the others have used all of theirs and a refill
// gives it credit again. Weights: target 0, others MAX_PRIO, loaded by the
// idle refill (credits := weight + 1, MAS §6.2). The target requests alone
// for one grant, so the pointer is just past it and every other requestor
// still has its full quota; then everyone requests.
//   near_bound = 1  all others at MAX_PRIO: the target waits through
//                   (N-1)*(MAX_PRIO+1) grants (cg_fair near_bound)
//   near_bound = 0  the next requestor has a low weight instead: a wait past a
//                   refill but short of that (cg_fair over_refill)
// While it waits the target's weight is set to wait_weight, which changes no
// credit (§6.1), so each wait is seen for each weight class.
class wrr_long_wait_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_long_wait_seq)
  int unsigned target      = 0;
  int unsigned wait_weight = 0;
  bit          near_bound  = 1;
  function new(string name = "wrr_long_wait_seq");
    super.new(name);
  endfunction
  task body();
    bit [N-1:0] all = '1, only = '0;
    only[target] = 1'b1;
    for (int unsigned i = 0; i < N; i++) begin
      int unsigned w = MAX_PRIO;
      // N = 2 has a single competitor: weight 1 makes the wait 2 = N grants.
      if (!near_bound && i == (target + 1) % N) w = (N == 2) ? 1 : 0;
      if (i == target) w = 0;
      send('0, ACK_NEVER, 1, i, w);
    end
    idle(1);                                          // refill: target 1 credit, others weight + 1
    send(only, ACK_ON_GRANT);                         // the target's credit is used
    send(all, ACK_ON_GRANT, 1, target, wait_weight);
    repeat (N * (MAX_PRIO + 1) + N) send(all, ACK_ON_GRANT);
  endtask
endclass

// Constrained-random traffic. The knobs are percentages; they are rand with
// legal ranges, so a test either randomizes them (wrr_random_test) or sets
// them to directed values. Per-cycle draws use $urandom_range because `dist`
// weights are ignored by this tool (toolchain.md rule 8).
class wrr_traffic_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_traffic_seq)
  int unsigned      cycles         = 500;
  rand int unsigned req_pct        = 50;   // per-requestor request probability
  rand int unsigned all_req_pct    = 10;   // cycles with every requestor active
  rand int unsigned idle_pct       = 5;    // cycles with no request
  rand int unsigned stall_pct      = 20;   // cycles that withhold ack
  rand int unsigned ack_always_pct = 2;    // ack with no grant (MAS §16.2, D7)
  rand int unsigned upt_pct        = 5;    // weight updates
  rand int unsigned hold_req_pct   = 60;   // keep the previous request vector
  rand int unsigned rst_pct        = 0;    // synchronous reset in this cycle (ARB-REQ-012)
  int unsigned      rst_budget     = 30;   // at most this many reset cycles per run
  int unsigned      n_rst;                 // reset cycles driven (non-reset = cycles - n_rst)
  bit [N-1:0]       req_mask       = '1;   // restrict which requestors may request

  // Ranges used when the knobs are randomized (wrr_random_test). The focused
  // tests set values outside these ranges on purpose (docs/testplan.md).
  constraint c_ranges {
    req_pct        inside {[5:95]};
    all_req_pct    inside {[0:30]};
    idle_pct       inside {[0:20]};
    stall_pct      inside {[0:60]};
    ack_always_pct inside {[0:10]};
    upt_pct        inside {[0:30]};
    hold_req_pct   inside {[0:90]};
    rst_pct        inside {[0:2]};
    idle_pct + all_req_pct <= 40;
  }

  function new(string name = "wrr_traffic_seq");
    super.new(name);
  endfunction

  function bit [N-1:0] rand_req();
    bit [N-1:0] r = '0;
    if (wrr_chance(idle_pct)) return '0;
    if (wrr_chance(all_req_pct)) return req_mask;
    for (int i = 0; i < N; i++) r[i] = wrr_chance(req_pct);
    return r & req_mask;
  endfunction

  function int unsigned rand_weight();
    case ($urandom_range(3))
      0:       return 0;
      1:       return MAX_PRIO;
      default: return $urandom_range(MAX_PRIO);
    endcase
  endfunction

  function string knobs();
    return $sformatf("cycles=%0d req=%0d all=%0d idle=%0d stall=%0d ack_always=%0d upt=%0d hold=%0d rst=%0d",
                     cycles, req_pct, all_req_pct, idle_pct, stall_pct, ack_always_pct, upt_pct, hold_req_pct, rst_pct);
  endfunction

  task body();
    bit [N-1:0] r = rand_req();
    `uvm_info("WRR_SEQ", {"traffic ", knobs()}, UVM_LOW)
    repeat (cycles) begin
      wrr_ack_mode_e am = ACK_ON_GRANT;
      bit upt = wrr_chance(upt_pct);
      bit rst = 0;
      if (!wrr_chance(hold_req_pct)) r = rand_req();
      if (wrr_chance(stall_pct)) am = ACK_NEVER;
      else if (wrr_chance(ack_always_pct)) am = ACK_ALWAYS;
      // A reset in the middle of traffic, with whatever req/ack/update this
      // cycle carries: the reset must win over all of them (ARB-REQ-012).
      // rst_pct = 0 draws nothing, so other tests' stimulus is unchanged.
      if (rst_pct != 0 && n_rst < rst_budget && wrr_chance(rst_pct)) begin rst = 1; n_rst++; end
      send(r, am, upt, $urandom_range(N - 1), rand_weight(), rst);
    end
  endtask
endclass

// MAS §17 scenarios A-E on requestors 0..3, run under the §6-§8 rules (D1).
// The scoreboard and assertions check every cycle; this sequence only
// stimulates. Comments give the state the rules predict, which is where the
// §17 tables differ (D1).
class wrr_spec_scenario_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_spec_scenario_seq)
  function new(string name = "wrr_spec_scenario_seq");
    super.new(name);
  endfunction
  task reset();
    repeat (2) send('0, ACK_NEVER, 0, 0, 0, 1);
  endtask
  task body();
    bit [N-1:0] r12 = '0, r02 = '0, r01 = '0, r012 = '0;
    r12[1] = 1; r12[2] = 1;
    r02[0] = 1; r02[2] = 1;
    r01[0] = 1; r01[1] = 1;
    r012[2:0] = 3'b111;
    // A: weights #0..#2 = 4. Each weight is written in an idle (refill)
    // cycle, so the refill already uses it (D4): credits #0..#2 = 5, not the
    // "all initialized to 1" of the §17 table.
    reset();
    for (int i = 0; i < 3; i++) send('0, ACK_NEVER, 1, i, w(4));
    send(r12, ACK_NEVER);       // #1 granted (first from pointer 0), not acked: held, nothing changes
    send(r12, ACK_ON_GRANT);    // #1 consumed: credit 4, pointer 2
    send(r12, ACK_ON_GRANT);    // #2 consumed: credit 4, pointer 3
    repeat (14) send(r12, ACK_ON_GRANT);   // #1/#2 alternate down to 0, refill to 5, again
    // B: weights 2, #2 raised to 8 while #0 holds the grant.
    reset();
    for (int i = 0; i < 3; i++) send('0, ACK_NEVER, 1, i, w(2));
    send(r02, ACK_NEVER);                 // #0 granted, held
    send(r02, ACK_NEVER, 1, 2, w(8));     // update #2 during the stall: #0 still held
    repeat (30) send(r02, ACK_ON_GRANT);  // #2's new weight applies from its next refill
    // C: update #1 to 6 in the same cycle as an ack (MAS §6.1).
    reset();
    send(r01, ACK_ON_GRANT, 1, 1, w(6));  // #0 consumed while #1's weight is written
    repeat (20) send(r01, ACK_ON_GRANT);
    // D: weights #0=2, #1=8, #2=1, all three requesting. The §17 table shows
    // "#1 wins - highest weight"; under §6.3 the scan from pointer 0 picks
    // #0 first, and each round gives 3/9/2 grants.
    reset();
    send('0, ACK_NEVER, 1, 0, w(2));
    send('0, ACK_NEVER, 1, 1, w(8));
    send('0, ACK_NEVER, 1, 2, w(1));
    send(r012, ACK_NEVER);
    send(r012, ACK_ON_GRANT);
    send(r012, ACK_ON_GRANT);
    send(r012, ACK_NEVER);
    repeat (40) send(r012, ACK_ON_GRANT);
    // E: dynamic weight update under load: #0 boosted to 8 during an ack,
    // then #1 lowered to 1 during a stall.
    reset();
    send(r012, ACK_NEVER);
    send(r012, ACK_ON_GRANT, 1, 0, w(8));
    send(r012, ACK_NEVER, 1, 1, w(1));
    send(r012, ACK_ON_GRANT);
    repeat (40) send(r012, ACK_ON_GRANT);
    // FD-1, as drawn: each §17 table driven row by row exactly as printed
    // (req, ack and the update columns, ack as the literal pin value), plus
    // one more row so a table read "one cycle later" can be compared too.
    // The stated initial weights are written while #0 holds an unacked grant,
    // so no refill happens and the credits stay at the reset value 1, which
    // is what scenario A states ("Credits: All initialized to 1"; B and D
    // state no credits, C and E no initial conditions: reset values).
    // wrr_spec_scenario_test records gnt_id per row next to the §17 column.
    // Needs requestors 0..3, so it runs only when N >= 4.
    if (N >= 4) begin
      // A: priorities 4/4/4, credits 1, req 0110, ack 0 1 1 0.
      reset(); held(0, 4); held(1, 4); held(2, 4);
      send(r12, ACK_NEVER); send(r12, ACK_ALWAYS); send(r12, ACK_ALWAYS); send(r12, ACK_NEVER);
      send(r12, ACK_NEVER);
      // B: priorities 2/2/2, req 0101, ack 0 0 1, #2 := 8 in row 1.
      reset(); held(0, 2); held(1, 2); held(2, 2);
      send(r02, ACK_NEVER); send(r02, ACK_NEVER, 1, 2, w(8)); send(r02, ACK_ALWAYS);
      send(r02, ACK_NEVER);
      // C: req 0011, ack 1 0, #1 := 6 in row 0.
      reset();
      send(r01, ACK_ALWAYS, 1, 1, w(6)); send(r01, ACK_NEVER);
      send(r01, ACK_NEVER);
      // D: priorities 2/8/1, req 111, ack 0 1 1 0.
      reset(); held(0, 2); held(1, 8); held(2, 1);
      send(r012, ACK_NEVER); send(r012, ACK_ALWAYS); send(r012, ACK_ALWAYS); send(r012, ACK_NEVER);
      send(r012, ACK_NEVER);
      // E: req 111, ack 0 1 0 1, #0 := 8 in row 1, #1 := 1 in row 2.
      reset();
      send(r012, ACK_NEVER); send(r012, ACK_ALWAYS, 1, 0, w(8)); send(r012, ACK_NEVER, 1, 1, w(1));
      send(r012, ACK_ALWAYS);
      send(r012, ACK_NEVER);
    end
  endtask

  // Write a weight while only #0 requests and is not acked: #0 holds its
  // grant, so this cycle is neither a consume nor a refill (MAS §6.2).
  task held(int unsigned id, int unsigned v);
    bit [N-1:0] r0 = '0;
    r0[0] = 1;
    send(r0, ACK_NEVER, 1, id, w(v));
  endtask
endclass

// cg_temporal x_stall_end_pop, x_stall_len_end: a stall run (grant held, no
// ack) of each length class (1, 2, 4 and 8 cycles) with one
// requestor and with competitors, ended each of the four ways: ack, the held
// requestor withdrawing, a requestor earlier in scan order arriving
// (preempted), reset. Each case starts from reset (pointer 0, credits 1).
// With N = 2 a stall with competitors cannot be preempted (the only other
// requestor already competes and nothing changes without an ack), so that
// case is skipped there; cov_merge.py lists the bin as n/a on that build.
class wrr_stall_end_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_stall_end_seq)
  function new(string name = "wrr_stall_end_seq");
    super.new(name);
  endfunction
  task reset();
    repeat (2) send('0, ACK_NEVER, 0, 0, 0, 1);
  endtask
  task body();
    int unsigned held = (N >= 3) ? 1 : 0;       // first in scan order from pointer 0
    bit [N-1:0] one = '0, many = '0, pre = '0, rest = '0;
    one[N-1] = 1;                               // alone: held is N-1
    many[held] = 1; many[N-1] = 1;              // held plus a later competitor
    rest[N-1] = 1;                              // many without the held requestor
    // Stall lengths 1, 2, 4, 8: one per cp_stall_len bin.
    for (int unsigned len = 1; len <= 8; len *= 2) for (int p = 0; p < 2; p++) begin
      bit [N-1:0] r = p ? many : one;
      pre = r; pre[0] = 1;                      // a requestor ahead of the held one
      for (int e = 0; e < 4; e++) begin
        if (p == 1 && e == 2 && N < 3) continue;
        reset();
        repeat (len) send(r, ACK_NEVER);
        case (e)
          0: send(r, ACK_ON_GRANT);             // by_ack
          1: send(p ? rest : '0, ACK_NEVER);    // by_withdrawn
          2: send(pre, ACK_NEVER);              // by_preempted
          3: reset();                           // by_reset
        endcase
      end
    end
    reset();
  endtask
endclass

// ARB-REQ-010/D4, made visible in the grant order: with weights 0 and every
// requestor requesting, cycle N (after N single grants) is a refill. A weight
// written to requestor `target` in exactly that cycle must give it
// MAX_PRIO + 1 grants in the next round; a refill that drops the same-cycle
// update gives it one grant, so the scoreboard sees a different order.
// With value = 0 the target first gets weight MAX_PRIO (programmed in idle
// cycles), and the refill-cycle update lowers it back to 0: one grant.
class wrr_refill_update_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_refill_update_seq)
  int unsigned target = 0;
  int unsigned value  = MAX_PRIO;
  function new(string name = "wrr_refill_update_seq");
    super.new(name);
  endfunction
  task body();
    bit [N-1:0] all = '1;
    repeat (2) send('0, ACK_NEVER, 0, 0, 0, 1);       // reset: weights 0, credits 1, pointer 0
    if (value == 0) begin
      // Weight MAX_PRIO first; the idle refill gives the target MAX_PRIO + 1 credits.
      send('0, ACK_NEVER, 1, target, MAX_PRIO);
      repeat (N + MAX_PRIO) send(all, ACK_ON_GRANT);  // everyone's credits used up, pointer back to 0
    end else begin
      repeat (N) send(all, ACK_ON_GRANT);             // one grant each, pointer back to 0
    end
    send(all, ACK_ON_GRANT, 1, target, value);        // the refill cycle, with the update
    repeat (2 * (N + MAX_PRIO + 1)) send(all, ACK_ON_GRANT);
  endtask
endclass

// ARB-REQ-009/010 (MAS §6.1, §11.1): every direction of a weight write
// (unchanged, raised, lowered, 0 -> nonzero, nonzero -> 0) in every update
// context: to the granted requestor with ack and in a stall, and to another
// requestor with ack, in a stall, in an idle cycle and in a refill cycle
// (cg_cycle.x_upt_kind_dir). Each case starts from a reset with only
// requestor t requesting, so the grant is known: after the reset every
// credit is 1, and the idle cycle that writes the previous weight refills
// (credit = weight + 1). Raise and lower need two nonzero weights, so they
// are skipped when MAX_PRIO is 1.
class wrr_upt_dir_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_upt_dir_seq)
  function new(string name = "wrr_upt_dir_seq");
    super.new(name);
  endfunction
  task body();
    int unsigned t = N / 2, o = (N / 2 + 1) % N;
    int unsigned prev[$], nxt[$];
    prev = '{1, 0, 1}; nxt = '{1, 1, 0};              // same, 0 -> nonzero, nonzero -> 0
    if (MAX_PRIO >= 2) begin
      prev.push_back(1);        nxt.push_back(MAX_PRIO);   // raise
      prev.push_back(MAX_PRIO); nxt.push_back(1);          // lower
    end
    for (int k = 0; k < 6; k++)
      foreach (prev[d]) begin
        int unsigned id = (k < 2) ? t : o;
        repeat (2) send('0, ACK_NEVER, 0, 0, 0, 1);      // reset
        send('0, ACK_NEVER, 1, id, prev[d]);              // the previous weight, in an idle cycle
        case (k)
          0: send(N'(1) << t, ACK_ON_GRANT, 1, id, nxt[d]); // to the granted requestor, acked
          1: send(N'(1) << t, ACK_NEVER,    1, id, nxt[d]); // to the granted requestor, stalled
          2: send(N'(1) << t, ACK_ON_GRANT, 1, id, nxt[d]); // to another requestor, acked grant
          3: send(N'(1) << t, ACK_NEVER,    1, id, nxt[d]); // to another requestor, stalled grant
          4: send('0,         ACK_NEVER,    1, id, nxt[d]); // to another requestor, idle cycle
          default: begin
            send(N'(1) << t, ACK_ON_GRANT);                 // t uses its one credit
            send(N'(1) << t, ACK_ON_GRANT, 1, id, nxt[d]);  // the refill cycle
          end
        endcase
        repeat (2) send(N'(1) << t, ACK_ON_GRANT);
      end
  endtask
endclass

// ARB-REQ-013: weights 2, five consumed grants (pointer at 5, requestors 0..4
// down to 2 credits), then an rst pulse that never overlaps a rising edge,
// then traffic. A synchronous reset ignores the pulse.
class wrr_reset_glitch_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_reset_glitch_seq)
  function new(string name = "wrr_reset_glitch_seq");
    super.new(name);
  endfunction
  task body();
    bit [N-1:0] all = '1;
    for (int i = 0; i < N; i++) send('0, ACK_NEVER, 1, i, 2);
    repeat (5) send(all, ACK_ON_GRANT);
    send(all, ACK_NEVER, 0, 0, 0, 0, 1);
    repeat (3 * N) send(all, ACK_ON_GRANT);
  endtask
endclass
