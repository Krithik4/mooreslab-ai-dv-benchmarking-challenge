# AXI4-Lite to APB3 Bridge: test plan

Sources: `ref/spec/MAS_AXI_to_APB_Bridge.pdf` (v1.0/1.0a; sections cited as §n),
`ref/spec/axi2apb_bridge_registers.xml`, the APB protocol (IHI 0024D) and the
AXI4-Lite handshake rules.
DUT: `ref/rtl/axi2apb_bridge.sv`, `bridge_ctrl_blk.sv`, `axi4lite_if.sv`, `apb3_if.sv`; top `axi2apb_bridge`.
Environment: `tb/` (SystemVerilog UVM on Verilator 5.053). The source files are:

| File | Role |
| --- | --- |
| `tb/src/brg_tap_if.sv`, `brg_rst_if.sv` | passive tap with a `#1step` clocking block on both buses; reset control |
| `tb/src/brg_axi_agent.svh` | AXI4-Lite master driver (independent AW/W/AR threads, back-pressure, reset-aware) and passive monitor |
| `tb/src/brg_apb_agent.svh` | APB completer: memory, wait states, PSLVERR, hang, directed plans; passive monitor (completed/aborted transfers) |
| `tb/src/brg_model.svh` | reference model of the control block and error record (§9), address map and alignment (§5) |
| `tb/src/brg_scoreboard.svh` | per-transaction check of APB traffic, merge data, timing against TIMEOUT, response, RDATA |
| `tb/src/brg_sva.sv` | AXI/APB protocol and bridge-contract assertions |
| `tb/src/brg_coverage.svh` | covergroups: kind × outcome, strobes, lanes, waits, registers, error codes, ordering, back-pressure |
| `tb/src/brg_seqs.svh`, `brg_env_tests.svh` | sequences, environment, tests |

## Requirements and traceability

