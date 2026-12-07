# AXI4 NIC Fabric

Status (2026-12-06): third iteration in progress. Done so far (round-2 scorecard):
assertion additions (B ID, EXOKAY on reads, 4 KB and WRAP alignment, operands in
messages, use without UVM), arbitration coverage with a near-bound bin and an illegal
over-bound bin, fairness checked at every manager, mutant M14. Still open from that
card: write-strobe shape coverage, mixed per-beat read responses, one ID outstanding
to two managers, the FAB-BUG-003 waiver's breadth, per-beat response coverage.

Second iteration (2026-12-05): It addresses the first scorecard
(66.0%): mid-traffic reset, request correlation at the managers, sideband and
exclusive pass-through, a reordering/interleaving target, outstanding-depth and
starvation checks, liveness and B-after-W assertions, merged coverage with illegal
bins. Five RTL defects are reproduced (`bugs.md`), two of them new: FAB-BUG-004
(interleaved read data duplicated to another port) and FAB-BUG-005 (five writes
issued to a manager; MAS: four).

Documents: `testplan.md` (scoreboard model, assertions, requirements
FAB-REQ-001..015, coverage plan, tests, decisions D1–D11, known gaps), `bugs.md`
(FAB-BUG-001..005), `toolchain.md` (versions, setup, Verilator rules).

## How to run

