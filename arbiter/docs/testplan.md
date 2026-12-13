# Weighted Round Robin Arbiter: test plan

Source: `ref/spec/weighted_round_robin_mas.pdf` (WRR-MAS-001 v1.2); sections are cited as §n.
DUT: `ref/rtl/weighted_round_robin.sv`, top `weighted_round_robin`.
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053). The source files are:

| File | Role |
| --- | --- |
| `tb/src/wrr_if.sv` | pin interface, driver/monitor clocking blocks, timing contract |
| `tb/src/wrr_agent.svh` | driver (one item per cycle; ack decided from the visible grant), passive monitor |
| `tb/src/wrr_state_if.sv`, `wrr_state_agent.svh` | debug-state interface (pointer, credits, weights; MAS §14.1) connected by name in `tb_top`, and a passive agent whose monitor publishes that state once per edge |
| `tb/src/wrr_ref_model.svh` | reference model written from §6–§8, independent of DUT state |
| `tb/src/wrr_scoreboard.svh` | per-cycle comparison of `gnt_w`/`gnt_id`, configuration check, completion check |
| `tb/src/wrr_state_scoreboard.svh` | state scoreboard (SSB): per-cycle comparison of the debug-visible pointer, credits and weights with a second reference-model instance stepped from the pins; completion check |
| `tb/src/wrr_pin_sva.sv` | tier-1 assertions on the MAS §5 pins only (grant encoding, grant to a requestor, progress, held grant, bounded wait, X/Z) with their own antecedent covers, bound to the DUT's ports by name and to nothing inside it (`wrr_pin_sva_bind.sv`); reports with `$error` only, so it has no UVM dependency |
| `tb/src/wrr_credit_sva.sv` | tier-2 assertions on the credits (MAS §6.2): consume, consume frame, refill, frozen on a stall; the CREDIT_W check at time 0 |
| `tb/src/wrr_select_sva.sv` | tier-2 assertions on selection and the pointer (MAS §6.3) and the bounded waits (§4.1, §14.2); the N and ID_BITS checks at time 0 |
| `tb/src/wrr_prio_sva.sv` | tier-2 assertions on the weight register (MAS §6.1): write and frame |
| `tb/src/wrr_reset_sva.sv` | tier-2 assertions on the reset values (MAS §10.2, §10.3) and on the reset being synchronous (`a_reset_is_sync`), the count of reset pulses between edges, and the count of waived ARB-BUG-001 reset edges |
| `tb/src/wrr_sva_bind.sv` | binds the four tier-2 modules into the DUT; each module has its own antecedent covers and counters (`WRR_SVA_COVER <path>`) |
| `tb/src/wrr_coverage.svh` | cycle and reset covergroups sampled from observed pins (`cg_cycle`, `cg_reset`) |
| `tb/src/wrr_grant_coverage.svh` | per-grant covergroup sampled from observed pins (`cg_grant`) |
| `tb/src/wrr_temporal_coverage.svh` | stall-run and wait covergroup sampled from observed pins (`cg_temporal`) |
| `tb/src/wrr_pin_history.svh` | pin-observed history shared by the four collectors (weights as written, weight in force, grants this round, last winner, wait counts); chooses bins, never predicts |
| `tb/src/wrr_state_coverage.svh` | white-box coverage of the debug-visible state from the passive state agent (`cg_s_pointer`, `cg_s_credit`, `cg_s_prio`): register movements read off the DUT, no model; one illegal bin (a credit refilled above 2^PRIORITY_W) |
| `tb/src/wrr_fair_coverage.svh` | fairness, round-quota and progress covergroups sampled from observed pins (`cg_fair`, `cg_round`, `cg_round_mix`, `cg_progress`); one of four subscribers on the monitor port |
| `tb/src/wrr_seqs.svh`, `wrr_tests.svh` | sequences and tests |
| `tb/scripts/` | `run_test.sh` (one run, judged by exit code and log), `regress.sh`, `mutate.py` (checker efficacy), `cov_merge.py` (coverage merge), `sweep.sh` (seed sweep), `plan_csv.py` (traceability check) |

## Scope and verification strategy

In scope (block level, cycle accurate): the arbitration, credit and pointer rules
(§6–§8), combinational grant timing (§9), synchronous reset and reset values (§10),
weight updates at any time (§11.1), the legal parameter space (§15, §19), the
debug-visible state and the §16.1 assertion list, and the §17 example scenarios.

Out of scope, with reason:
- ECC, parity, security and safety features: §13 states the block has none.
- Performance figures that are synthesis or timing properties (§12.3, §12.4
  efficiency, §4.4 critical path): not observable in an RTL simulation. Each §12
  figure is listed with its status in "Performance figures" below.
- X/Z propagation and the RTL's `#2` output delay: see Known gaps and D8.
- Integration-level checks that §16.2 assigns to the integrator (for example an
  illegal-ack monitor); ack without a grant is driven as legal stimulus (D7).

How each requirement is closed:
1. A reference model written from the spec text (`wrr_ref_model.svh`, independent
   of DUT state) predicts `gnt_w`/`gnt_id` every cycle; the scoreboard compares
   every non-reset cycle and fails the run if too few cycles were compared. A
   second scoreboard (SSB, `wrr_state_scoreboard.svh`) steps its own model instance
   from the same pins and compares the debug-visible state (§14.1: pointer, every
   credit, every weight) with it every cycle, so a wrong register is reported at the
   edge that writes it, not only when it later changes a grant. The grant scoreboard
   does not compare cycles with `rst` sampled high (§10.3 defines no outputs during
   reset). The SSB does: at the first edge that samples `rst` the state must still
   follow the next-state rules of the previous cycle (§10.2, synchronous reset), and
   it is reset to the §10.3 values only after that edge (`rst_checked=`). A state
   that is already at its reset values there is ARB-BUG-001 (asynchronous reset): a
   mismatch, or, with the counted waiver `+waive_ARB_BUG_001`, a waived edge
   (`waived_bug001=`).
