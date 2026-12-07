# AXI4-Lite to APB3 Bridge: bug reports

All four are reproduced locally with `make -C axi_apb_bridge/tb known-bug` (seed 1; BRG-BUG-001..003 at DATA_W = 32, BRG-BUG-004 at DATA_W = 64). Each reproduction runs without its own waiver and keeps the others. The bugs are not yet confirmed by MooresLab; the site lists 3 known bugs for this sample.

In the regression, each waiver turns only that defect's exact symptom into a counted warning, `BRG_WAIVED_BRG_BUG_00n` (testplan D7). Any other failure of the same check stays an error. The waived counts of every regression run are in `results/runs.txt` (`waived001=` ... `waived004=` in each scoreboard summary).

## BRG-BUG-001: PADDR and the control-block decode use the unaligned AXI address; the low bits should be cleared

| Field | Value |
| --- | --- |
| Specification | MAS §5: "The low log2(AXI_DATA_W/8) address bits (AxADDR[1:0] for a 32-bit data bus ...) are ignored when forming PADDR — they are treated as 0 — so a transfer can never span a word boundary." |
| RTL | `axi2apb_bridge.sv`: `apb3.PADDR = aw_addr;` / `= ar_addr;` in every APB state (e.g. lines 154, 168, 188): the full AXI address is forwarded. The control block is decoded with `csr_addr = aw_addr[11:0]` / `ar_addr[11:0]` (ST_CTRL_W / ST_CTRL_R), so an unaligned register offset hits the `default` (reserved) case. |
| Tests | `brg_unaligned_test` and `brg_unaligned_csr_test`, without `+waive_BRG_BUG_001` |
| Expected | A write to 0x0000_1501 gives PADDR = 0x0000_1500. A read of 0x001 returns ID (0xA2B3_0001). A write of 0x55 to 0x00A sets TIMEOUT to 0x55. |
| Actual (APB window) | `UVM_ERROR @ 65000: [BRG_SVA] tb_top.dut.u_sva.a_paddr: PADDR=00001501 is the unaligned AXI address (AW 00001501, AR 00000000) (BRG_BUG_001)`; scoreboard: `[BRG_SB_MISMATCH] PADDR 00001501, expected 00001500` |
| Actual (control block) | `[BRG_SB_MISMATCH] RDATA 00000000, expected a2b30001 \| READ addr=00000001`; after the write to 0x00A, `RDATA 00001000, expected 00000055 \| READ addr=00000008`: the write was dropped and TIMEOUT kept its reset value. |
| Fix | Clear the low bits when forming PADDR and `csr_addr`, e.g. `{aw_addr[ADDR_WIDTH-1:LSB], {LSB{1'b0}}}`. |

## BRG-BUG-002: a read is accepted while a write is pending or presented (write-first policy violated)

| Field | Value |
| --- | --- |
| Specification | MAS §8.2: "when an AW/W request and an AR request are pending in the same cycle, the write is accepted first and the read is held off (ARREADY deasserted) until the write transaction's response has been accepted." §7.3 IDLE: "fixed write-first arbitration policy". Fig. 3a: "ARREADY is blocked (forced low) while any write transaction is in progress." §2/§11: one outstanding transaction. |
| RTL | `axi2apb_bridge.sv` line 137: `if (!aw_seen && !w_seen && !ar_seen) ARREADY = 1;`. It ignores AWVALID/WVALID in the same cycle, so the read is captured together with the write. If W is late, IDLE serves the read first (line 279) while the write waits. Conversely, AWREADY/WREADY (lines 135-136) ignore `ar_seen`, so a write is also accepted while a read is captured. |
| Test | `brg_write_first_test` without `+waive_BRG_BUG_002` |
| Expected | ARREADY stays low until BVALID && BREADY of the write |
| Actual | `UVM_ERROR @ 45000: [BRG_SVA] tb_top.dut.u_sva.a_write_first: read accepted (ARADDR=00001400) with aw_done=0 w_done=0 AWVALID=1 WVALID=1 (BRG_BUG_002)`; scoreboard: `read accepted while a write was captured or presented (write-first)`. With W delayed by 5 cycles, the read completes before the write. In the regression, the AXI driver presents the next request while a response is pending, and `a_no_write_during_read` also counts writes accepted during a read. |
| Fix | Gate ARREADY with `!AWVALID && !WVALID` (as well as the captured flags), and gate AWREADY/WREADY with `!ar_seen`. |

