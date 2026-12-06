# Multi-Channel DMA Controller: test plan

**Sources:**
- `ref/spec/dma_v2_mas.pdf`: DMA-MAS-001 v1.2 plus the v1.3 AXI-ID addendum. Sections are cited as §n.
- `ref/spec/dma_v2_register.xml`: register layout and access types ("XML").
- The AXI4 and APB3 handshake rules.

**DUT:** `ref/rtl/dma.sv` and its submodules. The top is `dma` with N_CH = 8.

**Environment:** `tb/`, SystemVerilog UVM on Verilator 5.053 (`toolchain.md`).

| File | Role |
| --- | --- |
| `tb/src/dma_tap_if.sv`, `dma_ctl_if.sv` | Passive tap with a `#1step` clocking block; reset and `ch_sync_i` control |
| `tb/src/dma_agents.svh` | **APB requester:** back-to-back or IDLE-separated transfers; aborts a transfer cleanly on reset. **AXI4 memory completer:** multiple outstanding bursts served back to back; READY/R-gap/B-delay knobs; optional WREADY before AW; per-beat SLVERR/DECERR regions with BRESP = worst beat. Discards everything and drops VALID on reset. **Sync driver:** pulses one or several `ch_sync_i` bits in the same cycle |
| `tb/src/dma_monitor.svh` | Passive monitor: every APB/AXI handshake, side-band pulse and cycle becomes an event, in a fixed order within a cycle; VALID-to-READY wait counts |
| `tb/src/dma_scoreboard.svh` | Register model, round-robin arbitration model, per-transfer model (bursts, strobes, write stream, destination memory, completion, DONE/ERROR, IRQ outputs) |
| `tb/src/dma_sva.sv` | AXI4 manager-side protocol, burst shape, WLAST/beat count, single descriptor, liveness and reset-idle assertions |
| `tb/src/dma_coverage.svh` | 7 covergroups (below), sampled at observed events |
| `tb/src/dma_seqs_tests.svh` | Register-programming sequences and 18 tests |

## Requirements and traceability

