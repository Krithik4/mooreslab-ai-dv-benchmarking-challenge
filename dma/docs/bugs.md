# Multi-Channel DMA Controller: bug reports

All five are reproduced locally with `make -C dma/tb known-bug` (DATA_W = 32, seed 1).
They are not yet confirmed by MooresLab; the site lists 7 known bugs for this sample.

## DMA-BUG-001: write bursts issued before earlier B responses reuse the old destination address

| Field | Value |
| --- | --- |
| Specification | Addendum §24.2: "When multiple write bursts are issued before earlier bursts return responses, the DMA must still advance its destination address correctly." §6.4, §7.1: data moved to the destination. |
| RTL | `dma_axi_mm_engine.sv` line 419: `aw_addr_q <= cur_dst` when a burst is issued, but `cur_dst` only advances on a B handshake (line 451). A burst issued before the previous B (the next cycle after WLAST is enough) reuses the previous address. |
| Test | `dma_block_test` without `+waive_DMA_BUG_001` |
| Actual | `AW address 1003098c, expected 10030990 (ch 1)`. Destination bytes are overwritten: `ch 0 dst[0] @10010f0c = 45, expected 59 (len 16)` (smoke test). This affects almost every transfer longer than one beat. |
| Fix | Advance a separate issue pointer when AW is accepted; keep the B-side pointer only for completion accounting. |

## DMA-BUG-002: the last write beat of a transfer that is not a multiple of the bus width has all strobes set

| Field | Value |
| --- | --- |
| Specification | §5.1 "data strobe semantics follow AXI4 rules"; §7.2 "Length fields measured in bytes; write strobes follow AXI4 byte-lane semantics." |
| RTL | `dma_axi_mm_engine.sv` line 201: `axi.WSTRB = {BYTES{1'b1}}` on every beat. |
| Test | `dma_partial_tail_test` (lengths 6, 13, 66) |
| Actual | `ch 0 enabled 8 write strobes for a 6-byte transfer`; `ch 1 enabled 16 write strobes for a 13-byte transfer`. Bytes past the end of the destination are written. |
| Fix | Mask WSTRB on the final beat with the remaining byte count. |

## DMA-BUG-003: a zero-length transfer reports ERROR and then also completes

| Field | Value |
| --- | --- |
| Specification | §6.1 error policy: "configuration errors (e.g., zero length) are latched and reported via status/IRQ". |
| RTL | `dma_channel.sv` lines 72-74 raise the error, but `dma.sv` line 96 still pushes the zero-length descriptor. The engine then pops it and raises `done_pulse` for the channel (`dma_axi_mm_engine.sv` line 285). |
| Test | `dma_zero_len_test` |
| Actual | Two `ch_irq` pulses for one start: `channel 0 completion (irq) with no transfer outstanding`. DONE is set after the error. |
| Fix | Do not push a descriptor when the effective length is 0. |

## DMA-BUG-004: reset is asynchronous; the specification requires synchronous

| Field | Value |
| --- | --- |
| Specification | §5.3 "Core clock and active-low synchronous reset"; §10 "Single clock domain and active-low synchronous reset". |
| RTL | Every sequential block uses `always_ff @(posedge clk or negedge rstn)` (e.g. `dma_apb_regs.sv` lines 54, 112). |
| Test | `dma_reset_glitch_test`: write SRC and IRQ_ENABLE_MASK, pulse `rstn` low between two rising edges, read back |
| Actual | `APB read 008 = 00000000, expected 12345678`; `APB read f04 = 00000000, expected 000000ff`. A pulse no clock edge sees clears the registers. |
| Fix | Use `always_ff @(posedge clk)` with `if (!rstn)`. |

## DMA-BUG-005: transfers longer than the data FIFO lose read beats and still report DONE

| Field | Value |
| --- | --- |
| Specification | §6.4: "A transfer completes when all requested bytes are moved"; §7.3: "Watermarks/occupancy are used to throttle issuance of new read bursts to avoid buffer overflow". |
| RTL | `dma_axi_mm_engine.sv`: `RREADY = ~fifo_full`, but the FIFO write is registered one cycle after the R handshake (lines 357-359). Read headroom (line 150) counts a beat in neither `rd_out_beats` nor `fifo_count` for that cycle. With the write side back-pressured, the FIFO fills and `wr_en && !full` drops beats. |
| Test | `dma_large_test` (1000, 4096, 5000 and 8256 bytes) |
| Actual | `ch 1 wrote 4088 bytes, expected 4096 (read beats requested 1024, received 1024; write beats 1022)`. All read data arrived on the bus, 2 beats were dropped, and DONE was reported. |
| Fix | Base RREADY and headroom on occupancy including the in-flight beat (or write the FIFO in the R handshake cycle). |

## Checked and not reported

- At DATA_W = 64, `dma_channel.sv` sets the packet length to a hard-coded 4 bytes. The engine rounds it up to one 8-byte beat with full strobes, so the observable transfer is one bus word as specified: `dma_packet_test` passes at d64.
- The arbiter rotates its pointer by one per accept rather than past the winner. Every started channel still completes in all runs. Order-of-service fairness is not checked (see testplan known gaps).
