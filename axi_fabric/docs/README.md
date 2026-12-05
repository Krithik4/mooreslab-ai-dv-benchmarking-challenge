# AXI4 NIC Fabric

Status (2026-12-05): baseline environment complete. Three RTL defects are
reproduced (`bugs.md`).

Documents: `testplan.md` (requirements FAB-REQ-001..010, scoreboard model, checks,
coverage, decisions D1–D7) and `bugs.md` (FAB-BUG-001..003).

## How to run

Setup, tool versions and the Verilator rules this environment follows are in
`toolchain.md`. All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=fab_random_test SEED=7 [WAIVERS=...] [EXTRA=+UVM_VERBOSITY=UVM_DEBUG]` | one test; log in `build/default/<test>_s<seed>.log`. `UVM_DEBUG` prints every handshake on all nine ports |
| `make run TEST=... TRACE=1 BDIR=build/trace` | separate build with `--trace`; VCD in `build/trace/wave.vcd` |
| `make regress [SEEDS="1 7 42"]` | 7 tests × seeds, waivers on; nonzero exit on any failure |
| `make known-bug` | each FAB-BUG reproduction must fail with its own signature |
| `make checkers` | 7 RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker. `python3 scripts/mutate.py M5_slverr_dropped` runs one |

A run passes only if the exit code is 0 and the log contains "TEST PASSED".
`WAIVERS` defaults to `+waive_FAB_BUG_001 +waive_FAB_BUG_002 +waive_FAB_BUG_003`
(testplan D5). Each waiver affects only its own defect's check or stimulus, and
waived events are counted (`waived=` in the summary line).

## Results (2026-12-05, final code)

| Check | Result |
| --- | --- |
| Regression (`make regress`, 7 tests × seeds 1, 7, 42, waivers on) | **21 runs, 0 failed**, 0 mismatches (2026-12-05, final code). Before that, the first batch had 6 failures, all testbench defects, since fixed: (1) the monitor rejected W beats arriving before their AW, which AXI4 allows (A3.3.1); (2) the memory model chose SLVERR from strobed bytes instead of the beat address; (3) `fab_random_test` placed a port's final unmapped access before a second round. |
| Checker efficacy (`make checkers`, 7 mutants) | **7/7 mutants detected by the intended checker**. In the first run M7 was reported BROKEN, because its edit text matched two lines of the RTL. The harness edit was made unique, and M7 was then run alone (`python3 scripts/mutate.py M7_decerr_rlast_early`). |
| Known defects (`make known-bug`) | All 3 reproductions fail with their own signature (FAB-BUG-001, FAB-BUG-002, FAB-BUG-003) |

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | manager 1 decodes only half its window | routing | SB response check (`BRESP 3, expected 0` on a top-of-window page) |
| M2 | manager ARID upper bits not zero | smoke | `a_id_extend` |
| M3 | B returned with the wrong ID | smoke | monitor (`B id=0 with no outstanding write`) |
| M4 | adapter WSTRB not steered by address | burst | SB data check (port 2) |
| M5 | target SLVERR replaced by OKAY on B | error | SB response check (`BRESP 0, expected 2`) |
| M6 | read data bit flipped in the crossbar | smoke | SB data check |
| M7 | DECERR read burst ends a beat early | error | SB framing check (`LAST not on the final beat`) |

Coverage per run (seed 1):
- **`cg_route`:** 100% in the routing, error and concurrency tests. The 6 × (3 windows + unmapped) × R/W matrix.
- **`cg_resp`:** 100% in `fab_error_test` (OKAY, SLVERR and DECERR, on reads and writes).
- **`cg_burst`:** 96.3% in the burst and concurrency tests.
- **`cg_convert`:** 100% in most tests.
- **`cg_id`:** 100% in most tests.

Scale (seed 1): `fab_burst_test` checked 414 transactions and 9,572 read beats with 0
mismatches. `fab_concurrency_test` checked 558 transactions from all six ports at once.

## Supplied inputs (expected in `../ref/`, not included)

| Item | Value |
| --- | --- |
| Sample | `axi4-nic-fabric`, id `cbb7ddf6-58c9-4cdb-aaa6-0efa20e6c55f`, difficulty Expert |
| Archive | `axi4-nic-fabric.zip` (not included in this package) |
| SHA-256 | `025a14892255bc68d52c5c267573ad8f60c11a6fa49165500e32b06d482d860a` |
| Extraction | checked byte-identical with per-file SHA-256 |
| Spec | `axi_nic_fabric_MAS.pdf` (5 pp, read), `axi_nic_fabric_RM.md` and `axi_nic_fabric_registers.xml` (read; no registers), `IHI0022G_AMBA_AXI_protocol_spec_SP.pdf` (470 pp) |
| RTL | `axi_nic_fabric_top.sv` and Forencich verilog-axi: `axi_crossbar*.v`, `axi_adapter*.v`, `axi_register_{rd,wr}.v`, `arbiter.v`, `priority_encoder.v`, `rtl.vf` |
| Top | `axi_nic_fabric_top`: 6 subordinate ports (512/512/128/256/256/512b, ID4) to 3 manager ports (512b, ID14/18/18), 40-bit addresses, sync active-high `rst` |
| Known bugs (site) | 4 |

License: the verilog-axi files carry the MIT notice "Copyright (c) 2018 Alex
Forencich" in each file header. Keep those headers intact. The MAS and the ARM PDF
carry no open license.

The IHI 0022G AXI spec is not read in full. The checks use its handshake (A3.2),
write-response dependency (A3.3.1) and burst addressing/byte-lane (A3.4) rules.

## Spec ambiguities noted on first read (MAS Rev 1.0)

- The MAS names the top `axi_nic_fabric`, but the RTL, RM, and site use `axi_nic_fabric_top`.
  The MAS cites `specs/supporting_specs/AXI_protocol.pdf`, which is not in the bundle.
- §9 says WRAP/FIXED bursts on ports 2/3/4 "must be issued non-modifiable", calling the
  modifiable case an inherited limitation. Treated as a stimulus constraint (testplan D1).
- §5.1 gives each subordinate port a "Primary dir", but Appendix A says every port
  carries all signals. Both directions are driven on every port (testplan D3).
- §8.4 passes EXOKAY through, while Appendix A lists BRESP as OKAY/SLVERR/DECERR only.
- §5.4 says that during reset "the fabric holds no in-flight state". §12.3 asks for
  mid-transaction reset recovery. The expected behavior of external agents is unspecified.
- §8.3 lists outstanding depths (2 ID threads, 16 accepted, 4 issued) as "crossbar
  defaults". Check them against the RTL parameters before using them as checks.
