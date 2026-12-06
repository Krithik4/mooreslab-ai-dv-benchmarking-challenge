# Weighted Round Robin Arbiter: test plan

Source: `ref/spec/weighted_round_robin_mas.pdf` (WRR-MAS-001 v1.2); sections are cited as §n.
DUT: `ref/rtl/weighted_round_robin.sv`, top `weighted_round_robin`.
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053). The source files are:

| File | Role |
| --- | --- |
| `tb/src/wrr_if.sv` | pin interface, driver/monitor clocking blocks, timing contract |
| `tb/src/wrr_agent.svh` | driver (one item per cycle; ack decided from the visible grant), passive monitor |
| `tb/src/wrr_ref_model.svh` | reference model written from §6–§8, independent of DUT state |
| `tb/src/wrr_scoreboard.svh` | per-cycle comparison of `gnt_w`/`gnt_id`, configuration check, completion check |
| `tb/src/wrr_sva.sv` | assertions, antecedent covers and counters, bound into the DUT |
| `tb/src/wrr_coverage.svh` | covergroups sampled from observed pins |
| `tb/src/wrr_seqs.svh`, `wrr_tests.svh` | sequences and tests |
| `tb/scripts/` | `run_test.sh` (one run, judged by exit code and log), `regress.sh`, `mutate.py` (checker efficacy), `cov_summary.sh` |

## Scope and verification strategy

In scope (block level, cycle accurate): the arbitration, credit and pointer rules
(§6–§8), combinational grant timing (§9), synchronous reset and reset values (§10),
weight updates at any time (§11.1), the legal parameter space (§15, §19), the
debug-visible state and the §16.1 assertion list, and the §17 example scenarios.

Out of scope, with reason:
- ECC, parity, security and safety features: §13 states the block has none.
- Performance and scaling figures (§12): synthesis and timing properties, not
  observable in an RTL simulation. Fairness over a round (ARB-REQ-011) is checked.
- X/Z propagation and the RTL's `#2` output delay: see Known gaps and D8.
- Integration-level checks that §16.2 assigns to the integrator (for example an
  illegal-ack monitor); ack without a grant is driven as legal stimulus (D7).

How each requirement is closed:
1. A reference model written from the spec text (`wrr_ref_model.svh`, independent
   of DUT state) predicts `gnt_w`/`gnt_id` every cycle; the scoreboard compares
   every non-reset cycle and fails the run if too few cycles were compared.
2. Assertions bound into the DUT check the next-state rules on the debug-visible
   state (credits, pointer, weights) every cycle, with frame conditions for what
   must not change, and antecedent covers so no property passes vacuously.
3. Covergroups sampled from the pins measure that each rule, corner and
   combination was actually exercised; closure is judged on the merged regression.
4. Directed tests pin down the spec examples and corners; constrained-random tests
   (knobs solved by `randomize()`) explore the rest; every test runs on every legal
   build and three seeds.
5. Checker efficacy is demonstrated, not assumed: `make checkers` injects 10 RTL
   faults and each must be caught by its intended checker; the RTL defect
   ARB-BUG-001 has its own failing reproduction (`make known-bug`).

## DUT boundary

| Port | Dir | Driven / observed by | Checked by |
| --- | --- | --- | --- |
| `clk` | in | `tb_top` (10 ns) | — |
| `rst` | in | driver (`wrr_reset_seq`; `rst_glitch` for ARB-REQ-013) | `a_reset_values`, scoreboard model reset |
| `req[N-1:0]` | in | driver | scoreboard, `a_select` |
| `ack` | in | driver, at the falling edge, from the visible grant | scoreboard, `a_consume`, `a_hold_without_ack` |
| `prio`, `prio_id`, `prio_upt` | in | driver | scoreboard (later grants), `a_prio_write`, `a_refill` |
| `gnt_w[N-1:0]`, `gnt_id` | out | monitor | scoreboard, `a_gnt_*`, `a_select` |
| `pointer_r`, `credit_r[]`, `prio_reg[]` | internal | SVA via `bind` (§14.1 lists them as debug-visible) | next-state and frame assertions |

## Requirements and traceability

Test names are the UVM test classes in `tb/src/wrr_tests.svh`; "all" means every test in the regression list.