## BRG-BUG-003: AXI READY outputs are high during reset; reset is synchronous

| Field | Value |
| --- | --- |
| Specification | MAS §4.1: "ARESETn is asserted asynchronously ... while ARESETn is low the bridge is forced into its reset state immediately"; "AXI handshake outputs: AWREADY = WREADY = ARREADY = 0 during reset". |
| RTL | The READY signals are combinational from `state == ST_IDLE` (lines 134-137), so they are 1 whenever the FSM is in IDLE, including throughout reset. The state register resets only at a clock edge (`always_ff @(posedge ACLK)` with `if (!ARESETn)`, line 211), not asynchronously. |
| Test | `brg_reset_outputs_test` without `+waive_BRG_BUG_003`. Every test's initial reset shows the same failure. |
| Expected | AWREADY = WREADY = ARREADY = 0 while ARESETn = 0. At the first edge that samples ARESETn low, PSEL/PENABLE/VALIDs are already 0. |
| Actual | `UVM_ERROR @ 5000: [BRG_SVA] tb_top.dut.u_sva.a_reset_ready_low: during reset AWREADY=1 WREADY=1 ARREADY=1 (BRG_BUG_003)`. In `brg_reset_phase_test` (waived), a reset during an APB transfer shows `a_reset_async: 1 ns after ARESETn fell ... PSEL=1 PENABLE=1` and `a_reset_first_edge: at the first reset edge ... PSEL=1 PENABLE=1`. |
| Fix | Qualify the READY outputs with ARESETn and use an asynchronous reset (`always_ff @(posedge ACLK or negedge ARESETn)`), as specified. |

## BRG-BUG-004: at DATA_W = 64 the registers in byte lanes 4-7 cannot be read or written

| Field | Value |
| --- | --- |
| Specification | MAS §5: the low log2(DATA_W/8) address bits (AxADDR[2:0] at 64 bits) are ignored, so every access addresses an 8-byte word. §5.2: little-endian, lane 0 holds the lowest byte address. §9.2: 32-bit registers at word offsets 0x000-0x014. §10 allows DATA_W = 64. Together (testplan FD-2): the beat at 0x000 carries ID in lanes 0-3 and CTRL in lanes 4-7; 0x008 carries TIMEOUT and STATUS; 0x010 carries ERR_ADDR and ERR_INFO. |
| RTL | `axi2apb_bridge.sv` passes the exact offset `csr_addr = aw_addr[11:0]` / `ar_addr[11:0]` and the whole beat to `bridge_ctrl_blk.sv`, which decodes one 32-bit register per exact offset (lines 96-103, 128) and places it in lanes 0-3 (`csr_rdata = ID_VALUE`, `ctrl_word`, ... zero-extended). An aligned 8-byte access therefore reaches only the register in lanes 0-3; lanes 4-7 read 0 and their write data is ignored. CTRL, STATUS and ERR_INFO are reachable only through the unaligned offsets 0x004/0x00C/0x014, in the wrong lanes, which §5 says address the same 8-byte word (and which also shows BRG-BUG-001). |
| Test | `brg_csr_lanes_test` at DATA_W = 64 without `+waive_BRG_BUG_004` (`make known-bug`) |
| Expected | Read of 0x000 returns 0x00000001_A2B30001 (CTRL = 1, ID). Writing 0 to CTRL in lanes 4-7 (address 0x000, WSTRB 0xF0) disables the bridge, so the next APB-window read returns DECERR without an APB transfer. |
| Actual | `[BRG_SB_MISMATCH] RDATA 00000000a2b30001, expected 00000001a2b30001 \| READ addr=00000000`; after the CTRL write: `[BRG_SB_MISMATCH] 1 APB transfers, expected 0 \| READ addr=00001080`: the write was dropped and the bridge stayed enabled. |
| Fix | Decode the beat: with DATA_W = 64, use `csr_addr[11:3]` to select the register pair and place the register at offset +4 in lanes 4-7, for reads and for writes (with WSTRB[7:4]). |
| Effect in the regression | With `+waive_BRG_BUG_004`, a control-block access whose spec result differs from the RTL's exact-offset decode is counted (`waived004=`), and the model follows what the RTL did. Tests whose subject is not the register map program CTRL and TIMEOUT in a form both readings agree on (`csr_program`, testplan FD-2), so they run at both widths. |
