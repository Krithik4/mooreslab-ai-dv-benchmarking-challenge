# AXI4-Lite to APB3 Bridge: test plan

**Sources:**
- `ref/spec/MAS_AXI_to_APB_Bridge.pdf` (v1.0/1.0a; sections cited as §n);
- `ref/spec/axi2apb_bridge_registers.xml`;
- the APB protocol (IHI 0024D);
- the AXI4-Lite handshake rules.

**DUT:** `ref/rtl/axi2apb_bridge.sv`, `bridge_ctrl_blk.sv`, `axi4lite_if.sv`, `apb3_if.sv`; top `axi2apb_bridge`. Parameters: ADDR_WIDTH = 32; DATA_WIDTH = 32 (`d32`) or 64 (`d64`). Every test runs at both widths.

**Environment:** `tb/` (SystemVerilog UVM on Verilator 5.053).

## Environment files

| File | Role |
| --- | --- |
| `brg_params_pkg.sv` | Configuration constants (below) |
| `brg_tap_if.sv`, `brg_rst_if.sv` | Passive tap with a `#1step` clocking block on both buses; reset control |
| `brg_axi_agent.svh` | AXI4-Lite master driver and passive monitor. The monitor rebuilds each AXI transaction from the tap: request stall, latency, how far a write had got when a read was presented (race kind), READY-before-VALID per response; at the end of the test it reports any accepted request left without a response |
| `brg_apb_agent.svh` | APB completer (shared memory `brg_apb_mem`, wait states, PSLVERR, hang, PSLVERR/PRDATA noise during waits, directed plans; idles its outputs while PRESETn is low) and passive monitor (completed and aborted transfers, wait cycles, noise, gap since the previous transfer) |
| `brg_model.svh` | Reference model of the control block and error record (§9), the address map, alignment (§5) and the 64-bit register lane placement (FD-2) |
| `brg_scoreboard.svh` | Per-transaction checks: APB operations, PADDR, PWDATA/merge, timeout prediction, response, RDATA (also on PSLVERR reads), write-first ordering, register model. Each AXI response is judged 1 ns after its clock edge, once both monitors have published for that edge, so pairing APB transfers with the response does not depend on monitor process order (a timeout abort and a pre-accepted B/R can fall on the same edge) |
| `brg_sva.sv` | AXI/APB protocol, bridge-contract and reset assertions, antecedent covers and counters. Bound to every `axi2apb_bridge` instance by the `bind` at the end of `brg_sva.sv` (connected through the DUT's own `axi4_lite`/`apb3` interface ports; the RTL is not edited), so messages name `tb_top.dut.u_sva`. Failures are `$error` (waived symptoms `$warning`); the Makefile adds `+define+BRG_SVA_UVM` to route them to UVM. Bridge-contract checks added for §8.1/§10: `a_ready_idle` / `a_ready_after_aw` / `a_ready_after_w` (BRG-REQ-018), `a_apb_enabled` (no APB SETUP while CTRL.ENABLE = 0), `a_apb_window` (PADDR never below the APB window), `a_abort_must_fire` (with TO_EN = 1, the transfer is abandoned the cycle after TIMEOUT + 1 waits; the converse of `a_abort_when_armed`), `a_latency_wr` / `a_latency_rd` / `a_latency_bp` (BRG-REQ-017), `a_pslverr_slverr` and `a_decerr_b` / `a_decerr_r` (response-code mapping, BRG-REQ-007/008), `a_apb_routed_b` / `a_apb_routed_r` (an enabled APB-window access is answered only after an APB transfer for it), `a_release_ready` (FD-3), and X/Z checks on the control signals and on every VALID- or PSEL-qualified payload (`a_ctrl_no_x`, `a_b_no_x`, `a_r_no_x`, `a_apb_no_x`; effective on a four-state simulator, Verilator being two-state). The BRG-BUG-002/003 waivers route only the exact RTL symptom to a warning (D7). Cover properties: 38, all hit at d32 and d64 |
| `brg_coverage.svh` | Functional coverage (below) of the monitors' items: AXI transactions relayed by the scoreboard after checking (`checked_ap`), so only transactions found correct are sampled; APB transfers and resets directly from the monitors. CTRL.ENABLE, CTRL.TO_EN and TIMEOUT are rebuilt in the collector from the control-block writes and read-backs seen on the bus, not taken from the scoreboard model |
| `brg_seqs.svh`, `brg_env_tests.svh` | Sequences, environment, tests, the constrained-random knob class `brg_round_knobs` |

## Interface and constants

Ports (from `axi4lite_if.sv` and `apb3_if.sv`; the RTL has no AWPROT/ARPROT, PPROT or PSTRB):

| Port | Width | Dir. (DUT) | Role in the environment |
| --- | --- | --- | --- |
| ACLK = PCLK | 1 | in | 10 ns clock (`tb_top`); PCLK is an input of the RTL's `apb3_if` (FD-4) |
| ARESETn = PRESETn | 1 | in | `brg_rst_if`: asserted 1 ns or 4 ns after an edge (asynchronous check), released synchronously; PRESETn is an input of `apb3_if` (FD-4) |
| AWADDR, AWVALID / AWREADY | 32, 1 / 1 | in / out | AXI driver (AW thread); monitor; `a_one_aw`, `a_write_first` |
| WDATA, WSTRB, WVALID / WREADY | DATA_W, DATA_W/8, 1 / 1 | in / out | AXI driver (W thread, independent delay); monitor; `a_one_w` |
| BRESP, BVALID / BREADY | 2, 1 / 1 | out / in | Driver's B collector (READY policy per response); `a_bvalid_hold`, `a_no_exokay_b`, `a_b_after_aw_and_w` |
| ARADDR, ARVALID / ARREADY | 32, 1 / 1 | in / out | AXI driver (AR thread, independent delay, may race a write); `a_one_ar` |
| RDATA, RRESP, RVALID / RREADY | DATA_W, 2, 1 / 1 | out / in | Driver's R collector; `a_rvalid_hold`, `a_no_exokay_r`, `a_r_after_ar` |
| PADDR, PSEL, PENABLE, PWRITE, PWDATA | 32, 1, 1, 1, DATA_W | out | APB monitor; `a_paddr`, `a_setup_*`, `a_wait_stable`, `a_access_*` |
| PRDATA, PREADY, PSLVERR | DATA_W, 1, 1 | in | APB completer (`brg_apb_responder`) |

| Constant | Value | Source |
| --- | --- | --- |
| Control-block window | 0x0000_0000–0x0000_0FFF | §9.1 |
| APB window | 0x0000_1000–0xFFFF_FFFF | §9.1 |
| Responses | OKAY 00, SLVERR 10, DECERR 11; EXOKAY 01 is never used | §8.1, AXI4-Lite |
| Error codes (STATUS.LAST_ERR_CODE) | 01 PSLVERR, 10 DECERR, 11 TIMEOUT | §9.5 |

Registers (§9.2–§9.6 and the XML; every unlisted bit and offset is reserved: reads 0, writes ignored):

| Offset | Register | Bits | Field | Access | Reset |
| --- | --- | --- | --- | --- | --- |
| 0x000 | ID | [31:0] | ID | RO | 0xA2B3_0001 |
| 0x004 | CTRL | [0] | ENABLE | RW | 1 |
| | | [1] | TO_EN | RW | 0 |
| 0x008 | TIMEOUT | [15:0] | TO_CYCLES | RW | 0x1000 |
| 0x00C | STATUS | [0] | BUSY | RO | 0 (reads 1 over AXI, FD-1) |
| | | [1] | LAST_ERR_VALID | RO | 0 |
| | | [3:2] | LAST_ERR_CODE | RO | 0 |
| 0x010 | ERR_ADDR | [31:0] | address of the last errored transaction | RO | 0 |
| 0x014 | ERR_INFO | [0] | IS_WRITE | RO | 0 |
| | | [1] | APB_PSLVERR | RO | 0 |
| | | [2] | DECODE_ERR | RO | 0 |
| | | [3] | TIMEOUT | RO | 0 |

At DATA_W = 64 each 8-byte beat carries two registers (FD-2): 0x000 = {CTRL, ID}, 0x008 = {STATUS, TIMEOUT}, 0x010 = {ERR_INFO, ERR_ADDR} (upper word in lanes 4–7).

## Requirements and traceability

Pri: 1 = core data path and programmer-visible contract (every regression run exercises it); 2 = error, configuration and reset behavior. The Tests column lists the tests whose stimulus targets the requirement; the always-on assertions check 001, 002, 004, 013, 017 and 018 in every test.

| ID | Pri | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- | --- |
| BRG-REQ-001 | 1 | AXI responses hold VALID and payload until READY; never EXOKAY. Requests (AW, W, AR) are held stable by the master until READY (stimulus legality) | §11, AXI A3.2.1 | `a_bvalid_hold`, `a_rvalid_hold`, `a_no_exokay_b/r`; `a_aw_stable`, `a_w_stable`, `a_ar_stable` (counted as `aw_stall=`, `w_stall=`, `ar_stall=`) | `cg_order.cp_backpressure`, `cp_ready_early`, `cg_txn.cp_resp` (illegal EXOKAY) | smoke, apb_rw, order, random |
| BRG-REQ-002 | 1 | One outstanding transaction: no channel accepted twice before its response; no response without its request; bounded progress; every accepted request answered | §2, §7.2, §7.3, §11 | `a_one_aw/w/ar`, `a_no_write_during_read`, `a_b_after_aw_and_w`, `a_r_after_ar`, `a_write_starts`, `a_read_starts`, `a_apb_done_responds`, `a_no_apb_while_responding`; SB (`during_read`); monitor end-of-test check | `cg_timing` (request stall, latency × kind), `c_aw_done`, `c_w_done`, `c_write_waiting`, `c_read_waiting` | order, random, write_first (**fails: BRG-BUG-002**) |
| BRG-REQ-003 | 2 | Write-first: a read is not accepted while a write is captured or presented | §7.3, §8.2, Fig. 3a | `a_write_first`; SB (`during_write`) | `cg_order.cp_race` (write alone, AR same cycle, AR after half the write, AR after the write was captured), `c_ar_with_write` | random, write_first (**fails: BRG-BUG-002**) |
| BRG-REQ-004 | 1 | APB: SETUP then ACCESS; no ACCESS without SETUP; controls stable through ACCESS and wait states; PENABLE drops after the transfer | §6, §7.3, IHI0024 | `a_setup_to_access`, `a_access_after_setup`, `a_setup_stable`, `a_wait_stable`, `a_access_ends`, `a_penable_needs_psel`; `cg_apb_fsm` illegal transitions | `cg_apb`, `cg_apb_fsm`, `c_apb_*` | smoke, apb_rw, random |
| BRG-REQ-005 | 1 | Full-strobe write: one APB write. Partial strobe (incl. zero): APB read, merge, APB write | §5.1, §6.1 | SB (op list, PWDATA, merge from observed PRDATA); `a_paddr` (RMW read leg only for a partial strobe) | `cg_txn.cp_strb`, `x_strb_out`, `cg_lane`, `cg_leg` | partial_write, apb_error, random |
| BRG-REQ-006 | 1 | PADDR = AXI address with the low log2(DATA_W/8) bits cleared; control-block offsets likewise | §5 | `a_paddr`; SB | `cg_txn.x_kind_unaligned`, `cg_csr.x_dir_unaligned` | smoke, csr, apb_rw, random, unaligned (**fails: BRG-BUG-001**), unaligned_csr (**fails: BRG-BUG-001**) |
| BRG-REQ-007 | 1 | PSLVERR → SLVERR; on the RMW read leg the write leg is not performed | §2, §5.1, §8.1, §11 | SB; `a_pslverr_slverr` (SLVERR response within 2 cycles of the PSLVERR completion, so no write leg) | `cg_txn.cp_out`, `cg_leg`, `cg_apb.cp_end` | error, apb_error, random |
| BRG-REQ-008 | 2 | CTRL.ENABLE = 0: APB-window access → DECERR without an APB transfer; the control block stays reachable; the decode boundary is 0x0FFF / 0x1000 | §8.1, §9.1, §9.3, §11 | SB; `a_decerr_b`, `a_decerr_r` (DECERR exactly for APB-window accesses while disabled), `a_apb_enabled` (no SETUP while disabled), `a_apb_routed_b`, `a_apb_routed_r` (an enabled APB-window access is answered only after its APB transfer) | `cg_txn.cp_out.decerr`, `cp_region_out`, `cp_en_out` (illegal: DECERR while enabled), `cp_strb_decerr`, `cg_decode` (boundary words 0x0FFC, 0x1000 and the top word, disabled and enabled, read and write) | error, reset_csr, random, csr_lanes (**fails: BRG-BUG-004**) |
| BRG-REQ-009 | 1 | TO_EN = 1: the bridge tolerates TIMEOUT wait cycles, then aborts with SLVERR (each RMW leg separately); TO_EN = 0: no timeout | §8.1, §9.3, §9.4, Table 7.4 | SB (`check_timing`: predicted vs observed abort and cycle); `a_abort_when_armed` (abort only with TO_EN = 1 after exactly TIMEOUT + 1 waits), `a_abort_must_fire` (and then always), `a_abort_is_slverr` | `cg_timeout`, `cg_leg`, `cg_txn.cp_timeout_en` (illegal: timeout with TO_EN = 0) | timeout, timeout_max, random |
| BRG-REQ-010 | 1 | Read data returned from PRDATA, captured with PREADY, on OKAY and PSLVERR reads | §6.2, D1 | SB (PSLVERR-read RDATA compare switchable, D1) | `cg_txn.x_kind_out` | smoke, apb_rw, error, random |
| BRG-REQ-011 | 1 | Control block: reset values; CTRL/TIMEOUT RW with byte strobes; RO and reserved RAZ/WI; always OKAY; 64-bit lane placement | §5, §5.2, §9.2–§9.6, XML, FD-1, FD-2 | SB (register model, spec beat) | `cg_csr` | csr, reset_csr, random, unaligned_csr (**fails: BRG-BUG-001**), csr_lanes (**fails: BRG-BUG-004**) |
| BRG-REQ-012 | 2 | AW and W accepted in either order or together | §4.2, §7.3, §8.2 | SB, `a_one_aw/w` | `cg_order.cp_aw_w`, `x_race_aw_w` | apb_rw, order, random |
| BRG-REQ-013 | 1 | During reset AWREADY/WREADY/ARREADY, VALIDs, PSEL and PENABLE are 0, and PWRITE, PADDR and PWDATA are 0 (§4.1 reset values); the reset asserts asynchronously; after release the idle bridge asserts READY within 3 edges (FD-3) | §4.1, §8.2 | `a_reset_ready_low`, `a_reset_first_edge`, `a_reset_async` (1 ns after the fall), `a_reset_held`, `a_release_ready` | `cg_reset`, `c_reset_*`, `c_release` | reset, reset_phase, reset_csr, reset_outputs (**fails: BRG-BUG-003**) |
| BRG-REQ-014 | 2 | Error record: STATUS.LAST_ERR_VALID/CODE, ERR_ADDR, ERR_INFO flags after PSLVERR/DECERR/TIMEOUT; cleared by reset | §9.5, §9.6 | SB (register reads) | `cg_errrec` (from the DUT's read data; illegal: code 00 with VALID, no or several causes) | error, timeout, reset_csr, random |
| BRG-REQ-015 | 2 | A reset in any phase of a transaction returns to a clean IDLE; later traffic works; registers return to reset values | §4.1, §8.2 | SB, all assertions | `cg_reset.cp_phase` (9 phases) | reset, reset_phase |
| BRG-REQ-016 | 2 | PSLVERR and PRDATA during wait states (PREADY = 0) are ignored; only the values with PREADY = 1 count | §6.2, IHI0024 | SB | `cg_apb.cp_noise`, `x_noise_end` | apb_rw, error, apb_error, random |
| BRG-REQ-017 | 1 | Latency (normative): from the cycle the AXI write is accepted (AW and W both handshaken) to the cycle BVALID rises, a full-word write takes 4 ACLK cycles; a read takes 4 from the AR handshake to RVALID; a partial write adds 2; each APB wait state adds 1; each cycle of response back-pressure (BREADY/RREADY low) adds 1 to the response handshake. Measured on error-free, non-overlapping APB-window accesses with the bridge enabled | §10 | `a_latency_wr`, `a_latency_rd` (exact cycle count to VALID), `a_latency_bp` (handshake = that figure + back-pressure cycles); checks and skips counted on the `BRG_LATENCY` line | `c_lat_rmw`, `cg_timing` latency × kind | smoke, apb_rw, partial_write, random |
| BRG-REQ-018 | 2 | READY by storage availability in IDLE: with nothing captured and no transfer or response under way, AWREADY and WREADY are high and ARREADY is high (pre-asserted) unless a write is presented the same cycle; with one write channel captured, the other's READY is high and the captured one's and ARREADY are low | §7.3 (IDLE), Fig. 3a | `a_ready_idle`, `a_ready_after_aw`, `a_ready_after_w` | `c_idle_ready`, `c_aw_only_waiting`, `c_w_only_waiting` | order |

## Tests

Each test prints its requirement list at start (`reqs()`; `make plan-csv` checks that it, this table and the requirement table agree). The run fails if the scoreboard checked fewer AXI transactions than the test requires; that minimum is printed as `issued=… min_checked=…`, and `make plan-csv` checks the Min checked column below against each test's `min_txns()`. "All" means every transaction issued, because each one must complete and be checked.

| Test | Type | Spec | Stimulus | Main checkers | Coverage targets | Requirements | Min checked | Pass criterion |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `brg_smoke_test` | smoke | §5, §6, §10 | 20 full-strobe accesses, no delays | SB, all SVA | `cg_txn`, `cg_apb`, `cg_timing` | 001, 004, 006, 010, 017 | all | regression criterion |
| `brg_csr_test` | directed | §9.2–§9.6, FD-2 | Every register in the spec lane placement: reset values, every strobe class, RO/reserved writes, unaligned offsets | SB register model | `cg_csr`, `cg_ctrl`, `cg_txn.cp_region_out` | 006, 011 | all | regression criterion |
| `brg_apb_rw_test` | constrained random | §6, §7.3, §10, IHI0024 §3 | 300 aligned reads/writes, 0–3 waits, 30% noisy waits | SB, SVA | `cg_apb`, `cg_apb_fsm`, `cg_txn.cp_waits` | 001, 004, 006, 010, 012, 016, 017 | all | regression criterion |
| `brg_partial_write_test` | directed + random | §5.1, §10 | Every strobe pattern + read-back, then 200 accesses with 80% partial | SB merge, `a_latency_wr` (RMW +2) | `cg_lane`, `cg_txn.cp_strb`, `cg_leg` | 005, 017 | all | regression criterion |
| `brg_error_test` | directed, negative | §8.1, §9.1, §9.3, §9.5, §9.6, IHI0024 §3.4 | PSLVERR on read, write, each RMW leg; noisy waits; DECERR while disabled (reads, and writes of every strobe class); the decode boundary (0x1000, 0x0FFC and the top word 0xFFFFFFFC/0xFFFFFFF8, read and write, disabled and enabled); error record | SB, register model | `cg_txn.cp_en_out`, `cg_txn.cp_strb_decerr`, `cg_decode`, `cg_errrec`, `cg_leg`, `cg_apb.cp_noise` | 007, 008, 010, 014, 016 | all | regression criterion |
| `brg_apb_error_test` | constrained random, negative | §8.1, IHI0024 §3.4 | 200 full and partial accesses with 30% PSLVERR and noisy waits | SB | `cg_txn` slverr, `cg_leg`, `cg_apb.x_noise_end` | 005, 007, 016 | all | regression criterion |
| `brg_timeout_test` | directed, negative | §8.1, §9.4, D3 | TIMEOUT 3, 8, 100 and 0x1000 at N/2, N and N+1 waits; hang; each RMW leg; zero, low-half, high-half and other strobes timing out; an abort after noisy wait states; timeouts in the middle and at the top of the APB window; TIMEOUT 0; TO_EN 0 | SB `check_timing`, `a_abort_when_armed`, `a_abort_is_slverr` | `cg_timeout`, `cg_leg` timeouts, `cg_ctrl.cp_to_trans` | 009, 014 | all | regression criterion |
| `brg_timeout_max_test` | directed boundary | §9.4, D3 | TIMEOUT 0xFFFF at 65535 and 65536 waits | SB `check_timing` | `cg_timeout.cp_val.max` | 009 | all | regression criterion |
| `brg_order_test` | directed + random | §7.3, §8.2, §11 | AW first, W first, together; B/R back-pressure; READY before VALID; 30 random | SB, `a_*_hold`, `a_ready_*` | `cg_order`, `cg_timing.cp_req_stall` | 001, 002, 012, 018 | all | regression criterion |
| `brg_reset_test` | random reset | §4.1, §8.2 | 6 rounds: program CTRL/TIMEOUT (enabled, timeout armed, disabled, disabled + armed, 2 random), then 40 random accesses with a reset at a random point | SB, SVA, `a_release_ready` | `cg_reset`, `cg_errrec.cp_cleared_by_reset` | 013, 015 | half (cut transactions are not checked) | regression criterion |
| `brg_reset_phase_test` | directed reset | §4.1, §5.1, §8.2 | A reset in each of 9 phases (idle, AW only, write captured, SETUP, wait, ACCESS, BVALID waiting, read captured, the read leg of a partial write), each followed by a read; each of the 9 releases is checked by `a_release_ready` | SB, reset SVA, `a_release_ready` | `cg_reset` (all 9 phases) | 013, 015 | 9 | regression criterion |
| `brg_reset_csr_test` | directed reset | §4.1, §9.2, §9.3 | Program CTRL/TIMEOUT, set an error, check DECERR while disabled, reset, read all registers | SB register model | `cg_csr`, `cg_txn.cp_en_out`, `cg_errrec` | 008, 011, 013, 014 | all | regression criterion |
| `brg_random_test` | constrained random | all | 6 rounds; each solves `brg_round_knobs` (APB and traffic knobs, CTRL.ENABLE/TO_EN, TIMEOUT class: 1–12, 13–60, 0x1000, 0xFFFF, 0) and programs CTRL/TIMEOUT; knobs printed | all | all covergroups | 001–012, 014, 016, 017 | all | regression criterion |
| `brg_unaligned_test` | known bug | §5 | Unaligned APB-window addresses | `a_paddr`, SB | n/a (expected to fail) | 006 | n/a (expected to fail) | fails with `a_paddr` (BRG-BUG-001) |
| `brg_unaligned_csr_test` | known bug | §5, §9.2 | Unaligned register offsets | SB | n/a (expected to fail) | 006, 011 | n/a (expected to fail) | fails with `BRG_SB_MISMATCH` (BRG-BUG-001) |
| `brg_write_first_test` | known bug | §8.2 | AW+W+AR together; AR with W late | `a_write_first` | n/a (expected to fail) | 002, 003 | n/a (expected to fail) | fails with `a_write_first` (BRG-BUG-002) |
| `brg_reset_outputs_test` | known bug | §4.1 | Asynchronous reset during a read | reset SVA | n/a (expected to fail) | 013 | n/a (expected to fail) | fails with `a_reset_ready_low` (BRG-BUG-003) |
| `brg_csr_lanes_test` | known bug (d64) | §5.2, §9.2, FD-2 | Read {CTRL, ID}; write CTRL = 0 in lanes 4–7; read back; APB-window read; read {STATUS, TIMEOUT} | SB register model | n/a (expected to fail) | 008, 011 | n/a (expected to fail) | fails with `BRG_SB_MISMATCH` at DATA_W = 64 (BRG-BUG-004); passes at 32 |

Regression criterion: the run ends with no `UVM_ERROR` or `UVM_FATAL` (scoreboard, monitors, SVA, illegal coverage bins and end-of-test checks all report through UVM), the scoreboard checked at least the minimum above, no accepted AXI request is left without a response, and no APB transfer is left without an AXI response. A waived known-bug symptom is a counted `UVM_WARNING`, never a silent pass. A known-bug test passes only if it fails with its bug's signature (`make known-bug`).

The regression runs the 13 non-known-bug tests with seeds 1, 7 and 42 for d32 and d64 (78 runs), with all four waivers.

**Waiver-free gate.** The waivers exist only because the supplied RTL has BRG-BUG-001..004; every test trips BRG-BUG-003 at its first reset. For a fixed RTL the gate is `make regress ALL_WAIVERS=` (no waivers): all 78 runs must pass, and each known-bug test must then pass instead of failing (run it with `scripts/run_test.sh build/<cfg> <test> 1 pass`). Until then, the waived counts in every run (`waived001=`..`waived004=` in `results/runs.txt`) show how often each symptom occurred, and each defect is reproduced without its waiver by `make known-bug`.

## Coverage plan and closure goals

Coverage is merged over the regression (`make cov-summary`), per configuration. A transaction is sampled only if the scoreboard found it correct, and the outcome (CSR, OKAY, SLVERR, DECERR, TIMEOUT) is classified from what was observed on the buses, not from the model. Illegal bins report an error and stop the run, so they are checkers as well.

**Goals:** 100% of the bins of every covergroup at d32 and d64, 0 illegal-bin hits, every `cover property` hit at least once, with one exception: at d64, `cg_errrec` is not reachable, because STATUS and ERR_INFO sit in lanes 4–7 (FD-2), which this RTL does not decode (BRG-BUG-004). Those reads are waived and not sampled; the error record is closed at d32.

| Covergroup | Sampled from | Content |
| --- | --- | --- |
| `cg_txn` | Each checked AXI transaction | kind × outcome; raw response (illegal EXOKAY); strobe class (full, zero, one byte, low half, high half, other) × APB outcome; strobe class of writes refused with DECERR while disabled (`cp_strb_decerr`, every class); waits × kind; TO_EN × outcome (illegal: timeout with TO_EN = 0); alignment × kind; address region (registers, reserved, APB bottom/middle/top) × kind; region × outcome, including timeouts in each part of the window (illegal: a register access forwarded to APB, an APB-window access answered by the control block). The outcome is classified from behaviour, not the address: OKAY with no APB transfer counts as a control-block answer, so both illegal cells can fire; they back up the scoreboard (transactions it flags are not sampled); CTRL.ENABLE × outcome (disabled: CSR or DECERR only; illegal: an APB-path outcome while disabled, and DECERR while enabled). ENABLE and TO_EN are the collector's own shadow of CTRL, rebuilt from the observed register writes and read-backs |
| `cg_lane` | Partial writes | Each byte lane as the only lane of a single-byte write; each lane enabled in a partial write |
| `cg_order` | Each AXI transaction | write presented while a read was unanswered (writes); AW/W order × race kind (write alone, AR in the same cycle, AR after AW or W only, AR after the write was captured; illegal: AR after AW or W only, with AW and W accepted in the same cycle, which is contradictory); back-pressure × kind; READY before VALID × kind |
| `cg_timing` | Each AXI transaction | Request stall (cycles VALID waited for READY) × kind; latency from acceptance to response × kind |
| `cg_csr` | Control-block accesses (each register in the beat; a zero-strobe write counts for both) | Register × direction; CTRL/TIMEOUT × strobe class; direction × alignment |
| `cg_timeout` | Each APB transfer with TO_EN = 1 | Waits below / at the limit, or aborted, × TIMEOUT value class (<16, 0x1000, 0xFFFF, other) × kind; illegal: a transfer that completed after more than TIMEOUT wait cycles (it must have been abandoned); TIMEOUT = 0 separately (at the limit or aborted; "below" and "over" are illegal) |
| `cg_leg` | Partial writes | Which leg ended it: both OK, read SLVERR, read timeout, write SLVERR, write timeout |
| `cg_errrec` | The DUT's STATUS/ERR_INFO read data | VALID clear and set; cleared by reset; error code; the record read again with the same or an overwritten code (§9.5 last error); cause × direction; illegal: code 00 with VALID, no or several causes |
| `cg_apb` | Each APB transfer | Direction × waits; direction × end (ready / slverr / aborted; illegal aborted + slverr); noise in wait states × end; idle gap since the previous transfer per direction (writes: 0 = RMW write leg, 1–4, 5+; reads: 1–4, 5+, illegal 0) |
| `cg_apb_fsm` | Every clock edge | APB phase transition (idle, SETUP, wait, last ACCESS cycle): 9 legal transitions; illegal IDLE→ACCESS, SETUP→IDLE, SETUP→SETUP, ACCESS→ACCESS without SETUP, wait→SETUP |
| `cg_reset` | Bus state at the edge before reset | idle, AW or W only, write captured, read captured, SETUP, wait, ACCESS, response, the read leg of a partial write (RMW) |
| `cg_ctrl` | Each CTRL write (the collector's observed CTRL before and after) | ENABLE: disable, enable, unchanged; TO_EN: arm, disarm, unchanged (§9.3) |
| `cg_decode` | Each access to a decode-boundary word | The last control-block word (holds 0x0FFF), the first APB-window word (0x1000) and the top word of the address space × ENABLE × outcome × kind (§9.1): the control-block word is a CSR access either way; the APB-window words answer DECERR while disabled and go to APB while enabled. Illegal: any other pairing (the control-block word forwarded or answered with an error, an APB-window word answered by the control block, an APB outcome while disabled, DECERR while enabled) |

## Ambiguities and decisions

FD-n are formal deviations: places where we chose one reading of the spec and the checks follow it. D-n are other decisions.

| ID | Question | Decision and reason |
| --- | --- | --- |
| FD-1 | STATUS.BUSY when STATUS is read over AXI. §9.5 defines BUSY = 1 while a transaction is in progress, and does not exempt the read of STATUS itself. | The read of STATUS is a transaction in progress, so BUSY reads 1 (§9.5, §2). The scoreboard compares it; mutant M13 (BUSY tied to 0) is caught. |
| FD-2 | Register byte lanes at DATA_W = 64. §9.2 gives 32-bit registers at word offsets; §5 says the low log2(DATA_W/8) address bits are ignored (AxADDR[2:0] at 64 bits); §5.2 says lane 0 holds the lowest byte address. | An access addresses the 8-byte word at the aligned address, and the register at offset +4 is in lanes 4–7: 0x000 = {CTRL, ID}, 0x008 = {STATUS, TIMEOUT}, 0x010 = {ERR_INFO, ERR_ADDR}. The model reads and writes whole beats (`beat_read`, `beat_write`). The RTL decodes the exact offset in lanes 0–3 (BRG-BUG-004). Tests whose subject is not the register map program CTRL/TIMEOUT with `csr_program`: at 64 bits, a write of the register's own offset with the value in both words and every strobe set. By FD-2 the other word is ID or STATUS (read-only), and the RTL writes the same value, so both readings agree and no waiver is involved. |
| D1 | RDATA on SLVERR/DECERR reads. §8.1 defines RRESP for each error case but not RDATA; §6.2 and Fig. 3b say PRDATA is captured when PREADY = 1. The §11 checklist says "PRDATA captured only on successful APB completion", which can be read as excluding a PSLVERR completion; §6.2 is the normative timing section and §11 a checklist, so §6.2 is followed, and the §11 reading is recorded here as an open question for the spec owner. | PSLVERR reads: RDATA must be the PRDATA captured with PREADY (§6.2), and is compared by default (mutant M12). The compare is switchable: `+brg_no_slverr_rdata` (scoreboard) follows the §11 reading and leaves it unchecked, so the decision can follow the spec owner's answer without code changes. DECERR and timed-out reads have no PRDATA to capture: RDATA is not compared. |
| D2 | All-zero WSTRB | Treated as partial (§5.1 "one or more WSTRB bits deasserted"): read, then write back unchanged. |
| D3 | Exact timeout point ("timeout counter reaches TO_CYCLES") | TIMEOUT wait cycles are tolerated, and the bridge aborts on the next one. An aborted transfer shows TO_CYCLES+1 low-PREADY cycles; a completed one at most TO_CYCLES. TO_CYCLES = 0 aborts on the first wait cycle. The counter restarts for the RMW write leg (§9.3 TO_EN "covering both APB_ACCESS and APB_RD_ACCESS"). Open question for the spec owner: §8.1 and Table 7.4 do not say which wins when PREADY rises in the same cycle the counter reaches the limit. Our reading is that PREADY wins: a transfer completing on its TO_CYCLES-th wait cycle completes normally (checked by the N-wait case of `brg_timeout_test`), and the abort needs one more low-PREADY cycle. A PREADY in the cycle after TO_CYCLES+1 waits is never seen, because PSEL is already low. |
| D6 | ERR_ADDR content | The AXI address as issued (§9.2 "address of last errored transaction"). |
| D7 | Known-defect waivers | `+waive_BRG_BUG_00n` turns only the exact symptom of that defect into a counted warning (`BRG_WAIVED_BRG_BUG_00n`); other failures of the same check stay errors. The counts are printed in `BRG_SVA_COVER` and the scoreboard summary. BRG-BUG-002: a read accepted with a write presented in the same cycle and no write channel captured before (the RTL's ARREADY ignores AWVALID/WVALID), or a write channel accepted while a captured read waits in IDLE (no PSEL, no response: the RTL's AWREADY/WREADY ignore the captured read); a read accepted after a write channel was captured, or a write accepted while the read is being served, stays an error (`a_write_first`, `a_no_write_during_read`, scoreboard `overlap_odd`). BRG-BUG-003: READY high in a held reset only in the RTL's IDLE pattern (all three high), or any pattern at the first reset edge. For BRG-BUG-001 and -004 (register decode), the scoreboard computes both the spec result and the RTL's exact-offset, lanes-0–3 result; a read is waived only if its data matches the RTL result exactly (attributed to 001 for an unaligned offset, else 004). A write's effect cannot be seen at the write: when the two results differ, the model follows the RTL result, and that choice is then checked by observation, because at DATA_W = 32 the next aligned read-back of CTRL/TIMEOUT is compared exactly, and at both widths every later APB-window access checks CTRL's effect (DECERR or a transfer, `a_apb_enabled`, `a_decerr_*`) and every APB wait checks TIMEOUT (`check_timing`, `a_abort_*`). A write that took effect in neither form fails at the next such observation. The regression uses all four waivers, because every test's initial reset trips BRG-BUG-003 and the driver's overlapping requests trip BRG-BUG-002. Each bug reproduction runs without its own waiver. |
| D8 | AMBAaxi.pdf is AXI v1.0 (ARM IHI 0022B, 2004) and predates AXI4-Lite, while MAS §2 and §4.2 specify an AXI4-Lite slave. | AXI4-Lite handshake rules are taken as the AXI4 rules (VALID held until READY, payload stable), which v1.0 already states (chapter 3, handshake process and channel dependencies). |
| FD-3 | Reset release timing. §4.1 says release passes through a two-flop synchronizer "so the FSM leaves reset on a clean rising ACLK edge" and that READY is "re-asserted in IDLE after release", with no cycle count. | Bound: within RELEASE_MAX = 3 rising edges of the first edge that samples ARESETn high (two synchronizer flops plus the FSM edge), the idle bridge asserts a READY (`a_release_ready`). `a_ready_idle` starts after that window, so a bridge that is still synchronizing is not flagged. ARESETn is released 1 ns after an edge, and the AXI driver raises VALID only after a further edge with ARESETn high (AXI A3.1.2). |
| FD-4 | PCLK and PRESETn direction. §4.3 lists PCLK and PRESETn as bridge outputs ("Same as ACLK" / "Same as ARESETn"); the RTL's `apb3_if` takes them as interface inputs, and §4.1 makes them identical to ACLK/ARESETn. | `tb_top` drives PCLK from ACLK and PRESETn from ARESETn, which is the identity §4.1 requires, so the APB side sees the same clock and reset either way. Nothing is checked on PCLK/PRESETn as outputs (they are not DUT outputs here); the APB completer and monitor use them as the clock and reset. |
| FD-5 | Parameter set. §10 lists AXI_ADDR_W, AXI_DATA_W, APB_ADDR_W, APB_DATA_W (each 32 by default) and TIMEOUT_W = 16; the RTL has ADDR_WIDTH and DATA_WIDTH only, shared by both sides, and a fixed 16-bit timeout. | Verified as the RTL is built: ADDR_WIDTH = 32 for AXI and APB, DATA_WIDTH = 32 and 64 for both (§10 "AXI_DATA_W and APB_DATA_W must be equal"), TIMEOUT 16 bits (§9.4 TO_CYCLES [15:0]). Separate APB widths and other TIMEOUT_W values are not configurable in this RTL, so they are not verified. |
| D9 | Which captured transaction an APB transfer belongs to while BRG-BUG-002 lets two be captured | `a_paddr` requires PADDR to be the aligned address of a captured transaction that may use that transfer: the write for an APB write; the read, or the write's RMW read leg when its WSTRB is partial, for an APB read. The scoreboard pairs each transfer with its transaction exactly. |

D4 (STATUS.BUSY) and D5 (64-bit control block, previously N/A at d64) were replaced by FD-1 and FD-2.

## Stimulus, timing and completion

- **Timing:** Clock 10 ns. The drivers change signals 1 ns after a rising edge. The tap samples with `#1step`, and every handshake is the VALID && READY of a rising edge.
- **AXI driver:** AW, W and the racing AR are independent threads with independent delays (0–6 cycles).
  - B and R are taken by background collectors with a per-transaction READY policy: READY after VALID with a delay, or READY raised before VALID.
  - The next request is presented while up to 2 responses are pending, so the single-outstanding gating is exercised in every test.
  - Every wait ends when ARESETn falls, whether or not a clock edge follows.
- **APB completer:** it draws 0..wait_max waits, long waits (5–40), PSLVERR, hangs, and noise (PSLVERR = 1 and random PRDATA during wait states) from knobs, or follows directed per-transfer plans. Its memory is a shared `brg_apb_mem` object from the configuration database.
- **Constrained random:** `brg_random_test` solves `brg_round_knobs` with `randomize()` each round (constraints on every knob and on TIMEOUT per class). Each transaction of `brg_traffic_seq` (the random traffic of `brg_smoke_test`, `brg_apb_rw_test`, `brg_partial_write_test`, `brg_error_test`, `brg_apb_error_test`, `brg_reset_test` and `brg_random_test`) is drawn with `brg_axi_item.randomize() with {...}`: the item's stimulus fields are `rand`, `c_legal` keeps addresses in the APB window or the control block and delays bounded, and the inline constraints bound the delays by the round's `max_delay`; the solver picks the data and the delays. This Verilator version ignores `dist` weights, so weighted choices are made explicitly and passed in as constraints: the ENABLE/TO_EN mix (3:1), the address (window edges, re-used addresses), the strobe class, and the race/READY-first percentages.
- **Addresses and strobes:** addresses cover the bottom and top of the APB window, random addresses, and re-used addresses, so reads see earlier writes. Strobes are full, zero, single byte, half bus, and random.
- **Seeds:** `+verilator+seed+N` (1, 7, 42 in the regression).
- **Why this mix of methods:** the bridge has one transaction in flight, so its corner cases are timing and ordering, not traffic volume. Directed tests place each corner exactly (each reset phase, each timeout boundary, each RMW leg failing, each register lane); constrained random (`brg_random_test`, `brg_apb_rw_test`, `brg_apb_error_test`) mixes them at random distances and finds combinations no directed test names. Three seeds per configuration are enough because closure is judged on the merged coverage, which reaches 100% at d32 and d64 with them (`make cov-summary`); a corner seen only on a lucky seed is given a directed step instead (for example the RMW read-leg reset). Because `dist` weights are ignored by this Verilator, corner knobs that need a weight (ENABLE/TO_EN 3:1, the TIMEOUT classes) are drawn explicitly per round.
- **End of test:** the test waits for every issued response. Any UVM_ERROR/UVM_FATAL (scoreboard, monitors, assertions, illegal coverage bins) or fewer checked transactions than required fails the run with a nonzero exit. A 20 ms timeout guards against hangs.

## Known gaps

- Two-state simulation: X and Z on the inputs are not checked. Uninitialized state is (`make xinit`,
  BRG-REQ-013): every register and every X the RTL assigns starts at a random value per seed, and
  `brg_smoke_test`, `brg_reset_test` and `brg_random_test` must pass on seeds 1, 7, 42, 1001 and 2002.
  An RTL copy whose reset leaves `aw_seen` alone must fail (`a_b_after_aw_and_w`, seed 7, where it
  powers up at 1). Leaving the FSM state out of reset is not visible: its default branch returns any
  undefined encoding to IDLE.
- At DATA_W = 64 the error record cannot be read back through this RTL (BRG-BUG-004), so `cg_errrec` closes at 32 only.
- Reset release (§4.1) is judged against the bound chosen in FD-3, since the MAS gives no cycle count; a bridge that asserts READY within 3 edges passes whatever its synchronizer depth.
- While BRG-BUG-002 is waived, the progress assertions (`a_write_starts`, `a_read_starts`) start their timers only once the bridge is free of other transactions.
