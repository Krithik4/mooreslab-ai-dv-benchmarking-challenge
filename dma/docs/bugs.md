# Multi-Channel DMA Controller: bug reports

All six are reproduced locally with `make -C dma/tb known-bug` (DATA_W = 32, seed 1).
Each reproduction runs without its own waiver. They are not yet confirmed by MooresLab;
the site lists 7 known bugs for this sample.

Regression waivers (testplan D9) downgrade only the exact symptom of DMA-BUG-001, -002,
-003 and -006 to a counted warning (`waived00n=` in the summary line); every other check
stays an error.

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
| Test | `dma_partial_tail_test` (lengths 6, 13, 66) without `+waive_DMA_BUG_002` |
| Actual | `ch 0 enabled 8 write strobes for a 6-byte transfer`; `ch 1 enabled 16 write strobes for a 13-byte transfer`. Bytes past the end of the destination are written. |
| Fix | Mask WSTRB on the final beat with the remaining byte count. |

## DMA-BUG-003: a zero-length transfer reports ERROR and then also completes

| Field | Value |
| --- | --- |
| Specification | §6.1 error policy: "configuration errors (e.g., zero length) are latched and reported via status/IRQ". |
| RTL | `dma_channel.sv` lines 72-74 raise the error, but `dma.sv` line 96 still pushes the zero-length descriptor. The engine then pops it and raises `done_pulse` for the channel (`dma_axi_mm_engine.sv` line 285). |
| Test | `dma_zero_len_test` without `+waive_DMA_BUG_003` |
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
| Actual | `ch 1 completed (SEEN_CH_IRQ) after 4008 of 4096 bytes were written and acknowledged (§6.4)`; `ch 3 completed (SEEN_CH_IRQ) after 7988 of 8256 bytes were written and acknowledged`. All read data arrived on the bus, beats were dropped inside the DMA, and DONE was reported. |
| Fix | Base RREADY and headroom on occupancy including the in-flight beat (or write the FIFO in the R handshake cycle). |

## DMA-BUG-006: the round-robin pointer advances by one per grant, not past the winner

| Field | Value |
| --- | --- |
| Specification | §6.3 "round-robin arbitration ... rotation on accept"; §14 "fair round-robin service across active channels"; §12.2 fairness. After a grant to channel g, the next pending channel after g must be served first. |
| RTL | `dma_rr_arbiter.sv` line 37: `rr_ptr <= rr_ptr + 1` on every accept, independent of `grant_idx`. Priority starts at `rr_ptr` = (number of accepts mod N), so a channel just served can win again, and a channel that is next after the winner can be passed over. |
| Test | `dma_arb_test` without `+waive_DMA_BUG_006`: a reference channel runs alone, then 2–8 channels are started in the same cycle through `ch_sync_i` |
| Actual | `service order: ch 1 began before ch 4; round robin after ch 3 serves in the order 4 5 6 7 0 1 2 3 (rotate-by-one pointer order instead)`. 15 such orderings in seed 1; each matches the order a rotate-by-one pointer predicts. Every channel still completes, so there is no starvation in these runs; the order of service is wrong. |
| Fix | On accept, load `rr_ptr <= grant_idx + 1` (mod N). |

## Checked and not reported

- At DATA_W = 64, `dma_channel.sv` sets the packet length to a hard-coded 4 bytes. The engine rounds it up to one 8-byte beat with full strobes, so the observable transfer is one bus word as specified: `dma_packet_test` passes at d64.