| ID | Pri | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- | --- |
| ARB-REQ-001 | P1 | `gnt_w` is one-hot or zero; `gnt_id` encodes the granted index | §5, §7.2, §16.1 | `a_gnt_onehot0`, `a_gnt_id_match`; SB compares both | `cp_gnt_pop` (illegal_bins `multi`) | all |
| ARB-REQ-002 | P1 | Only a requesting requestor with nonzero credit is granted; someone eligible is always granted | §6.3 | `a_gnt_to_requestor`, `a_gnt_has_credit`, `a_select`; SB | `cp_gnt_to_idle` (illegal_bins), `x_req_event` | all |
| ARB-REQ-003 | P1 | Scan from the round-robin pointer; first `req && credit>0` wins | §6.3, §7.1 | `a_select`; SB (model `select`) | `cp_id`, `cp_wrap`, `c_pointer_wrap` | `wrr_smoke_test`, `wrr_weights_test`, `wrr_random_test`, `wrr_req_churn_test` |
| ARB-REQ-004 | P1 | A consumed grant moves the pointer to winner+1 mod N | §6.3 | `a_consume`; SB | `cp_wrap` | all traffic tests |
| ARB-REQ-005 | P1 | Credit decrements by 1, for the winner only, on ack | §6.2 | `a_consume`, `a_consume_frame[i]`; SB | `cp_event.grant_ack`, `c_consume` | all traffic tests |
| ARB-REQ-006 | P1 | Without ack the grant is held and the state is unchanged (D3) | §6.2, §5 (`ack`) | `a_hold_without_ack`, `a_state_frozen_without_ack`; SB | `cp_event.grant_stall`, `cp_stall_len`, `x_stall_len_pop`, `c_stall`, `c_stall_req_stable` | `wrr_ack_stall_test`, `wrr_req_churn_test`, `wrr_random_test`, `wrr_spec_scenario_test` |
| ARB-REQ-007 | P1 | No eligible requestor: every credit := prio+1; the pointer does not move (D5) | §6.2, §6.3, §7.1, §8.2 | `a_refill[i]`, `a_refill_pointer`; SB | `cp_event.nogrant_refill`/`nogrant_idle`, `c_refill_with_req` | all |
| ARB-REQ-008 | P2 | Progress: a refill cycle is followed by a grant if anyone requests | §9.2, §12.2, §16.1 | `a_progress_after_refill`; SB | `c_refill_with_req`, `cp_wait_len` | all |
| ARB-REQ-009 | P2 | `prio_upt` writes `prio` into `prio_reg[prio_id]`; nothing else changes a weight except a reset edge | §6.1 | `a_prio_write`, `a_prio_frame[i]`; SB via later grants | `cp_upt_val`, `cp_upt_id`, `c_prio_write` | `wrr_prio_update_test`, `wrr_random_test`, `wrr_spec_scenario_test`, `wrr_weights_test` |
| ARB-REQ-010 | P2 | Updates are allowed at any time, including with ack; a same-cycle update feeds that cycle's refill (D4) | §5, §6.1, §11.1 | `a_refill[i]`; SB (`wrr_refill_update_test` makes it visible in the grant order) | `x_upt_event`, `cp_upt_kind`, `c_upt_with_ack`, `c_upt_in_refill` | `wrr_prio_update_test`, `wrr_refill_update_test`, `wrr_spec_scenario_test` |
| ARB-REQ-011 | P1 | Weighted share: per round each continuous requestor gets weight+1 grants | §6.2, §14.2 | SB (exact grant sequence) | `cp_quota_complete`, `cp_weight`, `x_id_weight` | `wrr_weights_test`, `wrr_refill_update_test` |
| ARB-REQ-012 | P1 | Reset: prio=0, credit=1, pointer=0, whatever `req`/`ack`/`prio_upt` do during reset | §10.2, §10.3 | `a_reset_values`; model reset | `cg_reset` (traffic, ack, update, programmed weights), `c_reset_with_*` | `wrr_reset_test`, all (initial reset) |
| ARB-REQ-013 | P1 | Reset is synchronous: a pulse between edges has no effect | §5, §10.2 | SB; `a_prio_frame`, `a_consume_frame`, `a_consume` (no property uses an asynchronous `disable iff`) | (directed) | `wrr_reset_glitch_test` (**fails: ARB-BUG-001**) |
| ARB-REQ-014 | P3 | `pointer_r < N` | §16.1 | `a_pointer_range` | n/a | all |
| ARB-REQ-015 | P3 | `prio_id < N` when updating (input legality) | §16.1 | `a_prio_id_range` | n/a | all |
| ARB-REQ-016 | P1 | Grant is combinational, in the same cycle as the request | §5, §9.1, §9.2 | SB samples request and grant of the same cycle; `a_select` | `cp_event`, `cp_wait_len.wait_0` | all |
| ARB-REQ-017 | P2 | Parameterization: N a power of 2; CREDIT_W holds prio+1 | §3, §12.4, §15, §19 | builds below; SB config check (`WRR_CFG`); SVA power-of-2 check | `cp_id` per build | regression; `make cfg-check` |
| ARB-REQ-018 | P2 | Zero weight still gets one grant per round (D2) | §6.2 formula | SB | `cp_weight.zero`, `cp_quota_complete.zero` | `wrr_weights_test`, `wrr_random_test` |

