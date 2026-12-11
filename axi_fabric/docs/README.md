# AXI4 NIC Fabric

Status (2026-12-11): fifth iteration complete, from the 93.6% scorecard.
All evidence was rerun on the final code: 45/45 regression runs pass (3 of them
only with a waived defect), 5/5 defect reproductions fail as expected, 16/16
mutants are caught by their intended checker (`docs/results/`).

Second iteration (2026-12-05): It addresses the first scorecard
(66.0%): mid-traffic reset, request correlation at the managers, sideband and
exclusive pass-through, a reordering/interleaving target, outstanding-depth and
starvation checks, liveness and B-after-W assertions, merged coverage with illegal
bins. Five RTL defects are reproduced (`bugs.md`), two of them new: FAB-BUG-004
(interleaved read data duplicated to another port) and FAB-BUG-005 (five writes
issued to a manager; MAS: four).

Documents: `testplan.md` (scoreboard model, assertions, requirements
FAB-REQ-001..015, coverage plan, tests, decisions D1–D17, known gaps), `bugs.md`
(FAB-BUG-001..005), `toolchain.md` (versions, setup, Verilator rules).

## How to run

All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=fab_random_test SEED=7 [WAIVERS=...] [EXTRA=+UVM_VERBOSITY=UVM_HIGH]` | one test; log in `build/default/<test>_s<seed>.log`. `UVM_HIGH` prints every request and completion the scoreboard sees; `EXTRA=+fab_trace` prints AR/R/AW/B handshakes on all ports |
| `make run TEST=... TRACE=1 BDIR=build/trace` | separate build with `--trace`; VCD in `build/trace/wave.vcd` |
| `make regress [SEEDS="1 7 42"] [JOBS=6]` | 15 tests × seeds, waivers on; nonzero exit on any failure; a pass that relied on a waived symptom is listed as `WAIVED` |
| `make cov-summary` | merges the coverage files of the last regression; per-covergroup bins hit, every hole by name, illegal bins, cover properties |
| `make known-bug` | each FAB-BUG reproduction must fail with its own signature |
| `make xinit` | Random power-up state (`--x-assign unique --x-initial unique`, `+verilator+rand+reset+2`): 3 tests × 5 seeds must pass, and an RTL copy with one reset removed must fail (testplan, Known gaps) |
| `make checkers [ONLY=M5_slverr_dropped]` | 16 RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug and checkers in that order and writes their output to `docs/results/` (below) |
| `make run ... EXTRA=+fab_signoff` | sign-off mode: every waiver is off and any waived event is an error (`FAB_SB_SIGNOFF`), the gate for a fixed RTL |

Build speed: compiles use `ccache` when it is installed (`OBJCACHE`), and the mutant
step builds two mutants at a time with 3 compile jobs each (`MUT_JOBS`,
`MUT_BUILD_JOBS` in `scripts/mutate.py`). More parallel compiles than that ran a
15 GB machine out of memory.

A run passes only if the exit code is 0 and the log contains "TEST PASSED".
`WAIVERS` defaults to `+waive_FAB_BUG_001` … `+waive_FAB_BUG_005` (testplan D5).
Each waiver affects only its own defect's check or stimulus. Waived events are
counted (`waived00n=` in the scoreboard and `FAB_SVA_COVER` lines).
Debug overrides of the target model: `+fab_reorder_pct=N`, `+fab_interleave_pct=N`.

## Results (2026-12-11)

All results come from the current code, captured by `scripts/evidence.sh` (the steps
of `make evidence`, each run once on the final code: CI run 48872441107, commit c94a5da). The captured output is in `docs/results/`, and every
number below can be checked there:

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one PASS line per test × seed with the scoreboard summary |
| `results/runs.txt` | from each of the 45 regression logs: scoreboard summary (with `waived00n` counts), `FCOV` lines per covergroup, `FAB_PERF` throughput lines, `FAB_SVA_COVER` counters for all 9 ports, final UVM error/warning counts |
| `results/coverage.txt` | `make cov-summary`: merged coverage, every hole by name, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: the five reproductions and their first errors |
| `results/checkers.txt` | `make checkers`: each mutant and the error that caught it |

| Check | Result |
| --- | --- |
| Regression (`make regress`, 15 tests × seeds 1, 7, 42, all waivers) | **45 runs, 0 failed**, 0 mismatches; 3 runs (`fab_recovery_test`, every seed) pass only with a waived defect and are listed as `WAIVED`. Waived symptoms over the 45 runs (scoreboard and `FAB_SVA_COVER` `waived00n` counters in `results/runs.txt`): FAB-BUG-001 in 10 runs, FAB-BUG-003 in 3 (the recovery test, every seed), FAB-BUG-005 in 25 (`a_issue_limit`; the D9 bound excess `bound_waived=` in 2); FAB-BUG-002 and FAB-BUG-004 are avoided by their waivers' stimulus limits, so 0. Requests dropped by a reset before they were accepted (`orphan_dropped=`, D12): 5 over the regression, all in `fab_reset_test`. |
| Merged coverage (`make cov-summary`, same 45 runs) | 15 of 17 covergroups at 100% (`cg_issue` 29/29, `cg_route` 86/86, `cg_attr` 81/81, `cg_convert` 43/43, `cg_resp` 32/32, `cg_resp_mix` 26/26, `cg_id` 141/141, `cg_conc` 50/50, `cg_mgr` 74/74, `cg_arb` 24/24, `cg_reset` 4/4, `cg_time` 111/111, `cg_wstrb` 59/59, `cg_wlanes` 583/583, `cg_shape_512` 49/49). `cg_shape_128` 36/41 and `cg_shape_256` 41/45: the 9 holes are the FAB-BUG-002 shapes (FIXED of 2–16 beats, WRAP under 64 bytes), excluded by its waiver (testplan, Known gaps). Illegal bins: 23 defined, 0 hit. Cover properties: 171/171 hit. 0 key clashes. |
| Known defects (`make known-bug`) | All 5 reproductions fail with their own signature (FAB-BUG-001, -002, -003, `with no outstanding read` for -004, FAB-BUG-005). |
| Checker efficacy (`make checkers`, 16 mutants) | **16/16 mutants detected by the intended checker** on the final code. In an earlier iteration M12 and M13 were missed; both exposed weak checks, fixed then (see notes below). **16/16 also caught by the scoreboard alone** (every assertion silenced, coverage collector left out). |
| Uninitialized state (`make xinit`) | **15/15 runs pass** with random power-up values (3 tests × seeds 1, 7, 42, 1001, 2002; the RTL declares power-up values for its control registers, so this reaches its data registers); the RTL copy whose reset leaves the crossbar address stage's request valid alone fails `fab_reset_test` with `a_w_beats` |

Development notes: the first runs of the new environment failed for testbench
reasons, each fixed before the results above: (1) locals with initializers in the
SVA `always` block were static (toolchain rule 14), so R beats were matched against a
stale ID; (2) the adapted-port outstanding check counted the request being checked;
(3) the SVA's exclusive-write count was consumed by a normal write's B of the same
ID; (4) the liveness checks were not classified for ports stuck by the waived
FAB-BUG-003. The other failures were FAB-BUG-004 and FAB-BUG-005.

Mutation findings, fixed: M12 (fixed-priority write arbiter) passed the first
checker run because the starvation count started at the subordinate handshake,
after the arbitration wait, and no test saturated a manager. The count now starts
when VALID rises, and `fab_fairness_test` saturates manager 0 from five ports.
M13 (manager AW register not reset) was caught on only 3 of 5 seeds, because an AW
was rarely waiting at a manager port when a reset hit. `fab_reset_test` now resets
once while every manager has an AW and an AR waiting.

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | manager 1 decodes only half its window | routing | SB (`completed, but the request never reached its manager`) |
| M2 | manager ARID upper bits not zero | smoke | `a_id_extend` |
| M3 | B returned with the wrong ID | smoke | monitor (`B id=0 with no outstanding write`); `a_b_id` fires in the same cycle |
| M4 | adapter WSTRB not steered by address | burst | SB write byte map |
| M5 | target SLVERR replaced by OKAY on B | error | SB (`BRESP 0, expected 2`) |
| M6 | read data bit flipped in the crossbar | smoke | SB read data |
| M7 | DECERR read burst ends a beat early | error | SB (`LAST not on the final beat`) |
| M8 | AWPROT not forwarded to M0 | smoke | SB link (`AxPROT 0, issued 5`) |
| M9 | ARQOS not forwarded to M0 | smoke | SB link (`AxQOS 0, issued c`) |
| M10 | AWLOCK not forwarded to M2 | exclusive | SB link (`AxLOCK 0, issued 1`) |
| M11 | EXOKAY on B returned as OKAY | exclusive | SB (`BRESP 0, expected 1`) |
| M12 | write arbitration fixed priority, not round-robin | fairness | SB starvation bound (`120 requests of other ports reached M[0] first`) |
| M13 | manager AW register keeps AWVALID through reset | reset | `a_reset_quiet` |
| M14 | OKAY read responses returned as EXOKAY | smoke | `a_r_exokay` (`EXOKAY on R id=a for a read that was not exclusive`) |
| M15 | up-sizer also strobes byte lane 0 on every beat | burst | `a_wstrb_lanes` (WSTRB outside the beat's lanes); the scoreboard also fires |
| M16 | adapted-port RVALID shown only while RREADY is high (VALID waits for READY) | ready_after_valid | `a_r_live` (no R beat for 6000 cycles), then the sequences' completion timeout. The same RTL copy passes `fab_random_test` and `fab_concurrency_test` (seed 1), whose random READYs hide the dependency |

Scale (seed 1, `FAB_SB` lines): `fab_burst_test` 376 transactions, 7,893 read beats, 95 KB written;
`fab_outstanding_test` 1,694 transactions; `fab_same_id_test` 508 transactions;
`fab_exclusive_test` 562 transactions with 153 EXOKAY and 25 failed exclusives;
`fab_error_test` 380 transactions with 106 SLVERR and 94 target DECERR responses;
`fab_reset_test` 494 transactions checked across its resets, 77 dropped by resets,
1 manager request dropped by a reset before it was accepted (D12). All figures are
in `results/runs.txt`.

Throughput (`fab_perf_test`, seed 1, back-to-back INCR bursts, target always ready;
the burst count and start skew are drawn per seed):

| Source | Writes | Reads |
| --- | --- | --- |
| S0, S1 (→ M0) and S5 (→ M2), 512 b, each alone | 97.2–97.7% of 64 B/cycle | 97.3–97.8% |
| S3, S4 (256 b) alone → M1 | 95.1%, 95.2% of 32 B/cycle | 94.4%, 94.5% |
| S2 (128 b) alone → M1 | 97.5% of 16 B/cycle | 97.1% |
| §7 flows at once | flows 1 and 2 (S0, S1 → M0) 43.2% and 45.2% of their port each; flows 3/4 (S2, S3 → M1) 39.7% and 19.9%; flow 6 (S5 → M2) 97.9% (reads) | flow 3 36.1%, flow 5 (S4) 22.0% |

The flows on M0 and M1 share one 512-bit manager port, so per-flow shares well below
100% are expected; no requirement gives a target (testplan D11). No starvation:
the largest number of other ports' requests ahead of a request from an idle port,
counted from its VALID, was 6 over the regression (bound 10; `fab_fairness_test`
saturates each manager in turn from five ports, 2,040 transactions in seed 1, and the
victim port never waited for more than 5).

## Progress log (third iteration)

- **2026-12-06, from the round-2 scorecard (in progress):**
  - Assertions: `a_aw_legal`/`a_ar_legal` now also check WRAP start alignment and the 4 KB page of INCR bursts; new `a_b_id` (B carries an outstanding write's ID) and `a_r_exokay` (EXOKAY on R only for an exclusive read); hold failures print the changed operands; `+define+FAB_SVA_STANDALONE` reports without UVM.
  - Coverage: `cg_arb.cp_others` gains `near_bound` (6–10) and illegal `over_bound` (> 10, the scoreboard's starvation bound) in place of an ignored range; the per-manager cross keeps the one-round bins.
  - `fab_fairness_test` saturates every manager in turn, not only manager 0.
  - Mutant M14 (OKAY read returned as EXOKAY).
- **2026-12-07, rest of the round-2 scorecard:**
  - Coverage: write-strobe shapes per port (`cg_wstrb`) and lanes per port (`cg_wlanes`); mixed per-beat read responses (`cg_resp_mix`); request and response timing, including the minimum request gap of 4 cycles that the RTL's address stage imposes (`cg_time`, D13); one ID outstanding to two managers (`cg_id.cp_other_win`); AxCACHE with the reserved encodings illegal (`cg_attr.cp_cache`); WRAP start alignment; manager-side size and length (`cg_mgr`).
  - Stimulus: per-beat error responses in `fab_error_test` and at random in `fab_random_test`; strobe mixes; `fab_perf_test` draws its burst count, ID pool and start skew; new `fab_same_id_test` (two IDs, any manager, heavy reordering).
  - Scoreboard: manager-side W framing (beat count, WLAST, B before the last W); an explicit failure when a merged beat maps past the target's responses; requests dropped by a reset before AWREADY/ARREADY are counted and logged, not failed (D12: the RTL forwards a request before accepting it); sign-off mode `+fab_signoff`.
  - Assertions: intent/failure/cover comments on every property; an elaboration-time check that all 9 port checkers are bound; the FAB-BUG-003 waiver limited to the window between a DECERR and the next normal response on that port.
  - Decisions D12–D14 (orphan requests at reset, request spacing, §9 WRAP/FIXED characterization).
  - Build speed: ccache and bounded parallel mutant builds (above).

- **2026-12-08:** carried over from the arbiter and serial entries.
  - `toolchain.md` no longer says the RTL and spec are left out of the entry: they are included unchanged under `ref/`.
  - Scoreboard-alone mutant pass: `make checkers` reruns every mutant with `+fab_sva_silent` (assertion failures counted, not reported; coverage collector left out, since an illegal bin stops the run) and reports `SCOREBOARD-ALONE`: which mutants the scoreboard catches with no assertion help.
  - `make xinit`: random power-up state (testplan, Known gaps).
  - Random power-up reaches only data registers here: the upstream RTL declares a power-up value for its control registers, so the `xinit` mutant is caught by `fab_reset_test` (mid-traffic reset).

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `axi4-nic-fabric`, id `cbb7ddf6-58c9-4cdb-aaa6-0efa20e6c55f`, difficulty Expert |
| Archive | `axi4-nic-fabric.zip` (the zip itself is not included; its `spec/` and `rtl/` files are, see below) |
| SHA-256 | `025a14892255bc68d52c5c267573ad8f60c11a6fa49165500e32b06d482d860a` |
| Extraction | checked byte-identical with per-file SHA-256 |
| Spec | `axi_nic_fabric_MAS.pdf` (5 pp, read), `axi_nic_fabric_RM.md` and `axi_nic_fabric_registers.xml` (read; no registers), `IHI0022G_AMBA_AXI_protocol_spec_SP.pdf` (470 pp) |
| RTL | `axi_nic_fabric_top.sv` and Forencich verilog-axi: `axi_crossbar*.v`, `axi_adapter*.v`, `axi_register_{rd,wr}.v`, `arbiter.v`, `priority_encoder.v`, `rtl.vf` |
| Top | `axi_nic_fabric_top`: 6 subordinate ports (512/512/128/256/256/512b, ID4) to 3 manager ports (512b, ID14/18/18), 40-bit addresses, sync active-high `rst` |
| Known bugs (site) | 7 (3 matched on the first scorecard: FAB-BUG-001..003) |

License: the verilog-axi files carry the MIT notice "Copyright (c) 2018 Alex
Forencich" in each file header. Keep those headers intact. The MAS and the ARM PDF
carry no open license.

Included in the entry, unchanged, under `ref/`: the MooresLab files of the sample (specification, register description where supplied, and RTL with its filelist), so every section citation and every RTL line in `bugs.md` can be checked against the source. They are returned only to MooresLab, which published them; entries are not visible to other entrants. The ARM protocol specifications (`spec/IHI0022G_AMBA_AXI_protocol_spec_SP.pdf`) are not included: they carry ARM's proprietary notices, and the plan cites the MAS restatement of each rule it uses. The RTL keeps its MIT notices (Alex Forencich) intact.

The IHI 0022G AXI spec is not read in full. The checks use its handshake (A3.2),
write-response dependency (A3.3.1) and burst addressing/byte-lane (A3.4) rules.

## Spec ambiguities noted on first read (MAS Rev 1.0)

- The MAS names the top `axi_nic_fabric`, but the RTL, RM, and site use `axi_nic_fabric_top`.
  The MAS cites `specs/supporting_specs/AXI_protocol.pdf`, which is not in the bundle.
- §9 says WRAP/FIXED bursts on ports 2/3/4 "must be issued non-modifiable", calling the
  modifiable case an inherited limitation. Treated as a stimulus constraint (testplan D1).
- §5.1 gives each subordinate port a "Primary dir", but Appendix A says every port
  carries all signals. Both directions are driven on every port (testplan D3).
- §8.4 passes EXOKAY through, while Appendix A lists BRESP as OKAY/SLVERR/DECERR only.
- §5.4 says that during reset "the fabric holds no in-flight state". §12.3 asks for
  mid-transaction reset recovery. The expected behavior of external agents is unspecified.
- §8.3 lists outstanding depths (2 ID threads, 16 accepted, 4 issued) as "crossbar
  defaults". 16 accepted is unreachable with 2 threads × 4 issued (testplan D9); the
  4-issued limit is checked and is exceeded by one (FAB-BUG-005).
- §8.3 lets transactions to different managers complete out of order regardless of
  ID, while AXI4 orders same-ID responses (testplan D7).
- §5.4 and §12.3 do not say what external agents do with transactions cut by a reset.
  Policy: abandon them; any later response for one is an orphan (testplan D6).
- **2026-12-07: checks tightened.**
  - `fab_recovery_test` accounts for all 12 cases (`FAB_RECOVERY recovered= stuck=`): with the waiver a stall counts only as a FAB-BUG-003 stall, never as a recovery, and an unresolved case is an error. On this RTL every case stalls; the plan row now says so.
  - Starvation bound is `cfg.starve_max`: 10 by default, one round (5) in `fab_fairness_test`, which measured exactly 5 on every seed.
  - Test plan: rows for the known-bug reproductions `fab_decerr_test`, `fab_narrow_burst_test`, `fab_r_interleave_test`.
  - Evidence headers name the simulator again; stale arbiter references removed from the Makefile and `run_test.sh`.
  - `FAB_RECOVERY` line: the waiver note is built as a plain string (it printed padded with spaces when the waiver was off).
  - Evidence headers: `evidence.sh` ignores file-mode bits when it reports whether the source matched the commit. The CI step `chmod +x scripts/*.sh` had made every CI result say "plus uncommitted changes", although the files were exactly the commit.
  - `results/` regenerated by CI on commit 4af7624 with `axi_fabric/tb` unmodified (headers say so). Same outcome as before: 42 runs, 0 failed; coverage unchanged; 5 reproductions; 14/14 mutants.
- **2026-12-08: findings of the 93.3% entry (assertions).**
  - `a_b_after_w` is now per transaction: each B is attributed to the oldest unanswered AW of its ID, and that AW's own W burst must have completed with WLAST in an earlier cycle (was: aggregate counts). The FAB-BUG-001 waiver now covers only a DECERR B for an AW to an unmapped address.
  - New `a_wstrb_lanes` (A3.4.3): every W beat strobes only the byte lanes of its address and size, on all 9 ports (on manager ports it judges the width converter); W beats that lead their AW are held until it arrives. New mutant M15 (up-sizer strobes an extra lane) is caught by it.
  - New `a_aw_excl` / `a_ar_excl` (A7.2.4 exclusive size, alignment and length) and the FIXED 16-beat limit in `a_aw_legal` / `a_ar_legal`.
  - Cover properties for every channel handshake, EXOKAY on B and on R separately, exclusive AW/AR, and strobed-off lanes (18 per port, 162 in all, all hit locally); `a_b_id` / `a_r_exokay` comments complete.
  - Failures are `$error` by default; the Makefile adds `+define+FAB_SVA_UVM` to route them to UVM.
  - Stimulus: `fab_error_test` ends each port's stream with an unmapped INCR write and read of 65–256 beats (the fabric's own DECERR responder must count every beat); `fab_random_test` lifts the burst limit to the AXI4 maximum of 256 beats in about 30% of rounds and uses the long unmapped bursts at random.
  - Stimulus fix found by the longer bursts: the `(port, id)` pages of slots 8 and up started at page 8 of their region, which for port 0, ID 0 is inside the bottom window-edge pages (slot 6) of other ports and IDs. A read could then see another port's concurrent write (`fab_random_test` seed 1, 8 mismatches, read-back of an S[2] WRAP that an S[0] INCR overlapped). The traffic layout always promised disjoint pages; slot pages now start above the 96 edge pages. Expected data was right; the stimulus broke its own premise.
  - Target model: an exclusive write now passes or fails when the target performs it (its first data beat, after every earlier write), not at its AW handshake, so a normal write performed in between clears the reservation as A7.2 requires.
  - Initiator driver: a reset now also clears the AW/AR request-delay counters and the W gap flag (they carried over into the first request after the reset).
  - Local check: regression 42/42, coverage unchanged (162/162 cover properties), M4 and M15 detected (scoreboard alone too). CI results to follow.
  - CI run 48146437570 (commit c1872f7) regenerated `results/`: 42 runs, 0 failed; coverage unchanged (the FAB-BUG-002 shape holes only), 162/162 cover properties, 23 illegal bins, 0 hit; 5 known-bug reproductions fail as expected; 15/15 mutants by the intended checker (M15 by `a_wstrb_lanes`) and 15/15 by the scoreboard alone; `xinit` 15/15 plus the mutant.
- **2026-12-08: remaining minors of the 93.3% entry.**
  - Coverage: `cg_time.cp_gap` 1–3 cycles is an illegal bin (was ignored; the bound is implementation-derived, D13); the D9 bound (at most 7 others outstanding on a wide port) is an error (`FAB_COV_BOUND`) when FAB-BUG-005 is not waived or with `+fab_signoff` (it fires in the FAB-BUG-005 reproduction next to `a_issue_limit`); `cg_wlanes` reports its own sample count; `cg_time` crosses burst type with data stall and request wait; `cg_resp` bins the fabric's DECERR by burst length (1, 2–16, 17–64, 65–256) × direction; `cg_route.x_line` covers the exact first and last 64-byte line of every window.
  - Stimulus: `fab_routing_test` starts with `fab_edge_line_seq` (port 0 writes and reads back the first and last line of each window, before any unmapped access, which stalls a channel under FAB-BUG-003).
  - Scoreboard and end-of-test: the FAB-BUG-003 exemption is per port and direction, and only for requests from the stalled one on (`cfg.stuck[port][dir]`, `stuck_from`); earlier requests and the other direction are still checked.
  - SVA: Intent/Failure/Cover comment on `a_r_exokay`.
  - Test plan: Spec and Priority/status columns in the test table, coverage targets on the reproduction rows; D15 puts illegal AXI stimulus out of scope; D13 and D9 mark the implementation-derived bounds as enforced; the AxQOS note on the starvation bound; `+fab_signoff` named as the release gate; smoke listed under FAB-REQ-001/003.
  - Local check: regression 42/42; coverage 100% except the 9 FAB-BUG-002 shape bins (24 illegal bins, 0 hit; 162/162 cover properties); known bugs 5/5. CI results to follow.
  - CI run 48194066106 (commit 2c69083) regenerated `results/` with the same results: regression 42/0, coverage as listed above (24 illegal bins, 0 hit; 162/162 cover properties), 15/15 mutants (15/15 scoreboard alone), xinit 15/15, known bugs 5/5.
- **2026-12-11: findings of the 93.6% entry.**
  - New test `fab_ready_after_valid_test` (D16): every agent raises READY only after the fabric's VALID was seen, so a VALID that waited for READY would stall the run. Agents have a `ready_after_valid` switch.
  - SVA: `a_b_id`, `a_b_after_w` and `a_r_id` judge a response only against requests accepted in an earlier cycle; a B or R in the same cycle as its AW/AR handshake is an error. New cover `c_reset_held_p` (antecedent of `a_reset_quiet`): 19 cover properties per port, 171 in all.
  - Scoreboard: per-port grant order (no one other port passes a waiting request more than 4 times, 2 in `fab_fairness_test`; `max_port_passes=`); the D9 bound moved from coverage to the scoreboard (`FAB_SB_BOUND`); in-flight writes (target done, B not yet seen) accept the old or the new value on an overlapping read (`inflight_new=`); the vacuous width check of the returned ID is removed (the ID is checked by the monitor pairing and the SVA).
  - `fab_fairness_test` rotates the victim (port 5 at M0, port 1 at M1, port 3 at M2).
  - Coverage: `cg_time.cp_gap` 1–3 cycles is now ignored, not illegal (D13: the 4-cycle spacing is the RTL's, not a requirement) and the smallest gap is reported (`min_gap=`); `cg_wlanes.x_group_shape` (each lane group none / partial / full); `cg_attr.x_lock_src_dir` (exclusive from every source port); every covergroup states its vacuity condition.
  - Reproductions check `min_txns` (30, 60, 16). `scripts/run_test.sh` lists a pass that relied on a waived symptom as `WAIVED` (today `fab_recovery_test`), and the regression total counts them.
  - Local check: regression on seeds 1, 7, 42: 45 runs, 0 failed, 3 of them `WAIVED` (recovery); `fab_fairness_test` `max_others=5`, `max_port_passes=2`; known bugs 5/5. `make regress EXTRA=+fab_signoff` fails on this RTL as intended (FAB-BUG-003/005 symptoms become errors).
  - New mutant M16 (adapted-port RVALID waits for RREADY), caught by `a_r_live` in `fab_ready_after_valid_test` and by the scoreboard alone; the same RTL copy passes `fab_random_test` and `fab_concurrency_test`.
  - CI run 48825843004 (commit bbcac1e) regenerated `results/`: regression 45 runs, 0 failed, 3 `WAIVED`; coverage 100% except the 9 FAB-BUG-002 shape bins (23 illegal bins, 0 hit; 171/171 cover properties); 16/16 mutants by the intended checker (16/16 scoreboard alone); `xinit` 15/15 plus the mutant; known bugs 5/5.
- **2026-12-11: findings of the 95.7% entry.**
  - Scoreboard: the D9 bound is evaluated in every run; under the FAB-BUG-005 waiver an excess is a counted FAB-BUG-005 warning (`bound_waived=`), an error with the waiver off or `+fab_signoff`. The unwritten-memory pattern hashes all 40 address bits (it used to fold bits 31:0 only).
  - Coverage: `cg_issue` (new): transactions outstanding at each manager when one more is issued, 1 to the §8.3 limit of 4, per manager and direction.
  - `fab_perf_test`: `FAB_PERF_BOUND` checks every uncontended source (each port alone, flow 6) at 85–100 % of its port width (D11).
  - Exclusive stimulus: WRAP as well as INCR, AxCACHE bufferable or not (D17; modifiable exclusives are left out, see D17).
  - Test plan: a Checkers column in the test table; the requirement and test tables now list each other in both directions; FAB-REQ-015 has checks and coverage; D9 marked provisional pending a §8.3 ruling; D7 open question; D17.
  - `a_id_extend` prints the offending IDs.
  - Local check: regression 45 runs, 0 failed, 3 `WAIVED`; coverage 100% except the 9 FAB-BUG-002 shape bins (`cg_issue` 29/29; 23 illegal bins, 0 hit; 171/171 cover properties); `fab_exclusive_test` seeds 1, 7, 11, 42 pass.
  - CI run 48872441107 (commit c94a5da) regenerated `results/`: regression 45 runs, 0 failed, 3 `WAIVED`, no `FAB_PERF_BOUND` error; coverage 100% except the 9 FAB-BUG-002 shape bins (`cg_issue` 29/29; 23 illegal bins, 0 hit; 171/171 cover properties); 16/16 mutants by the intended checker (16/16 scoreboard alone); `xinit` 15/15 plus the mutant; known bugs 5/5.
