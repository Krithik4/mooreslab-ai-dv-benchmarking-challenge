# Multi-Channel DMA Controller: test plan

**Sources:**
- `ref/spec/dma_v2_mas.pdf`: DMA-MAS-001 v1.2 plus the v1.3 AXI-ID addendum. Sections are cited as §n.
- `ref/spec/dma_v2_register.xml`: register layout and access types ("XML").
- The AXI handshake and channel-dependency rules (`ref/spec/AMBAaxi.pdf`, cited as AXI §n) and APB3.

**DUT:** `ref/rtl/dma.sv` and its submodules. The top is `dma` with N_CH = 8.

**Environment:** `tb/`, SystemVerilog UVM on Verilator 5.053 (`toolchain.md`).

| File | Role |
| --- | --- |
| `tb/src/dma_tap_if.sv`, `dma_ctl_if.sv` | Passive tap with a `#1step` clocking block; reset and `ch_sync_i` control |
| `tb/src/dma_agents.svh` | **APB requester:** back-to-back or IDLE-separated transfers; aborts a transfer cleanly on reset. **AXI4 memory completer:** multiple outstanding bursts served back to back; READY/R-gap/B-delay knobs; optional WREADY before AW; optional AWREADY only after WVALID is seen (`aw_waits_for_w`, a legal AXI §3.3 subordinate); per-beat SLVERR/DECERR regions with BRESP = worst beat. Discards everything and drops VALID on reset. **Sync driver:** a per-cycle scheduler drives the OR of all pulse requests for the next cycle, so concurrent callers merge and one caller can pulse in consecutive cycles |
| `tb/src/dma_monitor.svh` | Passive monitor: every APB/AXI handshake, side-band pulse and cycle becomes an event, in a fixed order within a cycle; VALID-to-READY wait counts |
| `tb/src/dma_scoreboard.svh` | Register model, round-robin arbitration model, per-transfer model (bursts, strobes, write stream, destination memory, completion, DONE/ERROR, IRQ outputs) |
| `tb/src/dma_sva.sv` | AXI4 manager-side protocol, burst shape, WLAST/beat count (W may come before, with or after its AW), W-before-AWREADY dependency, single descriptor, `ch_irq` one-cycle pulse, liveness and reset-idle assertions. Each property has an Intent/Failure/Cover comment. Failures are UVM errors; `+define+DMA_SVA_STANDALONE` makes them plain `$error` for use without UVM |
| `tb/src/dma_fifo_sva.sv` | White-box checks bound (`bind dma_fifo`, in `tb_top.sv`; the RTL is not edited) to the engine's data FIFO: no write while full (a dropped beat), no read while empty, count within the depth; covers for the FIFO full and a same-cycle push and pop; counters on the `DMA_FIFO_COVER` line |
| `tb/src/dma_coverage.svh` | 9 covergroups (below). `cg_burst` and `cg_axi_time` are sampled directly from the monitor's events (`mon_imp`); the others when the scoreboard has attributed an event to a transfer or register |
| `tb/src/dma_seqs_tests.svh` | Register-programming sequences and 21 tests (17 in the regression, 7 known-bug reproductions; `dma_block_test`, `dma_zero_len_test` and `dma_arb_test` are in both) |

## Requirements and traceability

