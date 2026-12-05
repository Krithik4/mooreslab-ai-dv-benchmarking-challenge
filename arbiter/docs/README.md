# Weighted Round Robin Arbiter

Status (2026-12-04): baseline environment complete. The regression passes, the
checker mutation runs pass, and one RTL bug is reproduced (`bugs.md`). Not yet
packaged or submitted.

Documents: `testplan.md` (requirements, checks, coverage, decisions D1–D8) and
`bugs.md` (ARB-BUG-001: asynchronous reset).

## How to run

Prerequisites: OSS CAD Suite in `~/oss-cad-suite`, and the UVM package from the
Verilator source tree (see "Toolchain probe" below). All commands run from `arbiter/tb`.

| Command | What it does |
| --- | --- |
| `make run TEST=wrr_random_test SEED=7 [CFG=default] [TRACE=1]` | one test; log in `build/<cfg>/<test>_s<seed>.log`, VCD in `build/<cfg>/wave.vcd` |
| `make regress [CFGS=...] [TESTS=...] [SEEDS="1 7 42"]` | every config × test × seed; nonzero exit on any failure |
| `make known-bug` | ARB-BUG-001 reproduction; must fail with `WRR_SB_MISMATCH` |
| `make checkers` | RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker |
| `make probe` | toolchain probe |

Configurations (MAS §15): `default` (N=32, PRIORITY_W=4, CREDIT_W=8), `n4` (N=4),
`n64` (N=64), `pw2` (N=8, PRIORITY_W=2, CREDIT_W=3, the narrowest legal credit width).

Each run passes only if the exit code is 0 and the log contains "TEST PASSED". The
RTL prints a line for every combinational evaluation; `scripts/run_test.sh` drops
those lines (`RTL: ...`) from the saved log.

## Results (2026-12-04)

All runs were made from the same code, in one batch (1,397 s in total).

| Check | Command | Result |
| --- | --- | --- |
| Regression | `make regress` (configs default, n4, n64, pw2 × 9 tests × seeds 1, 7, 42) | **108 runs, 0 failed**; 242,766 cycles compared by the scoreboard, 0 mismatches |
| Checker efficacy | `make checkers` | **7/7 mutants detected by the intended checker** (table below) |
| Known defect | `make known-bug` | `wrr_reset_glitch_test` fails with `WRR_SB_MISMATCH` as expected (ARB-BUG-001) |
| SVA construct probe | `make probe-sva` | all 19 cases match the recorded tool behavior |

Functional coverage in `wrr_random_test` (instance coverage, bin-weighted):

| Config | Seed 1 | Seed 7 | Seed 42 |
| --- | --- | --- | --- |
| default | cycle 90.7, grant 95.0 | 95.3, 97.5 | 97.7, 97.5 |
| n4 | 100, 91.7 | 97.7, 100 | 100, 91.7 |
| n64 | 93.0, 97.2 | 93.0, 97.2 | 93.0, 98.6 |
| pw2 | 100, 100 | 100, 100 | 100, 100 |

`cg_reset` reaches 100% in `wrr_reset_test` (reset with and without active
requests). Coverage is recorded per run; this tool does not merge runs.

Assertion antecedents reached (`WRR_SVA_COVER`, default config, `wrr_random_test` seed 1):
refill_with_req=15, stall=1440, consume=2225, upt_with_ack=315, upt_in_refill=44,
ack_without_grant=6, pointer_wrap=237. `reset_with_req` is reached in `wrr_reset_test` (10).

