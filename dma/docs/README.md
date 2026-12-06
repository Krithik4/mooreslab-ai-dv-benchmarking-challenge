# Multi-Channel DMA Controller

Status (2026-12-05): second iteration complete at DATA_W = 32 and 64. Six RTL defects
are reproduced (`bugs.md`), including DMA-BUG-006, found in this iteration.

Documents:
- `testplan.md`: requirements DMA-REQ-001..016 with their checks, coverage and tests;
  the coverage plan and goals; decisions D1–D13.
- `bugs.md`: DMA-BUG-001..006, and items checked but not reported.
- `toolchain.md`: setup, tool versions, and the Verilator rules this environment follows.

## How to run

All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=dma_random_test SEED=7 [CFG=d32\|d64] [WAIVERS=...]` | one test; log in `build/<cfg>/<test>_s<seed>.log` |
| `make regress [CFGS="d32 d64"] [SEEDS="1 7 42"]` | 13 tests × 2 configurations × 3 seeds; nonzero exit on any failure |
| `make cov-summary` | merges the functional and assertion coverage of the last regression, per configuration, and lists every hole |
| `make known-bug` | each DMA-BUG reproduction must fail with its own signature |
| `make checkers` | 14 RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug and checkers in that order and writes their output to `docs/results/` (below) |

A run passes only if the exit code is 0 and the log contains "TEST PASSED".

`WAIVERS` defaults to `+waive_DMA_BUG_001 +waive_DMA_BUG_002 +waive_DMA_BUG_003 +waive_DMA_BUG_006`
(testplan D9). Each waiver matches only the exact symptom of its defect and turns it into
a counted warning (`waived00n=` in the summary line). Any other failure of the same check
stays an error. Regression transfers stay within the 64-beat data FIFO because longer
ones lose data (DMA-BUG-005); `dma_large_test` covers that case.

## Results (2026-12-05)

All results come from one `make evidence` run on the final code (JOBS=4). Its captured
output is in `docs/results/`, and every number below can be checked there:

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one PASS line per config × test × seed with the scoreboard summary |
| `results/runs.txt` | from each of the 78 regression logs: scoreboard summary (including completion paths and waived counts), coverage line, `DMA_SVA_COVER` counters, final UVM error/warning counts |
| `results/coverage.txt` | `make cov-summary`: coverage merged per configuration, holes, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: the six reproductions and their first errors |
| `results/checkers.txt` | `make checkers`: each mutant and the error that caught it |

| Check | Command | Result |
| --- | --- | --- |
| Regression | `make regress` (13 tests × d32/d64 × seeds 1, 7, 42, waivers on) | **78 runs, 0 failed** |
| Functional coverage | `make cov-summary` | **100% of the bins of all 7 covergroups in both configurations**; 4 illegal bins defined, 0 hit |
| Assertion covers | `make cov-summary` | **10/10 hit** in both configurations |
| Known defects | `make known-bug` | all 6 reproductions fail with the expected signature (below) |
| Checker efficacy | `make checkers` | **14/14 mutants detected by the intended checker** |

Checked over the 78 regression runs:
- **Transfers:** 1,934 transfers checked end to end (1,820 DONE, 114 ERROR), out of 2,116 started; the other 182 were dropped by a reset.
- **Register reads:** 26,248 APB reads compared with the register model.
- **Arbitration:** 250 grants with two or more contenders.
- **Completion paths:**

  | How the completion was seen | Count |
  | --- | --- |
  | `ch_irq` | 1,538 |
  | `dma_irq` | 158 |
  | next descriptor | 138 |
  | STATUS poll | 58 |
  | IRQ_STATUS poll | 42 |

- **Waived symptoms:**

  | Defect | Count |
  | --- | --- |
  | DMA-BUG-001 | 7,833 |
  | DMA-BUG-002 | 174 |
  | DMA-BUG-003 | 6 |
  | DMA-BUG-006 | 110 |

  Unwaived mismatches: 0.

| Reproduction (d32, seed 1, without its own waiver) | Signature |
| --- | --- |
| `dma_block_test` | DMA-BUG-001: `AW address 1003098c, expected 10030990 (ch 1): destination pointer not advanced for bursts without a response yet` |
| `dma_partial_tail_test` | DMA-BUG-002: `W strobe on byte 6 of a 6-byte transfer (final partial beat written in full)` |
| `dma_zero_len_test` | DMA-BUG-003: `a second completion (SEEN_CH_IRQ) for one zero-length start: DONE after the configuration error` |
| `dma_reset_glitch_test` | `DMA_SB_MISMATCH` (DMA-BUG-004, asynchronous reset) |
| `dma_large_test` | DMA-BUG-005: `completed ... after 4008 of 4096 bytes were written and acknowledged` |
| `dma_arb_test` | DMA-BUG-006: `service order: ch 1 began before ch 4; round robin after ch 3 serves in the order 4 5 6 7 0 1 2 3` |

Assertion antecedents (`DMA_SVA_COVER`, `dma_random_test` seed 1):

| Antecedent | d32 | d64 |
| --- | --- | --- |
| ar_stall | 60 | 58 |
| aw_stall | 137 | 132 |
| w_stall | 898 | 857 |
| wlast | 188 | 193 |
| ar_while_outstanding | 84 | 76 |
| aw_while_outstanding | 212 | 214 |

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

## Supplied inputs (expected in `../ref/`, not included)

| Item | Value |
| --- | --- |
| Sample | `multi-channel-dma-controller`, id `33516d8d-86ce-42d6-8b9a-4db3e741eb87`, difficulty Expert |
| Archive | `multi-channel-dma-controller.zip` (not included in this package) |
| SHA-256 | `c51170413166f511b59e4f03afa0b0bb8e1edfca814bee7880c134f12aee107f` |
| Extraction | checked byte-identical with per-file SHA-256 |
| Spec | `dma_v2_mas.pdf` (15 pp incl. v1.3 AXI-ID addendum, read), `dma_v2_register.xml` (read), `AMBAaxi.pdf` (ARM IHI 0022B AXI **v1.0**), `IHI0024D_amba_apb_protocol_spec.pdf` |
| RTL | `dma.sv`, `dma_apb_regs.sv`, `dma_axi_mm_engine.sv`, `dma_channel.sv`, `dma_desc_queue.sv`, `dma_fifo.sv`, `dma_rr_arbiter.sv`, `apb_if.sv`, `axi4_if.sv`, `rtl.vf` |
| Top | `dma` (N_CH=8, AXI_ADDR_W=32, AXI_DATA_W=32), with `AXI4_if.MASTER` and `APB_if.SLAVE` interfaces |
| Known bugs (site) | 7 |

License: the archive has no license file. The MAS is marked "Internal Use Only" and the
ARM PDFs carry proprietary notices. Don't redistribute them.

## Spec ambiguities

All are recorded with their decisions in `testplan.md` (D1–D13). The main ones:
- The MAS leaves register bit layouts "implementation-defined" (§11.2). Only the IP-XACT XML gives bit fields, a 0x100 channel stride, and a global block at 0xF00.
- DONE/ERROR are "sticky" in the MAS (§8.1), but read-to-clear in the XML.
- START appears twice: CHANNEL_CONTROL bit 4, and SYNC_LATCH bit 0 write-one (XML only).
- ERR_CODE values are not enumerated.
- MAX_BURST_BEATS has no value in the MAS.
- `dma_irq` is a pulse per completion, not a level (D10).
- The supplied AXI PDF is v1.0 (2004), while the MAS references AXI4.
