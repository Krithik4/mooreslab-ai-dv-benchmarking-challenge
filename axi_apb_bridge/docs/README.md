# AXI4-Lite to APB3 Bridge

Status (2026-12-04): baseline environment complete, with three RTL bugs reproduced
(`bugs.md`). Not yet packaged or submitted.

Documents: `testplan.md` (requirements BRG-REQ-001..015, checks, coverage,
decisions D1–D8) and `bugs.md` (BRG-BUG-001..003).

## How to run

Prerequisites, toolchain and known Verilator limitations are the same as for the
arbiter (`../../arbiter/docs/README.md`). All commands run from `axi_apb_bridge/tb`.

| Command | What it does |
| --- | --- |
| `make run TEST=brg_random_test SEED=7 [CFG=d32\|d64] [WAIVE=1] [TRACE=1]` | one test; log in `build/<cfg>/<test>_s<seed>.log` |
| `make regress [CFGS="d32 d64"] [SEEDS="1 7 42"]` | 9 tests × configs × seeds with the three waivers; nonzero exit on any failure |
| `make known-bug` | BRG-BUG-001..003 reproductions; each must fail with its own assertion |
| `make checkers` | RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker |

Configurations: `d32` (DATA_W = 32, default) and `d64` (DATA_W = 64; the control
block is exercised at 32 only, testplan D5). Without `WAIVE=1` every test fails on
BRG-BUG-003 during its initial reset; that is the defect, not a testbench problem.

## Results (2026-12-04)

All checks were run in one batch on the final code (936 s).

| Check | Command | Result |
| --- | --- | --- |
| Regression | `make regress` (d32 + d64 × 9 tests × seeds 1, 7, 42, waivers on) | **54 runs, 0 failed** |
| Checker efficacy | `make checkers` | **7/7 mutants caught by their intended checker** (RMW merge, read PSLVERR, disabled write, timeout off-by-one, PWDATA hold, CSR strobes, error code) |
| Known defects | `make known-bug` | BRG-BUG-001/002/003 each fail with their own assertion |

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `axi4lite-to-apb3-bridge`, id `4ed6353b-8cba-4d3e-85dc-05e7675edcdc`, difficulty Advanced |
| Archive | `axi4lite-to-apb3-bridge.zip` (kept locally in `ref/` and ignored by Git) |
| SHA-256 | `64d04ecf51831096ab4e40e2ae969a4ad72b3a817a580c7066631ba21e0253c9` |
| Obtained | 2026-12-04 through the user's account. Extraction checked byte-identical with per-file SHA-256 |
| Spec | `MAS_AXI_to_APB_Bridge.pdf` (13 pp), `axi2apb_bridge_registers.xml`, `AMBAaxi.pdf` (ARM IHI 0022B, AXI v1.0), `IHI0024D_amba_apb_protocol_spec.pdf` |
| RTL | `axi2apb_bridge.sv`, `bridge_ctrl_blk.sv`, `axi4lite_if.sv`, `apb3_if.sv`, `rtl.vf` |
| Top | `axi2apb_bridge` (ADDR_WIDTH=32, DATA_WIDTH=32/64), with SV interface ports |
| Known bugs (site) | 3 |

License: the archive has no license file. The ARM PDFs carry ARM proprietary notices. Don't redistribute them.
The ARM PDFs were not read in full: the APB and AXI handshake rules used are the
standard ones restated in the MAS (§6, §11).