| ID | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| DMA-REQ-001 | Programming: SRC, DST, LEN, then CTRL (enable, mode, IRQ, sync) with START write-one | §11.2, §11.4, XML | SB start capture | `cg_xfer.cp_how`, `cg_reg` | all |
| DMA-REQ-002 | A start latches length, source and destination; rewriting them while the transfer runs does not change it. Block mode uses LENGTH_BYTES; packet mode moves one bus word | §6.1, §7.1, XML | SB (`start`, write stream, burst addresses) | `cp_mode`, `cp_len`, `x_how_mode` | block, packet, busy_latch, max_len, random |
| DMA-REQ-003 | External start on `ch_sync_i` only with SYNC_ENABLE. SYNC_LATCH bit 0 write-one also starts. SYNC_LATCH reads 1 while an external start waits for its grant, 0 when none is latched | §5.3, §11.2, XML | SB (start model, SYNC_LATCH read rule D4) | `cp_how` (`ext`, `sync_reg`) | sync, arb, random |
| DMA-REQ-004 | Round-robin arbitration: among pending channels, the first after the last granted one is served next ("rotation on accept"); every started channel completes | §6.3, §12.2, §14 | SB service-order check (first AR of each descriptor against the model's grant order); end-of-test drain | `cg_arb` (contenders, wrap), `cp_ch` | arb (**fails: DMA-BUG-006**), random, multi_channel, fairness (long run, bounded wait) |
| DMA-REQ-005 | One descriptor executes at a time; bursts carry ID = channel | addendum §23.3, §26 | `a_one_descriptor_rd/wr`; SB (every burst, R and B must belong to the executing descriptor) | `cg_burst.cp_outst`, `cg_axi_time` (address gap, read/write overlap) | all |
| DMA-REQ-006 | INCR bursts of full bus width, at most MAX_BURST_BEATS beats, never crossing 4 KB | §5.1, §6.4, §15, §17.2 | `a_ar_shape`, `a_aw_shape`; SB | `cg_burst` (`max`, `ends_at_page`; illegal `over_max`, `crosses_page`) | block (directed starts 3–5 words before a page end), random |
| DMA-REQ-007 | AXI handshakes: VALID held and payload stable until READY; WLAST exactly on the last beat; no W beat beyond the announced bursts; B only after its burst's W beats; BREADY when able; owed W beats not stalled | AXI4 rules, §5.1, addendum §24.1 | `a_ar_hold`, `a_aw_hold`, `a_w_hold`, `a_wlast`, `a_w_conserved`, `a_bready_live`, `a_w_live`; SB (WLAST, B after W) | `cg_burst.cp_wait`, `c_*` covers | stress, random |
| DMA-REQ-008 | The destination receives exactly the source bytes: consecutive burst addresses from the expected address, strobes only on the transfer's bytes, stream equals source, destination memory equals source. Completion only after all bytes are written and acknowledged | §6.4, §7.1, §7.2, addendum §24.2 | SB (address sequence, window, strobes, stream, memory, completion timing) | `cp_tail`, `cp_cross4k`, `cp_latency`, `cg_axi_time` (W stall, reads outstanding while writing), `c_fifo_full` | all; fifo_fill (FIFO at its depth, `a_fifo_no_overflow`) (**fails: DMA-BUG-001, -002, -005**) |
| DMA-REQ-009 | An AXI SLVERR/DECERR on R or B ends the transfer with ERROR and a nonzero code, after in-flight bursts drain; the channel is usable afterwards | §8.3, §11.2, XML | SB (ERROR prediction, STATUS read, nothing outstanding at completion), recovery transfer | `cp_outcome`, `cp_errpos` (first or later burst × read or write), `x_res_outst` (error with 1, 2–3, ≥ 4 bursts in flight) | error, random |
| DMA-REQ-010 | Register reset values, read-back, LENGTH saturation at 1 MB (and a 1 MB transfer completes), reserved bits and locations read 0 | §10, §11, XML | SB (every APB read; write stream of the 1 MB transfer) | `cg_reg`, `cg_reg_val` (`cp_len_val`, `cp_ctrl_rsvd`), `cp_len.max_1mb` | reg, reset, max_len |
| DMA-REQ-011 | CHANNEL_STATUS: BUSY while the transfer executes, 0 when idle; DONE and ERROR each set by a completion and cleared only by a STATUS read (both can be set); ERR_CODE 0 until the channel's first error (D5). IRQ_STATUS pending bits read-to-clear | §8.1, XML | SB (BUSY rule D3, read-to-clear, ERR_CODE rule) | `cg_reg` (`status`, `irq_status`), `cg_reg_val` (`cp_status` incl. `done_and_error`, `cp_irq_pend`) | all (double STATUS reads, polling); error (DONE then ERROR without a read) |
| DMA-REQ-012 | `ch_irq[c]` pulses at completion if and only if IRQ_ENABLE[c]; the pulse lasts one cycle | §6.1, §8.1, §11.2 | SB (every pulse, every completion); `a_ch_irq_pulse` | `cp_path`, `cp_irq_cfg`, `cg_irq` | irq, random |
| DMA-REQ-013 | Zero length is a configuration error: ERROR, no bursts, no DONE | §6.1 | SB | `cp_outcome.zero_len` | zero_len (**fails: DMA-BUG-003**) |
| DMA-REQ-014 | Active-low synchronous reset: registers and queues return to defaults; VALID outputs low in reset; the DMA works again after reset | §5.3, §10, AXI4 | SB (model reset, read-back, recovery transfers); `a_reset_idle` | `cg_reset` (idle, queued, between bursts, reading, writing) | reset, reset_glitch (**fails: DMA-BUG-004**) |
| DMA-REQ-015 | `dma_irq` = OR over channels completing in that cycle of IRQ_ENABLE_MASK (D10) | §8.1, §11.3, §16, XML | SB (every pulse, every completion) | `cg_irq`, `cp_path.dma_irq` | irq, random |
| DMA-REQ-016 | Illegal accesses have no effect: writes to read-only (CHANNEL_STATUS, IRQ_STATUS) and reserved locations, reserved CTRL bits, windows beyond the channels; START (CTRL or SYNC_LATCH) with ENABLE=0 starts nothing | §11, XML, §7.1 ("enabled + start condition") | SB (read-back; any AXI activity without a granted transfer fails) | `cg_reg.x_reg_dir`, `cg_start_req.x_en_how` | reg |
| DMA-REQ-017 | Write channel dependency: the DMA must not wait for AWREADY before asserting WVALID (a subordinate may hold AWREADY until it sees WVALID) | AXI §3.3, §5.1 | `a_w_not_after_awready` (AWVALID waiting 16 cycles with WVALID low); SB completion | `c_aw_wait_no_w`, `c_w_before_aw` | aw_w_dep (**fails: DMA-BUG-007**) |

**Model independence:**
- The model uses the register model, the specification rules above and the observed boundary signals only. No DUT internal signal is read.
- Every completed transfer is checked two ways: the write stream against the source snapshot, and the destination memory against the source.
- Completion is accepted from whatever reveals it (ch_irq, dma_irq, STATUS, IRQ_STATUS, next descriptor). In every case the transfer's bus activity must be finished.

## Test list

**Columns:**
- **Type:** D = directed, R = constrained random, N = negative.
- **Priority:** P1 = must pass for sign-off.
- **Pass:** exit code 0, "TEST PASSED", at least the minimum completed transfers, and nothing left outstanding.
- **Waivers:** regression tests run with `+waive_DMA_BUG_001 +waive_DMA_BUG_002 +waive_DMA_BUG_003 +waive_DMA_BUG_006 +waive_DMA_BUG_007` (D9).

| Test | Type | Pri | REQs | Steps | Pass criterion |
| --- | --- | --- | --- | --- | --- |
| `dma_smoke_test` | D | P1 | 001, 002, 008, 011, 012 | 3 block transfers on channels 0–2, STATUS read twice, IRQ_STATUS | 3 transfers |
| `dma_reg_test` | D/N | P1 | 010, 011, 016 | Reset values; read-back; saturation (1 MB−1, 1 MB, 1 MB+1, all ones); reserved locations; writes to STATUS, IRQ_STATUS, reserved offsets, reserved CTRL bits and windows 8–14; START with ENABLE=0 through CTRL and SYNC_LATCH; full read-back | 0 mismatches, no AXI activity |
| `dma_block_test` | D | P1 | 002, 006, 008 | 16 block lengths from 1 beat to 64 beats; 8 transfers starting 3–5 words before a 4 KB page end | 24 transfers |
| `dma_packet_test` | D | P1 | 002 | Packet mode with LENGTH_BYTES = 100, 0, 7, 4096, 1, 3, 12, 64 | 8 transfers, one bus word each |
| `dma_multi_channel_test` | R | P1 | 004, 005 | 6 rounds of 2–8 channels; even rounds start them back to back through CTRL, odd rounds arm them with SYNC_ENABLE and start them all with one `ch_sync_i` pulse | ≥ 6 transfers |
| `dma_sync_test` | D | P1 | 003 | Per channel: pulse with SYNC_ENABLE=0 (no start), pulse with SYNC_ENABLE=1, SYNC_LATCH write-one; SYNC_LATCH reads | 16 transfers |
| `dma_error_test` | D | P1 | 009, 011 | 16 errors: read/write × SLVERR/DECERR × first/later burst; each followed by a good transfer on the same channel; 30% polled. Then on channels 1 and 6: a good transfer and a failing one, both awaited by interrupt, then one STATUS read (DONE and ERROR both set). Then on channels 2 and 5: a one-word transfer whose only read beat fails (an error with one burst in flight). Then on channels 0, 3, 6: a DECERR transfer with IRQ_ENABLE=0 and mask 0, revealed by the next descriptor | 44 transfers; STATUS = DONE\|ERROR after the pair |
| `dma_irq_test` | D/R | P1 | 011, 012, 015 | All IRQ_ENABLE × mask combinations per channel (polled through STATUS or IRQ_STATUS when IRQ_ENABLE=0); completion revealed only by the next descriptor; 6 rounds of random masks and IRQ_ENABLE. Then a coincidence phase: ch 1 (IRQ_ENABLE=0, masked in) runs 4 beats with fixed responder timing while ch 2 (IRQ_ENABLE=1, masked out) gets a zero-length `ch_sync_i` start swept over 4–15 cycles after ch 1's last W beat (24 rounds), so the zero-length configuration error (§6.1) and ch 1's completion fall in the same cycle | 48 + 48 transfers; every completion path seen; `DMA_COINCIDE cycles=` > 0 (2 per run locally) |
| `dma_arb_test` | D | P1 | 003, 004 | 12 rounds: a reference channel runs alone, then 2–8 channels start in one cycle through `ch_sync_i` | 36 transfers in round-robin order (**fails without its waiver: DMA-BUG-006**) |
| `dma_fairness_test` | R | P1 | 004 | All 8 channels re-request through `ch_sync_i` as soon as their previous transfer completes, 12 transfers each (4–8 words), so every channel contends for the whole run | 96 transfers; for every request at most N_CH − 1 = 7 other completions between its sync pulse and its own completion (round robin with rotation on accept); over 2 × (N_CH − 1) = 14 is starvation, always an error; between the bounds an error, or a counted `DMA_WAIVED_BUG_006` warning under the waiver (`DMA_FAIR` line: `max_others=`, `over_rr=`) |
| `dma_reset_test` | D | P1 | 010, 014 | 10 resets: 0–3, 5–40 and 40–400 cycles after channels start, or during APB reads; read-back after each; then a transfer on every channel | 8 transfers after the resets |
| `dma_stress_test` | R | P1 | 007, 008 | 5 rounds; READY 40%, R gaps 50%, B delay ≤ 12, WREADY before AW | ≥ 5 transfers |
| `dma_random_test` | R | P1 | 001–004, 008, 009, 012, 015 | 8 rounds: random mode, any byte length within the FIFO, start method (CTRL, SYNC_LATCH, `ch_sync_i`), IRQ_ENABLE, mask, error on a random beat, memory timing | all started transfers complete |
| `dma_busy_latch_test` | D | P1 | 002 | Channels 0, 3, 6: a 48-beat transfer; while it runs, SRC, DST, LEN and CTRL (no START) are rewritten and STATUS read; after it completes, a START runs the new values | 6 transfers, each at its own latched addresses and length |
| `dma_max_len_test` | D | P1 | 002, 010 | Channel 2, LENGTH_BYTES written as all ones (reads back 1 MB), one 1 MB block transfer; memory without back-pressure (DMA-BUG-005 needs a stalled write side) | 1 transfer, all 1,048,576 bytes in the write stream |
| `dma_fifo_fill_test` | D | P1 | 008 | Two 64-beat transfers (the FIFO depth) with reads at full speed and AWREADY granted 1% of cycles, so the FIFO fills before the write side drains it | 2 transfers, every byte written; `c_fifo_full` hit; `a_fifo_no_overflow` silent |
| `dma_zero_len_test` | D/N | P1 | 013 | Zero-length block transfer, then a normal one (in the regression under waiver 003) | 2 transfers; ERROR for the zero-length start; **fails without its waiver: DMA-BUG-003** |
| `dma_partial_tail_test` | D | P2 | 008 | Lengths 6, 13, 66 | 3 transfers, strobes only on the transfer's bytes; **fails: DMA-BUG-002** |
| `dma_reset_glitch_test` | D | P2 | 014 | Reset pulse between two edges; read-back | every register reads its reset value; **fails: DMA-BUG-004** |
| `dma_large_test` | D | P2 | 008 | 1000, 4096, 5000, 8256 bytes | 4 transfers, all bytes written; no FIFO overflow; **fails: DMA-BUG-005** (`a_fifo_no_overflow` at the FIFO, then the scoreboard's completion check) |
| `dma_aw_w_dep_test` | D | P2 | 017 | Memory holds AWREADY until it sees WVALID, otherwise ideal; one 4-beat transfer | 1 transfer; **fails: DMA-BUG-007** (`a_w_not_after_awready`, then no completion) |

`make known-bug` runs the seven reproductions (each with the other bugs' waivers):
- `dma_block_test` without waiver 001;
- `dma_partial_tail_test` without waiver 002;
- `dma_zero_len_test` without waiver 003;
- `dma_reset_glitch_test`;
- `dma_large_test`;
- `dma_arb_test` without waiver 006;
- `dma_aw_w_dep_test` without waiver 007.

## Functional coverage plan

All covergroups are sampled at observed events. Bins are edges the specification or the engine parameters give (MAX_BURST_BEATS = 16, the 64-beat FIFO, OUTS_MAX = 4 bursts, the 4 KB page, 1 MB), or, for timing, short/medium/long classes that separate back-pressure from none. Closure goal: 100% of the bins of every covergroup over the merged d32 regression (`make cov-summary`), with no illegal bin hit. d64 runs the same tests; its goal is the same. Every cover property is to be hit except `c_w_before_aw`, which this RTL cannot reach (DMA-BUG-007: it never sends W before its AW).

| Covergroup | Sampled at | Coverpoints and crosses | Illegal bins |
| --- | --- | --- | --- |
| `cg_xfer` | each completion | channel; start method (ctrl, sync_reg, ext); mode; length class (one beat, one burst, 2–4 bursts up to the 64-beat FIFO, beyond the FIFO, exactly 1 MB); page crossing; partial last word; outcome (done, R/B × SLVERR/DECERR, zero length); first-error position (read/write × first/later burst) and its cross with the outcome (`cp_err_matrix`, encoded as outcome×4+position); completion path (ch_irq, dma_irq, STATUS poll, IRQ_STATUS poll, next descriptor); IRQ_ENABLE × mask; latency (≤ 60 cycles: one burst without back-pressure; 61–250: several bursts or stalls; > 250); peak bursts of one direction in flight (1, 2–3, ≥ 4). Crosses: channel × result, method × mode, result × path, IRQ config × result, result × peak bursts in flight | a completion path the IRQ configuration rules out; an R error at a write position or a B error at a read position |
| `cg_burst` | each AR/AW (monitor event) | direction; burst type; size; beats (1, 2–15, 16); ends at a page boundary; VALID-to-READY wait (0, 1–3, ≥ 4); outstanding bursts of that direction (1, 2, ≥ 3; counted by the coverage class from AR/last R and AW/B). Crosses: direction × each | beats > 16; 4 KB crossing; FIXED/WRAP/reserved type; size other than the bus width |
| `cg_axi_time` | each AR/AW and each W beat (monitor event) | at AR/AW: cycles since the previous handshake of that direction (2–8, ≥ 9; 1 is ignored: the engine's FSMs pass through IDLE, so two ARs are ≥ 2 and two AWs ≥ 3 cycles apart), × direction; other direction outstanding (alone, overlapped) × direction. At W: WVALID-to-WREADY wait (0, 1–3, ≥ 4); reads outstanding while writing | — |
| `cg_reg` | each APB access | register (6 per channel, channel reserved, IRQ_STATUS, IRQ_MASK, global reserved, beyond channels) × direction; channel × direction | — |
| `cg_reg_val` | each APB access to these registers | LENGTH_BYTES value written (0, in range, 1 MB, above 1 MB, all ones); CTRL written with reserved bits clear/set; STATUS read idle, DONE, ERROR, DONE and ERROR; IRQ_STATUS read with none, one, several pending | — |
| `cg_start_req` | each START write | ENABLE × method (CTRL, SYNC_LATCH) | — |
| `cg_arb` | each grant | contenders (1, 2, 3–4, 5–8) × wrap-around; winner channel | — |
| `cg_irq` | each IRQ pulse cycle | ch_irq masked in with dma_irq; ch_irq only; dma_irq only; dma_irq with only a masked-out ch_irq (two channels completing in one cycle, D10; hit by the coincidence phase of `dma_irq_test`) | masked ch_irq without dma_irq |
| `cg_reset` | each reset | idle, queued, between bursts, reading, writing | — |

Assertion antecedents and covers (`c_*`, counted on the `DMA_SVA_COVER` line):
- AR/AW/W stalls (there is no B-wait cover: the RTL drives BREADY as a constant 1, so it is unreachable);
- W beats with and without WLAST;
- bursts issued while others are outstanding;
- R/B handshakes, reset cycles, resets with bursts in flight;
- AWVALID waiting for AWREADY with WVALID low (`c_aw_wait_no_w`); a W beat accepted before its AW (`c_w_before_aw`, unreachable here: DMA-BUG-007);
- a `ch_irq` pulse (`c_ch_irq`);
- the data FIFO full and a same-cycle push and pop (`c_fifo_full`, `c_fifo_push_pop`, in `dma_fifo_sva.sv`, also counted on the `DMA_FIFO_COVER` line with the peak occupancy).

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | The MAS (§11.2) leaves bit layouts "implementation-defined" | The XML is used for layout, offsets (0x100 stride, global 0xF00), saturation and read-to-clear behavior. |
| D2 | Packet-mode size | One data-bus word (§6.1 "packet-aligned ... AXI data bus granularity"). |
| D3 | STATUS.BUSY timing around grant and completion. MAS §8.1 and §11.2 list a per-channel busy flag, and the XML describes BUSY only as the channel being active; neither gives the cycle it sets or clears. | Compared only where the model is certain. BUSY must be 1 while the executing descriptor still has bursts to finish. It must be 0 when the channel has nothing pending, queued or executing. It is not compared between a start and the first burst, or after the last response before the completion is seen. |
| D4 | SYNC_LATCH timing; whether a software start sets it. MAS §11.2 describes SYNC_LATCH as showing whether an external start was latched; the XML adds that writing bit 0 makes a software start, without saying whether that start is latched. | Bits 31:1 are always 0. Bit 0 is compared only where both arbitration models agree and no start or grant of the channel happened in the last two cycles. It must be 0 with no start latched, and 1 while an external start waits for its grant. After a software start it is not compared: XML gives the field `oneToSet` but describes it as "external start event". |
| D5 | ERR_CODE values. MAS §8.1 makes the error code an optional compact cause and §8.3 names the error kinds (configuration, AXI response); no section or XML field lists the codes. | Not enumerated by the spec. With ERROR set the code must be nonzero. Before the channel's first error since reset it must be 0 (§10: registers reset to defaults; no error has been captured). After that, with ERROR clear, it is not compared (the spec does not say whether a later good transfer clears it). |
| D6 | DONE/ERROR "sticky" (MAS §8.1) vs "read-to-clear" (XML) | Both: set on completion, cleared by a STATUS read (the XML is the register contract). |
| D7 | Re-starting a channel before it completes. MAS §9.3 keeps per-channel order at descriptor granularity, but §6.1, §6.2 and §11.4 do not say what a start does while the channel is still busy. | Not exercised (queueing behavior unspecified). Every sequence waits for completion before restarting a channel. |
| D8 | Source/destination alignment. MAS §7.2 and §11.2 give byte lengths and physical addresses, and §6.4 limits bursts at 4 KB boundaries; no section states an alignment requirement or how an unaligned start is handled. | Word-aligned addresses. Unaligned AXI addressing is not described by the MAS. |
| D9 | Known-defect handling | Regression waivers 001, 002, 003, 006 and 007 downgrade only the exact symptom of each defect to a counted warning (`waived00n=` in the summary). Any other failure of the same check stays an error. **001:** an AW address equal to the destination pointer after k ≤ (B responses so far) bursts. For such a burst, only the destination bytes it should have written and the bytes it overwrote are excluded from the placement compare; every other destination byte is still compared, and the stream, strobe and burst checks stay on. The summary counts both (`dst_bytes_compared=`, `dst_bytes_waived=`). Because the defect misplaces almost every burst after the first of a multi-burst transfer, the excluded ranges usually cover the whole destination of such a transfer; the write stream (every byte, in order) remains the data check there. **002:** full strobes on the final partial word. **003:** exactly one extra completion of the channel right after its zero-length ERROR; the DONE it sets is then expected by the register model. **007:** AWVALID waiting 16 cycles for AWREADY with WVALID low (only reachable when the memory holds AWREADY: 50 occurrences, all in `dma_fifo_fill_test`, which sets `aw_ready_pct = 1`). **006:** a descriptor served earlier than round robin allows, exactly in the order a rotate-by-one pointer (accepts mod N) gives. DMA-BUG-005 cannot be waived meaningfully (bytes are lost), so regression transfers stay within the 64-beat FIFO. |
| D10 | Is `dma_irq` a level (sticky pending AND mask) or a per-completion pulse? Does IRQ_ENABLE gate it? | A pulse: `dma_irq` = OR over the channels completing in that cycle, masked by IRQ_ENABLE_MASK (§8.1 "OR of per-channel events masked by software-controlled enables", XML IRQ_ENABLE_MASK "controlling each channel's contribution to the global IRQ"). IRQ_ENABLE gates only `ch_irq` (§11.2 "interrupt enable" in the channel register). `ch_irq` is likewise a completion pulse. |
| D11 | IRQ_STATUS read-to-clear "back to the current live IRQ state" (XML; MAS §11.3 calls it the aggregated per-channel Done/Error). Neither says what happens when a completion arrives in the same cycle as the read. | A completion pulse in the same cycle as the read keeps its pending bit. The model processes the read before that cycle's completion, so the bit is set again. |
| D12 | MAX_BURST_BEATS value (§15 names the parameter; no value) | 16, the RTL engine's default parameter, treated like N_CH and DATA_W: a configuration input, not behavior under test. |
| D13 | Arbitration order after a mismatch | Each contention round is judged against the channel the DUT actually served last. This avoids one DMA-BUG-006 event cascading into later false mismatches. Each such move of the model's reference (and each DONE the model takes over under waiver 003) is logged (`DMA_SB_REANCHOR`) and counted (`reanchored=` in the summary). |
| D14 | Packet mode with LENGTH_BYTES = 0 (§6.1 makes a zero length a configuration error, and packet mode moves one bus word regardless of LENGTH_BYTES) | Packet mode ignores LENGTH_BYTES, so a zero value is not an error there: one word is moved (`dma_packet_test` includes it). Only block mode with zero length is the configuration error of DMA-REQ-013. |

## Stimulus and completion

- Clock 10 ns. Drivers change signals 1 ns after an edge. Handshakes are recognized from `#1step` samples (the agents use the same samples as the monitor).
- Each channel has its own 64 KB source and destination areas. Transfers use random word offsets, up to the end of a 4 KB page.
- Unwritten memory reads a pattern of the whole address, so a destination never starts out equal to its source and a missing write shows in the placement compare.
- Smoke subset: `make run TEST=dma_smoke_test` (seed 1; add `CFG=d64` for the 64-bit build) is the quick check before the full regression.
- AXI memory knobs:
  - READY probability 30–100%;
  - R gaps 0–50%;
  - B delay 0–12 cycles;
  - WREADY before AW;
  - error regions per beat.
- Seeds: `+verilator+seed+N` (1, 7, 42 in the regression).
- End of test: the run fails on any UVM_ERROR or UVM_FATAL. It also fails if fewer transfers complete than required, a started transfer never completes, or a W burst is left incomplete. Sequences wait on completion counters or poll STATUS, with a cycle budget. A 50 ms timeout covers the whole run.

## Known gaps

- Not applicable: AxLOCK, AxCACHE, AxPROT and AxQOS. The DMA's AXI interface (`ref/rtl/axi4_if.sv`) has none of these signals, so nothing is tapped or asserted for them; burst type and size, which it does drive, are asserted (`a_aw_shape`, `a_ar_shape`: INCR, full bus width) and covered.
- Long-run fairness is checked as a bounded wait (`dma_fairness_test`: every channel re-requests right after it completes), not as a bandwidth-share measurement. Re-requesting before completion (D7) is not exercised.
- Re-start while busy (D7) and unaligned addresses (D8) are not exercised.
- Two-state simulation: X and Z on the inputs are not checked. Uninitialized state is (`make xinit`,
  DMA-REQ-014): every register and every X the RTL assigns starts at a random value per seed, and
  `dma_smoke_test`, `dma_reset_test` and `dma_random_test` must pass on seeds 1, 7, 42, 1001 and 2002.
  An RTL copy whose reset leaves the read engine state alone must fail (`a_reset_idle`). This run also
  showed that the power-on reset needs a falling edge: the RTL's flops reset on `negedge rstn`, and a
  2-state simulator sees no edge on a reset that starts at 0, so `tb_top` now drives it 1 → 0 at 1 ps
  (as a 4-state simulator sees X → 0). Nothing in the testbench samples reset before the first clock.
- Destination placement is rarely compared on multi-burst transfers while DMA-BUG-001 is present (see D9); the write stream is.
- No APB protocol checker on the DMA's completer side: PREADY is tied high in the RTL, and APB_if has no PSLVERR.