2. Assertions in two tiers, with antecedent covers so no property passes
   vacuously. Tier 1 (`wrr_pin_sva`, bound to the DUT's ports only) checks every
   rule that the MAS §5 ports alone decide, so it holds for any implementation of
   the block. Tier 2 (four modules bound into the DUT, one per part of the state:
   `wrr_credit_sva` credits, `wrr_select_sva` selection, pointer and bounded waits,
   `wrr_prio_sva` the weight register, `wrr_reset_sva` reset values) checks the next-state rules on
   the debug-visible state (credits, pointer, weights) every cycle, with frame
   conditions for what must not change. No rule is checked in both tiers.
3. Covergroups sampled from the pins measure that each rule, corner and
   combination was actually exercised; closure is judged on the merged regression.
4. Directed tests pin down the spec examples and corners; constrained-random tests
   (knobs solved by `randomize()`) explore the rest. Every test runs on every legal
   build; the random tests on three seeds, the directed tests (whose results do not depend
   on the seed: checked identical on every seed) once; a seed sweep adds fresh seeds.
   Which technique each feature gets, and why (by the risk it carries):

   | Feature | Directed | Random | Reason |
   | --- | --- | --- | --- |
   | Spec examples (§17), reset values (§10.3) | yes | — | a single exact sequence; random would hit it only by chance |
   | Refill with a same-cycle weight write (D4), weight 0 (D2) | yes | yes | decision points: a directed case pins the chosen reading, random checks it in every context |
   | Selection order and pointer movement (§6.3) | smoke | yes | the risk is in combinations of request masks, credits and pointer positions, far too many to enumerate |
   | Stall without ack (D3), ack without a grant (D7) | focused random | yes | timing-dependent: lengths and positions of stalls matter more than any single case |
   | Weight updates at any time (§11.1) | focused random | yes | updates may land in every kind of cycle (cross `x_upt_kind_val`) |
   | No starvation (§4.1, §14.2) | weights (all requesting) | yes | the bound is reached only with dense requests; the assertions check it in every run |
   | Reset in any state (§10.2) | yes | yes | reset with traffic, ack and updates pending (`cg_reset` crosses) |
   | Illegal parameters (§15) | `cfg-check` | — | elaboration-time: one build per illegal value |
5. Checker efficacy is demonstrated, not assumed: `make checkers` injects 11 RTL
   faults and each must be caught by its intended checker; the RTL defect
   ARB-BUG-001 has its own failing reproduction (`make known-bug`).

## DUT boundary

| Port | Dir | Driven / observed by | Checked by |
| --- | --- | --- | --- |
| `clk` | in | `tb_top` (10 ns) | — |
| `rst` | in | driver (`wrr_reset_seq`; `rst_glitch` for ARB-REQ-013) | `a_reset_values`, scoreboard model reset |
| `req[N-1:0]` | in | driver | scoreboard, `a_select` |
| `ack` | in | driver, at the falling edge, from the visible grant | scoreboard, `a_consume_credit`, `a_consume_pointer`, `a_hold_without_ack` |
| `prio`, `prio_id`, `prio_upt` | in | driver | scoreboard (later grants), `a_prio_write`, `a_refill` |
| `gnt_w[N-1:0]`, `gnt_id` | out | monitor | scoreboard, `a_gnt_*`, `a_select` |
| `pointer_r`, `credit_r[]`, `prio_reg[]` | internal | SVA via `bind`; `tb_top` connects them by name to `wrr_state_if` for the passive state agent (§14.1 lists them as debug-visible) | next-state and frame assertions; state scoreboard (SSB) every cycle |

## Requirements and traceability

Test names are the UVM test classes in `tb/src/wrr_tests.svh`, without the `wrr_`
prefix and `_test` suffix. The Tests column lists exactly the tests whose `reqs()`
list (printed in every log as `requirements ARB-REQ ...`) includes the requirement,
so this table and the Requirements column of the test list are each other's
inverse. Both tables are also in CSV form, generated from this file by
`make plan-csv`: `testplan_requirements.csv` and `testplan_tests.csv`. The same
mapping is stated three times (the Tests column below, the Requirements column of
the test table, and each test class's `reqs()` string, which the test prints in its
log); `make plan-csv` checks that all three agree in both directions (every requirement-test link; the count is in `results/plan_check.txt`) and
fails, naming the one-sided link, if they do not. Every assertion and the scoreboard run in every test; the column names
the tests designed to exercise the requirement.

| ID | Pri | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- | --- |
| ARB-REQ-001 | P1 | `gnt_w` is one-hot or zero; `gnt_id` encodes the granted index | §5, §7.2, §16.1, §17 (Scenario A) | `a_gnt_onehot0`, `a_gnt_id_match`, `a_gnt_id_idle` (0 with no grant, D6; off with `+wrr_d6_dontcare`); SB compares both on every cycle (`!==`, so X/Z on a 4-state simulator is a mismatch) | `cp_gnt_pop` (illegal_bins `multi`), `cp_id_match` (illegal_bins `id_mismatch`) | `wrr_smoke_test`, `wrr_random_test` |
| ARB-REQ-002 | P1 | Only a requesting requestor with nonzero credit is granted; someone eligible is always granted | §6.3 | `a_gnt_to_requestor`, `a_gnt_has_credit`, `a_select`; SB | `cp_gnt_to_idle` (illegal_bins), `x_req_event` | `wrr_smoke_test`, `wrr_req_churn_test`, `wrr_random_test` |
| ARB-REQ-003 | P1 | Scan from the round-robin pointer; first `req && credit>0` wins | §6.3, §7.1 | `a_select`; SB (model `select`) | `cp_id`, `cp_wrap`, `cp_skip`, `c_pointer_wrap`; `cg_s_pointer` (`cp_s_ptr`, `cp_s_ptr_dist`: white-box pointer position and move) | `wrr_smoke_test`, `wrr_spec_scenario_test`, `wrr_spec_as_drawn_test`, `wrr_weights_test`, `wrr_req_churn_test`, `wrr_random_test` |
| ARB-REQ-004 | P1 | A consumed grant moves the pointer to winner+1 mod N | §6.3 | `a_consume_pointer`; SB, SSB | `cp_wrap`; `cg_s_pointer` (`cp_s_ptr_dist.one`/`several`, `cp_s_ptr_wrap`) | `wrr_smoke_test`, `wrr_spec_scenario_test`, `wrr_spec_as_drawn_test`, `wrr_random_test` |
| ARB-REQ-005 | P1 | Credit decrements by 1, for the winner only, on ack | §6.2 | `a_consume_credit`, `a_consume_frame[i]`; SB, SSB | `cp_event.grant_ack`, `c_consume`, `c_consume_other[i]` (another requestor's grant consumed while i holds credit: the case `a_consume_frame[i]` checks); `cg_s_credit.cp_s_credit_kind` (`consume_to_zero`, `consume_above`) | `wrr_smoke_test`, `wrr_spec_scenario_test`, `wrr_random_test` |
| ARB-REQ-006 | P1 | Without ack the grant is held and the state is unchanged (D3; the §6.3 reading is FD-4) | §6.2, §5 (`ack`), §6.3 | `a_hold_without_ack`, `a_credit_frozen_without_ack`, `a_pointer_frozen_without_ack`; SB, SSB | `cp_event.grant_stall`, `cp_stall_len`, `x_stall_len_pop`, `cp_stall_end`, `x_stall_end_pop`, `x_stall_len_end`, `c_stall`, `c_stall_req_stable`; `cg_s_pointer.cp_s_ptr_dist.hold` | `wrr_spec_scenario_test`, `wrr_ack_stall_test`, `wrr_req_churn_test`, `wrr_random_test` |
| ARB-REQ-007 | P1 | No eligible requestor: every credit := prio+1 (D11; the per-requestor reading is FD-5); the pointer does not move (D5) | §6.2, §6.3, §7.1, §8.2 | `a_refill[i]`, `a_refill_pointer`; SB, SSB | `cp_event.nogrant_refill`, `cp_event.nogrant_idle`, `x_refill_skip`, `x_refill_wrap`, `c_refill_with_req`, `c_refill_leftover[i]`; `cg_s_credit` (`rise_from_zero`, `rise_over_credit`; `cp_s_refill_level`: the weight a refill used, read off the credit register) | `wrr_smoke_test`, `wrr_spec_scenario_test`, `wrr_spec_as_drawn_test`, `wrr_random_test` |
| ARB-REQ-008 | P2 | Progress: a refill cycle is followed by a grant if anyone requests | §9.2, §12.2, §16.1 | `a_progress_after_refill`; SB | `c_refill_with_req`, `cp_wait_len`, `cp_after_refill` (illegal_bins `no_progress`) | `wrr_smoke_test`, `wrr_random_test` |
| ARB-REQ-009 | P2 | `prio_upt` writes `prio` into `prio_reg[prio_id]`; nothing else changes a weight except a reset edge | §6.1 | `a_prio_write`, `a_prio_frame[i]` (cover `c_prio_held[i]`: a nonzero weight held across an edge); SB, SSB via later grants | `cp_upt_val`, `cp_upt_id`, `cp_upt_dir`, `c_prio_write`; `cg_s_prio` (`cp_s_prio_new`, `cp_s_prio_dir`) | `wrr_spec_scenario_test`, `wrr_spec_as_drawn_test`, `wrr_prio_update_test`, `wrr_random_test` |
| ARB-REQ-010 | P2 | Updates are allowed at any time, including with ack; a same-cycle update feeds that cycle's refill (D4) | §5, §6.1, §11.1 | `a_refill[i]`; SB (`wrr_refill_update_test` makes it visible in the grant order) | `cp_upt_kind`, `x_upt_kind_val`, `x_upt_kind_dir`, `cp_upt_in_round`, `c_upt_with_ack`, `c_upt_in_refill`; `cg_s_prio.cp_s_prio_rewrite` (a weight rewritten before the next refill) | `wrr_spec_scenario_test`, `wrr_prio_update_test`, `wrr_refill_update_test`, `wrr_random_test` |
| ARB-REQ-011 | P1 | Weighted share: per round each continuous requestor gets weight+1 grants | §6.2, §14.2 | SB (exact grant sequence) | `cp_quota_complete`, `cg_round` (`cp_round_full`, `cp_round_full_mixed`, `cp_round_partial`; the quota bound itself is checked by `a_gnt_has_credit`, `a_consume_credit` and the SB), `cg_round_mix`, `cp_weight`, `x_id_weight`, `x_weight_wait`; `cg_s_credit.cp_s_refill_level` | `wrr_weights_test`, `wrr_refill_update_test`, `wrr_random_test` |
| ARB-REQ-012 | P1 | Reset: prio=0, credit=1, pointer=0, whatever `req`/`ack`/`prio_upt` do during reset | §10.2, §10.3 | `a_reset_values`; model reset, SSB (reset values at the edge after the reset edge) | `cg_reset` (traffic, ack, update, programmed weights; crosses traffic × weights, traffic × ack and update × weights), `c_reset_with_*` | `wrr_spec_scenario_test`, `wrr_reset_test`, `wrr_random_test` |
| ARB-REQ-013 | P1 | Reset is synchronous: a pulse between edges has no effect | §5, §10.2 | SB, SSB (state at the first edge that samples `rst`); `a_reset_is_sync`; `a_prio_frame`, `a_consume_frame`, `a_consume_credit`, `a_consume_pointer`, `a_wait_eligible` (no property uses an asynchronous `disable iff`, and none accepts a sampled reset as an excuse except the counted ARB-BUG-001 waiver) | `rst_glitch` count, `c_reset_after_grant` (`wrr_reset_sva`) | `wrr_reset_glitch_test`, `wrr_reset_test` |
| ARB-REQ-014 | P3 | `pointer_r < N` | §16.1 | `wrr_select_sva` time-0 checks (`WRR_CFG`) | none possible: an index ≥ N cannot be formed on a legal build | `cfg-check` |
| ARB-REQ-015 | P3 | `prio_id < N` when updating (input legality) | §16.1 | `wrr_select_sva` time-0 checks (`WRR_CFG`) | none possible: an index ≥ N cannot be formed on a legal build | `cfg-check` |
| ARB-REQ-016 | P1 | Grant is combinational, in the same cycle as the request | §5, §9.1, §9.2 | SB samples request and grant of the same cycle; `a_select` | `cp_event`, `cp_wait_len.wait_0` | `wrr_smoke_test`, `wrr_random_test` |
| ARB-REQ-017 | P2 | Parameterization: N a power of 2; CREDIT_W holds prio+1 | §3, §12.4, §15, §19 | env config check (`wrr_env`, one for the whole bench) and the `wrr_select_sva` (N) and `wrr_credit_sva` (CREDIT_W) time-0 checks (`WRR_CFG`) | `cp_id` per build | `cfg-check` |
| ARB-REQ-018 | P2 | Zero weight still gets one grant per round (D2) | §6.2 formula | SB | `cp_weight.zero`, `cp_quota_complete.zero`, `cp_round_full.zero`, `cp_full_classes.zero_mid`/`zero_max` | `wrr_weights_test`, `wrr_refill_update_test`, `wrr_random_test` |
| ARB-REQ-019 | P1 | No starvation: a requestor that keeps requesting is granted within a bounded number of grants to others: N-1 while it has credit, (N-1)·(2^PRIORITY_W+1) in all (stalls consume nothing and do not count) | §4.1, §14.2 | `a_wait_eligible`, `a_wait_total` (per requestor); SB (exact order); `a_wait_bounded` (pins only, `wrr_pin_sva`) | `c_wait_eligible_long` (a wait of at least N/2 grants with credit); `x_fair_weight` (each wait class for each weight class); `WRR_SVA_WAIT` reports the longest waits per run against both bounds; `c_wait_past_pass` (`wrr_pin_sva`) | `wrr_weights_test`, `wrr_req_churn_test`, `wrr_random_test` |

Priority: P1 is the core grant contract (a failure gives a wrong or missing grant);
P2 is behaviour that is visible only in some traffic or builds; P3 is a sanity check
that cannot fail on a legal build. Every requirement, whatever its priority, must
meet the sign-off criteria below.

ARB-REQ-013 coverage: `wrr_reset_sva` counts the reset pulses that rise and fall between
two clock edges from the pin's own events, because the edge-sampled monitor cannot see
them. Each pulse prints a `WRR_RST_GLITCH` line; `make known-bug` reports their number
as `rst_glitch=`. The test fails on this RTL (ARB-BUG-001).

ARB-REQ-017 is also exercised by every legal build of the regression (configuration
table below): `cfg-check` shows the illegal ones rejected. The time-0 checks require N
to be a power of 2, ID_BITS = log2 N and CREDIT_W ≥ clog2(2^PRIORITY_W + 1).

ARB-REQ-014 and ARB-REQ-015 cannot fail for a legal (power-of-2) N: `pointer_r` and
`prio_id` are `$clog2(N)` bits wide, so every value is below N. A per-cycle assertion
for either could never fire, so there is none (the earlier `a_pointer_range` and
`a_prio_id_range` were removed as tautologies). What is checked is the precondition
that makes both true: `wrr_select_sva` rejects a non-power-of-2 N at time 0 (`WRR_CFG`,
`$fatal`), and that ID_BITS encodes exactly N ids; the configuration check shows
it rejecting N = 12 (`badn`) and ID_BITS = 4 for N = 8 (`badid`, where
`pointer_r` and `prio_id` could reach N). Those rejections are the tests linked
to ARB-REQ-014/015; no mutant targets them.

### MAS text behind each requirement

Short excerpts of the MAS (v1.2) that each requirement is derived from, so a row can be
checked at a glance; the full MAS is included unchanged as `ref/spec/weighted_round_robin_mas.pdf`.
Where our reading goes beyond the quoted text, the decision (D-number) says why.

| ID | MAS excerpt (verbatim) |
| --- | --- |
| ARB-REQ-001 | §5: "gnt_w … One-hot vector indicating which requestor is granted." "gnt_id … Encoded ID of the requestor granted this cycle." §16.1: "assert(gnt_w[gnt_id] == 1); Verifies that the encoded ID matches the one-hot grant." |
| ARB-REQ-002 | §6.3: "Rotating pointer scanned for (req[i] == 1 && credit[i] > 0)" "If found, gnt_id = i and gnt_w[i] = 1" |
| ARB-REQ-003 | §6.3: "Rotating pointer scanned for (req[i] == 1 && credit[i] > 0)". §7.1: "Combinational logic checks credit + request." |
| ARB-REQ-004 | §6.3: "Pointer moves to (i + 1) % N for next cycle" |
| ARB-REQ-005 | §6.2: "Each grant reduces the corresponding credit by 1." "Credit decremented only for the granted requestor upon ack=1." |
| ARB-REQ-006 | §5: "ack … Acknowledgment that current grant was accepted." §6.2: "Credit decremented only for the granted requestor upon ack=1." §6.3: "If found, gnt_id = i and gnt_w[i] = 1. Pointer moves to (i + 1) % N for next cycle" (no ack condition: FD-4). Held grant without ack: D3 |
| ARB-REQ-007 | §6.2: "When no requestor is eligible, all credits are replenished to prio + 1." §7.1: "If no match: Refill credit with prio + 1, no grant." §8.2: "REPLENISH … Refills all credits from prio+1." (pointer: D5) |
| ARB-REQ-008 | §9.2: "Worst-case latency: 2 cycles if credit refill is needed". §16.1: "assert(req != 0 -> gnt_w != 0); Guarantees progress: if requestors are active, eventually a grant must be issued." |
| ARB-REQ-009 | §5: "prio … New priority value to be written to prio_reg." §6.1: "Triggered by prio_upt" "Updated entry is determined by prio_id" |
| ARB-REQ-010 | §6.1: "Simultaneous prio_upt and ack is allowed". §11.1: "Priority updates can happen at any time and do not interfere with arbitration". §5: "Priority updates and ack can be asserted simultaneously without functional hazard." (same-cycle refill: D4) |
| ARB-REQ-011 | §14.2: "each requestor receives a number of grants proportional to its priority weight." "Each requestor is credited with prio + 1 tokens when its credit reaches 0." "Requestors consume 1 credit per grant." |
| ARB-REQ-012 | §10.2: "All internal state (credits, priorities, pointer) is reset synchronously". §10.3: "Priority registers cleared (0)", "Credit registers initialized to 1", "Pointer reset to 0" (reset with other inputs active: D10) |
| ARB-REQ-013 | §5: "rst … Active-high synchronous reset." §10.2: "Synchronous reset (rst) active high" |
| ARB-REQ-014 | §16.1: "assert(pointer_r < N); Ensures the pointer never exceeds the valid range." |
| ARB-REQ-015 | §16.1: "assert(!(prio_upt && prio_id >= N)); Ensures no out-of-bounds writes to the priority register." |
| ARB-REQ-016 | §5: "Outputs are valid during the same cycle as their corresponding inputs." §9.1: "The output grant signals (gnt_w, gnt_id) are produced in Stage 0." |
| ARB-REQ-017 | §15: "N must be a power of 2 for pointer wraparound logic." "CREDIT_W must be wide enough to handle expected max weights." |
| ARB-REQ-018 | §6.2: "When no requestor is eligible, all credits are replenished to prio + 1." Against it, §14.2: "Requestors with priority = 0 do not get replenished (unless explicitly updated)." (D2, FD-2) |
| ARB-REQ-019 | §4.1: "Zero-Starvation: The round-robin pointer ensures all requestors will eventually be granted." §14.2: "No starvation due to pointer advancement even during refill." |

## Performance figures (MAS §12, §9.2)

| Figure | Status | How |
| --- | --- | --- |
| §12.1 one grant per cycle; input accepted every cycle | checked | `a_select` (a grant whenever someone is eligible, every cycle) and SB; back-to-back consumed grants in every traffic test (`cp_event.grant_ack` on consecutive cycles, `cp_wait_len.wait_0`) |
| §12.2 / §9.2 latency 1 cycle (normal) | checked (ARB-REQ-016) | the grant is compared in the same cycle as the request; "1 cycle" is read as the stage-0 combinational grant of §9.1 (D13) |
| §12.2 / §9.2 latency 2 cycles (credit refill) | checked (ARB-REQ-008) | `a_progress_after_refill`; `c_refill_with_req` |
| §12.3 resources: N×4, N×8, log2(N) bits | excluded (synthesis) | the bound state has these widths (PRIORITY_W, CREDIT_W, ID_BITS), but storage cost is not a simulation property |
| §12.4 "efficient up to N = 64", hierarchical WRR above | excluded (efficiency); function checked | N = 64 and N = 128 are built and pass the full regression (D9) |
| §4.4 critical path < 1 ns at 1 GHz | excluded (timing) | not observable in RTL simulation |

## MAS text with no requirement row

Statements of the MAS that describe how the RTL is written or built rather than what it
does at its pins. They get no ARB-REQ row; each is checked where a check is possible.

| MAS text | Status | How |
| --- | --- | --- |
| §18.1 "All state (pointers, credits, prio_reg) is stored using always_ff @ (posedge clk)" | not met (ARB-BUG-001) | the RTL uses `always_ff @(posedge clk or posedge rst)`; the functional effect (asynchronous reset) is ARB-REQ-013, reproduced by `wrr_reset_glitch_test` |
| §18.1 "RTL uses always_comb for next-state and arbitration logic" | met (by reading) | `ref/rtl/weighted_round_robin.sv` uses `always_comb` for both |
| §18.1 "Lint-clean under standard tools" | not met under Verilator `-Wall` (recorded, not a gate) | `make rtl-lint` (`rtl_lint.txt`) lints the supplied RTL alone with every warning on and no waivers: 23 warnings (4 LATCH, 3 UNOPTFLAT circular-logic, 3 ALWCOMBORDER, 12 WIDTH, 1 UNUSEDSIGNAL). None changes behaviour in any regression run (scoreboard and assertions pass), so it is recorded here and not filed as a functional bug |
| §18.2 clock gating, §18.3 scan/DFT, §13 (no ECC/parity) | out of scope | not observable in RTL simulation |

## Configurations

| Build | N | PRIORITY_W | CREDIT_W | Why |
| --- | --- | --- | --- | --- |
| `default` | 32 | 4 | 8 | §15 defaults |
| `n4` | 4 | 4 | 8 | smallest power of 2 with a middle index |
| `n2` | 2 | 4 | 8 | below the §3 design range ("4 to 64 requestors") on purpose: §15 requires only a power of 2, and N = 2 is the smallest pointer wrap (no middle index, every scan skip 0 or 1), so a deliberate extension that stresses wraparound |
| `n64` | 64 | 4 | 8 | §12.4 "efficient up to N = 64" |
| `n128` | 128 | 4 | 8 | largest size §19 allows (D9) |
| `pw1` | 8 | 1 | 2 | narrowest legal weights (0 or 1) and credit counter (refill 2 in 2 bits); no middle weight |
| `pw2` | 8 | 2 | 3 | narrowest weights with a middle value, narrowest legal credit counter (refill 4 in 3 bits) |
| `pw6` | 16 | 6 | 7 | wide weights 0..63, narrowest legal credit counter (refill 64 in 7 bits) |
| `n128pw6` | 128 | 6 | 7 | both extremes at once: the largest N with the widest weights and the narrowest legal credit counter |
| `badcw` | 8 | 4 | 4 | illegal on purpose (refill 16 > 15): `make cfg-check` must fail with `WRR_CFG` |
| `badn` | 12 | 4 | 8 | illegal on purpose (not a power of 2): `make cfg-check` must fail with `WRR_CFG` |
| `badid` | 8 | 4 | 8 | illegal on purpose (ID_BITS = 4, not log2 N = 3, so `pointer_r`/`prio_id` could reach N: ARB-REQ-014/015): `make cfg-check` must fail with `WRR_CFG` |

## Tests

Every regression test runs on every legal build. The tests that draw stimulus from the
seed run with seeds 1, 7 and 42; `weights` is one of them (its heavy requestor, random
weights and sparse mask are drawn per seed, and the seed-drawn values are printed in
its log). The five directed tests (`model_selftest`, `smoke`, `spec_scenario`,
`spec_as_drawn`, `refill_update`) take no random input, so their stimulus is the same for every seed;
they run once per build (seed 1), because more seeds would repeat the same cycles. A run passes
only if the simulator exits 0, the log contains `TEST PASSED`, there is no
UVM_ERROR/UVM_FATAL (every assertion failure is a UVM_ERROR), no illegal bin was hit,
and both scoreboards compared at least the minimum number of non-reset cycles listed
(otherwise `WRR_SB_NOCHECK` or `WRR_SSB_NOCHECK`). Two run modes exist only to show that something fails and
never pass, whatever the run does: `+wrr_sva_silent` (checker efficacy) and `+wrr_alt_fd2..5`
(the alternative readings). They end through `$fatal` (`TEST NOT PASSED`), so a stray
plusarg turns a run red, never green.

| Test | Type | Stimulus and knobs | Spec § | Main checkers | Coverage targeted | Pass/fail | Requirements | Min. compared cycles | Last regression |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `wrr_model_selftest` | self-test | four hand-computed examples on the reference model only (round-robin + refill, weights 2/0 with the pointer held across a refill, held grant without ack, same-cycle update in a refill) | §6.1, §6.2, §6.3, §7.1 | `WRR_MODEL_SELFTEST` | none: checks the reference model only, so there is no DUT activity to sample | no error | none (model check) | 0 | pass 9/9 on 9 builds |
| `wrr_smoke_test` | smoke | weights 0 (reset), all requesting, every grant acked; 4·N cycles | §6.2, §6.3, §7.1 | SB, all SVA | `cp_event`, `cp_wrap` | pass criteria above | 001–005, 007, 008, 016 | 4·N | pass 10/10 on 9 builds |
| `wrr_spec_scenario_test` | directed | MAS §17 scenarios A–E on requestors 0..3, each after a reset, run under the §6–§8 rules (D1); `+wrr_scenario=<letters>` runs any subset (e.g. `+wrr_scenario=BD`); the regression runs all five (builds: test notes below) | §17 (under §6–§8, FD-1) | SB, all SVA | `cp_upt_kind`, `x_upt_kind_val` | pass criteria above | 003–007, 009, 010, 012 | 167 for A–E (A 20, B 35, C 21, D 47, E 44; the sum over the scenarios run) | pass 9/9 on 9 builds |
| `wrr_spec_as_drawn_test` | characterization (FD-1) | each §17 table driven row by row exactly as drawn, with the §17 `gnt_id` recorded next to the observed one per row (FD-1 table); `+wrr_scenario=<letters>` as above (builds: test notes below) | §17 (as drawn, FD-1) | SB, all SVA; `WRR_FD1` per-row record, `WRR_FD1_CHANGED` if the characterized rows change | none (characterization) | pass criteria above | 003, 004, 007, 009 | 31 for A–E (A 8, B 7, C 3, D 8, E 5) | pass 8/8 on 8 builds |
| `wrr_weights_test` | directed + seeded random | weight patterns all-0, all-max, i mod (max+1), middle and highest only, one heavy (index drawn from the seed), random (drawn from the seed); all requesting and acked; plus a sparse mask (stride 2–4 and offset drawn from the seed); 3 rounds each; then the longest waits (`wrr_long_wait_seq`, test notes below) | §6.1, §6.2, §14.2 | SB exact grant order; `a_wait_total` | `cp_quota_complete`, `x_id_weight`, `cp_weight`, `cg_fair.x_fair_weight` (`over_refill` and `near_bound` for each weight class), `cg_round` (whole quota used, interleaved, per weight class) | pass criteria above | 003, 011, 018, 019 | 6·3·N·(MAX_PRIO+2) | pass 27/27 on 9 builds; tracked XFAIL 2/2 |
| `wrr_ack_stall_test` | focused random | 2000 cycles, stall 85%, ack-without-grant 20% (outside the random ranges); then 500 cycles with only requestor N/2 requesting and stall 85% (long stalls with no competitor); then `wrr_stall_end_seq`: stalls of 1, 2, 4 and 8 cycles, alone and with a competitor, ended each way (ack, withdrawn, preempted, reset) | §5 (`ack`), §6.2 | `a_hold_without_ack`, `a_credit_frozen_without_ack`, `a_pointer_frozen_without_ack`, SB | `cp_stall_len`, `x_stall_len_pop`, `cp_stall_end`, `x_stall_end_pop`, `x_stall_len_end`, `cp_ack_without_grant` | pass criteria above | 006 | 2500 | pass 27/27 on 9 builds; tracked XFAIL 1/1 |
| `wrr_prio_update_test` | focused random | 3000 cycles, update 75%, idle 30%, stall 25% | §6.1, §11.1 | `a_prio_write`, `a_prio_frame`, `a_refill`, SB | `x_upt_kind_val`, `x_upt_kind_dir`, `cp_upt_in_round` | pass criteria above | 009, 010 | 3000 | pass 27/27 on 9 builds |
| `wrr_req_churn_test` | focused random | requests redrawn every cycle (hold 0%), first sparse (2%), then dense (98%), stall 35% | §6.3, §7.1 | `a_select`, `a_hold_without_ack`, SB | `x_req_event`, `cp_skip`, `cp_stall_end.by_preempted` | pass criteria above | 002, 003, 006, 019 | 2000 | pass 27/27 on 9 builds |
| `wrr_reset_test` | directed + random | 4 traffic segments (update 20%, so weights are programmed), each followed by a reset of 1–4 cycles; resets coincide with all requests, ack and `prio_upt` (to index N-1 or 0), and one reset has ack high with nothing requesting | §10.2, §10.3 | `a_reset_values`, SB model reset | `cg_reset`, `cp_stall_end.by_reset` | pass criteria above | 012, 013 | 800 | pass 27/27 on 9 builds; tracked XFAIL 2/2 |
| `wrr_random_test` | constrained random | 8 segments of 500 cycles; knobs drawn by `randomize()` under `wrr_traffic_seq::c_ranges` (request 5–95%, all-request 0–30%, idle 0–20%, stall 0–60%, ack-without-grant 0–10%, update 0–30%, hold 0–90%, reset 0–2% with at most 30 reset cycles per segment, so resets land at random points with whatever req/ack/update the cycle carries) | §5, §6.1–§6.3, §7.1, §9.2, §10.2, §10.3, §11.1, §14.2, §16.1 | SB, all SVA | all covergroups | pass criteria above | 001–012, 016, 018, 019 | 8·470 | pass 27/27 on 9 builds; tracked XFAIL 1/1 |
| `wrr_refill_update_test` | directed | all requesting: a weight written in exactly the refill cycle, then two rounds. Three cases raise requestor 0, N/2 or N-1 from 0 to MAX_PRIO; a fourth lowers N/2 from MAX_PRIO to 0 | §6.1, §6.2, §11.1 (D4) | SB grant order (target must get MAX_PRIO+1, resp. 1, grants), `a_refill` | `c_upt_in_refill`, `x_upt_kind_val.other_refill_*` | pass criteria above | 010, 011, 018 | 4·(3N+2·MAX_PRIO+3) | pass 9/9 on 9 builds |
| `wrr_reset_glitch_test` | negative (expected fail) | weights 2, five grants, then a 1 ns `rst` pulse between edges, then all requesting | §5, §10.2 | SB, SSB, `a_prio_frame`, `a_consume_frame` | `rst_glitch=` pulse count (`wrr_reset_sva`, from the pin's own events); the edge-sampled monitor cannot see a pulse between edges | must fail with `WRR_SB_MISMATCH` on `default` and `n64` (`make known-bug`) | 013 | 4·N | failed as required 2/2 |
| `cfg-check` | negative (configuration) | `wrr_smoke_test` on three illegal builds: `badcw` (CREDIT_W too narrow), `badn` (N = 12, not a power of 2), `badid` (ID_BITS = 4 for N = 8) | §15, §16.1 | env config check; SVA time-0 checks (CREDIT_W width, power-of-2 N, ID_BITS = log2 N) | none: rejected at elaboration (time 0), nothing is simulated | must fail with `WRR_CFG` (`make cfg-check`) | 014, 015, 017 | — | 3/3 rejected as expected |

Test notes:

- `wrr_spec_scenario_test` is the §17 scenario on the builds with PRIORITY_W ≥ 4
  (`default`, `n4`, `n64`, `n128`, `pw6`, `n128pw6`), where the weights up to 8 are
  used exactly as written. On `pw1` and `pw2` the weights above MAX_PRIO are
  clamped, so there it is extra directed traffic, not the §17 scenario; on `n2`
  the request bits for requestor 2 fall outside the 2-bit vector, so only
  requestors 0..1 take part.
- `wrr_spec_as_drawn_test` needs requestors 0..3, so it runs on the 8 builds with
  N ≥ 4. On `n2` the regression lists it `N/A` and does not run it (the test
  itself would drive nothing there and log `WRR_FD1` not applicable). It passes
  or fails like every test (scoreboard and SVA under §6–§8); the §17 `gnt_id`
  values are recorded, not required, and the observed rows are checked against
  the characterized ones (`WRR_FD1_CHANGED`).
- `wrr_weights_test` ends with `wrr_long_wait_seq`: the heavy requestor uses its
  only credit and waits until the others have used theirs, with its own weight
  at 0, middle and max, once near the ARB-REQ-019 bound and once short of it.

Checker efficacy is shown separately: `make checkers` injects 11 faults into copies of
the RTL (or uses its `+bug` path) and requires each to be caught by its intended checker
(list in `README.md`). It then reruns every mutant with all assertion failures silenced
(`+wrr_sva_silent`; the coverage collectors stay built but skip any sample that would hit
an illegal bin, which would otherwise stop the simulation first), on its own test and on `wrr_random_test` seed 1, and reports
which ones the scoreboard catches alone (`SB-ALONE`) and which only an assertion sees
(`SVA-ONLY`), so the scoreboard's own detection is shown, not inferred. In the same runs it
records whether the state scoreboard also reported a mismatch (`STATE-SCOREBOARD` total);
a fault that changes only `gnt_id` (M4, M10) leaves every register right, so only the pin
scoreboard can see it.

## Coverage closure

The coverage records what happened; it does not model the arbiter and is not a
checker. It keeps no credits, no round quota and no pointer: refill, selection
and pointer movement exist only in the reference model (scoreboard) and the
assertions. Its state is observation of the pins: the weights last written on
`prio_upt`, the weight in force for each requestor (the weight as written up to
and including the last no-grant cycle, D4: every no-grant cycle refills all
credits from it, §6.2), the last consumed winner (the skip reference), grants
per requestor since the last no-grant cycle, and wait and stall counters. That state only
chooses the bin a sample falls in. Illegal bins mark outcomes the MAS forbids,
read off the pins: two grant bits, a grant to a requestor that is not
requesting, `gnt_id` not naming the `gnt_w` bit (one cycle each; they mirror
`a_gnt_onehot0`, `a_gnt_to_requestor`, `a_gnt_id_match`), and a second cycle
with requests and no grant right after a refill (`cg_progress.no_progress`,
§6.2, §9.2; mirrors `a_progress_after_refill`). None of them uses a predicted
value. The round-quota bound is checked by the assertions (`a_gnt_has_credit`,
`a_consume_credit`) and the scoreboard, not by coverage bins. The white-box
collector `wrr_state_coverage` adds one illegal bin read off the DUT registers:
a credit refilled above 2^PRIORITY_W, which no weight gives (MAS §6.2, §15).
Every coverpoint has a comment giving its
requirement or intent.

Every build is compiled with `--coverage-user`, so each run writes its covergroup
bin counts and cover-property hits to `<test>_s<seed>.dat`. `make cov-summary`
(`scripts/cov_merge.py`) merges all runs of a configuration with
`verilator_coverage` and prints, per covergroup, the bins hit over the whole
regression, every bin never hit (a hole), illegal-bin hits, and cover properties
never hit. A bin whose value range is empty on a build (on `n2`, `cp_id_class.mid` =
[1:N-2] = [1:0]; on `pw1`, `cp_weight.mid` = [1:MAX_PRIO-1] = [1:0]) is not a hole:
`cov_merge.py` evaluates the bin ranges of the four coverage files with the build's N and
MAX_PRIO, lists each such bin and every cross bin built on it as `n/a` with its empty
range, leaves it out of the percentage, and reports a hit on one as an error. One bin
has values but cannot occur on `n2`: `x_stall_end_pop.by_preempted_x_many` (with N = 2
the held requestor's only competitor already requests when the stall starts, and
without an ack neither eligibility nor scan order changes); `cov_merge.py` lists it
`n/a` with that reason (its UNREACHABLE table) in the same way. No other bin is
excluded. Each run also prints `FCOV <path>.<cg> samples=<n> pct=<p>` for each of the
eight covergroups, named by the path of the component that holds it. Four subscribers on
the monitor's port hold them: `uvm_test_top.env.cov` (`wrr_coverage`: `cg_cycle`,
`cg_reset`), `uvm_test_top.env.grant_cov` (`wrr_grant_coverage`: `cg_grant`),
`uvm_test_top.env.temporal_cov` (`wrr_temporal_coverage`: `cg_temporal`) and
`uvm_test_top.env.fair_cov` (`wrr_fair_coverage`: `cg_fair`, `cg_round`,
`cg_round_mix`, `cg_progress`). All four are built in every run and read one shared pin history,
`wrr_pin_history`, so it is kept in one place; in the scoreboard-alone efficacy runs
(`+wrr_sva_silent`) they skip, and count (`illegal_skipped=`), a sample that would hit an
illegal bin, so the run reaches the scoreboard's compare. `samples=0` means
the covergroup was not exercised in that run, whatever the percentage. A run that
ends early (UVM_FATAL, the error limit or an illegal bin) prints the lines before it stops.

| Covergroup | Content | Goal (merged, each legal build) | Main contributing tests |
| --- | --- | --- | --- |
| `cg_cycle` | event × request population, update kind × value (`x_upt_kind_val`: an update to the granted requestor or to another one, during ack, stall, idle and refill, with each value class: 0, 1, middle, largest; weight 1 has its own bin), update kind × direction (`x_upt_kind_dir`: the new weight is higher than, lower than or equal to the old one), update id, update to a requestor already granted in the current round, ack without grant; illegal: multi-grant, grant to an idle requestor, `gnt_id` not naming the `gnt_w` bit | 100% of bins, 0 illegal hits | `wrr_random_test`, `wrr_req_churn_test`, `wrr_prio_update_test` |
| `cg_grant` | every id served, id class × weight class, wrap, complete quota per weight class (the weight class is the weight in force; a weight written in a granted cycle applies from the next refill; every no-grant cycle starts a round), scan skip distance (0, 1, up to N/2, further, and the same winner again, N-1; `one` is empty on `n2`, where a skip of 1 is the same winner), weight × wait before the grant; the first consumed grant after a refill against later ones, × skip distance (`x_refill_skip`) and × wrap (`x_refill_wrap`): where the scan starts after a refill (D5) | 100% | `wrr_weights_test`, `wrr_random_test` |
| `cg_temporal` | stall-run length × competing requestors; how a stall ends (ack, request withdrawn, preempted by a new requestor earlier in scan order, reset) × competing requestors (`x_stall_end_pop`) and × stall length (`x_stall_len_end`); request-to-grant wait (none, up to N/2 cycles, up to N, longer) | 100% | `wrr_ack_stall_test` (incl. `wrr_stall_end_seq`, every end alone and with a competitor), `wrr_random_test`, `wrr_reset_test` |
| `cg_reset` | reset with/without traffic, with ack, with update, with programmed/default weights; crosses `x_reset_traffic_prog` (traffic × weights), `x_reset_traffic_ack` (ack with and without requests pending) and `x_reset_upt_prog` (weight write during reset × weights) | 100% | `wrr_reset_test` |
| `cg_fair` | per grant: grants to others since this requestor's previous grant (none, within one pass 1..N-2, a full pass N-1, more than N-1 only across a refill, and near the overall bound: from (N-1)·2^PRIORITY_W, every other requestor using a full quota of the highest weight, up to the bound (N-1)·(2^PRIORITY_W+1)), crossed with the weight class in force for the granted requestor (zero, middle, max; `x_fair_weight`), ARB-REQ-019; a wait past the bound is `a_wait_total`'s failure, not a bin (the wait count depends on where this collector places refills) | 100% | `wrr_weights_test`, `wrr_random_test` |
| `cg_round` | per requestor at the no-grant cycle that ends a round (every no-grant cycle refills): the whole quota (weight + 1 grants) used, per weight class (`cp_round_full`); the whole quota used with other requestors' grants in between (`cp_round_full_mixed`, the interleaved round-robin case; a weight-0 quota is one grant, so middle and max only); part of it used before the round ended (`cp_round_partial`). The weight class is the weight in force in that round (a weight written in a granted cycle applies from the next refill). More than weight + 1 grants in a round is not a bin: the weight in force depends on this collector's reading of when a written weight takes effect (D4), so the bound is checked by `a_gnt_has_credit`, `a_consume_credit` and the SB only. ARB-REQ-011, 018 | 100% | `wrr_weights_test`, `wrr_random_test`, `wrr_req_churn_test` |
| `cg_round_mix` | per round, at the no-grant cycle that ends it: which weight classes (0, middle, highest) had a requestor that used its whole quota in that round, two or three classes side by side (`cp_full_classes`: zero_mid, zero_max, mid_max, all; MAS §14.2, §17 Scenario D). `mid` needs MAX_PRIO ≥ 2 and `all` also N ≥ 3: n/a on pw1, and `all` on n2, ARB-REQ-011, 018 | 100% | `wrr_weights_test` (its middle-and-highest pattern gives mid_max), `wrr_random_test` |
| `cg_progress` | the cycle after a refill (requests, no grant): grant consumed, grant held without ack, no request; illegal: requests and still no grant (`no_progress`, also `a_progress_after_refill`) | 100% | `wrr_random_test`, `wrr_ack_stall_test`, `wrr_req_churn_test` |
| `cg_s_pointer` | white-box (`wrr_state_coverage`, from the state agent): pointer position (0, middle, N-1); forward distance of each move (held, one, several: a skip); a move that passes N-1 (wrap); move length × wrap (`x_s_move_wrap`) | 100% | `wrr_random_test`, `wrr_req_churn_test` |
| `cg_s_credit` | white-box: each credit change (consumed to 0, consumed and above 0, risen from 0, risen over a leftover credit) and the level a rise reached, i.e. the weight a refill used read off the register (weight 0, middle, largest); illegal: a refill above the largest quota 2^PRIORITY_W (`over_quota`, MAS §6.2, §15) | 100%, 0 illegal hits | `wrr_weights_test`, `wrr_random_test` |
| `cg_s_prio` | white-box: each weight register change (new value 0, middle, largest; up or down) and whether the same register had already changed since the last refill (`rewrite_before_refill`, D4); new value class × first write or rewrite (`x_s_prio_rewrite`) | 100% | `wrr_random_test`, `wrr_refill_update_test` |
| cover properties | every `c_*` antecedent cover in `wrr_pin_sva` and the four tier-2 modules hit, including `c_wait_past_pass` (`a_wait_bounded`'s long case: a wait of more than N-1 grants to others, from the pins) and `c_wait_eligible_long` (a requestor with credit waiting at least N/2 grants to others) and `c_wait_total_long` (a wait longer than N-1 grants, so it spans a refill: `a_wait_total`'s long case) and `c_refill_leftover` (a refill replacing the unused credit of a requestor that is not requesting) and `c_consume_other` (a consume of another requestor while i holds credit, `a_consume_frame[i]`'s antecedent) and `c_reset_after_grant` (a reset edge right after a grant from a non-reset state, `a_reset_is_sync`'s antecedent) | 32/32 | `wrr_random_test`, `wrr_reset_test`, `wrr_weights_test` |

Closure rule: a hole in the merged result is closed with stimulus, or recorded in
`README.md` as unreachable for that build with the reason. The only hole of the first
merged run (a stall of 8+ cycles with a single requestor) was closed by the
single-requestor segment of `wrr_ack_stall_test`. The next run left one hole on
`n64` only (an update to weight 0 in a refill cycle with requests), closed by the
weight-lowering case of `wrr_refill_update_test`. After `cg_fair` gained the weight
cross (`x_fair_weight`), the CI run of 2026-12-09 left one hole on `n128pw6` only
(`over_refill_x_max`: a max-weight requestor waiting more than N-1 grants; with
128 requestors and weights to 63 the random traffic did not produce it), closed by
a directed step of `wrr_weights_test`, now `wrr_long_wait_seq`, which reaches
`over_refill` and `near_bound` for every weight class on every build.

Merge integrity: `make regress` deletes each build's old `.dat` files before it
runs, and `cov_merge.py` sums counts per bin and reports any bin that appears
under two different source keys (a run from an older build). This was added
after a merge that included `.dat` files left from an earlier test list. Their
bins, recorded at older source lines, overwrote live counts, and 10 `cg_cycle`
cross bins were wrongly reported as holes. `coverage.txt` prints the clash
count (0 on every build).

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | §17 scenario tables contradict the §6–§8 rules: A assumes credits of 1 after weights 4 are written (but every idle cycle refills with the new weight, so credits are 5) and shows a refill after two grants; D and E say "higher weight wins", where the scan picks the first eligible requestor from the pointer. | Follow the normative text of §6–§8. `wrr_spec_scenario_test` runs A–E under those rules; the sequence comments give the predicted state. |
| D2 | §14.2 says weight 0 "does not get replenished"; §6.2/§7.1/§14.2 give refill = prio+1. | Use prio+1, so weight 0 gets one grant per round. The formula appears in three places. |
| D3 | What happens to a grant that is not acked? §6.2 consumes credit "only ... upon ack=1" and §5 defines `ack` as "grant was accepted"; §6.3 moves the pointer to i+1 whenever a requestor i is found, with no ack condition. | Nothing changes, pointer included: an unaccepted grant is not a decision that took effect (§5, §6.2). The §6.3 reading is a recorded conflict, FD-4, with its own tracked expected failure. |
| D4 | Is an update in the same cycle as a refill used by that refill? | Yes: updates "do not interfere with arbitration" (§11.1) and may coincide with ack (§6.1). |
| D5 | §7.1 says "always increment pointer after decision", but §6.3 moves it only on a match. | The pointer is unchanged by a refill cycle (§6.3 is specific); the model self-test and `a_refill_pointer` pin this down. |
| D6 | Outputs during reset, and `gnt_id` when there is no grant, are unspecified by §5–§16: §10.3 gives reset values only for internal state, and §6.3/§7.1 set `gnt_id` only when an eligible requestor is found. The §17 Scenario A table shows `gnt_id` 0x0 on its no-grant cycle. | Testbench assumption: `gnt_id` is 0 on every no-grant cycle. Where §5–§16 are silent, §17 is the only source, so it is used; FD-1 sets §17 aside only where it contradicts §6–§8, which this does not. Checked by the scoreboard and `a_gnt_id_idle` (mutant M10). If the spec owner rules `gnt_id` don't-care without a grant, `+wrr_d6_dontcare` turns both checks off with no code change (in `wrr_pin_sva` also the parameter `CHECK_GNT_ID_IDLE`); the run prints `WRR_SVA_MODE` and `WRR_SB_MODE` lines at time 0, and the regression runs `wrr_smoke_test` once with it to show the switch works (Known gaps, question 5). `gnt_w` must be 0 when no grant. Outputs during reset are not compared. |
| D7 | Ack with no grant (§16.2 suggests an integrator `illegal_ack`). | Legal stimulus with no extra effect; covered by `cp_ack_without_grant`. |
| D8 | The RTL updates its flops `#2` after the edge; the spec has no delays. | Cycle-level checking only: the monitor samples just before each rising edge. The `#2` is ignored in simulation because of a Verilator defect (see README). |
| D9 | §12.4 says "works efficiently up to N = 64"; §19 says it "does not scale well beyond 128 requestors"; §15 only requires a power of 2. | N = 128 is legal and is built (`n128`); larger N is outside the stated range. |
| D10 | Reset coinciding with `ack` or `prio_upt` is not described. | Reset wins (§10.2 "all internal state ... is reset"): after any reset edge the state is the §10.3 reset state. |
| D11 | When are credits refilled? §4.1 "Credits are decremented upon grant and refilled when exhausted" and §14.2 "Each requestor is credited with prio + 1 tokens when its credit reaches 0" read as a per-requestor refill; §6.2 "When no requestor is eligible, all credits are replenished to prio + 1", §7.1 ("If no match: Refill credit with prio + 1, no grant") and §8.2 (REPLENISH "Refills all credits") give one global refill. | Global refill, only in a cycle where no requestor is eligible (§6.2, §7.1, §8.2: the algorithm's own steps, stated three times); §4.1 and §14.2 are summaries. A per-requestor refill would let a requestor that reaches 0 be refilled at once and served again, so its share would no longer follow its weight, against §14.2's own "grants proportional to its priority weight". Checked by `a_refill`, `a_gnt_has_credit` and the scoreboard. The per-requestor reading is a recorded conflict, FD-5, with its own tracked expected failure. |
| D12 | §7.2 lists `req` as "One-hot per requestor"; §5 defines it as "Requestor request lines. One bit per requestor", and §6.3, §7.1 and the §17 scenarios have several requestors asserting `req` in the same cycle. | `req` is an independent bit per requestor: any number of bits may be set at once (§5, §6.3, §17). The §7.2 note is read as "one bit per requestor"; only `gnt_w` is one-hot (§5, §7.2, `a_gnt_onehot0`). Every test drives multi-bit `req` vectors (`cp_busy_req_pop`: one, several, all), and the scoreboard and `a_select` check the scan over them. |
| D13 | §9.2 and §12.2 give the grant latency as "1 cycle"; §5 says outputs are valid "during the same cycle as their corresponding inputs" and §9.1 produces `gnt_w`/`gnt_id` in Stage 0. | "1 cycle" is read as the Stage-0 grant: the grant for the requests of a cycle is visible in that same cycle (§5, §9.1 are specific), and it takes effect at the edge that ends it. The scoreboard compares each cycle's grant with that cycle's requests (ARB-REQ-016); a reading with the grant one cycle later would fail every compare. Not yet raised with the spec owner. |

### Formal deviations (spec conflicts decided here)

Five of the decisions above choose between two statements of the MAS that
contradict each other. The specification owner has not ruled on them, so each one
is recorded as a formal deviation. Each record gives the decision, the evidence
that the environment and the RTL follow it, and what would change if the owner
ruled the other way. Sign-off accepts them as deviations, not as resolved.

| ID | Conflict | Decision | Evidence | If ruled the other way |
| --- | --- | --- | --- | --- |
| FD-1 (D1) | §17 scenario tables (credits 1 after writing weights 4; "higher weight wins" in D and E) vs the §6–§8 rules (every no-grant cycle refills with prio+1; the first eligible requestor from the pointer wins) | §6–§8 | `wrr_spec_scenario_test` runs scenarios A–E. DUT, reference model and assertions agree on every cycle under §6–§8. The sequence comments give the state §6–§8 predict at each step. Part 2 drives each §17 table as drawn and records, per row, the §17 `gnt_id` next to the observed one (table below; `WRR_FD1` lines in the log). The observed rows are pinned: if they change, `WRR_FD1_CHANGED` fails the run | If §17 is normative, the RTL is wrong for A, D and E: refill and selection would need new rules (weight-ordered selection), and `wrr_ref_model.select`/`refill`, `a_select` and `a_refill` change. No single executable alternative exists: §17 contradicts itself (scenario A's credits of 1 after writing weights 4 cannot coexist with the §6.2 refill it also relies on), so a written ruling is needed before a second model is built. The questions for the spec owner are listed under Known gaps. |
| FD-2 (D2) | §14.2 "weight 0 does not get replenished" vs refill = prio+1 (§6.2, §7.1, §14.2) | prio+1: weight 0 gets one grant per round | `wrr_weights_test` all-0 pattern; `cp_weight.zero`, `cp_quota_complete.zero` hit on every build; `a_refill` holds on every refill | If weight 0 means "no grants", the RTL is wrong for every zero-weight requestor; the refill rule, `a_refill` and the model's `refill` change, and ARB-REQ-018 is inverted. The alternative is ready and runs in every regression as a tracked expected failure: `wrr_weights_test` seed 1001 with `+wrr_alt_fd2` (refill = prio, so weight 0 is never replenished) must fail with `WRR_SB_MISMATCH`. |
| FD-3 (D5) | §7.1 step 5 "always increment pointer after decision" vs §6.3 (the pointer moves to i+1 only when a requestor i is found) | §6.3: a refill cycle does not move the pointer | `a_refill_pointer` in every run (antecedent counted as `refill_with_req`); model self-test case 2 (pointer held across a refill) | If §7.1 is normative, the RTL is wrong after every refill: the grant order after each refill shifts by one. `a_refill_pointer` would expect pointer+1, and the model's `step` would change. The alternative is ready and runs in every regression as a tracked expected failure: `wrr_random_test` seed 1002 with `+wrr_alt_fd3` (the model moves the pointer in refill cycles) must fail with `WRR_SB_MISMATCH`. |
| FD-4 (D3) | §6.3 "Pointer moves to (i + 1) % N for next cycle" whenever a requestor i is found (no ack condition) vs §6.2 "Credit decremented only ... upon ack=1" and §5 (`ack`: "grant was accepted") | D3: without ack nothing changes, pointer included (§5: a grant that is not accepted has not taken effect; §6.2: no credit is consumed without ack) | `a_credit_frozen_without_ack`, `a_pointer_frozen_without_ack` and `a_hold_without_ack` in every run; `cp_stall_len`, `cp_stall_end` | If §6.3 is normative, the RTL is wrong after every unacknowledged grant: the next grant would start the scan one past the stalled winner. The alternative is ready and runs in every regression as a tracked expected failure: `wrr_ack_stall_test` seed 1003 with `+wrr_alt_fd4` (the model moves the pointer on a grant without ack, keeping the credit) must fail with `WRR_SB_MISMATCH`. |
| FD-5 (D11) | §14.2 "Each requestor is credited with prio + 1 tokens when its credit reaches 0" and §4.1 "refilled when exhausted" (per requestor) vs §6.2 "When no requestor is eligible, all credits are replenished to prio + 1", §7.1 and §8.2 (global) | D11: one global refill, in a cycle where no requestor is eligible | `a_refill`, `a_consume_credit` and `a_consume_frame` in every run (a consumed grant only decrements, so a credit that reaches 0 stays 0 until the refill); `c_refill_with_req`, `c_refill_leftover` | If §14.2 is normative, the RTL is wrong whenever a requestor uses its last credit: it would be refilled at once and stay eligible, with no refill cycle while anyone requests. `a_consume_credit` and the model's `step` would change. The alternative is ready and runs in every regression as a tracked expected failure: `wrr_weights_test` seed 1004 with `+wrr_alt_fd5` (the model refills a requestor when its credit reaches 0) must fail with `WRR_SB_MISMATCH`. |

**Raised with the spec owner.** FD-1 to FD-4 were sent to MooresLab on 2026-12-09
through the benchmark feedback channel, FD-5 and the D6 question (Known gaps, 5 and 6)
later the same day; no ruling yet. Until a ruling arrives the
decisions above stand, and the alternatives of FD-2 to FD-5 run in every
regression as tracked expected failures, so a ruling is a plusarg change.

Why each reading was chosen:
- FD-1: §6–§8 are the only rules complete enough to execute (refill, selection,
  pointer, each with its condition). Scenarios D and E need a weight-ordered
  selection that no section defines, and A and B match §6–§8 drawn one cycle late
  (table below).
- FD-2: the refill formula prio+1 is stated in §6.2 and §7.1 and in §14.2 itself;
  only the one phrase in §14.2 says otherwise.
- FD-3: the closest call of the five. §7.1 step 5 and §14.2 ("pointer
  advancement even during refill") support moving the pointer on a refill;
  §6.3, the section that defines the pointer, moves it to i+1 only when a
  requestor i is found. §6.3 is kept because it is the section that defines the
  pointer, and a definition takes precedence over a step list (§7.1) and a summary
  sentence (§14.2). The RTL also moves the pointer only on a match; that agreement
  is not evidence for the reading, so the §7.1 reading runs in every regression
  (`+wrr_alt_fd3`), so a ruling either way changes one plusarg.
- FD-4: §5 defines `ack` as "grant was accepted" and §6.2 consumes a credit only
  on it; moving the pointer on a refused grant would move it past a requestor
  that was not served.
- FD-5: §6.2, §7.1 and §8.2 define when a refill happens and all three make it global.
  Refilling a requestor the moment it reaches 0 would keep every requestor eligible, so
  weights would no longer limit anyone's share, against §14.2's own "number of grants
  proportional to its priority weight".

**FD-1 per scenario.** `wrr_spec_as_drawn_test` (builds with N ≥ 4) drives
each §17 table exactly as printed: after a reset, the stated initial weights are written
while requestor 0 holds an unacknowledged grant (so no refill happens and the credits
stay at the reset value 1, as scenario A states), then one cycle per table row with the
row's `req`, `ack` and update columns, plus one extra row. "−" is no grant. "As printed"
compares row k with the grant observed in row k; "one cycle later" compares it with
row k+1, i.e. it reads the table as if its grant columns were drawn one cycle late.
The observed rows are the §6–§8 result (the reference model predicts the same rows,
so the scoreboard passes them); the test logs these lines and fails with
`WRR_FD1_CHANGED` if the observed rows ever differ from this table.

| Scenario | §17 `gnt_id` per row | Observed `gnt_id` (+ extra row) | Agree as printed | Agree one cycle later | Divergence |
| --- | --- | --- | --- | --- | --- |
| A (weights 4/4/4, credits 1) | 1 2 − 1 | 1 1 2 − (1) | 1/4 | 4/4 | The table matches if its grant columns are read one cycle late: row 1's grant to #2 appears in the RTL in row 2, after #1's ack. Under §6–§8 a held grant is shown in the same cycle as its request (§5 "outputs are valid during the same cycle"). |
| B (#2 := 8 mid-stream) | 0 0 2 | 0 0 0 (2) | 2/3 | 3/3 | Same one-cycle shift: #2 is granted the cycle after #0's ack. The new weight plays no part in these rows ("#2 now has higher weight and wins next" is pointer order, not weight). |
| C (#1 := 6 during ack) | 0 1 | 0 1 (1) | 2/2 | 1/2 | Agrees as printed. |
| D (weights 2/8/1) | 1 0 2 1 | 0 0 1 2 (2) | 1/4 | 1/4 | "#1 wins — highest weight": the RTL scans from the pointer (§6.3), so #0 wins first; weight sets how many grants a requestor gets per round, not who wins a cycle. Matches neither reading. |
| E (#0 := 8, #1 := 1 under load) | 1 2 0 0 | 0 0 1 1 (2) | 0/4 | 0/4 | Same as D (weight-ordered selection); matches neither reading. |

So A and B describe the §6–§8 behaviour drawn one cycle late, C agrees, and D and E
describe a weight-priority selection that nothing else in the MAS defines. All five
stay a tracked deviation until the specification owner rules (Known gaps, question 1).

## Stimulus, timing and completion

- Clock 10 ns. The driver applies `req`/`prio*`/`rst` 1 ns after the rising edge, and `ack` at the falling edge from the grant then visible. The monitor samples every pin with `#1step` at the rising edge.
- A cycle with no pending item is a defined idle cycle: no weight update, `ack` low, `req` and `rst` unchanged (so a gap never invents a request change or a reset edge). The driver counts these cycles (`idle_cycles_no_item=`). In the regression they occur only in the 5-cycle drain at the end of each test.
- Traffic knobs: request density, all-request and idle cycles, request holding, stall rate, ack-without-grant, update rate. Weights are drawn as 0, max, or uniform. Per-cycle draws use `$urandom_range`, because `dist` weights are ignored by this tool; the knobs themselves are `rand` with range constraints, solved by `randomize()` in `wrr_random_test`.
- Seeds: `+verilator+seed+N`. The gating regression uses the fixed seeds 1, 7, 42, so its results are reproducible. `make sweep` (`scripts/sweep.sh`, part of every evidence run, `seed_sweep.txt`) runs the random tests on 5 fresh seeds derived from the UTC date; a failing seed is reproduced with `make run TEST=<test> SEED=<seed>` and added to the gating list once its cause is fixed or recorded. Every log prints its seed, configuration and traffic knobs.
- End of test: any UVM_ERROR/UVM_FATAL, including all assertion failures (reported as `WRR_SVA`) and illegal-bin hits, and fewer compared cycles than the test's minimum (`WRR_SB_NOCHECK`), fail the run with a nonzero exit. A 20 ms timeout guards against hangs.

## Sign-off criteria

Verification of this block is complete when all of the following hold, each shown
by a captured run in `docs/results/` (`make evidence`):

| # | Criterion | Evidence | Status |
| --- | --- | --- | --- |
| 1 | Every requirement ARB-REQ-001..019 has at least one checker and one test that exercises it (table above; `make plan-csv` checks every link in both directions) | this plan, `plan_check.txt` | met |
| 2 | Regression on 9 legal builds: 6 random tests × seeds 1, 7, 42 plus 5 directed tests once = 23 runs per build (22 on `n2`, where `wrr_spec_as_drawn_test` is N/A), 206 in all; all pass with zero UVM_ERROR/FATAL and every test's minimum compared cycles; the FD-2 to FD-5 alternative readings (4 runs on `default`) and the unwaived ARB-BUG-001 run (`wrr_reset_test` seed 1006 without `+waive_ARB_BUG_001`, 1 run on `default`) fail as tracked expected failures, and the D6 switch run (`wrr_smoke_test` with `+wrr_d6_dontcare`, 1 run on `default`) passes: 212 runs in all. Every other run carries the counted waiver `+waive_ARB_BUG_001` (`scripts/run_test.sh`) | `regression.txt`, `runs.txt` | met (206/206 pass, 5/5 XFAIL as expected, D6 run pass) |
| 3 | Merged functional coverage: 100% of bins on every legal build, 0 illegal-bin hits, 0 key clashes (no stale run merged), 32/32 cover properties hit | `coverage.txt` | met on all 9 builds (bins with an empty range on `n2`/`pw1`, and the one unreachable bin on `n2`, listed as n/a; 0 of 5 illegal bins hit) |
| 4 | Every known RTL defect reproduced by a test that fails with its signature, and reported in `bugs.md` | `known_bugs.txt` | met (ARB-BUG-001) |
| 5 | Illegal configurations rejected at time 0 | `cfg_check.txt` | met (`badcw`, `badn`, `badid`) |
| 6 | Checker efficacy: every injected fault caught by its intended checker | `checkers.txt` | met (11/11); the scoreboard's own detection with assertions silenced is listed per mutant (11/11), and the state scoreboard's in the same runs (9/11: M4 and M10 change only `gnt_id`) |
| 7 | Every ambiguity recorded with a decision (D1–D13); every spec conflict a recorded formal deviation (FD-1..5) | this plan | met, with FD-1..5 open for the spec owner (asked 2026-12-09) |
| 8 | X/Z on the inputs: not checkable with the 2-state simulator (Known gaps); uninitialized state is covered by `make xinit` instead | `xinit.txt` | waived: tool limitation, not a design question. Planned item XZ-1 (Known gaps) names the check, its owner and its reopen trigger |

A failing criterion blocks sign-off; apart from criterion 8 (a tool limitation), nothing is waived. ARB-REQ-013 is the only
requirement the RTL does not meet (ARB-BUG-001); it is signed off as "bug found and
reported", not as passing.

## Known gaps

- Two-state simulation: X/Z driven on the inputs is not checked (Verilator is a 2-state
  simulator, so `$isunknown` checks would be vacuous; Icarus, the 4-state simulator in
  the toolchain, cannot compile the RTL's unpacked-array assignments and `break`).
  Uninitialized state is covered instead: `make xinit` builds with
  `--x-assign unique --x-initial unique` and runs `wrr_smoke_test`, `wrr_reset_test`
  and `wrr_random_test` on seeds 1, 7, 42, 1001, 2002 with `+verilator+rand+reset+2`,
  so every register and every X the RTL assigns starts at a random value: all pass,
  so the reset sets all state (ARB-REQ-012). An RTL copy whose reset leaves `pointer_r`
  alone fails the same flow with `WRR_SB_MISMATCH`; the zero-initialized default build
  cannot notice it (`xinit.txt`). X on the inputs remains open, as planned item XZ-1:
  - **XZ-1, X/Z on the inputs.** Check: drive X on `req`, `ack`, `prio_upt`, `prio` and `prio_id`
    outside reset, one input at a time, and require `gnt_w`/`gnt_id` to stay known and the
    weights, credits and pointer to stay unchanged except as the known bits allow. The
    checkers for it are already in place: `a_no_x_rst`, `a_no_x_inputs` and `a_no_x_outputs`
    in `wrr_pin_sva` (inert under 2-state Verilator, where no signal can hold X), the existing
    frame assertions on the state, 4-state (`logic`) pin fields in the monitor's item, and
    `!==` compares in the scoreboard, so an X on an output is a mismatch. What is missing is
    only a simulator that can drive X into this RTL. Owner: the
    verification owner of this environment. Reopen trigger: a 4-state simulator that compiles
    the RTL (a commercial simulator, or an Icarus release that accepts its unpacked-array
    assignments and `break`), or a formal X-propagation run on the RTL, whichever is available
    first. Until then sign-off criterion 8 records it as waived.
- The RTL's `#2` output delay is not simulated (D8).
- Spec-owner rulings needed (FD-1..5 and D6, asked on 2026-12-09; each decision is ours until ruled): (1) are the
  §17 scenario tables normative over §6–§8? (2) does a weight of 0 get one grant per
  round (§6.2 formula) or none (§14.2 "does not get replenished")? (3) does a refill
  cycle move the pointer (§7.1 step 5) or not (§6.3)? (4) does a grant without ack
  move the pointer (§6.3 has no ack condition) or not (§6.2, §5)? The alternative
  readings of (2), (3), (4) and (6) already run as tracked expected failures, so a ruling against our reading
  turns into a one-plusarg change. (5) Is `gnt_id` 0 on a no-grant cycle (§17 Scenario A) or
  don't-care (D6)? (6) Is a requestor refilled on its own when its credit reaches 0 (§14.2,
  §4.1) or only with all the others when nobody is eligible (§6.2, §7.1, §8.2; FD-5)?