Priority: P1 is the core grant contract (a failure gives a wrong or missing grant);
P2 is behaviour that is visible only in some traffic or builds; P3 is a sanity check
that cannot fail on a legal build. Every requirement, whatever its priority, must
meet the sign-off criteria below.

ARB-REQ-014 and ARB-REQ-015 cannot fail for a legal (power-of-2) N: `pointer_r` and
`prio_id` are `$clog2(N)` bits wide, so every value is below N. The two assertions are
kept because §16.1 lists them, but they are recorded as not falsifiable. The legal-N
precondition itself is checked once at time 0 in `wrr_sva` (`WRR_CFG`, `$fatal`).

## Configurations

| Build | N | PRIORITY_W | CREDIT_W | Why |
| --- | --- | --- | --- | --- |
| `default` | 32 | 4 | 8 | §15 defaults |
| `n4` | 4 | 4 | 8 | smallest power of 2 with a middle index |
| `n64` | 64 | 4 | 8 | §12.4 "efficient up to N = 64" |
| `n128` | 128 | 4 | 8 | largest size §19 allows (D9) |
| `pw2` | 8 | 2 | 3 | narrowest weights, narrowest legal credit counter (refill 4 in 3 bits) |
| `pw6` | 16 | 6 | 7 | wide weights 0..63, narrowest legal credit counter (refill 64 in 7 bits) |
| `badcw` | 8 | 4 | 4 | illegal on purpose (refill 16 > 15): `make cfg-check` must fail with `WRR_CFG` |

## Tests

Every regression test runs on every legal build with seeds 1, 7 and 42. A run passes
only if the simulator exits 0, the log contains `TEST PASSED`, there is no
UVM_ERROR/UVM_FATAL (every assertion failure is a UVM_ERROR), no illegal bin was hit,
and the scoreboard compared at least the minimum number of non-reset cycles listed
(otherwise `WRR_SB_NOCHECK`).

| Test | Type | Stimulus and knobs | Main checkers | Pass/fail | Requirements | Min. compared cycles |
| --- | --- | --- | --- | --- | --- | --- |
| `wrr_model_selftest` | self-test | four hand-computed examples on the reference model only (round-robin + refill, weights 2/0 with the pointer held across a refill, held grant without ack, same-cycle update in a refill) | `WRR_MODEL_SELFTEST` | no error | model for 003–007, 010 | 0 |
| `wrr_smoke_test` | smoke | weights 0 (reset), all requesting, every grant acked; 4·N cycles | SB, all SVA | pass criteria above | 001–005, 007, 008, 016 | 4·N |
| `wrr_spec_scenario_test` | directed | MAS §17 scenarios A–E on requestors 0..3, each after a reset, run under the §6–§8 rules (D1); weights above MAX_PRIO are clamped | SB, all SVA | pass criteria above | 003–007, 009, 010 | 150 |
| `wrr_weights_test` | directed | weight patterns all-0, all-max, i mod (max+1), one heavy, random; all requesting and acked; plus a sparse mask (every 3rd); 3 rounds each | SB exact grant order | pass criteria above | 011, 018, 003 | 6·3·N·(MAX_PRIO+2) |
| `wrr_ack_stall_test` | focused random | 2000 cycles, stall 85%, ack-without-grant 20% (outside the random ranges); then 500 cycles with only requestor N/2 requesting and stall 85% (long stalls with no competitor) | `a_hold_without_ack`, `a_state_frozen_without_ack`, SB | pass criteria above | 006, D7 | 2500 |
| `wrr_prio_update_test` | focused random | 3000 cycles, update 75%, idle 30%, stall 25% | `a_prio_write`, `a_prio_frame`, `a_refill`, SB | pass criteria above | 009, 010 | 3000 |
| `wrr_req_churn_test` | focused random | requests redrawn every cycle (hold 0%), first sparse (2%), then dense (98%), stall 35% | `a_select`, `a_hold_without_ack`, SB | pass criteria above | 002, 003, 006 | 2000 |
| `wrr_reset_test` | directed + random | 4 traffic segments (update 20%, so weights are programmed), each followed by a reset of 1–4 cycles; resets coincide with all requests, ack and `prio_upt` (to index N-1 or 0) | `a_reset_values`, SB model reset | pass criteria above | 012 | 800 |
| `wrr_random_test` | constrained random | 8 segments of 500 cycles; knobs drawn by `randomize()` under `wrr_traffic_seq::c_ranges` (request 5–95%, all-request 0–30%, idle 0–20%, stall 0–60%, ack-without-grant 0–10%, update 0–30%, hold 0–90%) | all | pass criteria above | 001–011, 016, 018 | 4000 |
| `wrr_refill_update_test` | directed | all requesting: a weight written in exactly the refill cycle, then two rounds. Three cases raise requestor 0, N/2 or N-1 from 0 to MAX_PRIO; a fourth lowers N/2 from MAX_PRIO to 0 | SB grant order (target must get MAX_PRIO+1, resp. 1, grants), `a_refill` | pass criteria above | 010, 011, 018 | 4·(3N+2·MAX_PRIO+3) |
| `wrr_reset_glitch_test` | negative (expected fail) | weights 2, five grants, then a 1 ns `rst` pulse between edges, then all requesting | SB, `a_prio_frame`, `a_consume_frame` | must fail with `WRR_SB_MISMATCH` (`make known-bug`) | 013 | 4·N |
| `wrr_smoke_test` on `badcw` | negative (configuration) | illegal CREDIT_W | SB config check | must fail with `WRR_CFG` (`make cfg-check`) | 017 | — |

