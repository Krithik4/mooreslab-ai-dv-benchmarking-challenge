# AXI4-Lite to APB3 Bridge

Status (2026-12-06): third iteration complete. Four RTL bugs are reproduced (`bugs.md`).

Documents:
- `testplan.md`: requirements BRG-REQ-001..016 with priorities, ports, register fields, per-test table, waiver-free gate, coverage plan and closure goals, formal deviations FD-1/FD-2 and decisions.
- `testplan_requirements.csv`, `testplan_tests.csv`: the plan's two traceability tables as CSV (`make plan-csv`).
- `bugs.md`: BRG-BUG-001..004.
- `toolchain.md`: setup, tool versions, and the Verilator rules this environment follows.

## How to run

All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=brg_random_test SEED=7 [CFG=d32\|d64] [WAIVE=1] [TRACE=1]` | One test; log in `build/<cfg>/<test>_s<seed>.log` |
| `make regress [CFGS="d32 d64"] [SEEDS="1 7 42"] [ALL_WAIVERS=]` | 13 tests × configs × seeds with the four waivers (`ALL_WAIVERS=` runs without them: the gate for a fixed RTL); nonzero exit on any failure |
| `make cov-summary` | Merges the per-run coverage files of the last regression per config (`build/<cfg>/merged_cov.dat`); prints per-covergroup bins, holes, illegal-bin hits and cover-property hits |
| `make known-bug` | BRG-BUG-001..004 reproductions (5 tests; BRG-BUG-004 at d64); each must fail with its own check |
| `make plan-csv` | writes the CSV copies of the plan tables; fails if the requirement table, the test table and the tests' `reqs()` disagree |
| `make xinit` | Random power-up state (`--x-assign unique --x-initial unique`, `+verilator+rand+reset+2`): 3 tests × 5 seeds must pass, and an RTL copy with one reset removed must fail (testplan, Known gaps) |
| `make checkers` | RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker. `python3 scripts/mutate.py <names>` runs a subset |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug and checkers in that order and writes their output to `docs/results/` (below) |

**Configurations:**
- `d32`: DATA_W = 32, the default.
- `d64`: DATA_W = 64. Every test runs, the register accesses in the spec's lane placement (testplan FD-2).

`WAIVE=1` adds the four waivers. Each waiver applies only to its defect's exact symptom and is counted (testplan D7). Without them, every test fails on BRG-BUG-003 during its initial reset. That is the defect, not a testbench problem.

## Results (2026-12-12)

All results come from one `make evidence` run on the final code (CI run 48948214346, commit 927003f; `tb/` is unchanged since), captured by `scripts/evidence.sh`. Its captured output is in `docs/results/`, and every number below can be checked there:

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one PASS line per config × test × seed with the scoreboard summary |
| `results/runs.txt` | from each of the 78 regression logs: scoreboard summary, per-covergroup `FCOV` lines, `BRG_SVA_COVER` counters, final UVM error/warning counts |
| `results/coverage.txt` | `make cov-summary`: coverage merged per configuration, every hole, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: the five reproductions and their first errors |
| `results/checkers.txt` | `make checkers` (`scripts/mutate.py`): each mutant, the error that caught it, and the other checkers that fired |

| Check | Command | Result |
| --- | --- | --- |
| Regression | `make regress` (13 tests × d32, d64 × seeds 1, 7, 42; four waivers) | **78 runs, 0 failed.** 14,839 AXI transactions and 14,251 APB transfers (275 timeout aborts) checked, 0 mismatches. Waived symptoms over the regression: BRG-BUG-001 417, -002 2,396, -004 445 (d64 only) (scoreboard counts, summed from the `checked=` lines; `WAIVED_TOTAL` also counts the assertion-side waivers) |
| Known defects | `make known-bug` | All 5 reproductions fail with their own checks: `a_paddr`, `BRG_SB_MISMATCH` (unaligned register), `a_write_first`, `a_reset_ready_low`, `BRG_SB_MISMATCH` (64-bit register lanes, d64) |
| Checker efficacy | `make checkers` | **20/20 mutants caught by their intended checker**; the scoreboard also fired on 16 of them. Scoreboard alone (every assertion silenced, no coverage collector): **17/20**; M17 (RMW write leg skips SETUP), M18 (read response one cycle late) and M19 (ARREADY waits for ARVALID) are protocol or timing faults only the assertions see |
| Uninitialized state | `make xinit` | **15/15 runs pass** with every register starting at a random value (3 tests × seeds 1, 7, 42, 1001, 2002); the RTL copy whose reset leaves `aw_seen` alone fails with `a_b_after_aw_and_w` (seed 7) |
| Merged coverage, d32 (39 runs) | `make cov-summary` | All 13 covergroups at 100%: `cg_txn` 115/115, `cg_decode` 20/20, `cg_order` 37/37, `cg_timing` 26/26, `cg_csr` 43/43, `cg_ctrl` 6/6, `cg_timeout` 29/29, `cg_errrec` 19/19, `cg_apb` 36/36, `cg_apb_fsm` 9/9, `cg_leg` 5/5, `cg_lane` 8/8, `cg_reset` 9/9. 23 illegal bins, 0 hit. Cover properties **38/38**. 0 key clashes |
| Merged coverage, d64 (39 runs) | `make cov-summary` | 12 of 13 covergroups at 100% (`cg_lane` 16/16, `cg_decode` 20/20). `cg_errrec` 0/19: STATUS and ERR_INFO sit in lanes 4–7, which this RTL does not decode (BRG-BUG-004), so every error-record read is waived and none is sampled; the closure exception stated in the test plan. 23 illegal bins, 0 hit. Cover properties 38/38 |
| Plan traceability | `make plan-csv` | Requirement table, test table and each test's `reqs()` agree in both directions (62 links), and each test's Min checked matches its `min_txns()`; CSV copies written |

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | RMW merge keeps the wrong byte lanes | partial_write | `RMW PWDATA` (scoreboard) |
| M2 | PSLVERR on a read answered with OKAY | error | `BRG_SB_MISMATCH` |
| M3 | Write forwarded to APB while CTRL.ENABLE = 0 | error | `BRG_SB_MISMATCH` |
| M4 | Timeout fires one wait cycle late | timeout | `BRG_SB_MISMATCH` |
| M5 | PWDATA not held from SETUP into ACCESS | apb_rw | `a_setup_stable` |
| M6 | CTRL write ignores WSTRB | csr | `BRG_SB_MISMATCH` |
| M7 | LAST_ERR_CODE reports DECERR for a timeout | timeout | `BRG_SB_MISMATCH` |
| M8 | A second W beat accepted before the write response | apb_rw | `a_one_w` |
| M9 | Read enters ACCESS without a SETUP cycle | smoke | `a_access_after_setup` |
| M10 | Read timeout answered with EXOKAY | timeout | `a_no_exokay_r` |
| M11 | BVALID dropped before BREADY | order | `a_bvalid_hold` |
| M12 | PSLVERR read returns 0 instead of the captured PRDATA | error | `BRG_SB_MISMATCH` (RDATA) |
| M13 | STATUS.BUSY reads 0 during the STATUS read | csr | `BRG_SB_MISMATCH` |
| M14 | Transfer abandoned with CTRL.TO_EN = 0 | timeout | `a_abort_when_armed` |
| M15 | Full-strobe write performs a read-modify-write | smoke | `a_paddr` |
| M16 | DATA_W = 64 RMW merges only lanes 0–3 (d64 build) | partial_write | `RMW PWDATA` |
| M17 | RMW write leg enters ACCESS without SETUP | partial_write | `cg_apb_fsm` illegal transition bin |
| M18 | RVALID rises one cycle late (data and protocol unchanged) | apb_rw | `a_latency_rd` |
| M19 | ARREADY raised only once ARVALID is seen, not pre-asserted in IDLE | smoke | `a_ready_idle` |
| M20 | Read to the APB window while CTRL.ENABLE = 0 answered SLVERR instead of DECERR | error | `a_decerr_r`; the scoreboard also fires |

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `axi4lite-to-apb3-bridge`, id `4ed6353b-8cba-4d3e-85dc-05e7675edcdc`, difficulty Advanced |
| Archive | `axi4lite-to-apb3-bridge.zip` (the zip itself is not included; its `spec/` and `rtl/` files are, see below) |
| SHA-256 | `64d04ecf51831096ab4e40e2ae969a4ad72b3a817a580c7066631ba21e0253c9` |
| Extraction | Checked byte-identical with per-file SHA-256 |
| Spec | `MAS_AXI_to_APB_Bridge.pdf` (13 pp), `axi2apb_bridge_registers.xml`, `AMBAaxi.pdf` (ARM IHI 0022B, AXI v1.0), `IHI0024D_amba_apb_protocol_spec.pdf` |
| RTL | `axi2apb_bridge.sv`, `bridge_ctrl_blk.sv`, `axi4lite_if.sv`, `apb3_if.sv`, `rtl.vf` |
| Top | `axi2apb_bridge` (ADDR_WIDTH=32, DATA_WIDTH=32/64), with SV interface ports |
| Known bugs (site) | 3 |

License: the archive has no license file. The ARM PDFs carry ARM proprietary notices; don't redistribute them. The ARM PDFs were not read in full. The APB and AXI handshake rules used are the standard ones restated in the MAS (§6, §11).

Included in the entry, unchanged, under `ref/`: the MooresLab files of the sample (specification, register description where supplied, and RTL with its filelist), so every section citation and every RTL line in `bugs.md` can be checked against the source. They are returned only to MooresLab, which published them; entries are not visible to other entrants. The ARM protocol specifications (`spec/AMBAaxi.pdf` and `spec/IHI0024D_amba_apb_protocol_spec.pdf`) are not included: they carry ARM's proprietary notices, and the plan cites the MAS restatement of each rule it uses.

## Progress and decisions

- **2026-12-04:**
  - First environment: 9 tests, 7 mutants, per-run coverage.
  - Rated 69.8%.
- **2026-12-05:** second iteration, from the scorecard findings.
  - **SVA:**
    - B only after both AW and W; one transaction at a time on each channel;
    - bounded progress; APB IDLE→ACCESS forbidden; aborts must end in SLVERR; no EXOKAY;
    - reset checks at the first edge and 1 ns after the fall;
    - `%m` and sampled operands in messages; waivers narrowed to each defect's signature; covers and counters for every antecedent.
  - **AXI driver:** independent AR delay; READY-before-VALID mode; requests overlap pending responses.
  - **APB completer:** PSLVERR/PRDATA noise during wait states.
  - **Scoreboard:** predicts the timeout point; checks write-first ordering; handles unaligned control-block accesses (BRG-BUG-001 extended to the CSR decode).
  - **Coverage:** rebuilt with illegal bins, timeout boundaries, RMW legs, the DUT-reported error record and reset phases; merged across runs.
  - **New tests:** apb_error, timeout_max, reset_phase, reset_csr, unaligned_csr. Per-test requirement lists and minimum checked transactions. d64 N/A tests are reported, not passed.
  - **Mutants M8–M11** added.
  - **Decision D9:** how `a_paddr` chooses the expected address while BRG-BUG-002 lets two transactions be captured.
- **2026-12-06: coverage merge hardened.** On the arbiter, `.dat` files left from an older
  build were merged and overwrote live bins. Here `regress.sh` already deleted old `.dat`
  files; `cov_merge.py` now also sums counts per bin and reports bins that arrive under
  different source keys (key clashes). Re-merging the committed regression gave the same
  bin counts as before and 0 clashes in every configuration (`results/coverage.txt`).
- **2026-12-06: third iteration, from the round-2 scorecard.**
  - **Register map at DATA_W = 64:** the spec's lane placement (FD-2) is modelled, so every test runs at both widths (previously the control-block tests were N/A at d64). The RTL decodes only the exact offset in lanes 0–3: new defect BRG-BUG-004, with a counted waiver and the d64 reproduction `brg_csr_lanes_test`.
  - **Checks:** STATUS.BUSY compared (FD-1); RDATA compared on PSLVERR reads (D1); PWDATA compared on aborted transfers; new `a_abort_when_armed` (abort only with TO_EN = 1, after exactly TIMEOUT + 1 waits); `a_paddr` allows an RMW read leg only for a partial strobe; the AXI monitor reports accepted requests left unanswered.
  - **Coverage:** samples only transactions the scoreboard checked, relayed through its `checked_ap` (an analysis port calls subscribers in name order, so subscribing to the monitor directly let coverage see a transaction before the scoreboard had judged it); outcomes classified from the buses; new `cg_timing` and `cg_apb_fsm` (illegal APB transitions); race kinds, strobe halves, noise, gaps, per-register CSR sampling, error record cleared by reset, read-captured reset phase.
  - **Tests:** constrained-random knob class `brg_round_knobs`; `brg_reset_test` programs CTRL/TIMEOUT each round; new timeout cases (half strobes, abort after noisy waits).
  - **Plan:** BRG-REQ-016 (PSLVERR/PRDATA noise ignored); priorities; per-port and register-field tables; waiver-free gate; requirement/test tables exported and cross-checked (`make plan-csv`).
  - **Mutants M12–M17** added.
- **2026-12-06: assertions bound to the DUT.** `brg_sva` is now attached with `bind axi2apb_bridge` (in `tb_top.sv`), connected through the DUT's own interface ports instead of the testbench tap, so it checks every bridge instance; messages now name `tb_top.dut.u_sva`. All evidence was rerun on this code: 78/78 runs with the same totals, the same coverage, 20/20 covers, 5/5 reproductions, 17/17 mutants (scoreboard also fired on 14/17).
- **2026-12-07: assertion and provenance fixes.**
  - `a_aw_stable`, `a_w_stable`, `a_ar_stable`: a request's VALID and payload stay stable until READY (AXI A3.2.1), so a misbehaving master (or driver) is caught; their antecedents are counted (`aw_stall=`, `w_stall=`, `ar_stall=`).
  - `a_reset_held` checks the full §4.1 reset values of the APB outputs (PWRITE, PADDR, PWDATA = 0 as well).
  - `brg_sva` builds without UVM under `+define+BRG_SVA_STANDALONE` ($error/$warning); its header describes the bind, not the old tap.
  - Evidence headers name the simulator again (`evidence.sh` puts the OSS CAD Suite on PATH); stale arbiter references removed from the Makefile and `run_test.sh`.
  - `make regress` ends with `WAIVED_TOTAL`, the per-defect sum of every `waived0NN=` counter (scoreboard and assertions) over the regression, so each waiver's use is visible in one line.
  - Evidence headers: `evidence.sh` ignores file-mode bits when it reports whether the source matched the commit. The CI step `chmod +x scripts/*.sh` had made every CI result say "plus uncommitted changes", although the files were exactly the commit.

- **2026-12-08:** carried over from the arbiter and serial entries.
  - `toolchain.md` no longer says the RTL and spec are left out of the entry: they are included unchanged under `ref/`.
  - Scoreboard-alone mutant pass: `make checkers` reruns every mutant with `+brg_sva_silent` (assertion failures counted, not reported; coverage collector left out, since an illegal bin stops the run) and reports `SCOREBOARD-ALONE`: which mutants the scoreboard catches with no assertion help.
  - `make xinit`: random power-up state (testplan, Known gaps).
  - The scoreboard-alone pass found a monitor weakness: the APB monitor took PWDATA at SETUP, while the completer writes it at the completing ACCESS edge, so PWDATA changing in ACCESS (mutant M5) reached memory unseen by the scoreboard. The monitor now takes PWDATA at completion (`a_setup_stable` still checks that it was held).
  - The `xinit` mutant is `aw_seen` (seed 7): a missing reset of the FSM state is invisible, since its default branch returns to IDLE.
  - CI run 48007840588 (commit a1d349c) regenerated `results/`: 78 runs, 0 failed (totals unchanged), 17/17 mutants by the intended checker, scoreboard alone 16/17 (M17 assertion-only; M5 now caught by the scoreboard after the PWDATA monitor fix), `xinit` 15/15 plus the `aw_seen` mutant, cover properties 20/20.
- **2026-12-08: findings of the 92.8% entry (assertions, §10 latency).**
  - New requirement BRG-REQ-017 (MAS §10, normative): `a_latency_wr` / `a_latency_rd` check the exact cycle count from AXI acceptance to BVALID/RVALID: 4, plus 2 for a partial write, plus one per APB wait state. Accesses to the control block, with the bridge disabled, overlapping another transaction, aborted by the timeout, or ending with PSLVERR are skipped and counted (`BRG_LATENCY lat_wr= lat_rd= lat_rmw= lat_skipped=`); local regression: d32 2246 writes, 1645 reads, 542 RMW checked; d64 2263, 1590, 555.
  - New `a_abort_must_fire` (TO_EN = 1: the transfer is abandoned the cycle after TIMEOUT + 1 waits), `a_apb_enabled` (no APB SETUP with CTRL.ENABLE = 0), `a_apb_window` (PADDR never below the APB window).
  - Cover properties: AW/W handshakes, stalls on AW, W and AR, an abort due, an APB-window request accepted while disabled (the case `a_apb_enabled` guards), a CSR access, an RMW latency check; 29 in all, all hit at d32 and d64.
  - The `bind` moved to the end of `brg_sva.sv`. Failures are `$error` by default; the Makefile adds `+define+BRG_SVA_UVM` to route them to UVM.
  - `mutate.py` accepts several edits per mutant. New M18: RVALID rises one cycle late, data and protocol unchanged; caught only by `a_latency_rd` (the scoreboard has no cycle model).
  - New requirement BRG-REQ-018 (§7.3 IDLE, Fig. 3a "ARREADY is pre-asserted"): `a_ready_idle` (AWREADY, WREADY high in a clean IDLE; ARREADY too unless a write is presented the same cycle), `a_ready_after_aw` / `a_ready_after_w` (with one write channel captured, the other's READY is high, the captured one's and ARREADY low); covers `c_idle_ready`, `c_aw_only_waiting`, `c_w_only_waiting`. New M19 (ARREADY waits for ARVALID: legal AXI, contrary to Fig. 3a) is caught only by `a_ready_idle`.
  - `cg_txn.cp_region_out`: the outcome is now classified from behaviour (OKAY with no APB transfer = a control-block answer), not from the address, so its illegal cells (`ctrl_not_csr`, `apb_as_csr`) can fire.
  - Local check: regression 78 runs, 0 failed; coverage unchanged (all covergroups 100% at d32, d64 as before with the `cg_errrec` exception); 32/32 cover properties at both widths; M14, M18 and M19 detected.
  - CI run 48146437570 (commit c1872f7) passed the regression (78/0), known bugs (5/5), coverage (32/32 cover properties) and checkers (19/19 by the intended checker, 16/19 by the scoreboard alone: M17, M18, M19 are assertion-only faults), but `make xinit` failed on `brg_smoke_test` seed 7: `a_reset_held` fired at the very first clock edge. `$past()` has no history there, and with random power-up state its register held a random value that made the first edge look like a held reset (the RTL's synchronous reset had not acted yet). A checker artifact, not a DUT failure; it appeared now because the new SVA state changed the random sequence. Fix: `a_reset_held` and `a_reset_first_edge` start after the first clock edge (`edge_seen`). Locally `make xinit` 15/15 plus the mutant, known bugs 5/5.
  - CI run 48165925046 (commit 7675bde) regenerated `results/`: regression 78/0, known bugs 5/5, `xinit` 15/15 plus the mutant, 19/19 mutants by the intended checker and 16/19 by the scoreboard alone, 32/32 cover properties at both widths, coverage otherwise unchanged.
- **2026-12-08: remaining minors of the 92.8% entry.**
  - AXI driver: after a reset it waits for a rising edge with ARESETn high before raising any VALID (AXI A3.1.2).
  - Coverage: `cg_txn.cp_en_out` (CTRL.ENABLE × outcome; an APB-path outcome while disabled is an illegal bin); `cg_order.cp_write_during_read`; `cg_errrec.cp_code_change` (the record read again with the same or an overwritten code); new `cg_ctrl` (ENABLE and TO_EN before/after each CTRL write); `cg_reset` bin for the RMW read leg; Intent/Vacuity comments on every coverpoint.
  - Stimulus: `brg_reset_phase_test` adds a reset in the read leg of a partial write (9 phases).
  - Test plan: Spec and Coverage-target columns in the test table (and its CSV), `n/a` on the known-bug rows; D1 records the §11 checklist reading of PRDATA on PSLVERR as an open question; a stimulus-method rationale (directed vs random, seeds); reset release (§4.1 synchronizer) listed as a known gap.
  - Local check: regression 78/0; coverage 100% at d32 (12 covergroups, 17 illegal bins, 0 hit, 32/32 cover properties) and at d64 except the `cg_errrec` exception (BRG-BUG-004); known bugs 5/5. CI results to follow.
  - CI run 48194066106 (commit 2c69083) regenerated `results/` with the same results: regression 78/0, coverage as listed above, 19/19 mutants (16/19 scoreboard alone), xinit 15/15, known bugs 5/5.
- **2026-12-11: scoreboard pairing independent of monitor order; randomized items.**
  - Scoreboard: an AXI response is judged 1 ns after the clock edge that published it, once both monitors have published for that edge. Before, a timeout abort (PSEL dropped) and a B/R handshake with READY already high could be seen at the same edge, and which APB transfers were paired with the response depended on which monitor process ran first. Pending responses are judged before a reset is applied and before the end-of-test checks.
  - Stimulus: the stimulus fields of `brg_axi_item` are `rand`, with `c_legal` (addresses in the APB window or the control block, delays at most 16). `brg_traffic_seq` draws each transaction with `randomize() with {...}`: the solver picks the data and the delays within the round's `max_delay`; the address, strobe and percentage choices are passed in as constraints (this Verilator ignores `dist`).
  - CI run 48696919177 (commit 10cade2) regenerated `results/`: regression 78/0, coverage unchanged (100% at d32; d64 except the `cg_errrec` exception; 17 illegal bins, 0 hit; 32/32 cover properties), 19/19 mutants by the intended checker (16/19 scoreboard alone), `xinit` 15/15 plus the mutant, known bugs 5/5. Scoreboard errors now carry the judging time (1 ns after the edge). Transaction and waiver counts moved with the new random draws. The previous README gave 14,230 APB transfers; the regression lines of that run sum to 18,542 (corrected here to this run's 18,516).
- **2026-12-11: findings of the 95.8% entry.**
  - Driver: after a reset the driver waits for the first clock edge with ARESETn high and re-checks the outstanding limit before issuing, so a transaction is never half-issued across a reset or expected from the previous epoch.
  - Waivers: BRG-BUG-002 and BRG-BUG-003 are downgraded only for their exact signatures (testplan D7): the monitor marks a write accepted while the bridge was busy (PSEL, BVALID or RVALID) or a read accepted over a write that was already pending, and those always fail. `a_no_write_during_read`, `a_write_first` and `a_reset_ready_low` route to the waiver only for the same signatures.
  - Assertions: `a_pslverr_slverr` (PSLVERR becomes SLVERR within 2 edges), `a_decerr_b` / `a_decerr_r` (DECERR exactly for the unmapped or disabled decode), `a_release_ready` (a READY within 3 edges of reset release, FD-3), and `a_latency_bp` (§10 latency counted with the AXI back-pressure stalls; `lat_bp=` on the BRG_LATENCY line). 36 cover properties.
  - Coverage samples a shadow of the control registers rebuilt from observed CSR writes and reads, not the reference model. `cp_region_out` adds the mid and top timeout regions.
  - Stimulus: decode-boundary accesses (first APB address, last control register) while disabled and after re-enable; timeouts at mid and top APB addresses.
  - `+brg_no_slverr_rdata` switches off the D1 RDATA compare on a PSLVERR read, for an RTL that follows the other reading.
  - Testplan: FD-3 (release bound), FD-4 (PCLK/PRESETn direction), FD-5 (parameter set); D7 rewritten.
  - Local check: all 12 tests pass at d32 (seeds 1, 42) and d64 (seed 7).
  - CI run 48738542730 (commit bb1ea0d) regenerated `results/`: regression 78/0, coverage 100% at d32 and at d64 except the `cg_errrec` exception (17 illegal bins, 0 hit; 36/36 cover properties at both widths), 19/19 mutants by the intended checker (16/19 scoreboard alone), `xinit` 15/15 plus the mutant, known bugs 5/5.
  - New mutant M20 (read of the APB window with CTRL.ENABLE = 0 answered SLVERR instead of DECERR), caught by `a_decerr_r` and by the scoreboard. CI run 48825843004 (commit bbcac1e) regenerated `results/`: regression 78/0 with the same totals and coverage, 20/20 mutants by the intended checker (17/20 scoreboard alone), `xinit` 15/15 plus the mutant, known bugs 5/5.
- **2026-12-11: findings of the 94.7% entry (functional coverage).**
  - `cg_decode` (new): the decode-boundary words (0x0FFC, 0x1000, the top word) × CTRL.ENABLE × outcome × read/write; every other pairing is an illegal bin. `brg_error_test` now also reads and writes the top word, disabled and enabled, and writes 0x0FFC while enabled.
  - `cg_timeout`: a transfer that completes after more than TIMEOUT wait cycles is an illegal bin (`over`); before, it counted as "below". `cg_txn.cp_en_out`: DECERR while enabled is an illegal bin.
  - `cg_apb` gap bins use a validity flag instead of the 999 sentinel; the per-run coverage line lists every covergroup.
  - SVA: `a_apb_routed_b` / `a_apb_routed_r` (an enabled APB-window access is answered only after an APB transfer for it; the bounded-progress checks alone accepted a response that skipped the bus); X/Z checks `a_ctrl_no_x`, `a_b_no_x`, `a_r_no_x`, `a_apb_no_x`. 38 cover properties.
  - `make regress` runs `scripts/regress.sh` through `bash` (the file is not executable in the repository).
  - Local check: regression 78 runs, 0 failed; d32 all 13 covergroups 100% (`cg_decode` 20/20); d64 the same except the `cg_errrec` exception; 23 illegal bins, 0 hit; 38/38 cover properties at both widths.
  - CI run 48872441107 (commit c94a5da) regenerated `results/`: regression 78/0 (14,815 AXI transactions, 18,566 APB transfers), coverage as above (23 illegal bins, 0 hit; 38/38 cover properties at both widths), 20/20 mutants by the intended checker (17/20 scoreboard alone), `xinit` 15/15 plus the mutant, known bugs 5/5.
- **2026-12-12: findings of the 97.7% entry (Minors).**
  - `brg_reset_phase_test` requires 9 checked transactions (one read per phase), as the plan says; `make plan-csv` now also checks the plan's Min checked column against each test's `min_txns()` and fails on a difference.
  - SVA: `a_release_ready` has `disable iff (!aresetn)`, so a reset that re-asserts inside its window cancels the attempt instead of failing it. Per-property intent, spec, failure and cover comments for the APB group (`a_penable_needs_psel`, `a_access_after_setup`, `a_setup_to_access`, `a_setup_stable`, `a_access_ends`) and the single-outstanding group.
  - Coverage: `cg_txn.cp_strb_decerr`, the strobe class of each APB-window write refused with DECERR while disabled (all six classes); `brg_error_test` adds zero, lower-half, upper-half and other-strobe writes while disabled.
  - APB responder: after its 1 ns drive offset it re-checks PRESETn and drives nothing if reset fell inside the offset.
  - Test plan: D3 records the same-cycle PREADY-versus-timeout priority as an open question for the spec owner.
  - The README's APB transfer total is now the sum of the scoreboard's `apb=` counts in `results/regression.txt` (14,251, the same in the previous run); the 18,566 quoted before could not be traced to the evidence.
  - CI run 48948214346 (commit 927003f) regenerated `results/`: regression 78/0 (14,839 AXI transactions, 14,251 APB transfers), d32 all 13 covergroups 100% (`cg_txn` 115/115), d64 the same except the `cg_errrec` exception, 23 illegal bins, 0 hit, 38/38 cover properties at both widths, 20/20 mutants by the intended checker (17/20 scoreboard alone), `xinit` 15/15 plus the mutant, known bugs 5/5.