Mutants (each is an edit to a copy of the RTL in `build/mut/`, or the RTL's own `+bug` path):

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | scan from index 0 instead of the pointer | random | `WRR_SB_MISMATCH` |
| M2 | credit/pointer advance without ack | ack_stall | `a_state_frozen_without_ack` |
| M3 | refill ignores a same-cycle weight update (`+bug`) | prio_update | `a_refill` |
| M4 | `gnt_id` off by one | smoke | `a_gnt_id_match` |
| M5 | refill to prio instead of prio+1 | smoke | `a_progress_after_refill` |
| M6 | pointer not advanced past the winner | random | `a_consume` |
| M7 | state advances only when ack is withheld | ack_stall | `a_hold_without_ack` |

M3 changes credits for only one round, so it never altered the grant order in
this run. The scoreboard did not flag it; the refill assertion did.

## Verilator issues found while building this environment

These come on top of the probe findings below, and also apply to the other designs.
- **Delayed nonblocking assignment to a loop-indexed array writes the wrong
  element.** `arr[i] <= #2 v` inside a loop: Verilator evaluates `i` when the write
  lands, so every iteration hits the last index. Reproduction: Verilator gives
  `arr = 0 0 0 23` where Icarus Verilog 14 gives `20 21 22 23`. The arbiter RTL uses
  exactly this for its credit flops (line 169). Workaround: `tb/rtl_timing.vlt`
  ignores delay controls in the RTL file only. That is cycle-equivalent, because the
  monitor samples just before each edge. Without it, credits never decrement and
  every failure would be false.
- **A logical `||` in a `|=>` consequent never fails.** `a |=> (b || c)` stays
  silent, while the equivalent `a |-> ##1 (b || c)` and the bitwise `b | c` both
  fire (probe cases `or_consequent_*`). This was found when mutant M5 slipped past
  `a_progress_after_refill`. Multi-term consequents are written as `|-> ##1 (...)`.
- `final` blocks do not print when a test ends through `$fatal`, so the
  `WRR_SVA_COVER` line appears only in passing runs.
- `dist` weights are ignored: for 75% expected, 200 draws gave 54%. Weighted choices
  use `$urandom_range`.
- Cross `ignore_bins`/`illegal_bins` are dropped (warning `COVERIGN`). Crosses are
  built only from reachable bins.
- An enum coverpoint without explicit bins expands to automatic bins over the full
  range. Enum coverpoints get explicit bins.
- `cover property` action blocks are not executed. Antecedents are also counted by
  clocked counters (`WRR_SVA_COVER` line in every log).
- `$past()` of an unpacked-array element does not compile. Sequence local variables
  are used instead.
- A backtick inside a comment in a `.vlt` file is parsed as a macro.

## Toolchain probe (`../tb/probe/`, run 2026-12-04)

Command: `make -C arbiter/tb probe`. It runs from a clean build in a minimal
environment (`env -i HOME=$HOME PATH=/usr/bin:/bin`), returns rc=0, and takes about
176 s. About 80 s of that is the UVM compile.

| Item | Value |
| --- | --- |
| Simulator | Verilator 5.053 devel, rev v5.052-80-g0bad0faca, from OSS CAD Suite 20260914 at `~/oss-cad-suite` |
| UVM | IEEE 1800.2-2020 3.2, the Verilator-adapted flat package `uvm_pkg_all_v2020_3_2_dpi.svh` (Apache-2.0), SHA-256 `fe3d2952…41db4` |
| UVM location | outside the repo: `~/tools/verilator-src/test_regress/t/uvm`, a clone of github.com/verilator/verilator at commit `0bad0fac` (matches the installed build). Recreate with `git clone https://github.com/verilator/verilator ~/tools/verilator-src && git -C ~/tools/verilator-src checkout 0bad0fac` |
| Solver | `randomize()` calls `z3` from PATH. The Makefile exports `~/oss-cad-suite/bin` |

What each probe checks, all observed passing:
- `probe_features.sv`: interface and clocking block, constrained class
  randomization under two seeds, a concurrent assertion, a cover property,
  covergroup sampling with `iff`, VCD trace. With `+BAD`, an assertion failure exits rc=1.
- `probe_cov.sv`: partial coverage is 25.0. Cross totals are bin-weighted. With
  `+ILLEGAL`, an illegal-bin hit exits rc=1.
- `sva_probe.py`: 16 deliberately violated properties. The table below pins down
  which constructs are enforced.
- `probe_uvm.sv`: sequence, sequencer, driver, virtual interface, passive monitor,
  analysis port, scoreboard, factory, config_db, objections, and the report server.
  A clean run exits rc=0. `+BAD` (UVM_ERROR) and `+FATAL` (UVM_FATAL) each exit rc=1.

SVA results (each property was violated on purpose):

| Enforced | Not usable |
| --- | --- |
| `\|->`, `\|=>`, `##[m:n]`, `$rose/$fell/$stable`, `$past(x,n)`, `throughout`, local variables, `[*n]`, `$onehot0`, `s_eventually`, `bind` | `[->n]` goto compiles but misses a real violation; `strong(...)` and `[=n]` are rejected |

Weak `##[1:$]` correctly stays silent when the simulation ends, as the standard specifies.

Tool limitations, and the coding rules they force on every environment:
1. **A UVM_FATAL, including a UVM timeout, exits 0 by default.** Every test
   registers a report catcher that turns UVM_FATAL into `$fatal(1)`, and checks
   the UVM_ERROR/UVM_FATAL counts in `report_phase`.
2. **`+verilator+error+limit+N` hides failures:** past the first error, the run
   exits 0. Never raise it.
3. Use `get_inst_coverage()`. Type-level `get_coverage()` always returns 0, and
   per-coverpoint `cg.cp.get_coverage()` does not compile. Covergroup totals are
   bin-weighted, not the IEEE average of coverpoints.
4. Copy a covergroup method result into a variable before passing it to a task.
   Passing it directly crashes the compiler ("internal fault").
5. Two-state simulation: X/Z are not modeled, so `$isunknown` checks prove nothing here.
6. Avoid `[->n]`, `[=n]` and `strong()`. Use `s_eventually` plus end-of-test drain checks.
7. Avoid `uvm_field_*` macros. They expand into width-mismatched code; write
   `convert2string`/`do_compare` by hand instead.
8. A comment whose first word is "verilator" is parsed as a directive.
9. FST tracing needs `liblz4-dev`, which is not installed. VCD is used instead.
10. Lint false positives are waived narrowly in `tb/waivers.vlt` (covergroup-generated
    names only). The remaining probe warnings concern class fields set from another
    class and interface signals reached through a virtual interface.

Decision: build every environment as SystemVerilog UVM on this Verilator, with SVA
bound to the DUT and covergroups in source, following the rules above.

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `weighted-round-robin-arbiter`, id `912b8015-ce47-4bdc-a7c2-3193c31782e3`, difficulty Intermediate |
| Archive | `weighted-round-robin-arbiter.zip` (kept locally in `ref/` and ignored by Git) |
| SHA-256 | `5f8f9e0a780af5c4db1118954bf47c9661ebb5137ed8fb786fff06b4da62421c` |
| Obtained | 2026-12-04 through the user's account. Extraction checked byte-identical with per-file SHA-256 |
| Files | `spec/weighted_round_robin_mas.pdf` (21 pp), `rtl/weighted_round_robin.sv`, `rtl/rtl.vf` |
| Top / params | `weighted_round_robin`; N=32, PRIORITY_W=4, ID_BITS=$clog2(N), CREDIT_W=8 |
| Known bugs (site) | 1 |

License: the archive has no license file. The MAS is marked "Internal Use Only;
Confidential and proprietary — Not for external distribution" (§1.5). Don't
redistribute or publish it until that is clarified.

## Spec ambiguities

Each ambiguity is resolved as a decision (D1–D8) in `testplan.md`. Other notes:
- §16.1 states "req != 0 -> gnt_w != 0" as a same-cycle assertion, which conflicts
  with the refill cycle of §9.2. It is checked instead as next-cycle progress
  (`a_progress_after_refill`).
- Document control: the MAS is dated 2025-04-22, but its revision table lists v1.2
  on 2025-04-28. The §4.3 file names (`wrr_*.sv`) don't match the single supplied
  RTL file.