Checker efficacy is shown separately: `make checkers` injects 10 faults into copies of
the RTL (or uses its `+bug` path) and requires each to be caught by its intended checker
(list in `README.md`).

## Coverage closure

Every build is compiled with `--coverage-user`, so each run writes its covergroup
bin counts and cover-property hits to `<test>_s<seed>.dat`. `make cov-summary`
(`scripts/cov_merge.py`) merges all runs of a configuration with
`verilator_coverage` and prints, per covergroup, the bins hit over the whole
regression, every bin never hit (a hole), illegal-bin hits, and cover properties
never hit. Each run also prints `FCOV <cg> samples=<n> pct=<p>`. `samples=0` means
the covergroup was not exercised in that run, whatever the percentage.

| Covergroup | Content | Goal (merged, each legal build) | Main contributing tests |
| --- | --- | --- | --- |
| `cg_cycle` | event × request population, update value × event, update id/kind, ack without grant; illegal: multi-grant, grant to an idle requestor | 100% of bins, 0 illegal hits | `wrr_random_test`, `wrr_req_churn_test`, `wrr_prio_update_test` |
| `cg_grant` | every id served, id class × weight class, wrap, complete quota per weight class | 100% | `wrr_weights_test`, `wrr_random_test` |
| `cg_temporal` | stall-run length × competing requestors, request-to-grant wait | 100% | `wrr_ack_stall_test`, `wrr_random_test` |
| `cg_reset` | reset with/without traffic, with ack, with update, with programmed/default weights | 100% | `wrr_reset_test` |
| cover properties | every `c_*` antecedent cover in `wrr_sva` hit | 12/12 | `wrr_random_test`, `wrr_reset_test` |

