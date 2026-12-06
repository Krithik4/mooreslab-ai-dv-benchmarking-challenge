# Toolchain and setup

The environment is SystemVerilog UVM (IEEE 1800.2-2020) running on Verilator.
The same flow and rules are used for every design in this series.

## Versions

| Item | Value |
| --- | --- |
| Simulator | Verilator 5.053 devel, rev v5.052-80-g0bad0faca, from OSS CAD Suite 20260914 |
| UVM | IEEE 1800.2-2020 3.2, the Verilator-adapted flat package `uvm_pkg_all_v2020_3_2_dpi.svh` plus `v2020_3_2/dpi/uvm_dpi.cc` (Apache-2.0), from the Verilator source tree at commit `0bad0fac` (`test_regress/t/uvm`) |
| Solver | `randomize()` calls `z3` from PATH (included in OSS CAD Suite) |
| Other | GNU make, bash, Python 3 (mutation scripts) |

## Setup

1. Install OSS CAD Suite in `~/oss-cad-suite`, or pass `OSS_CAD=<dir>` to make.
2. Get the UVM package:
   `git clone https://github.com/verilator/verilator ~/tools/verilator-src && git -C ~/tools/verilator-src checkout 0bad0fac`,
   or pass `UVM_DIR=<dir>` to make.
3. Put the supplied RTL in `ref/rtl/` next to `tb/` and `docs/` (the Makefile reads
   `../ref/rtl/rtl.vf`; the RTL and specification are not part of this package).
4. Run the commands in `README.md` from `tb/`. Generated output goes to `tb/build/`.

## Verilator limitations and the coding rules they force

These were established with a feature probe (deliberately failing assertions,
coverage, and UVM reports, each checked for the expected exit status). Every
environment follows them.

1. **A UVM_FATAL, including a UVM timeout, exits 0 by default.** Every test
   registers a report catcher that turns UVM_FATAL into `$fatal(1)`, and checks the
   UVM_ERROR/UVM_FATAL counts in `report_phase`. A run passes only with exit code 0
   and "TEST PASSED" in its log.
2. **`+verilator+error+limit+N` hides failures:** past the first error, the run exits 0. It is never used.
3. Coverage uses `get_inst_coverage()`. Type-level `get_coverage()` always returns 0, and per-coverpoint `get_coverage()` does not compile. Totals are bin-weighted. In-simulation numbers are per run. Across runs, building with `--coverage-user` makes each run write every covergroup bin (with `bin_type=illegal` marked) and every `cover property` hit count to a `.dat` file (`+verilator+coverage+file+<name>`), and `verilator_coverage --write` merges them (`make cov-summary`, `scripts/cov_merge.py`). A hit `illegal_bins` bin reports an assertion failure and stops the run with a nonzero exit, so it is also a checker.
4. Two-state simulation: X/Z are not modeled, so `$isunknown` checks prove nothing.
5. `[->n]` compiles but misses real violations; `[=n]` and `strong()` are rejected. Properties use `|->`, `|=>`, `##[m:n]`, `$rose/$fell/$stable/$past`, `throughout`, `s_eventually`, plus end-of-test drain checks.
6. `|=> (a || b)` never fails; `|-> ##1 (a || b)` is used instead. `$past()` of an array element does not compile.
7. `cover property` action blocks do not execute. Assertion antecedents are counted by clocked counters printed at the end of each run (`*_SVA_COVER` lines).
8. `dist` weights in constraints are ignored. Weighted choices use `$urandom_range`.
9. `ignore_bins` in crosses are dropped, and enum coverpoints without explicit bins get full-range bins. All bins are written explicitly.
10. `uvm_field_*` macros are avoided. `convert2string` is written by hand.
11. A comment whose first word is "verilator" is parsed as a directive. A backtick inside a `.vlt` comment is parsed as a macro.
12. FST tracing needs `liblz4`; VCD is used.
13. Lint false positives are waived narrowly in `tb/waivers.vlt` (covergroup-generated names and similar).
14. A variable declared with an initializer inside a module `always` block is static: it is initialized once, at time 0, not on every pass (Verilator warns IMPLICITSTATIC). Such locals are declared at module scope and assigned before use (`fab_port_sva.sv`).
15. `/* */` comments inside a multi-line `` `define `` body break parsing, and SystemVerilog keywords (`inside`, `medium`, `short`, `long`, ...) cannot be bin names.
