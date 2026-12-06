# AXI4-Lite to APB3 Bridge: test plan

**Sources:**
- `ref/spec/MAS_AXI_to_APB_Bridge.pdf` (v1.0/1.0a; sections cited as §n);
- `ref/spec/axi2apb_bridge_registers.xml`;
- the APB protocol (IHI 0024D);
- the AXI4-Lite handshake rules.

**DUT:** `ref/rtl/axi2apb_bridge.sv`, `bridge_ctrl_blk.sv`, `axi4lite_if.sv`, `apb3_if.sv`; top `axi2apb_bridge`. Parameters: ADDR_WIDTH = 32; DATA_WIDTH = 32 (`d32`) or 64 (`d64`).

**Environment:** `tb/` (SystemVerilog UVM on Verilator 5.053).

## Environment files

| File | Role |
| --- | --- |
| `brg_params_pkg.sv` | Configuration constants (below) |
| `brg_tap_if.sv`, `brg_rst_if.sv` | Passive tap with a `#1step` clocking block on both buses; reset control |
| `brg_axi_agent.svh` | AXI4-Lite master driver and passive monitor (rebuilds AXI transactions from the tap) |
| `brg_apb_agent.svh` | APB completer (memory, wait states, PSLVERR, hang, PSLVERR/PRDATA noise during waits, directed plans) and passive monitor (completed and aborted transfers) |
| `brg_model.svh` | Reference model of the control block and error record (§9), the address map, and alignment (§5) |
| `brg_scoreboard.svh` | Per-transaction checks: APB operations, PWDATA/merge, timeout prediction, response, RDATA, write-first ordering, error record |
| `brg_sva.sv` | AXI/APB protocol, bridge-contract and reset assertions, antecedent covers and counters |
| `brg_coverage.svh` | Functional coverage (below) |
| `brg_seqs.svh`, `brg_env_tests.svh` | Sequences, environment, tests |

## Interface and constants

| Port group | Signals | Role in the environment |
| --- | --- | --- |
| Clock/reset | ACLK = PCLK (10 ns), ARESETn = PRESETn (active low) | `brg_rst_if`: synchronous release; assertion at 1 ns or 4 ns after an edge |
| AXI4-Lite completer | AW, W, B, AR, R channels | Driven by `brg_axi_driver`; observed by `brg_axi_monitor` and `brg_sva` |
| APB3 requester | PADDR, PSEL, PENABLE, PWRITE, PWDATA, PRDATA, PREADY, PSLVERR | Answered by `brg_apb_responder`; observed by `brg_apb_monitor` and `brg_sva` |

| Constant | Value | Source |
| --- | --- | --- |
| Control-block window | 0x0000_0000–0x0000_0FFF | §9.1 |
| APB window | 0x0000_1000–0xFFFF_FFFF | §9.1 |
| ID | 0xA2B3_0001 | §9.2 |
| Register offsets | ID 0x000, CTRL 0x004, TIMEOUT 0x008, STATUS 0x00C, ERR_ADDR 0x010, ERR_INFO 0x014; the rest is reserved (RAZ/WI) | §9.2–§9.6, XML |
| Reset values | CTRL = 0x1 (ENABLE = 1, TO_EN = 0), TIMEOUT = 0x1000, error record 0 | §9.3–§9.6 |
| Responses | OKAY 00, SLVERR 10, DECERR 11; EXOKAY 01 is never used | §8.1, AXI4-Lite |
| Error codes (STATUS.LAST_ERR_CODE) | 01 PSLVERR, 10 DECERR, 11 TIMEOUT | §9.5 |

## Requirements and traceability