Closure rule: a hole in the merged result is closed with stimulus, or recorded in
`README.md` as unreachable for that build with the reason. The only hole of the first
merged run (a stall of 8+ cycles with a single requestor) was closed by the
single-requestor segment of `wrr_ack_stall_test`. The next run left one hole on
`n64` only (an update to weight 0 in a refill cycle with requests), closed by the
weight-lowering case of `wrr_refill_update_test`.

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | §17 scenario tables contradict the §6–§8 rules: A assumes credits of 1 after weights 4 are written (but every idle cycle refills with the new weight, so credits are 5) and shows a refill after two grants; D and E say "higher weight wins", where the scan picks the first eligible requestor from the pointer. | Follow the normative text of §6–§8. `wrr_spec_scenario_test` runs A–E under those rules; the sequence comments give the predicted state. |
| D2 | §14.2 says weight 0 "does not get replenished"; §6.2/§7.1/§14.2 give refill = prio+1. | Use prio+1, so weight 0 gets one grant per round. The formula appears in three places. |
| D3 | The spec doesn't say what happens to a grant that is not acked. | Nothing changes: credit is consumed "only ... upon ack=1" (§6.2), and `ack` means "grant was accepted" (§5). |
| D4 | Is an update in the same cycle as a refill used by that refill? | Yes: updates "do not interfere with arbitration" (§11.1) and may coincide with ack (§6.1). |
| D5 | §7.1 says "always increment pointer after decision", but §6.3 moves it only on a match. | The pointer is unchanged by a refill cycle (§6.3 is specific); the model self-test and `a_refill_pointer` pin this down. |
| D6 | Outputs during reset, and `gnt_id` when there is no grant, are unspecified. MAS §10.3 gives reset values only for internal state (priorities 0, credits 1, pointer 0); §6.3 and §7.1 set `gnt_id` only when an eligible requestor is found, and a refill cycle issues no grant. The §16.1 example check that the one-hot grant matches `gnt_id` is read as applying only when a grant is issued. | Not compared. `gnt_w` must be 0 when no grant. |
| D7 | Ack with no grant (§16.2 suggests an integrator `illegal_ack`). | Legal stimulus with no extra effect; covered by `cp_ack_without_grant`. |
| D8 | The RTL updates its flops `#2` after the edge; the spec has no delays. | Cycle-level checking only: the monitor samples just before each rising edge. The `#2` is ignored in simulation because of a Verilator defect (see README). |
| D9 | §12.4 says "works efficiently up to N = 64"; §19 says it "does not scale well beyond 128 requestors"; §15 only requires a power of 2. | N = 128 is legal and is built (`n128`); larger N is outside the stated range. |
| D10 | Reset coinciding with `ack` or `prio_upt` is not described. | Reset wins (§10.2 "all internal state ... is reset"): after any reset edge the state is the §10.3 reset state. |

## Stimulus, timing and completion

- Clock 10 ns. The driver applies `req`/`prio*`/`rst` 1 ns after the rising edge, and `ack` at the falling edge from the grant then visible. The monitor samples every pin with `#1step` at the rising edge.
- Traffic knobs: request density, all-request and idle cycles, request holding, stall rate, ack-without-grant, update rate. Weights are drawn as 0, max, or uniform. Per-cycle draws use `$urandom_range`, because `dist` weights are ignored by this tool; the knobs themselves are `rand` with range constraints, solved by `randomize()` in `wrr_random_test`.
- Seeds: `+verilator+seed+N` (the regression uses 1, 7, 42). Every log prints its seed, configuration and traffic knobs.
- End of test: any UVM_ERROR/UVM_FATAL, including all assertion failures (reported as `WRR_SVA`) and illegal-bin hits, and fewer compared cycles than the test's minimum (`WRR_SB_NOCHECK`), fail the run with a nonzero exit. A 20 ms timeout guards against hangs.

## Sign-off criteria

Verification of this block is complete when all of the following hold, each shown
by a captured run in `docs/results/` (`make evidence`):

| # | Criterion | Evidence | Status |
| --- | --- | --- | --- |
| 1 | Every requirement ARB-REQ-001..018 has at least one checker and one test that exercises it (table above) | this plan | met |
| 2 | Regression: 10 tests × 6 legal builds × seeds 1, 7, 42 = 180 runs, all pass with zero UVM_ERROR/FATAL and every test's minimum compared cycles | `regression.txt`, `runs.txt` | met (180/180) |
| 3 | Merged functional coverage: 100% of bins on every legal build, 0 illegal-bin hits, 12/12 cover properties hit | `coverage.txt` | met on all 6 builds |
| 4 | Every known RTL defect reproduced by a test that fails with its signature, and reported in `bugs.md` | `known_bugs.txt` | met (ARB-BUG-001) |
| 5 | Illegal configuration rejected at elaboration | `cfg_check.txt` | met (`badcw`) |
| 6 | Checker efficacy: every injected fault caught by its intended checker | `checkers.txt` | met (10/10) |
| 7 | Every ambiguity recorded with a decision (D1–D10) | this plan | met |

A failing criterion blocks sign-off; nothing is waived. ARB-REQ-013 is the only
requirement the RTL does not meet (ARB-BUG-001); it is signed off as "bug found and
reported", not as passing.

## Known gaps

- Two-state simulation: X/Z on inputs or outputs is not checked.
- The RTL's `#2` output delay is not simulated (D8).
- The MAS is not part of this package (it is marked confidential); requirement rows cite its sections.
