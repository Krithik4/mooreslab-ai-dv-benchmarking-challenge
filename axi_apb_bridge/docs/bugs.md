# AXI4-Lite to APB3 Bridge: bug reports

All three are reproduced locally with `make -C axi_apb_bridge/tb known-bug` (DATA_W = 32,
seed 1). They are not yet confirmed by MooresLab; the site lists 3 known bugs for this sample.

## BRG-BUG-001: PADDR carries the low AXI address bits; they should be cleared

| Field | Value |
| --- | --- |
| Specification | MAS §5: "The low log2(AXI_DATA_W/8) address bits (AxADDR[1:0] for a 32-bit data bus ...) are ignored when forming PADDR — they are treated as 0 — so a transfer can never span a word boundary." |
| RTL | `axi2apb_bridge.sv`: `apb3.PADDR = aw_addr;` / `= ar_addr;` in every APB state (e.g. lines 154, 168, 188): the full AXI address is forwarded. |
| Test | `brg_unaligned_test` without `+waive_BRG_BUG_001` |
| Expected | Write to 0x0000_1501 gives PADDR = 0x0000_1500 |
| Actual | PADDR = 0x0000_1501. `UVM_ERROR @ 65000: [BRG_SVA] a_paddr_aligned: PADDR=00001501 (BRG_BUG_001)`; the scoreboard also reports the PADDR mismatch |
| Fix | Clear the low bits when forming PADDR, e.g. `{aw_addr[ADDR_WIDTH-1:LSB], {LSB{1'b0}}}`. |

The same rule applies to the control-block decode: `csr_addr = aw_addr[11:0]` uses the unaligned offset.

## BRG-BUG-002: a read is accepted while a write is pending (write-first policy violated)

| Field | Value |
| --- | --- |
| Specification | MAS §8.2: "when an AW/W request and an AR request are pending in the same cycle, the write is accepted first and the read is held off (ARREADY deasserted) until the write transaction's response has been accepted." §7.3 IDLE: "fixed write-first arbitration policy". Fig. 3a: "ARREADY is blocked (forced low) while any write transaction is in progress." |
| RTL | `axi2apb_bridge.sv` line 137: `if (!aw_seen && !w_seen && !ar_seen) ARREADY = 1;`. It ignores AWVALID/WVALID in the same cycle, so the read is captured together with the write. If W is late, IDLE then serves the read first (line 279) while the write waits. |
| Test | `brg_write_first_test` without `+waive_BRG_BUG_002` |
| Expected | ARREADY stays low until BVALID && BREADY of the write |
| Actual | `UVM_ERROR @ 45000: [BRG_SVA] a_write_first: read accepted while a write is pending (BRG_BUG_002)`. With W delayed by 5 cycles, the read completes before the write. |
| Fix | Gate ARREADY with `!AWVALID && !WVALID` (as well as the captured flags). |

## BRG-BUG-003: AXI READY outputs are high during reset; reset is synchronous

| Field | Value |
| --- | --- |
| Specification | MAS §4.1: "ARESETn is asserted asynchronously ... while ARESETn is low the bridge is forced into its reset state immediately"; "AXI handshake outputs: AWREADY = WREADY = ARREADY = 0 during reset". |
| RTL | READY signals are combinational from `state == ST_IDLE` (lines 134-137), so they are 1 whenever the FSM is in IDLE, including throughout reset. The state register resets only at a clock edge (`always_ff @(posedge ACLK)` with `if (!ARESETn)`, line 211), not asynchronously. |
| Test | `brg_reset_outputs_test` without `+waive_BRG_BUG_003`. Every test's initial reset shows the same failure. |
| Expected | AWREADY = WREADY = ARREADY = 0 while ARESETn = 0 |
| Actual | `UVM_ERROR @ 5000: [BRG_SVA] a_reset_outputs: during reset AWREADY=1 WREADY=1 ARREADY=1 ...` |
| Fix | Qualify the READY outputs with ARESETn and use an asynchronous reset (`always_ff @(posedge ACLK or negedge ARESETn)`), as specified. |