| ID | Requirement | Source | Checked by | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| BRG-REQ-001 | AXI responses hold VALID and payload until READY; never EXOKAY | §11, AXI | `a_bvalid_hold`, `a_rvalid_hold`, `a_no_exokay_b/r` | `cg_order.cp_backpressure`, `cp_ready_early`, `cg_txn.cp_resp` (illegal EXOKAY) | order, all |
| BRG-REQ-002 | One outstanding transaction: no channel accepted twice before its response; no response without its request; bounded progress | §2, §7.2, §7.3, §11 | `a_one_aw/w/ar`, `a_no_write_during_read`, `a_b_after_aw_and_w`, `a_r_after_ar`, `a_write_starts`, `a_read_starts`, `a_apb_done_responds`, `a_no_apb_while_responding` | `c_aw_done`, `c_w_done`, `c_write_waiting`, `c_read_waiting` | all (the driver issues the next request before the previous response) |
| BRG-REQ-003 | Write-first: a read is not accepted while a write is captured or presented | §7.3, §8.2, Fig. 3a | `a_write_first`; SB (`during_write`) | `cg_order.cp_race`, `c_ar_with_write` | write_first (**fails: BRG-BUG-002**), random |
| BRG-REQ-004 | APB: SETUP then ACCESS; no ACCESS without SETUP; controls stable through ACCESS and wait states; PENABLE drops after the transfer | §6, §7.3, IHI0024 | `a_setup_to_access`, `a_access_after_setup`, `a_setup_stable`, `a_wait_stable`, `a_access_ends`, `a_penable_needs_psel` | `cg_apb`, `c_apb_*` | all |
| BRG-REQ-005 | Full-strobe write: one APB write. Partial strobe (incl. zero): APB read, merge, APB write | §5.1, §6.1 | SB (op list, PWDATA, merge from observed PRDATA) | `cp_strb`, `cg_lane`, `x_strb_out`, `cg_leg` | partial_write, random |
| BRG-REQ-006 | PADDR = AXI address with the low log2(DATA_W/8) bits cleared; control-block offsets likewise | §5 | `a_paddr`; SB | `cp_unaligned`, `cg_csr.x_dir_unaligned` | unaligned, unaligned_csr (**fail: BRG-BUG-001**), csr, random |
| BRG-REQ-007 | PSLVERR → SLVERR; on the RMW read leg the write is not performed; PSLVERR/PRDATA during wait states are ignored | §2, §5.1, §8.1, IHI0024 | SB | `cp_out.slverr`, `cg_leg`, `cg_apb.cp_end` | error, apb_error, apb_rw, random |
| BRG-REQ-008 | CTRL.ENABLE = 0: APB-window access → DECERR without APB; the control block stays reachable | §8.1, §9.3 | SB | `cp_out.decerr` | error, reset_csr, random |
| BRG-REQ-009 | TO_EN = 1: the bridge waits TIMEOUT cycles for PREADY, then aborts with SLVERR (each RMW leg separately); TO_EN = 0: no timeout | §8.1, §9.3, §9.4, Table 7.4 | SB (`check_timing`: predicted vs observed abort and cycle); `a_abort_is_slverr` | `cg_timeout` (below/at/over the limit × TIMEOUT 0, <16, 0x1000, 0xFFFF, other), `cg_leg` | timeout, timeout_max, random |
| BRG-REQ-010 | Read data returned from PRDATA on OKAY reads | §6.2 | SB | `cp_kind` | all |
| BRG-REQ-011 | Control block: reset values; CTRL/TIMEOUT RW with byte strobes; RO and reserved RAZ/WI; always OKAY | §9.2–§9.6, XML | SB (register model) | `cg_csr` | csr, reset_csr, error, timeout |
| BRG-REQ-012 | AW and W accepted in either order or together | §4.2, §7.3, §8.2 | SB, `a_one_aw/w` | `cg_order.cp_aw_w` | order, random |
| BRG-REQ-013 | During reset AWREADY/WREADY/ARREADY, VALIDs, PSEL and PENABLE are 0; the reset asserts asynchronously | §4.1, §8.2 | `a_reset_ready_low`, `a_reset_first_edge`, `a_reset_async` (1 ns after the fall), `a_reset_held` | `cg_reset`, `c_reset_*` | reset_outputs (**fails: BRG-BUG-003**), reset, reset_phase |
| BRG-REQ-014 | Error record: STATUS.LAST_ERR_VALID/CODE, ERR_ADDR, ERR_INFO flags after PSLVERR/DECERR/TIMEOUT; cleared by reset | §9.5, §9.6 | SB (register reads) | `cg_errrec` (sampled from the DUT's read data; illegal: code 00 with VALID, no or several causes) | error, timeout, reset_csr |
| BRG-REQ-015 | A reset in any phase of a transaction returns to a clean IDLE; later traffic works; CSRs return to reset values | §4.1, §8.2 | SB, all assertions | `cg_reset.cp_phase` (7 phases) | reset_phase, reset, reset_csr |

## Tests

Each test prints its requirement list at start. The run fails if the scoreboard checked fewer AXI transactions than the test requires; that minimum is printed as `issued=… min_checked=…`. "All" means every transaction issued, because each one must complete and be checked.

| Test | Type | Stimulus | Main checkers | REQs | Min checked | DATA_W | Pass criterion |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `brg_smoke_test` | smoke | 20 full-strobe accesses, no delays | SB, all SVA | 001, 004, 006, 007 | all | 32, 64 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_csr_test` | directed | Every register: reset values, every strobe class, RO/reserved writes, unaligned offsets | SB register model | 011 | all | 32 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_apb_rw_test` | constrained random | 300 aligned reads/writes, 0–3 waits, 30% noisy waits | SB, SVA | 001, 004, 006, 007, 012 | all | 32, 64 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_partial_write_test` | directed + random | Every strobe pattern + read-back, then 200 accesses with 80% partial | SB merge | 005 | all | 32, 64 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_error_test` | directed, negative | PSLVERR on read, write, each RMW leg; noisy waits; DECERR while disabled; error record | SB, register model | 008, 010, 014 | all | 32 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_apb_error_test` | constrained random, negative | 200 accesses with 30% PSLVERR and noisy waits | SB | 008 | all | 32, 64 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_timeout_test` | directed, negative | TIMEOUT 3, 8, 100 and 0x1000 at N/2, N and N+1 waits; hang; each RMW leg; zero and other strobes timing out; TIMEOUT 0; TO_EN 0 | SB `check_timing`, `a_abort_is_slverr` | 009, 014 | all | 32 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_timeout_max_test` | directed boundary | TIMEOUT 0xFFFF at 65535 and 65536 waits | SB `check_timing` | 009 | all | 32 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_order_test` | directed + random | AW first, W first, together; B/R back-pressure; READY before VALID; 30 random | SB, `a_*_hold` | 001, 002, 012 | all | 32, 64 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_reset_test` | random reset | 6 × (40 random accesses with a reset at a random point) | SB, SVA | 013, 015 | half (cut transactions are not checked) | 32, 64 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_reset_phase_test` | directed reset | A reset in each of 7 phases (idle, AW only, captured, SETUP, wait, ACCESS, BVALID waiting), each followed by a read | SB, reset SVA | 013, 015 | 7 | 32, 64 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_reset_csr_test` | directed reset | Program CTRL/TIMEOUT, set an error, reset, read all registers | SB register model | 011, 013, 014 | all | 32 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_random_test` | constrained random | 5 rounds; each randomizes CTRL/TIMEOUT and the APB and traffic knobs (printed) | all | 001–012, 014 | all | 32, 64 | no UVM_ERROR/FATAL; min checked met; no unanswered APB transfer |
| `brg_unaligned_test` | known bug | Unaligned APB-window addresses | `a_paddr`, SB | 006 | — | known-bug | fails with `a_paddr` (BRG-BUG-001) |
| `brg_unaligned_csr_test` | known bug | Unaligned register offsets | SB | 006, 011 | — | known-bug | fails with `BRG_SB_MISMATCH` (BRG-BUG-001) |
| `brg_write_first_test` | known bug | AW+W+AR together; AR with W late | `a_write_first` | 002, 003 | — | known-bug | fails with `a_write_first` (BRG-BUG-002) |
| `brg_reset_outputs_test` | known bug | Asynchronous reset during a read | reset SVA | 013 | — | known-bug | fails with `a_reset_ready_low` (BRG-BUG-003) |

Pass criterion for every regression test: the run ends with no `UVM_ERROR` or `UVM_FATAL` (scoreboard, SVA and end-of-test checks all report through UVM), the scoreboard checked at least the minimum above, and no APB transfer is left without an AXI response. A waived known-bug symptom is a counted `UVM_WARNING`, never a silent pass. A known-bug test passes only if it fails with its bug's signature (`make known-bug`).

The regression runs every non-known-bug test with seeds 1, 7 and 42 for d32 and d64. In d64, the five control-block tests are reported as N/A and not run (D5). If one is run in a d64 build, it stops with `BRG_NA` instead of passing.

## Coverage plan and closure goals

Coverage is merged over the regression (`make cov-summary`). The goal is 100% of the bins in every covergroup for d32, and 0 illegal-bin hits. For d64, the control-block covergroups (`cg_csr`, `cg_errrec`, `cg_timeout`), and the bins that need TO_EN = 1 or DECERR (timeouts, aborted APB transfers, `c_apb_abort`), are not expected to be hit, because they need the control block (D5). Every `cover property` must be hit at least once.

| Covergroup | Sampled from | Content |
| --- | --- | --- |
| `cg_txn` | Each checked AXI transaction | kind × outcome, raw response (illegal EXOKAY), strobe class × APB outcome, waits × kind, TO_EN × outcome, alignment × kind, address region × kind |
| `cg_lane` | Single-byte partial writes | Each byte lane |
| `cg_order` | Each AXI transaction | AW/W order × racing read; back-pressure × kind; READY before VALID × kind |
| `cg_csr` | Control-block accesses | Register × direction; CTRL/TIMEOUT × strobe class; direction × alignment |
| `cg_timeout` | Each APB transfer with TO_EN = 1 | Waits below / at / over the limit × TIMEOUT value class (<16, 0x1000, 0xFFFF, other) × kind; TIMEOUT = 0 separately (at the limit or aborted; "below" is illegal) |
| `cg_leg` | Partial writes | Which leg ended it: both OK, read SLVERR, read timeout, write SLVERR, write timeout |
| `cg_errrec` | The DUT's STATUS/ERR_INFO read data | Error code; cause × direction; illegal: code 00 with VALID, none or several causes |
| `cg_apb` | Each APB transfer | Direction × waits; direction × end (ready / slverr / aborted; illegal aborted + slverr) |
| `cg_reset` | Bus state at the edge before reset | idle, AW or W only, captured, SETUP, wait, ACCESS, response |

## Ambiguities and decisions

| ID | Question | Decision and reason |
| --- | --- | --- |
| D1 | RDATA on SLVERR/DECERR reads. MAS §8.1 defines RRESP for each error case but not RDATA; §6.2 returns captured PRDATA, and a DECERR or timed-out read has no PRDATA to capture. | Not compared (unspecified). |
| D2 | All-zero WSTRB | Treated as partial (§5.1 "one or more WSTRB bits deasserted"): read, then write back unchanged. |
| D3 | Exact timeout point ("timeout counter reaches TO_CYCLES") | TIMEOUT wait cycles are tolerated, and the bridge aborts on the next one. An aborted transfer shows TO_CYCLES+1 low-PREADY cycles; a completed one at most TO_CYCLES. TO_CYCLES = 0 aborts on the first wait cycle. The counter restarts for the RMW write leg (§9.3 TO_EN "covering both APB_ACCESS and APB_RD_ACCESS"). |
| D4 | STATUS.BUSY when STATUS is read over AXI (the read is itself a transaction). MAS §9.5 defines BUSY as a transaction in progress and does not say whether the read of STATUS counts. | Not compared. |
| D5 | Control block with DATA_W = 64. MAS §10 allows a 64-bit data path; the §9.2–§9.6 registers are 32 bits wide at word offsets, and neither §5 nor §9 says which byte lanes of a 64-bit beat carry offsets 0x004/0x00C/0x014. | Control-block, error-record and timeout tests run at DATA_W = 32 and are N/A at 64. A control-block access in a d64 build is reported as an error by the scoreboard, not silently skipped. |
| D6 | ERR_ADDR content | The AXI address as issued (§9.2 "address of last errored transaction"). |
| D7 | Known-defect waivers | `+waive_BRG_BUG_00n` turns only the exact symptom of that defect into a counted warning (`BRG_WAIVED_BRG_BUG_00n`); other failures of the same check stay errors. The counts are printed in `BRG_SVA_COVER` (`waived00n=`) and the scoreboard summary. The regression uses all three waivers, because every test's initial reset trips BRG-BUG-003 and the driver's overlapping requests trip BRG-BUG-002. Each bug reproduction runs without its own waiver. |
| D8 | AMBAaxi.pdf is AXI v1.0 (ARM IHI 0022B, 2004) and predates AXI4-Lite, while MAS §2 and §4.2 specify an AXI4-Lite slave. | AXI4-Lite handshake rules are taken as the AXI4 rules (VALID held until READY, payload stable), which v1.0 already states (chapter 3, handshake process and channel dependencies). |
| D9 | Which captured transaction an APB transfer belongs to while BRG-BUG-002 lets two be captured | `a_paddr` requires PADDR to be the aligned address of a captured transaction that may use that transfer: the write for an APB write, and the read or the write (RMW read leg) for an APB read. The scoreboard pairs each transfer with its transaction exactly. |

## Stimulus, timing and completion

- **Timing:** Clock 10 ns. The drivers change signals 1 ns after a rising edge. The tap samples with `#1step`, and every handshake is the VALID && READY of a rising edge.
- **AXI driver:** AW, W and the racing AR are independent threads with independent delays (0–6 cycles).
  - B and R are taken by background collectors with a per-transaction READY policy: READY after VALID with a delay, or READY raised before VALID.
  - The next request is presented while up to 2 responses are pending, so the single-outstanding gating is exercised in every test.
  - Every wait ends when ARESETn falls, whether or not a clock edge follows.
- **APB completer:** it draws 0..wait_max waits, long waits (5–40), PSLVERR, hangs, and noise (PSLVERR = 1 and random PRDATA during wait states) from knobs, or follows directed per-transfer plans.
- **Addresses and strobes:** addresses cover the bottom and top of the APB window, random addresses, and re-used addresses, so reads see earlier writes. Strobes are full, zero, single byte, half bus, and random.
- **Seeds:** `+verilator+seed+N` (1, 7, 42 in the regression).
- **End of test:** the test waits for every issued response. Any UVM_ERROR/UVM_FATAL (scoreboard, monitors, assertions, illegal coverage bins) or fewer checked transactions than required fails the run with a nonzero exit. A 20 ms timeout guards against hangs.

## Known gaps

- Two-state simulation (no X checks).
- The 64-bit control-block lane mapping (D5).
- While BRG-BUG-002 is waived, the progress assertions (`a_write_starts`, `a_read_starts`) start their timers only once the bridge is free of other transactions.