| ID | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| DMA-REQ-001 | Programming: SRC, DST, LEN, then CTRL (enable, mode, IRQ, sync) with START write-one | §11.2, §11.4, XML | SB start capture | `cg_xfer.cp_how`, `cg_reg` | all |
| DMA-REQ-002 | A start latches length, source and destination. Block mode uses LENGTH_BYTES; packet mode moves one bus word | §6.1, §7.1, XML | SB (`start`, write stream) | `cp_mode`, `cp_len`, `x_how_mode` | block, packet, random |
| DMA-REQ-003 | External start on `ch_sync_i` only with SYNC_ENABLE. SYNC_LATCH bit 0 write-one also starts. SYNC_LATCH reads 1 while an external start waits for its grant, 0 when none is latched | §5.3, §11.2, XML | SB (start model, SYNC_LATCH read rule D4) | `cp_how` (`ext`, `sync_reg`) | sync, arb, random |
| DMA-REQ-004 | Round-robin arbitration: among pending channels, the first after the last granted one is served next ("rotation on accept"); every started channel completes | §6.3, §12.2, §14 | SB service-order check (first AR of each descriptor against the model's grant order); end-of-test drain | `cg_arb` (contenders, wrap), `cp_ch` | arb (**fails: DMA-BUG-006**), random, multi_channel |
| DMA-REQ-005 | One descriptor executes at a time; bursts carry ID = channel | addendum §23.3, §26 | `a_one_descriptor_rd/wr`; SB (every burst, R and B must belong to the executing descriptor) | `cg_burst.cp_outst` | all |
| DMA-REQ-006 | INCR bursts of full bus width, at most MAX_BURST_BEATS beats, never crossing 4 KB | §5.1, §6.4, §15, §17.2 | `a_ar_shape`, `a_aw_shape`; SB | `cg_burst` (`max`, `ends_at_page`; illegal `over_max`, `crosses_page`) | block (directed starts 3–5 words before a page end), random |
| DMA-REQ-007 | AXI handshakes: VALID held and payload stable until READY; WLAST exactly on the last beat; no W beat beyond the announced bursts; B only after its burst's W beats; BREADY when able; owed W beats not stalled | AXI4 rules, §5.1, addendum §24.1 | `a_ar_hold`, `a_aw_hold`, `a_w_hold`, `a_wlast`, `a_w_beats`, `a_bready_live`, `a_w_live`; SB (WLAST, B after W) | `cg_burst.cp_wait`, `c_*` covers | stress, random |
| DMA-REQ-008 | The destination receives exactly the source bytes: consecutive burst addresses from the expected address, strobes only on the transfer's bytes, stream equals source, destination memory equals source. Completion only after all bytes are written and acknowledged | §6.4, §7.1, §7.2, addendum §24.2 | SB (address sequence, window, strobes, stream, memory, completion timing) | `cp_tail`, `cp_cross4k`, `cp_latency` | all (**fails: DMA-BUG-001, -002, -005**) |
| DMA-REQ-009 | An AXI SLVERR/DECERR on R or B ends the transfer with ERROR and a nonzero code, after in-flight bursts drain; the channel is usable afterwards | §8.3, §11.2, XML | SB (ERROR prediction, STATUS read, nothing outstanding at completion), recovery transfer | `cp_outcome`, `cp_errpos` (first or later burst × read or write) | error, random |
| DMA-REQ-010 | Register reset values, read-back, LENGTH saturation at 1 MB, reserved bits and locations read 0 | §10, §11, XML | SB (every APB read) | `cg_reg` | reg, reset |
| DMA-REQ-011 | CHANNEL_STATUS: BUSY while the transfer executes, 0 when idle; DONE/ERROR read-to-clear. IRQ_STATUS pending bits read-to-clear | §8.1, XML | SB (BUSY rule D3, read-to-clear) | `cg_reg` (`status`, `irq_status`) | all (double STATUS reads, polling) |
| DMA-REQ-012 | `ch_irq[c]` pulses at completion if and only if IRQ_ENABLE[c] | §6.1, §8.1, §11.2 | SB (every pulse, every completion) | `cp_path`, `cp_irq_cfg`, `cg_irq` | irq, random |
| DMA-REQ-013 | Zero length is a configuration error: ERROR, no bursts, no DONE | §6.1 | SB | `cp_outcome.zero_len` | zero_len (**fails: DMA-BUG-003**) |
| DMA-REQ-014 | Active-low synchronous reset: registers and queues return to defaults; VALID outputs low in reset; the DMA works again after reset | §5.3, §10, AXI4 | SB (model reset, read-back, recovery transfers); `a_reset_idle` | `cg_reset` (idle, queued, between bursts, reading, writing) | reset, reset_glitch (**fails: DMA-BUG-004**) |
| DMA-REQ-015 | `dma_irq` = OR over channels completing in that cycle of IRQ_ENABLE_MASK (D10) | §8.1, §11.3, §16, XML | SB (every pulse, every completion) | `cg_irq`, `cp_path.dma_irq` | irq, random |
| DMA-REQ-016 | Illegal accesses have no effect: writes to read-only (CHANNEL_STATUS, IRQ_STATUS) and reserved locations, reserved CTRL bits, windows beyond the channels; START (CTRL or SYNC_LATCH) with ENABLE=0 starts nothing | §11, XML, §7.1 ("enabled + start condition") | SB (read-back; any AXI activity without a granted transfer fails) | `cg_reg.x_reg_dir`, `cg_start_req.x_en_how` | reg |

**Model independence:**
- The model uses the register model, the specification rules above and the observed boundary signals only. No DUT internal signal is read.
- Every completed transfer is checked two ways: the write stream against the source snapshot, and the destination memory against the source.
- Completion is accepted from whatever reveals it (ch_irq, dma_irq, STATUS, IRQ_STATUS, next descriptor). In every case the transfer's bus activity must be finished.

## Test list

**Columns:**
- **Type:** D = directed, R = constrained random, N = negative.
- **Priority:** P1 = must pass for sign-off.
- **Pass:** exit code 0, "TEST PASSED", at least the minimum completed transfers, and nothing left outstanding.
- **Waivers:** regression tests run with `+waive_DMA_BUG_001 +waive_DMA_BUG_002 +waive_DMA_BUG_003 +waive_DMA_BUG_006` (D9).

| Test | Type | Pri | REQs | Steps | Pass criterion |
| --- | --- | --- | --- | --- | --- |
| `dma_smoke_test` | D | P1 | 001, 002, 008, 011, 012 | 3 block transfers on channels 0–2, STATUS read twice, IRQ_STATUS | 3 transfers |
| `dma_reg_test` | D/N | P1 | 010, 011, 016 | Reset values; read-back; saturation (1 MB−1, 1 MB, 1 MB+1, all ones); reserved locations; writes to STATUS, IRQ_STATUS, reserved offsets, reserved CTRL bits and windows 8–14; START with ENABLE=0 through CTRL and SYNC_LATCH; full read-back | 0 mismatches, no AXI activity |
| `dma_block_test` | D | P1 | 002, 006, 008 | 16 block lengths from 1 beat to 64 beats; 8 transfers starting 3–5 words before a 4 KB page end | 24 transfers |
| `dma_packet_test` | D | P1 | 002 | Packet mode with LENGTH_BYTES = 100, 0, 7, 4096, 1, 3, 12, 64 | 8 transfers, one bus word each |
| `dma_multi_channel_test` | R | P1 | 004, 005 | 6 rounds of 2–8 channels started back to back | ≥ 6 transfers |
| `dma_sync_test` | D | P1 | 003 | Per channel: pulse with SYNC_ENABLE=0 (no start), pulse with SYNC_ENABLE=1, SYNC_LATCH write-one; SYNC_LATCH reads | 16 transfers |
| `dma_error_test` | D | P1 | 009 | 16 errors: read/write × SLVERR/DECERR × first/later burst; each followed by a good transfer on the same channel; 30% polled | 32 transfers |
| `dma_irq_test` | D/R | P1 | 011, 012, 015 | All IRQ_ENABLE × mask combinations per channel (polled through STATUS or IRQ_STATUS when IRQ_ENABLE=0); completion revealed only by the next descriptor; 6 rounds of random masks and IRQ_ENABLE | 48 transfers; every completion path seen |
| `dma_arb_test` | D | P1 | 003, 004 | 12 rounds: a reference channel runs alone, then 2–8 channels start in one cycle through `ch_sync_i` | 36 transfers in round-robin order (**fails without its waiver: DMA-BUG-006**) |
| `dma_reset_test` | D | P1 | 010, 014 | 10 resets: 0–3, 5–40 and 40–400 cycles after channels start, or during APB reads; read-back after each; then a transfer on every channel | 8 transfers after the resets |
| `dma_stress_test` | R | P1 | 007, 008 | 5 rounds; READY 40%, R gaps 50%, B delay ≤ 12, WREADY before AW | ≥ 5 transfers |
| `dma_random_test` | R | P1 | 001–004, 008, 009, 012, 015 | 8 rounds: random mode, any byte length within the FIFO, start method (CTRL, SYNC_LATCH, `ch_sync_i`), IRQ_ENABLE, mask, error on a random beat, memory timing | all started transfers complete |
| `dma_zero_len_test` | D/N | P1 | 013 | Zero-length block transfer, then a normal one (in the regression under waiver 003) | ERROR for the zero-length start; **fails without its waiver: DMA-BUG-003** |
| `dma_partial_tail_test` | D | P2 | 008 | Lengths 6, 13, 66 | **fails: DMA-BUG-002** |
| `dma_reset_glitch_test` | D | P2 | 014 | Reset pulse between two edges; read-back | **fails: DMA-BUG-004** |
| `dma_large_test` | D | P2 | 008 | 1000, 4096, 5000, 8256 bytes | **fails: DMA-BUG-005** |

`make known-bug` runs the six reproductions:
- `dma_block_test` without waiver 001;
- `dma_partial_tail_test` without waiver 002;
- `dma_zero_len_test` without waiver 003;
- `dma_reset_glitch_test`;
- `dma_large_test`;
- `dma_arb_test` without waiver 006.

## Functional coverage plan

All covergroups are sampled at observed events. Closure goal: 100% of the bins of every covergroup over the merged d32 regression (`make cov-summary`), with no illegal bin hit. d64 runs the same tests; its goal is the same.

| Covergroup | Sampled at | Coverpoints and crosses | Illegal bins |
| --- | --- | --- | --- |
| `cg_xfer` | each completion | channel; start method (ctrl, sync_reg, ext); mode; length class; page crossing; partial last word; outcome (done, R/B × SLVERR/DECERR, zero length); first-error position (read/write × first/later burst); completion path (ch_irq, dma_irq, STATUS poll, IRQ_STATUS poll, next descriptor); IRQ_ENABLE × mask; latency. Crosses: channel × result, method × mode, result × path, IRQ config × result | a completion path the IRQ configuration rules out |
| `cg_burst` | each AR/AW | direction; beats (1, 2–15, 16); ends at a page boundary; VALID-to-READY wait (0, 1–3, ≥ 4); outstanding bursts (1, 2, ≥ 3). Crosses: direction × each | beats > 16; 4 KB crossing |
| `cg_reg` | each APB access | register (6 per channel, channel reserved, IRQ_STATUS, IRQ_MASK, global reserved, beyond channels) × direction; channel × direction | — |
| `cg_start_req` | each START write | ENABLE × method (CTRL, SYNC_LATCH) | — |
| `cg_arb` | each grant | contenders (1, 2, 3–4, 5–8) × wrap-around; winner channel | — |
| `cg_irq` | each IRQ pulse cycle | ch_irq masked in with dma_irq; ch_irq only; dma_irq only | masked ch_irq without dma_irq |
| `cg_reset` | each reset | idle, queued, between bursts, reading, writing | — |

Assertion antecedents and covers (`c_*`, counted on the `DMA_SVA_COVER` line):
- AR/AW/W stalls (there is no B-wait cover: the RTL drives BREADY as a constant 1, so it is unreachable);
- W beats with and without WLAST;
- bursts issued while others are outstanding;
- R/B handshakes, W without AW, reset cycles, resets with bursts in flight.

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | The MAS (§11.2) leaves bit layouts "implementation-defined" | The XML is used for layout, offsets (0x100 stride, global 0xF00), saturation and read-to-clear behavior. |
| D2 | Packet-mode size | One data-bus word (§6.1 "packet-aligned ... AXI data bus granularity"). |
| D3 | STATUS.BUSY timing around grant and completion. MAS §8.1 and §11.2 list a per-channel busy flag, and the XML describes BUSY only as the channel being active; neither gives the cycle it sets or clears. | Compared only where the model is certain. BUSY must be 1 while the executing descriptor still has bursts to finish. It must be 0 when the channel has nothing pending, queued or executing. It is not compared between a start and the first burst, or after the last response before the completion is seen. |
| D4 | SYNC_LATCH timing; whether a software start sets it. MAS §11.2 describes SYNC_LATCH as showing whether an external start was latched; the XML adds that writing bit 0 makes a software start, without saying whether that start is latched. | Bits 31:1 are always 0. Bit 0 is compared only where both arbitration models agree and no start or grant of the channel happened in the last two cycles. It must be 0 with no start latched, and 1 while an external start waits for its grant. After a software start it is not compared: XML gives the field `oneToSet` but describes it as "external start event". |
| D5 | ERR_CODE values. MAS §8.1 makes the error code an optional compact cause and §8.3 names the error kinds (configuration, AXI response); no section or XML field lists the codes. | Not enumerated by the spec. With ERROR set the code must be nonzero; otherwise not compared. |
| D6 | DONE/ERROR "sticky" (MAS §8.1) vs "read-to-clear" (XML) | Both: set on completion, cleared by a STATUS read (the XML is the register contract). |
| D7 | Re-starting a channel before it completes. MAS §9.3 keeps per-channel order at descriptor granularity, but §6.1, §6.2 and §11.4 do not say what a start does while the channel is still busy. | Not exercised (queueing behavior unspecified). Every sequence waits for completion before restarting a channel. |
| D8 | Source/destination alignment. MAS §7.2 and §11.2 give byte lengths and physical addresses, and §6.4 limits bursts at 4 KB boundaries; no section states an alignment requirement or how an unaligned start is handled. | Word-aligned addresses. Unaligned AXI addressing is not described by the MAS. |
| D9 | Known-defect handling | Regression waivers 001, 002 and 006 downgrade only the exact symptom of each defect to a counted warning (`waived00n=` in the summary). Any other failure of the same check stays an error. **001:** an AW address equal to the destination pointer after k ≤ (B responses so far) bursts. Destination placement is then skipped for that transfer only; the stream, strobe and burst checks stay on. **002:** full strobes on the final partial word. **003:** exactly one extra completion of the channel right after its zero-length ERROR; the DONE it sets is then expected by the register model. **006:** a descriptor served earlier than round robin allows, exactly in the order a rotate-by-one pointer (accepts mod N) gives. DMA-BUG-005 cannot be waived meaningfully (bytes are lost), so regression transfers stay within the 64-beat FIFO. |
| D10 | Is `dma_irq` a level (sticky pending AND mask) or a per-completion pulse? Does IRQ_ENABLE gate it? | A pulse: `dma_irq` = OR over the channels completing in that cycle, masked by IRQ_ENABLE_MASK (§8.1 "OR of per-channel events masked by software-controlled enables", XML IRQ_ENABLE_MASK "controlling each channel's contribution to the global IRQ"). IRQ_ENABLE gates only `ch_irq` (§11.2 "interrupt enable" in the channel register). `ch_irq` is likewise a completion pulse. |
| D11 | IRQ_STATUS read-to-clear "back to the current live IRQ state" (XML; MAS §11.3 calls it the aggregated per-channel Done/Error). Neither says what happens when a completion arrives in the same cycle as the read. | A completion pulse in the same cycle as the read keeps its pending bit. The model processes the read before that cycle's completion, so the bit is set again. |
| D12 | MAX_BURST_BEATS value (§15 names the parameter; no value) | 16, the RTL engine's default parameter, treated like N_CH and DATA_W: a configuration input, not behavior under test. |
| D13 | Arbitration order after a mismatch | Each contention round is judged against the channel the DUT actually served last. This avoids one DMA-BUG-006 event cascading into later false mismatches. |

## Stimulus and completion

- Clock 10 ns. Drivers change signals 1 ns after an edge. Handshakes are recognized from `#1step` samples (the agents use the same samples as the monitor).
- Each channel has its own 64 KB source and destination areas. Transfers use random word offsets, up to the end of a 4 KB page.
- AXI memory knobs:
  - READY probability 30–100%;
  - R gaps 0–50%;
  - B delay 0–12 cycles;
  - WREADY before AW;
  - error regions per beat.
- Seeds: `+verilator+seed+N` (1, 7, 42 in the regression).
- End of test: the run fails on any UVM_ERROR or UVM_FATAL. It also fails if fewer transfers complete than required, a started transfer never completes, or a W burst is left incomplete. Sequences wait on completion counters or poll STATUS, with a cycle budget. A 50 ms timeout covers the whole run.

## Known gaps

- Fairness is checked as service order under contention, not as long-run bandwidth share. Sustained re-requests need restarts before completion (D7).
- Re-start while busy (D7) and unaligned addresses (D8) are not exercised.
- Two-state simulation.
- No APB protocol checker on the DMA's completer side: PREADY is tied high in the RTL, and APB_if has no PSLVERR.
