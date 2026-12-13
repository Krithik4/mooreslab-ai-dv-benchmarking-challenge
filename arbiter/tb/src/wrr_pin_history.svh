// Pin-observed history shared by the four coverage collectors (wrr_coverage,
// wrr_grant_coverage, wrr_temporal_coverage, wrr_fair_coverage). It is the
// one place where "what has happened on the pins so far" is kept, so the
// collectors do not each rebuild it. The environment makes one instance and
// hands it to every collector; a collector used on its own makes its own.
//
// It records observation, not behavior: every field is a count or a copy of
// pin values (weights as written on prio_upt, consumed grants, cycles spent
// requesting). It keeps no credits, no quota and no pointer, and nothing in it
// is an expected value; refill, selection and pointer movement live only in
// the reference model (scoreboard) and the assertions. The collectors use it
// only to choose the bin a sample falls in.
//
// The one rule it applies to the pins is where a round ends: every cycle
// with no grant refills all credits (MAS §6.2), so the per-round counts start
// again there and the weight in force becomes the weights as written up to
// and including that cycle (D4: a write lands in prio_reg at the same edge as
// the refill and is not used before the next refill).
//
// Every collector calls observe(t) first in its write(). The fields then
// hold the history of all cycles before t, whatever order the analysis port
// calls the collectors in: the first call for a new item applies the
// previous item, and later calls for the same item do nothing.
class wrr_pin_history;
  int unsigned shadow_prio[N];     // weight last written to i on prio_upt
  int unsigned round_prio[N];      // weight in force: shadow_prio at the last no-grant cycle (D4)
  int unsigned used[N];            // grants consumed by i since the last no-grant cycle
  bit          mixed[N];           // another requestor's consumed grant came between two of i's this round
  int          last_consumed_id;   // last consumed winner; -1: none since reset
  int unsigned run_len;            // consecutive consumed grants to last_consumed_id this round
  int unsigned wait_len[N];        // cycles i has requested since its last consumed grant
  bit          refill_seen;        // a cycle with requests and no grant since the last consumed grant
  bit          prev_refill;        // the previous cycle had requests and no grant
  local wrr_cycle_item pending;    // the item being observed; applied when the next one arrives

  function new();
    clear();
  endfunction

  // Reset sampled at an edge: everything observed so far is discarded and
  // the weights are 0 again (MAS §10.3).
  function void clear();
    foreach (shadow_prio[i]) shadow_prio[i] = 0;
    foreach (round_prio[i])  round_prio[i]  = 0;
    foreach (used[i])        used[i]        = 0;
    foreach (mixed[i])       mixed[i]       = 0;
    foreach (wait_len[i])    wait_len[i]    = 0;
    last_consumed_id = -1;
    run_len          = 0;
    refill_seen      = 0;
    prev_refill      = 0;
  endfunction

  function void observe(wrr_cycle_item t);
    if (t == pending) return;
    if (pending != null) apply(pending);
    pending = t;
  endfunction

  local function void apply(wrr_cycle_item t);
    bit granted  = (t.gnt_w != '0);
    bit consumed = granted && t.ack;
    int id       = int'(t.gnt_id);
    if (t.rst) begin
      clear();
      return;
    end
    for (int i = 0; i < N; i++)
      if (!t.req[i] || (consumed && id == i)) wait_len[i] = 0;
      else wait_len[i]++;
    if (consumed) begin
      if (used[id] != 0 && last_consumed_id != id) mixed[id] = 1;
      used[id]++;
      run_len          = (id == last_consumed_id) ? run_len + 1 : 1;
      last_consumed_id = id;
      refill_seen      = 0;
    end
    prev_refill = !granted && t.req != '0;
    if (prev_refill) refill_seen = 1;
    if (t.prio_upt) shadow_prio[t.prio_id] = 32'(t.prio);
    if (!granted) begin
      run_len = 0;
      foreach (used[i])  used[i]  = 0;
      foreach (mixed[i]) mixed[i] = 0;
      foreach (round_prio[i]) round_prio[i] = shadow_prio[i];
    end
  endfunction
endclass
