# Weighted Round Robin Arbiter: test plan

Source: `ref/spec/weighted_round_robin_mas.pdf` (WRR-MAS-001 v1.2); sections are cited as §n.
DUT: `ref/rtl/weighted_round_robin.sv`, top `weighted_round_robin`.
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053). The source files are:

| File | Role |
| --- | --- |
| `tb/src/wrr_if.sv` | pin interface, driver/monitor clocking blocks, timing contract |
| `tb/src/wrr_agent.svh` | driver (one item per cycle; ack decided from the visible grant), passive monitor |
| `tb/src/wrr_ref_model.svh` | reference model written from §6–§8, independent of DUT state |
| `tb/src/wrr_scoreboard.svh` | per-cycle comparison of `gnt_w`/`gnt_id`, completion check |
| `tb/src/wrr_sva.sv` | assertions and cover properties, bound into the DUT |
| `tb/src/wrr_coverage.svh` | covergroups sampled from observed pins |
| `tb/src/wrr_seqs.svh`, `wrr_tests.svh` | sequences and tests |

## Requirements and traceability

| ID | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| ARB-REQ-001 | `gnt_w` is one-hot or zero; `gnt_id` encodes the granted index | §5, §7.2, §16.1 | `a_gnt_onehot0`, `a_gnt_id_match`; SB compares both | `cp_gnt_pop` (illegal_bins multi) | all |
| ARB-REQ-002 | Only a requesting requestor with nonzero credit is granted | §6.3 | `a_gnt_to_requestor`, `a_gnt_has_credit`; SB | `x_req_event` | all |
| ARB-REQ-003 | Scan from the round-robin pointer; first `req && credit>0` wins | §6.3, §7.1 | SB (model `select`) | `cp_id`, `cp_wrap`, `c_pointer_wrap` | smoke, weights, random |
| ARB-REQ-004 | A consumed grant moves the pointer to winner+1 mod N | §6.3 | `a_consume`; SB | `cp_wrap` | all traffic tests |
| ARB-REQ-005 | Credit decrements by 1, for the winner only, on ack | §6.2 | `a_consume`; SB | `cp_event.grant_ack`, `c_consume` | all traffic tests |
| ARB-REQ-006 | Without ack the grant is held and the state is unchanged (D3) | §6.2, §5 (`ack`) | `a_hold_without_ack`, `a_state_frozen_without_ack`; SB | `cp_event.grant_stall`, `c_stall` | ack_stall, req_churn, random |
| ARB-REQ-007 | No eligible requestor: every credit := prio+1 | §6.2, §7.1, §8.2 | `a_refill[i]`; SB | `cp_event.nogrant_refill`/`nogrant_idle`, `c_refill_with_req` | all |
| ARB-REQ-008 | Progress: a refill cycle is followed by a grant if anyone requests | §9.2, §12.2, §16.1 | `a_progress_after_refill`; SB | `c_refill_with_req` | all |
| ARB-REQ-009 | `prio_upt` writes `prio` into `prio_reg[prio_id]` | §6.1 | `a_prio_write`; SB via later grants | `cp_upt_val`, `cp_upt_target` | prio_update, random, scenario |
| ARB-REQ-010 | Updates are allowed at any time, including with ack; a same-cycle update feeds that cycle's refill (D4) | §5, §6.1, §11.1 | `a_refill[i]`; SB | `x_upt_event`, `c_upt_with_ack`, `c_upt_in_refill` | prio_update, scenario C |
| ARB-REQ-011 | Weighted share: per round each continuous requestor gets weight+1 grants | §6.2, §14.2 | SB (exact grant sequence) | `cp_quota_complete`, `cp_weight` | weights |
| ARB-REQ-012 | Reset: prio=0, credit=1, pointer=0 | §10.2, §10.3 | `a_reset_values`; model reset | `cg_reset`, `c_reset_with_req` | reset, all (initial reset) |
| ARB-REQ-013 | Reset is synchronous: a pulse between edges has no effect | §5, §10.2 | SB, `a_consume` | (directed) | reset_glitch (**fails: ARB-BUG-001**) |
| ARB-REQ-014 | `pointer_r < N` | §16.1 | `a_pointer_range` | n/a | all |
| ARB-REQ-015 | `prio_id < N` when updating (input legality) | §16.1 | `a_prio_id_range` | n/a | all |
| ARB-REQ-016 | Grant is combinational, in the same cycle as the request | §5, §9.1, §9.2 | SB samples request and grant of the same cycle | `cp_event` | all |
| ARB-REQ-017 | Parameterization: N power of 2 in 4..64; CREDIT_W holds prio+1 | §3, §12.4, §15 | builds `n4`, `default` (32), `n64`, `pw2` (N=8, PRIORITY_W=2, CREDIT_W=3); SB config check | `cp_id` per build | regression |
| ARB-REQ-018 | Zero weight still gets one grant per round (D2) | §6.2 formula | SB | `cp_weight.zero`, `cp_quota_complete.zero` | weights, random |

