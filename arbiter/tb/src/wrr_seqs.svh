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
endclass

// Synchronous reset held for `cycles` edges (MAS §10.3).
class wrr_reset_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_reset_seq)
  int unsigned cycles = 2;
  bit [N-1:0]  req_during = '0;
  function new(string name = "wrr_reset_seq");
    super.new(name);
  endfunction
  task body();
    repeat (cycles) send(req_during, ACK_NEVER, 0, 0, 0, 1);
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

// Constrained-random traffic; knobs are percentages.
class wrr_traffic_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_traffic_seq)
  int unsigned cycles        = 500;
  int unsigned req_pct       = 50;   // per-requestor request probability
  int unsigned all_req_pct   = 10;   // cycles with every requestor active
  int unsigned idle_pct      = 5;    // cycles with no request
  int unsigned stall_pct     = 20;   // cycles that withhold ack
  int unsigned ack_always_pct = 2;   // ack with no grant (MAS §16.2)
  int unsigned upt_pct       = 5;    // weight updates
  int unsigned hold_req_pct  = 60;   // keep the previous request vector
  bit [N-1:0]  req_mask      = '1;   // restrict which requestors may request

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

  task body();
    bit [N-1:0] r = rand_req();
    repeat (cycles) begin
      wrr_ack_mode_e am = ACK_ON_GRANT;
      bit upt = wrr_chance(upt_pct);
      if (!wrr_chance(hold_req_pct)) r = rand_req();
      if (wrr_chance(stall_pct)) am = ACK_NEVER;
      else if (wrr_chance(ack_always_pct)) am = ACK_ALWAYS;
      send(r, am, upt, $urandom_range(N - 1), rand_weight());
    end
  endtask
endclass

// MAS §17 scenarios A-C on requestors 0..3, rewritten to the MAS §6-§8 text
// rules (D1); the scoreboard checks each cycle, this sequence only stimulates.
class wrr_spec_scenario_seq extends wrr_base_seq;
  `uvm_object_utils(wrr_spec_scenario_seq)
  function new(string name = "wrr_spec_scenario_seq");
    super.new(name);
  endfunction
  task body();
    bit [N-1:0] r12 = '0;
    bit [N-1:0] r02 = '0;
    bit [N-1:0] r01 = '0;
    r12[1] = 1; r12[2] = 1;
    r02[0] = 1; r02[2] = 1;
    r01[0] = 1; r01[1] = 1;
    // A: weights #0..#2 = 4, credits 1 after reset, #1 and #2 request.
    for (int i = 0; i < 3; i++) send('0, ACK_NEVER, 1, i, 4);
    send(r12, ACK_NEVER);       // #1 granted, not consumed: held
    send(r12, ACK_ON_GRANT);    // #1 consumed
    send(r12, ACK_ON_GRANT);    // #2 consumed
    send(r12, ACK_ON_GRANT);    // credits exhausted: refill to prio+1 = 5
    repeat (12) send(r12, ACK_ON_GRANT);
    // B: weights 2, #2 raised to 8 mid-stream while #0 is granted.
    for (int i = 0; i < 3; i++) send('0, ACK_NEVER, 1, i, 2);
    send(r02, ACK_ON_GRANT);
    send(r02, ACK_NEVER, 1, 2, 8);
    repeat (24) send(r02, ACK_ON_GRANT);
    // C: update #1 to 6 in the same cycle as an ack.
    send(r01, ACK_ON_GRANT, 1, 1, 6);
    repeat (20) send(r01, ACK_ON_GRANT);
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
