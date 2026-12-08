# Multi-Channel DMA Controller

Status (2026-12-06): third iteration complete at DATA_W = 32 and 64. Seven RTL defects
are reproduced (`bugs.md`), including DMA-BUG-007, found in this iteration.

Documents:
- `testplan.md`: requirements DMA-REQ-001..017 with their checks, coverage and tests;
  the coverage plan and goals; decisions D1–D14.
- `bugs.md`: DMA-BUG-001..007, and items checked but not reported.
- `toolchain.md`: setup, tool versions, and the Verilator rules this environment follows.

## How to run

All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=dma_random_test SEED=7 [CFG=d32\|d64] [WAIVERS=...]` | one test; log in `build/<cfg>/<test>_s<seed>.log` |
| `make regress [CFGS="d32 d64"] [SEEDS="1 7 42"]` | 17 tests × 2 configurations × 3 seeds; nonzero exit on any failure |
| `make cov-summary` | merges the functional and assertion coverage of the last regression, per configuration, and lists every hole |
| `make known-bug` | each DMA-BUG reproduction must fail with its own signature |
| `make xinit` | Random power-up state (`--x-assign unique --x-initial unique`, `+verilator+rand+reset+2`): 3 tests × 5 seeds must pass, and an RTL copy with one reset removed must fail (testplan, Known gaps) |
| `make checkers` | 16 RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug and checkers in that order and writes their output to `docs/results/` (below) |

A run passes only if the exit code is 0 and the log contains "TEST PASSED".

`WAIVERS` defaults to `+waive_DMA_BUG_001 +waive_DMA_BUG_002 +waive_DMA_BUG_003 +waive_DMA_BUG_006 +waive_DMA_BUG_007`
(testplan D9). Each waiver matches only the exact symptom of its defect and turns it into
a counted warning (`waived00n=` in the summary line). Any other failure of the same check
stays an error. Regression transfers stay within the 64-beat data FIFO because longer
ones lose data (DMA-BUG-005); `dma_large_test` covers that case. The one exception is
`dma_max_len_test` (one 1 MB transfer), run against a memory without back-pressure, which
DMA-BUG-005 needs.

## Results (2026-12-06)

All results come from the final code, captured by `scripts/evidence.sh` (the steps of
`make evidence`; the mutant step was run in five parts, as the header of
`results/checkers.txt` says). Every number below can be checked in `docs/results/`:

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one PASS line per config × test × seed with the scoreboard summary |
| `results/runs.txt` | from each of the 96 regression logs: scoreboard summary (completion paths, destination bytes compared and excluded, re-anchors, waived counts), coverage line, `DMA_SVA_COVER` and `DMA_FIFO_COVER` counters, final UVM error/warning counts |
| `results/coverage.txt` | `make cov-summary`: coverage merged per configuration, holes, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: the seven reproductions and their first errors |
| `results/checkers.txt` | `make checkers`: each mutant and the error that caught it |

| Check | Command | Result |
| --- | --- | --- |
| Regression | `make regress` (17 tests × d32/d64 × seeds 1, 7, 42, waivers on) | **102 runs, 0 failed** |
| Functional coverage | `make cov-summary` | **100% of the bins of all 9 covergroups in both configurations** (`cg_xfer` 104/104, `cg_burst` 38/38, `cg_axi_time` 19/19, `cg_reg` 59/59, `cg_reg_val` 14/14, `cg_arb` 22/22, `cg_start_req` 8/8, `cg_reset` 5/5, `cg_irq` 4/4); 9 illegal bins defined, 0 hit; 0 key clashes |
| Assertion covers | `make cov-summary` | **14/15 hit** in both configurations (`dma_sva` 12/13, `dma_fifo_sva` 2/2). The one never hit, `c_w_before_aw` (a W beat before its AW), is unreachable on this RTL: that is DMA-BUG-007 |
| Known defects | `make known-bug` | all 7 reproductions fail with the expected signature (below) |
| Checker efficacy | `make checkers` | **16/16 mutants detected by the intended checker**; **16/16 also caught by the scoreboard alone** (every assertion silenced, coverage collector left out) |
| Uninitialized state | `make xinit` | **15/15 runs pass** with every register starting at a random value (3 tests × seeds 1, 7, 42, 1001, 2002); the RTL copy whose reset leaves the read engine state alone fails with `a_reset_idle` |

Checked over the 102 regression runs (CI run 47933067428, commit 9d27f28):
- **Transfers:** 2,916 transfers checked end to end (2,617 DONE, 299 ERROR), out of 3,098 started; the other 182 were dropped by a reset. One of them is a 1 MB transfer per run of `dma_max_len_test`.
- **Data:** the write stream of every completed transfer is compared byte by byte with the source. Destination placement: 865 bytes compared, 6,560,098 excluded under the DMA-BUG-001 waiver (only the bytes of misaddressed bursts are excluded, but that defect misaddresses almost every burst after the first, so multi-burst destinations are almost entirely excluded; testplan D9).
- **Register reads:** 27,469 APB reads compared with the register model.
- **Data FIFO** (`DMA_FIFO_COVER`, bound white-box checks): 0 overflow/underflow; full for 902 cycles (all in `dma_fifo_fill_test`), peak occupancy 64 of 64.
- **Model re-anchors** (D13, logged as `DMA_SB_REANCHOR`): 230.
- **Arbitration:** 362 grants with two or more contenders.
- **Completion paths:**

  | How the completion was seen | Count |
  | --- | --- |
  | `ch_irq` | 2,380 |
  | `dma_irq` | 288 |
  | next descriptor | 139 |
  | STATUS poll | 77 |
  | IRQ_STATUS poll | 32 |

- **Waived symptoms:**

  | Defect | Count |
  | --- | --- |
  | DMA-BUG-001 | 83,044 (about 74,000 from the six 1 MB transfers) |
  | DMA-BUG-002 | 174 |
  | DMA-BUG-003 | 150 (144 from the 24-round coincidence phase of `dma_irq_test`: each zero-length start there adds one extra DONE) |
  | DMA-BUG-006 | 152 |
  | DMA-BUG-007 | 50, all in `dma_fifo_fill_test` (7/10/8 per seed in each configuration): that test holds AWREADY at 1% to fill the FIFO, so AWVALID waits 16 cycles with WVALID low, which is the defect's signature. The memory still raises AWREADY independently of WVALID, so the transfers complete |

  Unwaived mismatches: 0.

| Reproduction (d32, seed 1, without its own waiver) | Signature |
| --- | --- |
| `dma_block_test` | DMA-BUG-001: `AW address 1003098c, expected 10030990 (ch 1): destination pointer not advanced for bursts without a response yet` |
| `dma_partial_tail_test` | DMA-BUG-002: `W strobe on byte 6 of a 6-byte transfer (final partial beat written in full)` |
| `dma_zero_len_test` | DMA-BUG-003: `a second completion (SEEN_CH_IRQ) for one zero-length start: DONE after the configuration error` |
| `dma_reset_glitch_test` | `DMA_SB_MISMATCH` (DMA-BUG-004, asynchronous reset) |
| `dma_large_test` | DMA-BUG-005: `a_fifo_no_overflow: write into a full FIFO (count=64 of 64): the beat is dropped` (89 times), then `ch 1 completed ... after 4008 of 4096 bytes were written and acknowledged` |
| `dma_arb_test` | DMA-BUG-006: `service order: ch 1 began before ch 4; round robin after ch 3 serves in the order 4 5 6 7 0 1 2 3` |
| `dma_aw_w_dep_test` | DMA-BUG-007: `a_w_not_after_awready: AWVALID has waited 16 cycles for AWREADY (AWADDR=10010f0c) with WVALID low`, then `ch 0: no completion within 200000 cycles` |

Assertion antecedents (`DMA_SVA_COVER`, `dma_random_test` seed 1):

| Antecedent | d32 | d64 |
| --- | --- | --- |
| ar_stall | 81 | 80 |
| aw_stall | 149 | 156 |
| w_stall | 908 | 855 |
| wlast | 185 | 184 |
| ar_while_outstanding | 94 | 90 |
| aw_while_outstanding | 225 | 213 |

Resets with bursts in flight are covered by `dma_reset_test`.

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | read data corrupted into the FIFO | smoke | write-stream check |
| M2 | AXI read error not reported | error | CHANNEL_STATUS read vs model |
| M3 | read bursts may cross 4 KB | block | `a_ar_shape` |
| M4 | WLAST on the wrong beat | block | W-beat check (`WLAST=`) |
| M5 | LENGTH_BYTES not saturated | reg | APB read vs model |
| M6 | CHANNEL_STATUS not read-to-clear | smoke | APB read vs model |
| M7 | external sync ignored | sync | completion check ("never completed") |
| M8 | arbiter priority never rotates | arb | service-order check |
| M9 | `ch_irq` ignores IRQ_ENABLE | irq | IRQ path check ("pulsed while IRQ_ENABLE=0") |
| M10 | `dma_irq` ignores IRQ_ENABLE_MASK | irq | IRQ path check ("no masked-in channel") |
| M11 | ERROR with ERR_CODE 0 | error | STATUS check (D5) |
| M12 | START accepted with ENABLE=0 | reg | SYNC_LATCH read vs model (start latched) |
| M13 | STATUS.BUSY never set | irq | BUSY check (D3) |
| M14 | BREADY withheld | smoke | `a_bready_live` |
| M15 | an error clears a DONE not yet read | error | STATUS read vs model (DONE and ERROR expected together) |
| M16 | ERR_CODE nonzero out of reset | reg | STATUS read vs model (ERR_CODE 0 before any error, D5) |

## Progress log

- **2026-12-04: baseline.**
  - 9 tests, 54 regression runs, 7/7 mutants.
  - DMA-BUG-001..005.
  - Coverage per run only.
- **2026-12-05: second iteration.** This addresses the review of the first entry.
  - **Stimulus:**
    - APB: back-to-back transfers, aborted cleanly on reset.
    - AXI memory: back-to-back bursts; early WREADY; errors on any beat with the worst BRESP; drops everything on reset.
    - Same-cycle `ch_sync_i` starts, to create contention.
  - **Scoreboard:**
    - Expected addresses advance from the programmed pointer, not from the observed one.
    - Round-robin service-order model.
    - IRQ path checks (IRQ_ENABLE=0, IRQ_ENABLE_MASK, `dma_irq`).
    - Completion accepted only after all responses.
    - SYNC_LATCH and BUSY compared where the spec makes them certain.
    - Write-queue drain at end of test.
    - Narrower waivers.
  - **Assertions:** WLAST and beat count, one descriptor at a time, R/B IDs, BREADY and W liveness, VALIDs low in reset.
  - **Coverage:** seven covergroups, merged across runs, with temporal, concurrency, reset and interrupt-configuration bins.
  - **New tests:** `dma_irq_test`, `dma_arb_test`, `dma_reset_test`; negative register accesses; error injection on any burst with recovery.
  - **New bug:** DMA-BUG-006.
  - **Mutants:** seven added. A first M11 (completion without the `wr_out_bursts` term) turned out to be equivalent, because completion also waits for the remaining length, which only reaches 0 on the last B. It was replaced by a zero-ERR_CODE mutant.
- **2026-12-06: coverage merge hardened.** On the arbiter, `.dat` files left from an older
  build were merged and overwrote live bins. Here `regress.sh` already deleted old `.dat`
  files; `cov_merge.py` now also sums counts per bin and reports bins that arrive under
  different source keys (key clashes). Re-merging the committed regression gave the same
  bin counts as before and 0 clashes in every configuration (`results/coverage.txt`).
- **2026-12-06: third iteration**, from the round-2 scorecard.
  - **New bug, DMA-BUG-007:** WVALID is withheld until AWREADY (AXI §3.3). Found by reading the write FSM, confirmed with a legal memory that waits for WVALID before AWREADY: the transfer deadlocks. New requirement DMA-REQ-017, assertion `a_w_not_after_awready`, reproduction `dma_aw_w_dep_test`, waiver 007.
  - **Assertions:** W beats are matched to AW bursts in either order (`a_wlast` on matching, `a_w_conserved` at the end); Intent/Failure/Cover comments on every property; usable without UVM (`DMA_SVA_STANDALONE`). Found and fixed on the way: variables declared with an initializer inside the static `always` block were initialized only once, which first hung the W matching loop.
  - **Scoreboard:** under waiver 001 only the misaddressed bursts' bytes are excluded from the destination compare (counted); ERR_CODE must be 0 before a channel's first error; arbitration coverage from the observed service order. The per-byte exclusion is marked once per transfer, so the 1 MB check finishes.
  - **Coverage:** `cg_reg_val` (LENGTH value classes, reserved CTRL bits, STATUS DONE/ERROR combinations, IRQ_STATUS pending counts); length bins split at the FIFO and at 1 MB; error outcome × position matrix with illegal bins; burst type and size with illegal bins.
  - **Stimulus:** `dma_busy_latch_test` (registers rewritten while busy), `dma_max_len_test` (one 1 MB transfer); multi-channel rounds that start all channels with one `ch_sync_i` pulse; error test extended with DONE and ERROR set together and an error revealed by the next descriptor; sync driver merges concurrent pulses; APB driver re-checks reset before PENABLE.
  - **Mutants M15, M16** added.
- **2026-12-06: fourth iteration**, remaining round-2 findings (assertions, coverage, test plan).
  - **White-box FIFO checks** (`dma_fifo_sva.sv`, bound to `dma_fifo` from `tb_top.sv`; RTL unchanged): no write while full, no read while empty, count within depth; covers for full and push+pop. DMA-BUG-005 is now reported at the FIFO, 89 dropped beats matching the 356 missing bytes the scoreboard reports. New `dma_fifo_fill_test` fills the FIFO to its depth (64) with no drop.
  - **Assertion `a_ch_irq_pulse`:** each `ch_irq` bit is a one-cycle pulse (D10), with cover `c_ch_irq`.
  - **Coverage:** `cg_burst` and the new `cg_axi_time` are sampled straight from monitor events with their own outstanding counters (address-handshake gap, read/write overlap, W stall, reads outstanding while writing); `cg_xfer` gains peak bursts in flight × result, and the latency bins are justified. A one-cycle address gap is unreachable on this engine (FSM passes through IDLE) and is an ignore bin with that reason.
  - **Stimulus:** one-word read errors (error with a single burst in flight); unwritten memory now reads a pattern of the full address, so a destination never starts equal to its source.
  - **Scoreboard:** every move of the round-robin reference (D13) is logged (`DMA_SB_REANCHOR`) and counted (`reanchored=`). A first version that failed a re-anchor without a preceding service-order report was wrong (the model's last grant also advances on zero-length and sync-path grants) and was removed before the evidence run.
  - **Test plan:** D14 (packet mode with LENGTH_BYTES = 0), pass criteria for every P2 row, `min_transfers` on the known-bug tests, smoke subset, bin rationale.
  - **Evidence:** 96/96 runs; 9 covergroups at 100% on both widths; 14/15 covers; 7/7 reproductions; 16/16 mutants rerun on the final code.

- **2026-12-08:** carried over from the arbiter and serial entries.
  - `toolchain.md` no longer says the RTL and spec are left out of the entry: they are included unchanged under `ref/`.
  - Scoreboard-alone mutant pass: `make checkers` reruns every mutant with `+dma_sva_silent` (assertion failures counted, not reported; coverage collector left out, since an illegal bin stops the run) and reports `SCOREBOARD-ALONE`: which mutants the scoreboard catches with no assertion help.
  - `make xinit`: random power-up state (testplan, Known gaps).
  - `xinit` first failed `a_reset_idle` on the unmodified RTL: with no falling reset edge at power-up, the asynchronous-reset flops kept their random values until the first clock. `tb_top` now drives the power-on reset 1 → 0 at 1 ps (testplan, Known gaps).

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `multi-channel-dma-controller`, id `33516d8d-86ce-42d6-8b9a-4db3e741eb87`, difficulty Expert |
| Archive | `multi-channel-dma-controller.zip` (the zip itself is not included; its `spec/` and `rtl/` files are, see below) |
| SHA-256 | `c51170413166f511b59e4f03afa0b0bb8e1edfca814bee7880c134f12aee107f` |
| Extraction | checked byte-identical with per-file SHA-256 |
| Spec | `dma_v2_mas.pdf` (15 pp incl. v1.3 AXI-ID addendum, read), `dma_v2_register.xml` (read), `AMBAaxi.pdf` (ARM IHI 0022B AXI **v1.0**), `IHI0024D_amba_apb_protocol_spec.pdf` |
| RTL | `dma.sv`, `dma_apb_regs.sv`, `dma_axi_mm_engine.sv`, `dma_channel.sv`, `dma_desc_queue.sv`, `dma_fifo.sv`, `dma_rr_arbiter.sv`, `apb_if.sv`, `axi4_if.sv`, `rtl.vf` |
| Top | `dma` (N_CH=8, AXI_ADDR_W=32, AXI_DATA_W=32), with `AXI4_if.MASTER` and `APB_if.SLAVE` interfaces |
| Known bugs (site) | 7 |

License: the archive has no license file. The MAS is marked "Internal Use Only" (it goes
back only to MooresLab with the entry) and the ARM PDFs carry proprietary notices.

Included in the entry, unchanged, under `ref/`: the MooresLab files of the sample (specification, register description where supplied, and RTL with its filelist), so every section citation and every RTL line in `bugs.md` can be checked against the source. They are returned only to MooresLab, which published them; entries are not visible to other entrants. The ARM protocol specifications (`spec/AMBAaxi.pdf` and `spec/IHI0024D_amba_apb_protocol_spec.pdf`) are not included: they carry ARM's proprietary notices, and the plan cites the MAS restatement of each rule it uses.

## Spec ambiguities

All are recorded with their decisions in `testplan.md` (D1–D14). The main ones:
- The MAS leaves register bit layouts "implementation-defined" (§11.2). Only the IP-XACT XML gives bit fields, a 0x100 channel stride, and a global block at 0xF00.
- DONE/ERROR are "sticky" in the MAS (§8.1), but read-to-clear in the XML.
- START appears twice: CHANNEL_CONTROL bit 4, and SYNC_LATCH bit 0 write-one (XML only).
- ERR_CODE values are not enumerated.
- MAX_BURST_BEATS has no value in the MAS.
- `dma_irq` is a pulse per completion, not a level (D10).
- The supplied AXI PDF is v1.0 (2004), while the MAS references AXI4.
- **2026-12-07: scoreboard and reporting fixes.**
  - Scoreboard: a W beat that arrives before its AW (legal, AXI A3.3) is held and checked when the AW arrives, instead of failing; any beat never matched by an AW is an error at the end of the test. On this RTL W never precedes AW (DMA-BUG-007), so this matters once that defect is fixed.
  - `make regress` ends with `WAIVED_TOTAL`, the per-defect sum of every `waived0NN=` counter (scoreboard and assertions, waiver 007 included) over the regression.
  - `dma_error_test` requires all 44 transfers its stimulus starts (was 32).
  - Counts corrected: 16 regression tests; decisions D1–D14.
  - Evidence headers name the simulator again; stale arbiter references removed from the Makefile and `run_test.sh`.
  - Test plan, known gaps: AxLOCK/AxCACHE/AxPROT/AxQOS are not applicable (the DMA's AXI interface has none of them).
  - New `dma_fairness_test` (DMA-REQ-004, long run): all 8 channels re-request through `ch_sync_i` as soon as they complete, 12 transfers each; every request must see at most N_CH − 1 = 7 other completions before its own (2 × (N_CH − 1) is starvation). Locally (d32, seeds 1 and 7, with and without waiver 006): 96 requests, `max_others=7`, `over_rr=0`. It does not expose DMA-BUG-006: with every channel always pending, both pointer rules serve the same order (`dma_arb_test` shows the bug).
  - `cg_irq`: the coincident case (dma_irq from one channel and a masked-out ch_irq from another in the same cycle) is now a real bin, hit by a directed phase of `dma_irq_test`. The single engine finishes one transfer at a time, so the second completion is a zero-length start, which is reported as an error when it is accepted (§6.1). Its `ch_sync_i` pulse is swept over 4–15 cycles after the other channel's last W beat, with the responder's timing fixed for the phase. Locally (d32, seeds 1, 3, 7, 11, 1234): 2 coincident cycles per run, `cg_irq` 100%, no errors. The test fails if it never lands (`DMA_SB_NOCHECK`). Each zero-length start also produces DMA-BUG-003's extra DONE, counted under that waiver.
  - Scoreboard fix found by this phase: the "one extra DONE per zero-length start" allowance (DMA-BUG-003 waiver) was only re-armed by reset, so a second zero-length start on the same channel reported its extra DONE as a mismatch. It is now re-armed at every completion. `dma_zero_len_test` without the waiver still fails as before.
  - `make regress` totals line fixed (`sort` without `-t`, which failed on the CI runner).
  - Evidence headers: `evidence.sh` ignores file-mode bits when it reports whether the source matched the commit. The CI step `chmod +x scripts/*.sh` had made every CI result say "plus uncommitted changes", although the files were exactly the commit.