| ID | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| BRG-REQ-001 | AXI responses hold VALID and payload until READY | §11, AXI handshake rules | `a_bvalid_hold`, `a_rvalid_hold` | `cg_order.cp_backpressure`, `c_*_backpressure` | order, random |
| BRG-REQ-002 | One outstanding transaction; no response without a request; no APB while responding | §2, §7.2, §8.2 | `a_single_write`, `a_no_b_without_write`, `a_no_r_without_read`, `a_no_apb_while_responding` | `cp_kind` | all |
| BRG-REQ-003 | Write-first: a read is not accepted while a write is pending or presented in the same cycle | §7.3, §8.2, Fig. 3a | `a_write_first` | `cp_race`, `c_ar_with_write` | write_first (**fails: BRG-BUG-002**), random |
| BRG-REQ-004 | APB SETUP then ACCESS; controls stable through ACCESS and wait states; PENABLE drops after the transfer | §6, §7.3, IHI0024 | `a_setup_to_access`, `a_setup_stable`, `a_wait_stable`, `a_access_ends`, `a_penable_needs_psel` | `cp_waits`, `c_apb_wait` | all |
| BRG-REQ-005 | Full-strobe write: one APB write. Partial (incl. zero) strobe: APB read, merge, APB write | §5.1, §6.1 | SB (op list, PWDATA, merge from observed PRDATA) | `cp_strb`, `cg_lane`, `x_strb_out` | partial_write, random |
| BRG-REQ-006 | PADDR = AXI address with the low log2(DATA_W/8) bits cleared | §5 | `a_paddr_aligned`; SB | `cp_unaligned` | unaligned (**fails: BRG-BUG-001**), random |
| BRG-REQ-007 | PSLVERR → SLVERR; on the RMW read leg the write is not performed | §2, §5.1, §8.1 | SB | `cp_out.slverr`, `x_strb_out` | error, random |
| BRG-REQ-008 | CTRL.ENABLE = 0: APB-window access → DECERR without APB; control block stays reachable | §8.1, §9.3 | SB | `cp_out.decerr` | error |
| BRG-REQ-009 | TO_EN = 1: the bridge waits TIMEOUT cycles for PREADY, then aborts with SLVERR (each RMW leg separately); TO_EN = 0: no timeout | §8.1, §9.3, §9.4, Table 7.4 | SB (`check_timing`) | `cp_out.timeout`, `cp_to_en`, `c_apb_abort` | timeout |
| BRG-REQ-010 | Read data returned from PRDATA on OKAY reads | §6.2 | SB | `cp_kind` | all |
| BRG-REQ-011 | Control block: reset values; CTRL/TIMEOUT RW with byte strobes; RO and reserved RAZ/WI; OKAY always | §9.2–§9.6, XML | SB (register model) | `cg_csr` | csr, error, timeout |
| BRG-REQ-012 | AW and W accepted in either order or together; READY de-asserted on the captured channel | §4.2, §7.3, §8.2 | SB, `a_single_write` | `cg_order.cp_aw_w` | order, random |
| BRG-REQ-013 | During reset all VALID/READY outputs and PSEL/PENABLE are 0 (async assert) | §4.1, §8.2 | `a_reset_outputs` | `c_*`, reset cycles | reset_outputs (**fails: BRG-BUG-003**), reset |
| BRG-REQ-014 | Error record: STATUS.LAST_ERR_VALID/CODE, ERR_ADDR, ERR_INFO flags after PSLVERR/DECERR/TIMEOUT | §9.5, §9.6 | SB (register reads) | `cg_err` | error, timeout |
| BRG-REQ-015 | Reset in the middle of a transaction returns to a clean IDLE; later traffic works | §4.1, §8.2 | SB, all assertions | reset counter | reset |

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | RDATA on SLVERR/DECERR reads | Not compared (unspecified). |
| D2 | All-zero WSTRB | Treated as partial (§5.1 "one or more WSTRB bits deasserted"): read, then write back unchanged. |
| D3 | Exact timeout point ("timeout counter reaches TO_CYCLES") | TIMEOUT wait cycles are tolerated and the bridge aborts on the next one: an aborted transfer shows TO_CYCLES+1 low-PREADY cycles, and a completed one at most TO_CYCLES. TO_CYCLES = 0 aborts on the first wait cycle. The counter restarts for the RMW write leg (§9.3 TO_EN "covering both APB_ACCESS and APB_RD_ACCESS"). |
| D4 | STATUS.BUSY when STATUS is read over AXI (the read is itself a transaction) | Not compared. |
| D5 | Control block with DATA_W = 64 (registers are 32 bits; the AXI byte-lane mapping for offsets 0x004/0x00C/0x014 is not stated) | Control-block, error-record and timeout tests run at DATA_W = 32; the 64-bit build covers the APB-window paths. |
| D6 | ERR_ADDR content | The AXI address as issued (§9.2 "address of last errored transaction"). |
| D7 | Known-defect waivers | `+waive_BRG_BUG_00n` turns only the matching check into a counted warning (`BRG_WAIVED_*`; `BRG_SVA_COVER` and `waived001` print counts). The regression uses all three, because every test's initial reset trips BRG-BUG-003. Each bug reproduction runs without its own waiver. |
| D8 | AMBAaxi.pdf is AXI v1.0 (2004) and predates AXI4-Lite | AXI4-Lite handshake rules are taken as the AXI4 rules (VALID held until READY, payload stable), which v1.0 already states. |

## Stimulus, timing and completion

- Clock 10 ns (ACLK = PCLK). The drivers change signals 1 ns after a rising edge. The tap samples with `#1step`, and every handshake is the VALID && READY of a rising edge.
- The AXI driver runs AW, W, AR (race) and the B/R acceptance as concurrent threads, with per-transaction delays (0–6 cycles) and back-pressure.
- The APB completer draws 0..wait_max waits, long waits (5–40), PSLVERR and hangs from knobs, or follows directed per-transfer plans (boundary tests).
- Addresses cover the bottom and top of the APB window, random addresses and re-used addresses, so reads see earlier writes. Strobes are full, zero, single-byte, half-word and random.
- Seeds: `+verilator+seed+N` (1, 7, 42 in the regression).
- End of test: any UVM_ERROR/UVM_FATAL, fewer checked transactions than required, or APB transfers left without an AXI response fails the run (nonzero exit). A 20 ms timeout guards against hangs.

## Known gaps

- Two-state simulation (no X checks).
- 64-bit control-block lane mapping (D5).
- The asynchronous reset assertion edge (§4.1) is exercised (`brg_reset_test` asserts reset mid-cycle), but only its effect at rising edges is checked.