Model self-test (`wrr_model_selftest`): four hand-computed examples check the reference model before it is trusted. They cover strict round-robin with refill, weights 2/0 with a pointer held across refill, a held grant without ack, and a same-cycle update in a refill.

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | §17 Scenarios A, D and E contradict the §6–§8 rules (A shows #2 granted in the cycle #1 is acked; D/E say "higher weight wins" where the scan picks another requestor). | Follow the normative text of §6–§8. The scenario sequence re-runs A–C under those rules. |
| D2 | §14.2 says weight 0 "does not get replenished"; §6.2/§7.1/§14.2 give refill = prio+1. | Use prio+1, so weight 0 gets one grant per round. The formula appears in three places. |
| D3 | The spec doesn't say what happens to a grant that is not acked. | Nothing changes: credit is consumed "only ... upon ack=1" (§6.2), and `ack` means "grant was accepted" (§5). |
| D4 | Is an update in the same cycle as a refill used by that refill? | Yes: updates "do not interfere with arbitration" (§11.1) and may coincide with ack (§6.1). |
| D5 | §7.1 says "always increment pointer after decision", but §6.3 moves it only on a match. | The pointer is unchanged by a refill cycle (§6.3 is specific); the model self-test pins this down. |
| D6 | Outputs during reset, and `gnt_id` when there is no grant, are unspecified. | Not compared. `gnt_w` must be 0 when no grant. |
| D7 | Ack with no grant (§16.2 suggests an integrator `illegal_ack`). | Legal stimulus with no extra effect; covered by `cp_ack_without_grant`. |
| D8 | The RTL updates its flops `#2` after the edge; the spec has no delays. | Cycle-level checking only: the monitor samples just before each rising edge. The `#2` is ignored in simulation because of a Verilator defect (see README). |

## Stimulus, timing and completion

- Clock 10 ns. The driver applies `req`/`prio*`/`rst` 1 ns after the rising edge, and `ack` at the falling edge from the grant then visible. The monitor samples every pin with `#1step` at the rising edge.
- The traffic sequence knobs cover request density, all-request and idle cycles, request holding, stall rate, ack-without-grant, and update rate. Weights are drawn as 0, max, or uniform. Weighted choices use `$urandom_range`, because `dist` weights are ignored by this tool.
- Seeds: `+verilator+seed+N` (the regression uses 1, 7, 42). Every log prints its seed and configuration.
- End of test: any UVM_ERROR/UVM_FATAL, including all assertion failures (reported as `WRR_SVA`), and fewer than 20 compared cycles (`WRR_SB_NOCHECK`) fail the run with a nonzero exit. A 20 ms timeout guards against hangs.

## Known gaps

- Two-state simulation: X/Z on inputs or outputs is not checked.
- The RTL's `#2` output delay is not simulated (D8).
- N=64 is the largest configuration built; §12.4 mentions up to 128.
- Coverage percentages are bin-weighted in this tool (see README); the model is the bins in `wrr_coverage.svh`.
