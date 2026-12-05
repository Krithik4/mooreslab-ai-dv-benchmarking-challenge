# Multi-Channel DMA Controller

Status (2026-12-04): baseline environment complete at DATA_W = 32 and 64. Five RTL
defects are reproduced (`bugs.md`). Not yet packaged or submitted.

Documents: `testplan.md` (requirements DMA-REQ-001..014, checks, coverage,
decisions D1–D9) and `bugs.md` (DMA-BUG-001..005, plus items checked and not reported).

## How to run

Prerequisites, toolchain and known Verilator limitations are the same as for the
arbiter (see `../../arbiter/docs/README.md`). All commands run from `dma/tb`.

| Command | What it does |
| --- | --- |
| `make run TEST=dma_random_test SEED=7 [CFG=d32\|d64] [WAIVERS=...]` | one test; log in `build/<cfg>/<test>_s<seed>.log` |
| `make regress [CFGS="d32 d64"] [SEEDS="1 7 42"]` | 9 tests × 2 configurations × 3 seeds; nonzero exit on any failure |
| `make known-bug` | each DMA-BUG reproduction must fail with its own signature |
| `make checkers` | 7 RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker |

A run passes only if the exit code is 0 and the log contains "TEST PASSED".
`WAIVERS` defaults to `+waive_DMA_BUG_001` (testplan D-table): it turns the
DMA-BUG-001 address and destination-memory checks into counted warnings
(`waived=` in the summary line) so the other checks stay active. The data that
was written is still checked, in order, against the source (write-stream check).
Regression transfers are at most 256 bytes because longer ones lose data
(DMA-BUG-005); `dma_large_test` covers that case.

## Results (2026-12-04)

All runs were made from the same code, in one batch (874 s).

| Check | Command | Result |
| --- | --- | --- |
| Regression | `make regress` (9 tests × d32/d64 × seeds 1, 7, 42, waiver on) | **54 runs, 0 failed** |
| Checker efficacy | `make checkers` | **7/7 mutants detected by the intended checker** |
| Known defects | `make known-bug` | all 5 reproductions fail with the expected signature (below) |

| Reproduction (no waiver, d32, seed 1) | Signature |
| --- | --- |
| `dma_block_test` | DMA-BUG-001 (AW address not advanced for an outstanding burst) |
| `dma_partial_tail_test` | DMA-BUG-002 (strobe count exceeds the transfer length) |
| `dma_zero_len_test` | DMA-BUG-003 (completion after the zero-length error) |
| `dma_reset_glitch_test` | `DMA_SB_MISMATCH` (DMA-BUG-004, asynchronous reset) |
| `dma_large_test` | "read beats requested" (DMA-BUG-005, data lost past the FIFO) |

Coverage per run (instance coverage; this tool does not merge runs), d32:
- **`cg_reg`:** 80.8% in `dma_reg_test`.
- **`cg_burst`:** 94.1–100% in `dma_block_test`.
- **`cg_end`:** 90.9% in `dma_error_test`, which also has error=4, done=4.
- **`cg_start`:** 61.0% in `dma_block_test`, and 56–59% in the random, multi-channel and sync tests.

Uncovered `cg_start` bins are mostly lengths above 256 B, which are excluded from
regression by DMA-BUG-005.

Assertion antecedents (`DMA_SVA_COVER`, `dma_random_test` d32 seed 1): ar_stall=35,
aw_stall=55, w_stall=223, ar_while_outstanding=12, aw_while_outstanding=121.

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | read data corrupted into the FIFO | smoke | write-stream check (`DMA_SB_MISMATCH`) |
| M2 | AXI read error not reported | error | CHANNEL_STATUS read vs model |
| M3 | read bursts may cross 4 KB | block (directed page-end starts) | `a_ar_shape` |
| M4 | WLAST on the wrong beat | block | W-beat check (`WLAST=`) |
| M5 | LENGTH_BYTES not saturated | reg | APB read vs model |
| M6 | CHANNEL_STATUS not read-to-clear | smoke | APB read vs model |
| M7 | external sync ignored | sync | completion timeout ("never completed") |

The first `make checkers` run in this batch missed M2 and M3. M2 was caught only by the
register read, not by the intended completion check. That check had compared the
monitor's DONE/ERROR decode with itself, so it was removed; the outcome is now checked
through the CHANNEL_STATUS read against the model. M3 missed because random offsets
rarely reached a page end, so `dma_block_test` now adds directed transfers that start
3–5 words before a 4 KB boundary. Both changes are in this batch's results.

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `multi-channel-dma-controller`, id `33516d8d-86ce-42d6-8b9a-4db3e741eb87`, difficulty Expert |
| Archive | `multi-channel-dma-controller.zip` (kept locally in `ref/` and ignored by Git) |
| SHA-256 | `c51170413166f511b59e4f03afa0b0bb8e1edfca814bee7880c134f12aee107f` |
| Obtained | 2026-12-04 through the user's account. Extraction checked byte-identical with per-file SHA-256 |
| Spec | `dma_v2_mas.pdf` (15 pp incl. v1.3 AXI-ID addendum, read), `dma_v2_register.xml` (read), `AMBAaxi.pdf` (ARM IHI 0022B AXI **v1.0**), `IHI0024D_amba_apb_protocol_spec.pdf` |
| RTL | `dma.sv`, `dma_apb_regs.sv`, `dma_axi_mm_engine.sv`, `dma_channel.sv`, `dma_desc_queue.sv`, `dma_fifo.sv`, `dma_rr_arbiter.sv`, `apb_if.sv`, `axi4_if.sv`, `rtl.vf` |
| Top | `dma` (N_CH=8, AXI_ADDR_W=32, AXI_DATA_W=32), with `AXI4_if.MASTER` and `APB_if.SLAVE` interfaces |
| Known bugs (site) | 7 |

License: the archive has no license file. The MAS is marked "Internal Use Only" and the
ARM PDFs carry proprietary notices. Don't redistribute them.

The ARM protocol PDFs are not yet read in full.

## Spec ambiguities noted on first read

- The MAS is "abstracted from RTL" (§1, revision history) and leaves register bit
  layouts "implementation-defined" (§11.2). Only the IP-XACT XML gives bit fields,
  a 0x100 channel stride, and a global block at 0xF00.
- Status semantics conflict. The MAS (§8.1, site text) says DONE/ERROR are "sticky".
  The XML says CHANNEL_STATUS DONE/ERROR are read-to-clear, and IRQ_STATUS reads clear
  "back to the current live IRQ state".
- START appears twice: CHANNEL_CONTROL bit 4 and SYNC_LATCH bit 0 write-one (XML only).
- LENGTH_BYTES saturates above 1,048,576 (XML only). The MAS calls the block cap
  "implementation-defined". Packet-mode semantics are only "packet-aligned operation
  based on the AXI data bus granularity" (§6.1).
- Error codes: ERR_CODE is 8 bits, but its values aren't enumerated. Zero length
  is the only named configuration error.
- The base MAS references AXI4 and the addendum adds IDs, but the supplied AXI PDF
  is v1.0 (2004).
- The addendum says one descriptor executes at a time and all outstanding
  transactions share one ID.
