# Multi-Channel DMA Controller: test plan

Sources: `ref/spec/dma_v2_mas.pdf` (DMA-MAS-001 v1.2 plus the v1.3 AXI-ID addendum;
sections cited as §n), `ref/spec/dma_v2_register.xml` (register layout and access
types), AXI4 and APB3 handshake rules.
DUT: `ref/rtl/dma.sv` and its submodules; top `dma` (N_CH = 8).
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053). The source files are:

| File | Role |
| --- | --- |
| `tb/src/dma_tap_if.sv`, `dma_ctl_if.sv` | passive tap (`#1step` clocking block); reset and `ch_sync_i` control |
| `tb/src/dma_agents.svh` | APB requester driver; reactive AXI4 memory (multiple outstanding bursts, READY/R-gap/B-delay knobs, error regions); sync driver |
| `tb/src/dma_monitor.svh` | passive monitor: every APB/AXI handshake and side-band pulse becomes an event |
| `tb/src/dma_scoreboard.svh` | register model, per-transfer model (start capture, burst checks, strobe count, write stream, destination contents); DONE/ERROR outcome is checked through CHANNEL_STATUS reads |
| `tb/src/dma_sva.sv` | AXI4 manager-side protocol, burst shape, single-descriptor assertions |
| `tb/src/dma_coverage.svh` | covergroups: starts, burst shapes, outcomes (illegal bin: zero length completing DONE), registers |
| `tb/src/dma_seqs_tests.svh` | register-programming sequences and tests |

## Requirements and traceability

| ID | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| DMA-REQ-001 | Programming: SRC, DST, LEN, then CTRL (enable, mode, irq) with START write-one | §11.2, §11.4, XML | SB (start capture) | `cg_start`, `cg_reg` | all |
| DMA-REQ-002 | A start latches length/source/destination; block mode uses LENGTH_BYTES, packet mode one bus word | §6.1, §7.1, XML | SB (`start`) | `cp_mode`, `cp_len` | block, packet |
| DMA-REQ-003 | External start `ch_sync_i` only with SYNC_ENABLE; SYNC_LATCH write-one also starts | §5.3, §11.4, XML | SB | `cp_how` | sync |
| DMA-REQ-004 | Channels arbitrated round-robin; every started channel completes | §6.3, §12.2, §14 | SB (end-of-test: no started transfer left) | `x_ch_mode`, `cg_end.cp_ch` | multi_channel, stress, random |
| DMA-REQ-005 | One descriptor executes at a time; bursts carry ID = channel | addendum §23.3, §26 | `a_one_descriptor_rd/wr`; SB (ID attribution) | `cp_ch` | multi_channel |
| DMA-REQ-006 | INCR bursts of full bus width, ≤ MAX_BURST_BEATS, never crossing 4 KB | §5.1, §6.4, §15, §17.2 | `a_ar_shape`, `a_aw_shape`; SB | `cg_burst` (`ends_at_4k`, max) | block (incl. directed starts 3–5 words before a 4 KB boundary), random |
| DMA-REQ-007 | VALID held and payload stable until READY; WLAST on the last beat; responses only for outstanding bursts | AXI4 rules, §5.1, addendum §24.1 | `a_ar_hold`, `a_aw_hold`, `a_w_hold`, `a_no_response_without_burst`; SB (WLAST) | `c_*_stall` counters | stress |
| DMA-REQ-008 | The destination receives exactly the source bytes: consecutive burst addresses, strobes only on the len bytes, stream equals source | §6.4, §7.1, §7.2, addendum §24.2 | SB (AW/AR address sequence, strobe count, write stream, destination memory) | `cp_tail`, `cp_cross4k` | all |
| DMA-REQ-009 | AXI SLVERR/DECERR on R or B ends the transfer with ERROR (sticky) and a nonzero code | §8.3, §11.2, XML | SB (CHANNEL_STATUS read after completion, compared with the model's ERROR/code prediction) | `cg_end.axi_error` | error |
| DMA-REQ-010 | Register reset values, read-back, LENGTH saturation at 1 MB, reserved locations read 0 | §10, §11, XML | SB (every APB read) | `cg_reg` | reg |
| DMA-REQ-011 | CHANNEL_STATUS DONE/ERROR and IRQ_STATUS pending bits are read-to-clear | XML | SB | `cg_reg` | all (double STATUS reads) |
| DMA-REQ-012 | `ch_irq[c]` pulses on completion only with IRQ_ENABLE | §8.1, §11.2 | SB | `cg_end` | all |
| DMA-REQ-013 | Zero length is a configuration error: ERROR, no bursts, no DONE | §6.1 | SB; `cg_end` illegal bin | `zero_len_error` | zero_len (**fails: DMA-BUG-003**) |
| DMA-REQ-014 | Synchronous active-low reset | §5.3, §10 | SB (register read-back after a between-edge pulse) | — | reset_glitch (**fails: DMA-BUG-004**) |

Model self-checks: there is no separate model self-test. Every transfer is checked
two independent ways (write stream against the source snapshot, and destination
memory against the source).

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | The MAS (§11.2) leaves bit layouts "implementation-defined". | The IP-XACT XML is used for layout, offsets (0x100 stride, global 0xF00), saturation and read-to-clear behavior. |
| D2 | Packet-mode size | One data-bus word (§6.1 "packet-aligned ... AXI data bus granularity"). |
| D3 | STATUS.BUSY timing | Not compared (cycle-exact busy windows are not specified). |
| D4 | SYNC_LATCH read value | Not compared: its set/clear timing relative to arbitration is not specified. |
| D5 | ERR_CODE values | Not enumerated by the spec. With ERROR set the code must be nonzero; otherwise not compared. |
| D6 | DONE vs ERROR are "sticky" (MAS §8.1) but "read-to-clear" (XML) | Both hold: set on completion, cleared by a STATUS read (XML is the register contract). |
| D7 | Re-starting a channel before it completes | Not exercised (the queueing behavior is unspecified). Every sequence waits for completion first. |
| D8 | Source/destination alignment | Word-aligned addresses. Unaligned AXI addressing is not described by the MAS. |
| D9 | Known-defect handling | `+waive_DMA_BUG_001` (regression) turns only the AW-address check into a counted warning. With it, destination placement is not compared, but the write stream, strobe count and burst rules still are. DMA-BUG-005 cannot be waived meaningfully (bytes are lost), so regression transfers stay within the 64-beat FIFO (≤ 256 B at 32-bit); `dma_large_test` reproduces the loss. |

## Stimulus and completion

- Clock 10 ns. Drivers change signals 1 ns after an edge. Handshakes are recognized from `#1step` samples.
- Each channel has its own 64 KB source and destination areas, at random word offsets up to the end of a 4 KB page, so bursts split at page boundaries.
- AXI memory knobs: READY probability 30–100%, R gaps 0–50%, B delay 0–12 cycles, and error regions per channel.
- Seeds: `+verilator+seed+N` (1, 7, 42 in the regression).
- End of test: any UVM_ERROR/UVM_FATAL, fewer completed transfers than required, or a started transfer that never completes fails the run. Sequences wait on a completion counter (no missed pulses), and there is a 50 ms timeout.

## Known gaps

- Fairness is checked only as eventual completion, not as the order of service.
- 64-bit configuration: control registers stay 32-bit on APB; data path at 64 bits.
- Two-state simulation.
