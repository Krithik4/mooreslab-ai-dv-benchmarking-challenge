# AXI4-Lite to APB3 Bridge

Status (2026-12-05): second iteration complete. Three RTL bugs are reproduced (`bugs.md`).

Documents:
- `testplan.md`: requirements BRG-REQ-001..015, interface and constants, per-test table, coverage plan and closure goals, and decisions D1–D9.
- `bugs.md`: BRG-BUG-001..003.
- `toolchain.md`: setup, tool versions, and the Verilator rules this environment follows.

## How to run

All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=brg_random_test SEED=7 [CFG=d32\|d64] [WAIVE=1] [TRACE=1]` | One test; log in `build/<cfg>/<test>_s<seed>.log` |
| `make regress [CFGS="d32 d64"] [SEEDS="1 7 42"]` | 13 tests × configs × seeds with the three waivers; the 5 control-block tests are reported as N/A at d64 (testplan D5); nonzero exit on any failure |
| `make cov-summary` | Merges the per-run coverage files of the last regression per config (`build/<cfg>/merged_cov.dat`); prints per-covergroup bins, holes, illegal-bin hits and cover-property hits |
| `make known-bug` | BRG-BUG-001..003 reproductions (4 tests); each must fail with its own check |
| `make checkers` | RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker. `python3 scripts/mutate.py <names>` runs a subset |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug and checkers in that order and writes their output to `docs/results/` (below) |

**Configurations:**
- `d32`: DATA_W = 32, the default.
- `d64`: DATA_W = 64. The control block is exercised at 32 only (testplan D5).

`WAIVE=1` adds the three waivers. Each waiver applies only to its defect's exact symptom and is counted (testplan D7). Without them, every test fails on BRG-BUG-003 during its initial reset. That is the defect, not a testbench problem.

## Results (2026-12-05)

All results come from one `make evidence` run on the final code (JOBS=4). Its captured output is in `docs/results/`, and every number below can be checked there:

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one PASS line per config × test × seed with the scoreboard summary; the N/A pairs |
| `results/runs.txt` | from each of the 63 regression logs: scoreboard summary, per-covergroup `FCOV` lines, `BRG_SVA_COVER` counters, final UVM error/warning counts |
| `results/coverage.txt` | `make cov-summary`: coverage merged per configuration, every hole, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: the four reproductions and their first errors |
| `results/checkers.txt` | `make checkers`: each mutant and the error that caught it |

| Check | Command | Result |
| --- | --- | --- |
| Regression | `make regress` (d32: 13 tests, d64: 8 tests; seeds 1, 7, 42; waivers on) | **63 runs, 0 failed**; 5 test/config pairs N/A (d64 control block). 12,545 AXI transactions and 13,454 APB transfers (115 timeout aborts) checked, 0 mismatches |
| Known defects | `make known-bug` | All 4 reproductions fail with their own checks: `a_paddr`, `BRG_SB_MISMATCH` (unaligned register), `a_write_first`, `a_reset_ready_low` |
| Checker efficacy | `make checkers` | **11/11 mutants caught by their intended checker** |
| Merged coverage, d32 (39 runs) | `make cov-summary` | All 9 covergroups at 100%: `cg_txn` 85/85, `cg_order` 28/28, `cg_csr` 43/43, `cg_timeout` 29/29, `cg_errrec` 14/14, `cg_apb` 23/23, `cg_leg` 5/5, `cg_lane` 4/4, `cg_reset` 7/7. 7 illegal bins, 0 hit. Cover properties **20/20 hit** |
| Merged coverage, d64 (24 runs) | `make cov-summary` | `cg_order`, `cg_lane` (8/8) and `cg_reset` at 100%, `cg_apb` 20/23, `cg_txn` 59/85, `cg_leg` 3/5. `cg_csr`, `cg_errrec` and `cg_timeout` are 0% by design: they need the control block, which is N/A at d64 (D5). Cover properties 19/20; `c_apb_abort` needs TO_EN = 1. 0 illegal bins hit |

Assertion antecedents (`BRG_SVA_COVER`, `brg_random_test` seed 1, d32):

| Event | Count |
| --- | --- |
| B handshakes | 213 |
| R handshakes | 421 |
| B back-pressure | 262 |
| R back-pressure | 502 |
| Write captured and waiting | 207 |
| Read captured and waiting | 449 |
| APB SETUP | 645 |
| APB wait states | 943 |
| APB aborts | 16 |
| AR presented during a write | 898 |

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | RMW merge keeps the wrong byte lanes | partial_write | `RMW PWDATA` (scoreboard) |
| M2 | PSLVERR on a read answered with OKAY | error | `BRG_SB_MISMATCH` |
| M3 | Write forwarded to APB while CTRL.ENABLE = 0 | error | `BRG_SB_MISMATCH` |
| M4 | Timeout fires one wait cycle late | timeout | `BRG_SB_MISMATCH` |
| M5 | PWDATA not held from SETUP into ACCESS | apb_rw | `a_setup_stable` |
| M6 | CTRL write ignores WSTRB | csr | `BRG_SB_MISMATCH` |
| M7 | LAST_ERR_CODE reports DECERR for a timeout | timeout | `BRG_SB_MISMATCH` |
| M8 | A second W beat accepted before the write response | apb_rw | `a_one_w` |
| M9 | Read enters ACCESS without a SETUP cycle | smoke | `a_access_after_setup` |
| M10 | Read timeout answered with EXOKAY | timeout | `a_no_exokay_r` |
| M11 | BVALID dropped before BREADY | order | `a_bvalid_hold` |

## Supplied inputs (expected in `../ref/`, not included)

| Item | Value |
| --- | --- |
| Sample | `axi4lite-to-apb3-bridge`, id `4ed6353b-8cba-4d3e-85dc-05e7675edcdc`, difficulty Advanced |
| Archive | `axi4lite-to-apb3-bridge.zip` (not included in this package) |
| SHA-256 | `64d04ecf51831096ab4e40e2ae969a4ad72b3a817a580c7066631ba21e0253c9` |
| Extraction | Checked byte-identical with per-file SHA-256 |
| Spec | `MAS_AXI_to_APB_Bridge.pdf` (13 pp), `axi2apb_bridge_registers.xml`, `AMBAaxi.pdf` (ARM IHI 0022B, AXI v1.0), `IHI0024D_amba_apb_protocol_spec.pdf` |
| RTL | `axi2apb_bridge.sv`, `bridge_ctrl_blk.sv`, `axi4lite_if.sv`, `apb3_if.sv`, `rtl.vf` |
| Top | `axi2apb_bridge` (ADDR_WIDTH=32, DATA_WIDTH=32/64), with SV interface ports |
| Known bugs (site) | 3 |

License: the archive has no license file. The ARM PDFs carry ARM proprietary notices; don't redistribute them. The ARM PDFs were not read in full. The APB and AXI handshake rules used are the standard ones restated in the MAS (§6, §11).

## Progress and decisions

- **2026-12-04:**
  - First environment: 9 tests, 7 mutants, per-run coverage.
  - Rated 69.8%.
- **2026-12-05:** second iteration, from the scorecard findings.
  - **SVA:**
    - B only after both AW and W; one transaction at a time on each channel;
    - bounded progress; APB IDLE→ACCESS forbidden; aborts must end in SLVERR; no EXOKAY;
    - reset checks at the first edge and 1 ns after the fall;
    - `%m` and sampled operands in messages; waivers narrowed to each defect's signature; covers and counters for every antecedent.
  - **AXI driver:** independent AR delay; READY-before-VALID mode; requests overlap pending responses.
  - **APB completer:** PSLVERR/PRDATA noise during wait states.
  - **Scoreboard:** predicts the timeout point; checks write-first ordering; handles unaligned control-block accesses (BRG-BUG-001 extended to the CSR decode).
  - **Coverage:** rebuilt with illegal bins, timeout boundaries, RMW legs, the DUT-reported error record and reset phases; merged across runs.
  - **New tests:** apb_error, timeout_max, reset_phase, reset_csr, unaligned_csr. Per-test requirement lists and minimum checked transactions. d64 N/A tests are reported, not passed.
  - **Mutants M8–M11** added.
  - **Decision D9:** how `a_paddr` chooses the expected address while BRG-BUG-002 lets two transactions be captured.