All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=fab_random_test SEED=7 [WAIVERS=...] [EXTRA=+UVM_VERBOSITY=UVM_HIGH]` | one test; log in `build/default/<test>_s<seed>.log`. `UVM_HIGH` prints every request and completion the scoreboard sees; `EXTRA=+fab_trace` prints AR/R/AW/B handshakes on all ports |
| `make run TEST=... TRACE=1 BDIR=build/trace` | separate build with `--trace`; VCD in `build/trace/wave.vcd` |
| `make regress [SEEDS="1 7 42"]` | 13 tests × seeds, waivers on; nonzero exit on any failure |
| `make cov-summary` | merges the coverage files of the last regression; per-covergroup bins hit, every hole by name, illegal bins, cover properties |
| `make known-bug` | each FAB-BUG reproduction must fail with its own signature |
| `make checkers [ONLY=M5_slverr_dropped]` | 14 RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug and checkers in that order and writes their output to `docs/results/` (below) |

A run passes only if the exit code is 0 and the log contains "TEST PASSED".
`WAIVERS` defaults to `+waive_FAB_BUG_001` … `+waive_FAB_BUG_005` (testplan D5).
Each waiver affects only its own defect's check or stimulus. Waived events are
counted (`waived00n=` in the scoreboard and `FAB_SVA_COVER` lines).
Debug overrides of the target model: `+fab_reorder_pct=N`, `+fab_interleave_pct=N`.

## Results (2026-12-06)

All results come from the current code, captured by `scripts/evidence.sh` (the steps
of `make evidence`; the mutant step was run in seven parts, as the header of
`results/checkers.txt` says). The captured output is in `docs/results/`, and every
number below can be checked there:

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one PASS line per test × seed with the scoreboard summary |
| `results/runs.txt` | from each of the 39 regression logs: scoreboard summary (with `waived00n` counts), `FCOV` lines per covergroup, `FAB_PERF` throughput lines, `FAB_SVA_COVER` counters for all 9 ports, final UVM error/warning counts |
| `results/coverage.txt` | `make cov-summary`: merged coverage, every hole by name, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: the five reproductions and their first errors |
| `results/checkers.txt` | `make checkers`: each mutant and the error that caught it |

| Check | Result |
| --- | --- |
| Regression (`make regress`, 13 tests × seeds 1, 7, 42, all waivers) | **39 runs, 0 failed**, 0 mismatches. Waived symptoms over the 39 runs (scoreboard and `FAB_SVA_COVER` `waived00n` counters in `results/runs.txt`): FAB-BUG-001 in 11 runs, FAB-BUG-003 in 3 (the recovery test, every seed), FAB-BUG-005 in 18; FAB-BUG-002 and FAB-BUG-004 are avoided by their waivers' stimulus limits, so 0. |
| Merged coverage (`make cov-summary`, same 39 runs) | 10 of 12 covergroups at 100% (`cg_route` 75/75, `cg_attr` 21/21, `cg_convert` 43/43, `cg_resp` 20/20, `cg_id` 135/135, `cg_conc` 50/50, `cg_mgr` 34/34, `cg_arb` 24/24, `cg_reset` 4/4, `cg_shape_512` 48/48). `cg_shape_128` 35/40 and `cg_shape_256` 40/44: the 9 holes are the FAB-BUG-002 shapes (FIXED of 2–16 beats, WRAP under 64 bytes), excluded by its waiver (testplan, Known gaps). Illegal bins: 17 defined, 0 hit. Cover properties: 81/81 hit. 0 key clashes: no `.dat` from an older build was merged. The merge script now sums counts per bin and reports such clashes (2026-12-06); the bin counts were unchanged. |
| Known defects (`make known-bug`) | All 5 reproductions fail with their own signature (FAB-BUG-001, -002, -003, `with no outstanding read` for -004, FAB-BUG-005). |
| Checker efficacy (`make checkers`, 14 mutants) | **14/14 mutants detected by the intended checker** on the current code. In an earlier iteration M12 and M13 were missed; both exposed weak checks, fixed then (see notes below). |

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

Scale (seed 1, `FAB_SB` lines): `fab_burst_test` 378 transactions, 9,325 read beats, 178 KB written;
`fab_outstanding_test` 1,618 transactions; `fab_exclusive_test` 553 transactions with
136 EXOKAY and 24 failed exclusives; `fab_reset_test` 486 transactions checked across 8 resets,
71 dropped by resets, 0 orphaned responses (any orphan is an error; the run has
none). All figures are in `results/runs.txt`.

Throughput (`fab_perf_test`, seed 1, back-to-back 4 KB INCR, target always ready):

| Source | Writes | Reads |
| --- | --- | --- |
| S0, S1 (→ M0) and S5 (→ M2), 512 b, each alone | 96.0% of 64 B/cycle | 97.6% |
| S3/S4 (256 b) alone → M1 | 95.1% of 32 B/cycle | 94.4% |
| S2 (128 b) alone → M1 | 97.5% of 16 B/cycle | 97.1% |
| §7 flows at once | flows 1 and 2 (S0, S1 → M0) 40.0% and 39.1% of their port each; flows 3/4 (S2, S3 → M1) 39.7% and 19.7%; flow 6 (S5 → M2) 97.9% (reads) | flow 3 36.1%, flow 5 (S4) 22.0% |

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

## Supplied inputs (expected in `../ref/`, not included)

| Item | Value |
| --- | --- |
| Sample | `axi4-nic-fabric`, id `cbb7ddf6-58c9-4cdb-aaa6-0efa20e6c55f`, difficulty Expert |
| Archive | `axi4-nic-fabric.zip` (not included in this package) |
| SHA-256 | `025a14892255bc68d52c5c267573ad8f60c11a6fa49165500e32b06d482d860a` |
| Extraction | checked byte-identical with per-file SHA-256 |
| Spec | `axi_nic_fabric_MAS.pdf` (5 pp, read), `axi_nic_fabric_RM.md` and `axi_nic_fabric_registers.xml` (read; no registers), `IHI0022G_AMBA_AXI_protocol_spec_SP.pdf` (470 pp) |
| RTL | `axi_nic_fabric_top.sv` and Forencich verilog-axi: `axi_crossbar*.v`, `axi_adapter*.v`, `axi_register_{rd,wr}.v`, `arbiter.v`, `priority_encoder.v`, `rtl.vf` |
| Top | `axi_nic_fabric_top`: 6 subordinate ports (512/512/128/256/256/512b, ID4) to 3 manager ports (512b, ID14/18/18), 40-bit addresses, sync active-high `rst` |
| Known bugs (site) | 7 (3 matched on the first scorecard: FAB-BUG-001..003) |

License: the verilog-axi files carry the MIT notice "Copyright (c) 2018 Alex
Forencich" in each file header. Keep those headers intact. The MAS and the ARM PDF
carry no open license.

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
