# Weighted Round Robin Arbiter

Status (2026-12-09): complete; one RTL bug reported (ARB-BUG-001) and five specification conflicts recorded (FD-1..5).
The regression, the checker mutation runs, both configuration checks and the
known-bug reproduction all pass, and merged coverage is 100% on every legal build.
Changes in this iteration are listed under "Progress" at the end.

Documents: `testplan.md` (requirements, per-test table with spec sections, coverage
and last result, §12 performance figures, coverage closure, decisions D1–D12, formal
deviations FD-1..5, sign-off), `bugs.md` (ARB-BUG-001: asynchronous reset) and `toolchain.md` (setup and
Verilator rules).

## How to run

Setup and tool versions are in `toolchain.md` (the probe that established the
Verilator rules is described under "Toolchain probe" below). All commands run from `tb/`.

| Command | What it does |
| --- | --- |
| `make run TEST=wrr_random_test SEED=7 [CFG=default] [TRACE=1]` | one test; log in `build/<cfg>/<test>_s<seed>.log`, coverage in `build/<cfg>/<test>_s<seed>.dat`, VCD in `build/<cfg>/wave.vcd` |
| `make regress [CFGS=...] [TESTS=...] [DTESTS=...] [SEEDS="1 7 42"]` | every config × random test × seed, plus every directed test once (seed 1); deletes the config's old `.dat` files first; nonzero exit on any failure |
| `make cov-summary` | merges each config's per-run coverage (`verilator_coverage`); prints bins hit, holes, key clashes (bins from a stale build), illegal-bin hits and cover properties |
| `make plan-csv` | regenerates `docs/testplan_requirements.csv` and `docs/testplan_tests.csv` from the test plan's tables and checks that the requirement table, the test table and every test's `reqs()` name the same requirement-test links (`scripts/plan_csv.py --check` also reports a stale copy) |
| `make known-bug` | ARB-BUG-001 reproduction; must fail with `WRR_SB_MISMATCH`; prints the scoreboard and state-scoreboard summaries and the assertion failure counts |
| `make sweep [SWEEP_N=5] [SWEEP_SEEDS="..."]` | the random tests on fresh seeds derived from the UTC date (seed policy: testplan, "Seeds"); runs in `build/sweep` so its coverage never mixes with the gating regression's |
| `make sva-lint` | compiles each assertion module alone without UVM: `wrr_pin_sva` (pins only) and the four internal-state modules `wrr_credit_sva`, `wrr_select_sva`, `wrr_prio_sva`, `wrr_reset_sva`; none has a UVM dependency when reused. `wrr_pin_sva` reports with `$error` in every build; the others do by default, and the testbench build adds `+define+WRR_SVA_UVM` to route their failures to UVM |
| `make rtl-lint` | lints the supplied RTL alone with every Verilator warning on and no waivers (MAS §18.1 "lint-clean"; a record, not a gate) |
| `make cfg-check` | the illegal builds `badcw` (CREDIT_W too narrow for MAX_PRIO+1), `badn` (N = 12, not a power of 2) and `badid` (ID_BITS = 4 for N = 8) must each be rejected with `WRR_CFG` |
| `make checkers` | RTL mutants in `build/mut/` (the original RTL is untouched); each must be caught by its intended checker. Then every mutant again with assertion failures silenced (`+wrr_sva_silent`; the coverage collectors stay built and skip any sample that would hit an illegal bin): `SB-ALONE` / `SVA-ONLY` per mutant and a `SCOREBOARD-ALONE` total, and whether the state scoreboard flagged it too (`STATE-SCOREBOARD` total) |
| `make xinit` | a build with `--x-assign unique --x-initial unique`: three tests on five seeds with every register starting at a random value must pass (the reset sets all state); an RTL copy whose reset leaves `pointer_r` alone must fail |
| `make evidence [STEPS=...]` | runs regress, cov-summary, known-bug, cfg-check, plan-csv, sweep, xinit and checkers in that order and writes their output to `docs/results/` (below) |
| `make probe` | toolchain probe |

`make checkers` runs its two `+bug` cases in `build/default` and overwrites those
regression logs, so `make evidence` runs it last, after the per-run lines have been
taken from the regression logs.

Configurations (MAS §15, D9):

| Config | N | PRIORITY_W | CREDIT_W | Why |
| --- | --- | --- | --- | --- |
| `default` | 32 | 4 | 8 | supplied parameters |
| `n4` | 4 | 4 | 8 | smallest useful N, fast wrap |
| `n2` | 2 | 4 | 8 | smallest legal N |
| `n64` | 64 | 4 | 8 | §12.4 "efficient up to 64" |
| `n128` | 128 | 4 | 8 | §19 upper bound |
| `pw1` | 8 | 1 | 2 | narrowest legal weights (0/1) and credit width |
| `pw2` | 8 | 2 | 3 | narrowest weights with a middle value |
| `pw6` | 16 | 6 | 7 | wide weights (0..63), narrowest legal credit width |
| `n128pw6` | 128 | 6 | 7 | largest N with the widest weights |
| `badcw` | 8 | 4 | 4 | illegal on purpose, `cfg-check` only |
| `badn` | 12 | 4 | 8 | illegal on purpose (N not a power of 2), `cfg-check` only |
| `badid` | 8 | 4 | 8 | illegal on purpose (ID_BITS = 4: `pointer_r`/`prio_id` could reach N), `cfg-check` only |

Each run passes only if the exit code is 0, the log contains "TEST PASSED", and both
scoreboards compared at least the test's minimum number of cycles (`testplan.md`).
The RTL prints a line for every combinational evaluation; `scripts/run_test.sh`
drops those lines (`RTL: ...`) from the saved log.

## Results (2026-12-13, CI run 49136832197)

All results come from one `make evidence` run on the final code (CI run 49136832197,
commit 972e7e7). Its captured output is in `docs/results/`, and every number below can be
checked there, except the longest waits, whose source is given in their row:

| File | Content |
| --- | --- |
| `results/regression.txt` | `make regress`: one PASS/FAIL line per config × test × seed, with the scoreboard summary |
| `results/runs.txt` | from each of the 207 passing regression logs: scoreboard and state-scoreboard summaries, per-covergroup `FCOV` lines, `WRR_SVA_COVER` counters, driver idle cycles, final UVM error/warning counts |
| `results/coverage.txt` | `make cov-summary`: coverage merged per configuration, holes, key clashes, illegal bins, cover properties |
| `results/known_bugs.txt` | `make known-bug`: ARB-BUG-001 reproduction and its first errors |
| `results/cfg_check.txt` | `make cfg-check`: the illegal `badcw`, `badn` and `badid` builds rejected |
| `results/plan_check.txt` | `make plan-csv`: the requirement table, test table and every test's `reqs()` agree (with the link count) |
| `results/seed_sweep.txt` | `make sweep`: the random tests on five fresh seeds, with the seeds used |
| `results/xinit.txt` | `make xinit`: the random-initial-state runs and the missing-reset mutant |
| `results/checkers.txt` | `make checkers`: each mutant and the error that caught it |
| `results/rtl_lint.txt` | `make rtl-lint`: the supplied RTL linted alone, every warning on (MAS §18.1 record, not a gate) |

| Check | Result |
| --- | --- |
| Regression (9 configs × (6 random tests × seeds 1, 7, 42 + 5 directed tests once), less `wrr_spec_as_drawn_test` on `n2`, listed N/A) | **206 runs, 0 failed**, plus the 5 tracked expected failures below and 1 D6 switch run (`wrr_smoke_test` seed 1005 with `+wrr_d6_dontcare`: passes, `gnt_id` unchecked on no-grant cycles), 212 in `regression.txt`; 1,450,637 cycles compared by the scoreboard and 1,450,637 by the state scoreboard (`WRR_SSB` lines in `runs.txt`), 0 mismatches in either. The state scoreboard also compared the state at 2,998 first reset edges (`rst_checked=`); 1,329 reset edges showed ARB-BUG-001's signature and were waived (`waived_bug001=`), as were 727 `a_reset_is_sync` edges (`wrr_reset_sva`), all under `+waive_ARB_BUG_001` |
| Tracked expected failures (FD-2 to FD-5, ARB-BUG-001 unwaived) | `wrr_weights_test` seed 1001 with `+wrr_alt_fd2` (refill = prio), `wrr_random_test` seed 1002 with `+wrr_alt_fd3` (refill moves the pointer), `wrr_ack_stall_test` seed 1003 with `+wrr_alt_fd4` (a grant without ack moves the pointer) and `wrr_weights_test` seed 1004 with `+wrr_alt_fd5` (a requestor is refilled on its own when its credit reaches 0): all four XFAIL with `WRR_SB_MISMATCH`, so the RTL follows our reading of each and the alternative is one plusarg away. `wrr_reset_test` seed 1006 without `+waive_ARB_BUG_001`: XFAIL with `a_reset_is_sync` and `WRR_SSB_MISMATCH` (ARB-BUG-001 at ordinary resets) |
| Uninitialized state (`make xinit`) | **15/15 runs pass** with every register starting at a random value (3 tests × seeds 1, 7, 42, 1001, 2002); the RTL copy whose reset leaves `pointer_r` alone fails with `WRR_SB_MISMATCH` |
| Checker efficacy | **11/11 mutants detected by the intended checker** (table below); **11/11 also caught by the scoreboard alone** (`SCOREBOARD-ALONE`, every assertion silenced); in those runs the state scoreboard also flagged **9/11** (`STATE-SCOREBOARD`): all but M4 and M10, which change only `gnt_id`, an output no register holds |
| Seed sweep (6 random tests × 5 fresh seeds, default build) | **30 runs, 0 failed** (seeds in `seed_sweep.txt`) |
| No starvation (ARB-REQ-019) | `a_wait_eligible` and `a_wait_total` hold in every run. In `wrr_weights_test` (seeds 1, 7, 42: same values on each) the longest wait with credit reached exactly the N-1 bound on every build (1, 3, 31, 63, 127, 7, 7, 15, 127 grants to others for n2, n4, default, n64, n128, pw1, pw2, pw6, n128pw6), so the bound is tight; the longest total waits were 16 / 48 / 496 / 1008 / 2032 / 14 / 28 / 960 / 8128 against bounds 17 / 51 / 527 / 1071 / 2159 / 21 / 35 / 975 / 8255. These waits come from local runs of commit ceb8af8, whose stimulus and assertions are unchanged since (`WRR_SVA_WAIT` at the end of each log; not extracted into `results/`): `make run CFG=n128pw6 TEST=wrr_weights_test SEED=1` |
| Known defect | `wrr_reset_glitch_test` fails with `WRR_SB_MISMATCH` as expected (ARB-BUG-001): `mismatches=101`; the state scoreboard reports the pointer, credits and weights wrong from the same cycle (`WRR_SSB_MISMATCH`); `a_prio_frame` ×32, `a_consume_frame` ×31, `a_consume_credit` ×1, `a_consume_pointer` ×1, `a_wait_eligible` ×15 also fire. Ordinary resets without the waiver (`wrr_reset_test` seed 1): XFAIL with `a_reset_is_sync`, and the state scoreboard reports 4 mismatches at the first reset edges (`waived_bug001=0`) |
| Illegal configurations | all three stop at time 0 in a bound tier-2 module (`wrr_credit_sva` for CREDIT_W, `wrr_select_sva` for N and ID_BITS): `badcw` with `WRR_CFG ... CREDIT_W=4 cannot hold a refill of 2**PRIORITY_W=16 (MAS §15)`, `badn` with `WRR_CFG ... N=12 is not a power of 2 (MAS §15)`, `badid` with `WRR_CFG ... ID_BITS=4 encodes 16 ids for N=8: pointer_r and prio_id could reach N (MAS §16.1)` |
| Driver idle cycles | 5 per run, all in the drain after the last item |

Functional coverage merged over the 23 runs of each configuration, 22 on `n2` (`make cov-summary`; CI run 49206888864, commit 641a399). Four collectors share one pin history: `wrr_coverage` (`cg_cycle`, `cg_reset`), `wrr_grant_coverage` (`cg_grant`), `wrr_temporal_coverage` (`cg_temporal`) and `wrr_fair_coverage` (`cg_fair`, `cg_round`, `cg_round_mix`, `cg_progress`):

| Config | cg_cycle | cg_grant | cg_temporal | cg_reset | cg_fair | cg_progress | cg_round | cg_round_mix | Key clashes | Illegal bins hit | Cover properties |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| default | 87/87 | 85/85 | 46/46 | 14/14 | 23/23 | 3/3 | 7/7 | 4/4 | 0 | 0 of 5 | 32/32 |
| n2 | 81/81 (6 n/a) | 42/42 (13 n/a) | 45/45 (1 n/a) | 14/14 | 19/19 (4 n/a) | 3/3 | 7/7 | 3/3 (1 n/a) | 0 | 0 of 5 | 32/32 |
| n4 | 87/87 | 54/54 (3 n/a) | 46/46 | 14/14 | 23/23 | 3/3 | 7/7 | 4/4 | 0 | 0 of 5 | 32/32 |
| n64 | 87/87 | 117/117 | 46/46 | 14/14 | 23/23 | 3/3 | 7/7 | 4/4 | 0 | 0 of 5 | 32/32 |
| n128 | 87/87 | 181/181 | 46/46 | 14/14 | 23/23 | 3/3 | 7/7 | 4/4 | 0 | 0 of 5 | 32/32 |
| pw1 | 73/73 (14 n/a) | 53/53 (8 n/a) | 46/46 | 14/14 | 17/17 (6 n/a) | 3/3 | 4/4 (3 n/a) | 1/1 (3 n/a) | 0 | 0 of 5 | 32/32 |
| pw2 | 87/87 | 61/61 | 46/46 | 14/14 | 23/23 | 3/3 | 7/7 | 4/4 | 0 | 0 of 5 | 32/32 |
| pw6 | 87/87 | 69/69 | 46/46 | 14/14 | 23/23 | 3/3 | 7/7 | 4/4 | 0 | 0 of 5 | 32/32 |
| n128pw6 | 87/87 | 181/181 | 46/46 | 14/14 | 23/23 | 3/3 | 7/7 | 4/4 | 0 | 0 of 5 | 32/32 |

White-box coverage of the debug-visible state (`wrr_state_coverage`, fed by the passive state agent), same runs:

| Config | cg_s_pointer | cg_s_credit | cg_s_prio |
| --- | --- | --- | --- |
| default | 14/14 | 7/7 | 13/13 |
| n2 | 9/9 (5 n/a) | 7/7 | 13/13 |
| n4 | 14/14 | 7/7 | 13/13 |
| n64 | 14/14 | 7/7 | 13/13 |
| n128 | 14/14 | 7/7 | 13/13 |
| pw1 | 14/14 | 6/6 (1 n/a) | 10/10 (3 n/a) |
| pw2 | 14/14 | 7/7 | 13/13 |
| pw6 | 14/14 | 7/7 | 13/13 |
| n128pw6 | 14/14 | 7/7 | 13/13 |

n/a: bins whose value range is empty on that build, such as `cp_id_class.mid` =
[1:N-2] = [1:0] on `n2` or `cp_weight.mid` = [1:MAX_PRIO-1] = [1:0] on `pw1`, and the
cross bins built on them. `cov_merge.py` computes each range from the build's
parameters, lists every such bin in `coverage.txt` with its range, and would report a
hit on one as an error. No other bin is excluded.

Holes closed on the way (`testplan.md`, coverage closure): a stall of 8+ cycles with
a single requestor (all configs; new segment in `wrr_ack_stall_test`), an update
to weight 0 in a refill cycle (`n64`; new case in `wrr_refill_update_test`), and a
max-weight requestor waiting past a refill (`n128pw6`; long-wait sequence in `wrr_weights_test`).

Assertion antecedents reached (`WRR_SVA_COVER`, one line per tier-2 module, default
config, `wrr_random_test` seeds 1 / 7 / 42): refill_with_req 20 / 41 / 31, stall 1196 /
1131 / 1348, consume 2253 / 2396 / 2267, pointer_wrap 181 / 231 / 225 (`u_select_sva`);
upt_with_ack 394 / 245 / 342, upt_with_stall 221 / 145 / 132, upt_in_refill 78 / 58 / 46
(`u_prio_sva`). The reset antecedents are reached in `wrr_reset_test` (seed 1, `u_reset_sva`:
reset_with_req 10, reset_with_ack 9, reset_with_upt 7).

Mutants (each is an edit to a copy of the RTL in `build/mut/`, or the RTL's own `+bug` path):

| Mutant | Fault | Test | Caught by |
| --- | --- | --- | --- |
| M1 | scan from index 0 instead of the pointer | random | `WRR_SB_MISMATCH` |
| M2 | credit/pointer advance without ack | ack_stall | `a_credit_frozen_without_ack` |
| M3 | refill ignores a same-cycle weight update (`+bug`) | prio_update | `a_refill` |
| M3b | same fault as M3 (`+bug`) | refill_update | `WRR_SB_MISMATCH` (grant order) |
| M4 | `gnt_id` off by one | smoke | `a_gnt_id_match` |
| M5 | refill to prio instead of prio+1 | smoke | `a_progress_after_refill` |
| M6 | pointer not advanced past the winner | random | `a_consume_pointer` |
| M7 | state advances only when ack is withheld | ack_stall | `a_hold_without_ack` |
| M8 | a refill cycle moves the pointer | random | `a_refill_pointer` |
| M9 | a consumed grant also refills every other credit | smoke | `a_consume_frame` |
| M10 | `gnt_id` non-zero on a no-grant cycle (D6) | smoke | `a_gnt_id_idle` (pin checker; it stops the run in that cycle, so the scoreboard's `WRR_SB_MISMATCH` shows in the scoreboard-alone run) |

M3 changes credits for only one round, so random traffic rarely shows it in the
grant order; `wrr_refill_update_test` was written so the scoreboard sees it too (M3b).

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

Command: `make probe` (from `tb/`). It runs from a clean build in a minimal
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
   For uninitialized state use `--x-assign unique --x-initial unique` with
   `+verilator+rand+reset+2` (`make xinit`): every register starts random per seed.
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
| Archive | `weighted-round-robin-arbiter.zip` (the zip itself is not included; its `spec/` and `rtl/` files are, see below) |
| SHA-256 | `5f8f9e0a780af5c4db1118954bf47c9661ebb5137ed8fb786fff06b4da62421c` |
| Extraction | checked byte-identical with per-file SHA-256 |
| Files | `spec/weighted_round_robin_mas.pdf` (21 pp), `rtl/weighted_round_robin.sv`, `rtl/rtl.vf` |
| Top / params | `weighted_round_robin`; N=32, PRIORITY_W=4, ID_BITS=$clog2(N), CREDIT_W=8 |
| Known bugs (site) | 1 |

License: the archive has no license file. The MAS is marked "Internal Use Only;
Confidential and proprietary — Not for external distribution" (§1.5): it goes
back only to MooresLab with the entry, and is not published anywhere else.

Included in the entry, unchanged, under `ref/`: the MooresLab files of the sample (specification, register description where supplied, and RTL with its filelist), so every section citation and every RTL line in `bugs.md` can be checked against the source. They are returned only to MooresLab, which published them; entries are not visible to other entrants.

## Spec ambiguities

Each ambiguity is resolved as a decision (D1–D12) in `testplan.md`. Other notes:
- §16.1 states "req != 0 -> gnt_w != 0" as a same-cycle assertion, which conflicts
  with the refill cycle of §9.2. It is checked instead as next-cycle progress
  (`a_progress_after_refill`).
- Document control: the MAS is dated 2025-04-22, but its revision table lists v1.2
  on 2025-04-28. The §4.3 file names (`wrr_*.sv`) don't match the single supplied
  RTL file.

## Progress

Each entry is a dated record of that iteration: counts quoted in it (for example the number of traceability links) describe the run of that day and are not updated. The current numbers are in Results above.

- **2026-12-06, third iteration** (round-2 scorecard, 92.4%):
  - Test plan: formal deviations FD-1..3 for the spec conflicts (D1, D2, D5); a table of the §12 performance figures, each checked or excluded with the reason; Spec § / Coverage / Last regression columns in the test table; the requirements table is the exact inverse of each test's `reqs()`; ARB-REQ-014/015 marked documentation only.
  - Assertions: `a_reset_values` takes the state as sampled arguments; failure messages print the expected values (`$past` of packed copies).
  - Coverage: how a stall ends (ack, withdrawn, preempted, reset); illegal bins for a round-quota overrun and for `gnt_id` not naming the `gnt_w` bit; scan skip distance; update in the middle of a quota; update kind × value and weight × wait crosses; an intent comment on every coverpoint.
  - Driver: a defined idle cycle when no item is pending (no update, `ack` low), counted.
  - Tests: directed tests run once per build; every test prints its requirement list.
  - `cfg-check`: new `badn` build (N = 12).
  - New legal build `n128pw6` (N = 128 with 6-bit weights): both size extremes at once.
  - `cg_reset` crosses: traffic × programmed weights, and ack during reset with and without requests pending (new reset case in `wrr_reset_test`).
  - `a_state_frozen_without_ack` failure message prints the expected pointer and the granted requestor's credit before and after.
  - Machine-readable plan: the requirements and test tables are exported to CSV (`make plan-csv`).
  - Traceability check: `make plan-csv` verifies that the requirement table, the test
    table and each test's `reqs()` give the same 47 requirement-test links in both
    directions (a removed link in any of the three is reported and fails).
  - Coverage merge integrity: see `testplan.md`, coverage closure.
- **2026-12-07:** fourth iteration, from a local review of all six dimensions.
  - Requirement ARB-REQ-019 (no starvation, MAS §4.1, §14.2): `a_wait_eligible` (a requestor with credit waits at most N-1 grants to others) and `a_wait_total` (at most (N-1)·(2^PRIORITY_W+1) in all), per requestor; `c_wait_eligible_long` cover; `WRR_SVA_WAIT` reports the longest waits each run. The N-1 bound is reached exactly on every build.
  - Assertions reusable without UVM: `+define+WRR_SVA_STANDALONE` turns failures into `$error`; `make sva-lint` compiles the checker alone.
  - Agent: passive mode (monitor only, `is_active`), for reuse where other logic drives the arbiter.
  - Seed policy: `make sweep` runs the random tests on five fresh date-derived seeds in every evidence run (`seed_sweep.txt`); the gating seeds stay 1, 7, 42.
  - `make known-bug` prints the scoreboard summary and the frame-assertion failure counts; bugs.md excerpts re-quoted from the current log format.
  - Test plan: stale script name and the "draw nothing from the seed" wording corrected; plan check and sweep captured in `docs/results/`.
- **2026-12-07 (later):** fifth iteration, from the round-3 scorecard (94.8%).
  - Assertions: the tautological `a_pointer_range`/`a_prio_id_range` removed (the power-of-2 check covers ARB-REQ-014/015); messages print sampled values; `c_grant` and per-index `c_consume_id` covers; `c_pointer_wrap` needs a real wrap; the bind is in its own file (`wrr_sva_bind.sv`).
  - FD-2 and FD-3: the alternative readings are built into the model (`+wrr_alt_fd2`, `+wrr_alt_fd3`) and run in every regression as tracked expected failures.
  - Coverage: `cg_fair` (grants to others between a requestor's grants) and `cg_progress` (illegal: requests with no grant in two consecutive cycles).
  - Two more legal builds at the parameter minimums: `n2` (N = 2) and `pw1` (PRIORITY_W = 1). The model self-test's first example now adapts to N < 4. Bins whose range is empty there are listed as n/a by `cov_merge.py`, computed from the build's parameters.
  - Scoreboard mismatch message names the no-grant case; plan CSV gains priority, requirement IDs and pass criteria.
  - Evidence: 198 runs on 9 builds, 100% coverage on every build, 15/15 cover properties, 10/10 mutants.
- **2026-12-07 (F12):** the coverage no longer copies the refill rule. The round-quota shadow is replaced by an observed upper bound (largest weight written before or during the round + 1), which makes no D4 choice; refill, selection and pointer rules now exist only in the reference model.
- **2026-12-07 (round 4):** sixth iteration, from the round-4 scorecard (95.2%).
  - Test plan: a verbatim MAS excerpt for every requirement; ARB-REQ-014/015 rows point to the time-0 power-of-2 check, not the removed assertions; the Last regression column is filled by `plan_csv.py` from `docs/results` (`--check` flags a stale column); specific § citations for the random test and the self-test; X injection listed as a known gap (4-state simulator or formal).
  - FD-1: `wrr_spec_scenario_test` part 2 drives each §17 table as drawn and logs the §17 `gnt_id` next to the observed one per row (`WRR_FD1`); the observed rows are pinned (`WRR_FD1_CHANGED`). A and B match the tables read one cycle late, C matches, D and E (weight-ordered selection) match neither (testplan, FD-1 per scenario).
  - Assertions: `wrr_sva` rejects a CREDIT_W that cannot hold 2^PRIORITY_W at time 0 (`WRR_CFG`), so the checker validates its own parameters when reused.
  - Coverage: `x_stall_end_pop` (how a stall ends × competing requestors; one bin unreachable on `n2`, listed n/a with its reason); every coverpoint names its ARB-REQ; the header lists all six covergroups and states the shadow state only classifies samples; FCOV lines carry the instance path.
  - Tests: `wrr_random_test` draws a reset rate (0–2%, at most 30 reset cycles per segment), so ARB-REQ-012 is exercised at random points; `wrr_weights_test` draws its heavy requestor and sparse mask from the seed; `wrr_ack_stall_test` ends with `wrr_stall_end_seq`; the reset-glitch check runs on `default` and `n64`.
- **2026-12-07 (round 5):** from the round-5 scorecard (95.2%).
  - Scoreboard: the first 10 mismatches are reported in full; later ones are counted, and one more `WRR_SB_MISMATCH` error gives their number and the first divergent cycle (`wrr_reset_glitch_test`: 10 printed, "91 further mismatches not printed (first divergence: cyc=40 ...)", `mismatches=101` unchanged).
  - The entry now includes the supplied MAS and RTL unchanged under `ref/`, so every citation can be checked (see Supplied inputs).
  - Evidence headers: `evidence.sh` ignores file-mode bits when it reports whether the source matched the commit. The CI step `chmod +x scripts/*.sh` had made every CI result say "plus uncommitted changes", although the files were exactly the commit.
  - `docs/results`, `testplan.md` and `testplan_tests.csv` are now from CI run 47933067428 at commit 9d27f28 (all steps; headers read "arbiter/tb unmodified"). The previous files came from a local run on an older tree. Changes: `cg_temporal` is 30/30 on every build (29/29 + 1 n/a on n2) with the stall-end and stall-length crosses; the illegal-configuration builds now stop in the assertions module; regression totals, wait maxima and the summary table were updated from these files. The "sweep" row of the coverage table was removed: `seed_sweep.txt` records pass/fail per run, not merged coverage, so that row had no recorded source.
- **2026-12-07: open items from all four arbiter scorecards.** Each finding of the four scorecards was checked against the code; these were still open and are now done:
  - Scoreboard detection shown on its own: `make checkers` reruns every mutant with all assertion failures silenced (`+wrr_sva_silent`, counted, not reported). Locally the `+bug` refill mutant gives 0 `WRR_SVA` reports with the flag (4 without) and still fails on `WRR_SB_MISMATCH`.
    - CI run 47952888386 (commit 4c60d02) reported `SCOREBOARD-ALONE: 8/10`: M4 (`gnt_id` off by one) and M9 (consume refills the others) showed no `WRR_SB_MISMATCH`. Rerun locally, M4 stopped at the coverage illegal bin `id_mismatch` (Verilator `$stop`) in the same cycle, before the scoreboard compared it; an illegal-bin hit can do the same to any mutant. The flag now also leaves the coverage collector out (`wrr_env`). Locally, both mutants then fail on `WRR_SB_MISMATCH` on their own test and on `wrr_random_test` seed 1.
  - `c_wait_total_long`: a cover for `a_wait_total`'s long case (a wait longer than N-1 grants, so it spans a refill). Cover properties become 16.
  - Covergroup instances get unique names (`set_inst_name`, the component path plus the covergroup name).
  - Driver: after a reset glitch `rst` returns to the item's own level, not always 0.
  - CI run 47970430912 (commit ee7e3f1, `arbiter/tb` unmodified) regenerated `results/`: 200 runs as expected, 16/16 cover properties on all 9 builds, 10/10 mutants by the intended checker, `SCOREBOARD-ALONE: 10/10`, seed sweep 30 runs 0 failed.
- **2026-12-08: uninitialized state and packaging text.**
  - `make xinit` (new evidence step, `results/xinit.txt`): every register starts at a random value per seed (`--x-assign unique --x-initial unique`, `+verilator+rand+reset+2`). Locally `wrr_smoke_test`, `wrr_reset_test` and `wrr_random_test` pass on seeds 1, 7, 42, 1001, 2002 (15/15), and an RTL copy whose reset leaves `pointer_r` alone fails with `WRR_SB_MISMATCH` at cycle 3.
  - Test plan and `toolchain.md` no longer say the MAS is missing: it is included under `ref/spec/`.

- **2026-12-08: findings of the 97.5% entry.**
  - FD-4 (was a Major): §6.3 moves the pointer whenever a requestor is found, with no ack condition; D3 holds it without ack. Recorded as a formal deviation; `+wrr_alt_fd4` runs the §6.3 reading as a fourth tracked expected failure (`wrr_ack_stall_test` seed 1003).
  - `gnt_id` on no-grant cycles: compared to 0 (MAS §17 Scenario A) by the scoreboard and the new `a_gnt_id_idle`; mutant M10 (both fire, and the scoreboard alone with assertions silenced).
  - `cfg-check`: new `badid` build (ID_BITS = 4 for N = 8), rejected at time 0; ARB-REQ-014/015 now link to it instead of `wrr_random_test`.
  - Coverage: `cp_skip` measures the distance from the last consumed winner (`after_last`, an observation), not a modelled pointer; `cg_fair` samples once per grant, not on every stalled cycle of it.
  - The regression fails if any of its logs ran with `+wrr_sva_silent` (for `scripts/mutate.py` only).
- **2026-12-08: remaining minors of the 97.5% entry (same patterns as the bridge and fabric cards).**
  - `wrr_sva` reports with `$error` by default and needs no UVM; the Makefile adds `+define+WRR_SVA_UVM` to route failures to UVM (was the reverse, `WRR_SVA_STANDALONE`).
  - New per-index cover `c_prio_held[i]`: the antecedent of `a_prio_frame[i]` (a nonzero weight held across an edge without an update or reset).
  - ARB-REQ-013 coverage: `wrr_sva` counts reset pulses that rise and fall between two clock edges from the pin's own events (a `WRR_RST_GLITCH` line when each one happens, since a failing run skips the end-of-run `WRR_SVA_COVER` line where `rst_glitch=` also appears; `make known-bug` prints the count); the edge-sampled monitor cannot see them.
  - CI run 48012809169 (commit 6344dd4) regenerated `results/`: 201 runs as expected (198 pass, 3 tracked XFAIL: FD-2, FD-3, FD-4), 16/16 cover properties on all 9 builds, coverage unchanged, 11/11 mutants by the intended checker and 11/11 by the scoreboard alone, `cfg-check` 3/3 rejected (`badid` new), seed sweep 30/30, `xinit` 15/15 plus the mutant.
  - CI runs 48146437570 (commit c1872f7) and 48165925046 (commit 7675bde) regenerated `results/`: 201 runs as expected (198 pass, 3 tracked XFAIL), 17/17 cover properties on all 9 builds (`c_prio_held` added), coverage otherwise unchanged, 11/11 mutants by the intended checker and 11/11 by the scoreboard alone, `xinit` 15/15 plus the mutant. The first run printed no glitch count (the failing known-bug run ends through `$fatal` before the final blocks); after the `WRR_RST_GLITCH` change `make known-bug` shows `rst_glitch=1` on both builds.
- **2026-12-08: coverage is observation-only (F12); spec-owner query recorded (A6).**
  - Coverage: the round-quota bound (`quota`/`used`) and its illegal bin `cp_quota_overrun.overrun` are removed, and so is the `cg_progress` illegal bin `no_grant_after_refill`: both repeated checks the assertions already make (`a_gnt_has_credit`, `a_consume`, `a_progress_after_refill`) and the scoreboard's cycle-exact comparison. `cg_progress` now records what follows a refill (grant consumed, grant held, no request). `cp_upt_mid_quota` becomes `cp_upt_in_round` (an update to a requestor already granted since the last no-grant cycle, observed). `cp_skip` is computed from the previous consumed winner only (same bins). The three illegal bins left read one cycle's pins and need no state.
  - Test plan: FD-1..4 were sent to MooresLab on 2026-12-09 through the benchmark feedback channel; the FD section records that and the reason for each chosen reading (FD-3 noted as the closest call: §7.1 and §14.2 lean the other way).
  - Local check: regression 201 runs (3 tracked XFAIL), coverage 100% in every configuration except the documented n/a bins, 3 illegal bins 0 hit, 17/17 cover properties, known bug reproduced (`rst_glitch=1`). CI results to follow.
  - CI run 48201711349 (commit 6058081) regenerated `results/`: regression 201 runs (3 tracked XFAIL), coverage table above (3 illegal bins, 0 hit; 17/17 cover properties in every configuration), 11/11 mutants (11/11 scoreboard alone), xinit and cfg-check as before, known bug reproduced.
- **2026-12-08: deviation reasons cite the MAS only (S5).** Test plan FD-3, FD-4 and D6 no longer give the RTL's behavior as a reason: FD-3 rests on §6.3 being the pointer's definition, FD-4 on §5/§6.2, D6 on §17 Scenario A. Documentation only: no check, test or result changed.
- **2026-12-09: findings of the 97.2% entry.**
  - Coverage: `cg_progress` keeps the illegal bin `no_progress` (a refill with requests not followed by a grant, observed); `cg_fair` crosses the wait class with the waiting requestor's weight class (`x_fair_weight`); the header lists the four illegal bins. SVA: every assertion has the same Intent / Spec / Fails if / Cover block. Test plan: counts corrected (11 mutants, 17 cover properties, 201 runs), X/Z sign-off row, D11 (per-requestor vs global refill), gap question (5). Commit 342bd45.
  - CI run 48251529767 (commit 342bd45): regression 201 runs as expected (3 tracked XFAIL), 11/11 mutants (scoreboard alone 11/11), coverage 100% on 8 of 9 builds; one hole on `n128pw6`, `cg_fair.x_fair_weight.over_refill_x_max` (random traffic with 128 requestors and weights to 63 never made a max-weight requestor wait past a refill). Not copied into `results/`.
  - Closed with stimulus: `wrr_weights_test` ends with `wrr_late_raise_seq` (the seed-drawn heavy requestor at weight 0 uses its one credit, is raised to the max weight while the others still hold credits, and waits until the refill). Local check: `wrr_weights_test` seed 1 passes on `n128pw6` (cg_fair 100% in that run alone), `default`, `n2` and `pw1`. CI run 48361066171 (commit fc05cb5) regenerated `results/`: 201 runs as expected (198 pass, 3 tracked XFAIL), coverage 100% on all 9 builds (4 illegal bins, 0 hit; 17/17 cover properties), 11/11 mutants (scoreboard alone 11/11), seed sweep 30/30, `xinit` 15/15.
- **2026-12-09: findings of the 97.6% entry.**
  - FD-5: the per-requestor refill of §14.2/§4.1 against the global refill of §6.2/§7.1/§8.2 (D11) is now a formal deviation. `+wrr_alt_fd5` runs the §14.2 reading as a fourth tracked expected failure (`wrr_weights_test` seed 1004). A run with any alternative reading prints a `WRR_ALT_READING` warning.
  - Coverage: cover property `c_refill_leftover[i]` (a refill replaces the unused credit of a requestor that is not requesting); crosses `x_stall_len_end` (stall length × how it ends) and `x_reset_upt_prog` (weight write during reset × weights held). `wrr_stall_end_seq` drives every ending at stall lengths 1, 2, 4 and 8.
  - The `FCOV` lines are printed once on every UVM exit path: `report_phase`, `pre_abort` (UVM_FATAL or the error limit), and just before an illegal bin stops the run.
  - Test plan: the requirement and test tables use the same test names (`plan_csv.py` now rejects any other name), and the ARB-REQ-013..015 and 017 cells are reduced to one item with the explanation below the table.
  - Coverage of long waits (re-grade of the same entry): `cg_fair` gains the bin `near_bound` (at least (N-1)·2^PRIORITY_W grants to others, against the `a_wait_total` bound (N-1)·(2^PRIORITY_W+1)), and the `cp_wait_len` bins scale with N. `wrr_long_wait_seq` replaces `wrr_late_raise_seq` in `wrr_weights_test` and drives both long-wait classes for weights 0, middle and max.
  - FD-5 and the D6 question (`gnt_id` without a grant) were sent to MooresLab on 2026-12-09.
  - CI run 48401962532 (commit ceb8af8) regenerated `results/`: 202 runs as expected (198 pass, 4 tracked XFAIL), coverage 100% on all 9 builds (4 illegal bins, 0 hit; 18/18 cover properties), 11/11 mutants (scoreboard alone 11/11), seed sweep 30/30, `xinit` 15/15 plus the mutant, `cfg-check` 3/3 rejected, known bug reproduced.
- **2026-12-10: finding of the 99.6% entry (F7).** `cg_cycle` records whether a weight update raises, lowers or keeps the old weight (`cp_upt_dir`), crossed with the update context (`x_upt_kind_dir`): 21 new bins. No test, check or model changed.
  - CI run 48496170212 (commit 10e78b2) regenerated `results/`: 202 runs as expected (198 pass, 4 tracked XFAIL), coverage 100% on all 9 builds with every new bin hit (4 illegal bins, 0 hit; 18/18 cover properties), 11/11 mutants (scoreboard alone 11/11), seed sweep 30/30, `xinit` 15/15 plus the mutant, `cfg-check` 3/3 rejected, known bug reproduced.
- **2026-12-10: findings of the 98.8% entry (A13, A23, F6).** `cg_grant` records whether a consumed grant is the first one after a refill cycle (`cp_refill_first`), crossed with the scan skip distance (`x_refill_skip`) and with wrap (`x_refill_wrap`), so the scan position after a refill (D5) is visible in coverage: 14 new bins on most builds (10 on `n2`, where the near and far skip ranges are empty). Test plan: planned item XZ-1 (X/Z on the inputs, with its check, owner and reopen trigger), decision D12 (§7.2 "one-hot per requestor" for `req` read as one bit per requestor), and `wrr_spec_scenario_test` split into part 1 and part 2 rows with the builds each applies to. No test, check or model changed.
  - CI run 48642340830 (commit 9bc3824) regenerated `results/`: 202 runs as expected (198 pass, 4 tracked XFAIL), 1,326,204 cycles compared as before, coverage 100% on all 9 builds with every new bin hit (4 illegal bins, 0 hit; 18/18 cover properties), 11/11 mutants (scoreboard alone 11/11), seed sweep 30/30, `xinit` 15/15 plus the mutant, `cfg-check` 3/3, ARB-BUG-001 reproduced. One more Verilator `VARHIDDEN` warning per build (88, was 87): the new covergroup sample argument, like every existing one.
- **2026-12-12: assertion, scoreboard and coverage hardening.**
  - Assertions: `a_no_x_rst`, `a_no_x_inputs`, `a_no_x_outputs` (planned item XZ-1; inert under 2-state Verilator, ready for a 4-state simulator or formal tool) and the paired cover `c_consume_other[i]` for `a_consume_frame[i]`.
  - D6 switch: `+wrr_d6_dontcare` (and the `wrr_sva` parameter `CHECK_GNT_ID_IDLE`) turns off `a_gnt_id_idle` and the scoreboard's no-grant `gnt_id` compare with no code change; each switch is printed at time 0 (`WRR_SVA_MODE`, `WRR_SB_MODE`); the regression runs it once.
  - Runs that exist only to fail never pass: `+wrr_sva_silent` and `+wrr_alt_fd2..5` end through `$fatal` (`TEST NOT PASSED`) in `wrr_base_test`; the regression's silenced-log check reads the time-0 `WRR_SVA_MODE` line.
  - Monitor item pin fields are `logic` and the scoreboard compares with `!==`, so an X on an output is a mismatch on a 4-state simulator.
  - Coverage: `cp_quota_complete` is not sampled for a requestor whose weight was rewritten in a granted cycle of the current round, and every no-grant cycle starts a round.
  - `make rtl-lint` (new `results/rtl_lint.txt`): the supplied RTL alone under Verilator `-Wall` gives 23 warnings (4 LATCH, 3 UNOPTFLAT, 3 ALWCOMBORDER, 12 WIDTH, 1 UNUSEDSIGNAL), so MAS §18.1 "lint-clean" is not met; recorded in the test plan, not filed as a functional bug (no behaviour difference in any run).
  - CI run 49007859189 (commit 420a853) regenerated `results/`: 203 runs as expected (198 pass, 4 tracked XFAIL, 1 D6 run pass), 1,326,336 cycles compared, coverage 100% on all 9 builds (4 illegal bins, 0 hit; 19/19 cover properties), 11/11 mutants (scoreboard alone 11/11), seed sweep 30/30, `xinit` 15/15 plus the mutant, `cfg-check` 3/3, ARB-BUG-001 reproduced, plan check 50 links.
- **2026-12-12: two-tier checkers, round coverage, §17 tests split.**
  - Assertions: `wrr_pin_sva` (tier 1, MAS §5 pins only, bound into `wrr_if`) and `wrr_sva` (tier 2, internal state, bound into the DUT); `make sva-lint` compiles each alone without UVM.
  - Coverage: `cg_round` records, per requestor and round, a whole quota used (weight+1 consumed grants; per weight class, and interleaved with other winners) and a round cut short by a refill (ARB-REQ-011, 018). `cg_fair.near_bound` now ends at the `a_wait_total` bound (N-1)·(2^PRIORITY_W+1), and a longer wait is the illegal bin `over_bound` (ARB-REQ-019). The cross `x_upt_event` is removed: it repeated `x_upt_kind_val` (`cg_cycle` 80 bins, was 92).
  - Tests: `wrr_spec_scenario_test` runs §17 scenarios A–E under the §6–§8 rules; the as-drawn characterization (FD-1) is its own test, `wrr_spec_as_drawn_test`. Both take `+wrr_scenario=<letters>` to run any subset, and each test's minimum compared cycles is the sum over the scenarios run.
  - CI run 49025042657 (commit 4a367a1) regenerated `results/`: 212 runs as expected (207 pass, 4 tracked XFAIL, 1 D6 run pass), 1,326,368 cycles compared, coverage 100% on all 9 builds (5 illegal bins, 0 hit; 24/24 cover properties), 11/11 mutants (scoreboard alone 11/11), seed sweep 30/30, `xinit` 15/15 plus the mutant, `cfg-check` 3/3, ARB-BUG-001 reproduced, plan check 54 links.
- **2026-12-12: pin checker bound to the DUT, fairness coverage split out.**
  - Assertions: `wrr_pin_sva` is bound to the DUT's ports by name (it was bound into the interface `wrr_if`, which IEEE 1800 does not allow for a module and other simulators reject) and reports with `$error` only, in every build, so it has no UVM dependency. Its first failure stops the run (Verilator error limit 1); `run_test.sh` judges by exit status and log signature, so pass/fail is unchanged. Mutant M10 (`gnt_id` non-zero with no grant) is now caught first by `a_gnt_id_idle`, which stops the run in that cycle; the scoreboard's `WRR_SB_MISMATCH` for it shows in the scoreboard-alone run.
  - Coverage: `cg_fair`, `cg_round` and `cg_progress` move to a second subscriber, `wrr_fair_coverage`. Weight classes in `cg_grant`, `cg_fair` and `cg_round` are the weight in force (as written up to the last no-grant cycle, D4), so a weight written in a granted cycle no longer needs a special case. The grant count behind `cp_upt_in_round` is cleared on every no-grant cycle, idle ones too. `cp_skip` gains `same_winner` (N-1, the scan went all the way round), split out of `far`; `one` is empty on `n2`, where a skip of 1 is the same winner.
  - Regression: `wrr_spec_as_drawn_test` is listed N/A on `n2` (no requestors 2..3) instead of passing with 0 cycles compared.
  - Test plan: per-build notes for the §17 tests and the long-wait stimulus moved from the test table to "Test notes"; cover-property goal 24/24.
  - CI run 49037525675 (commit de68bb4): everything as expected except M10, caught by `a_gnt_id_idle` before the scoreboard (10/11 by the intended checker, 11/11 scoreboard alone); fixed in commit 65abf2e by naming `a_gnt_id_idle` as M10's checker.
  - CI run 49061862272 (commit 65abf2e) regenerated `results/`: 211 runs as expected (206 pass, 4 tracked XFAIL, 1 D6 run pass, 1 N/A not run), 1,326,368 cycles compared, coverage 100% on all 9 builds (5 illegal bins, 0 hit; 24/24 cover properties), 11/11 mutants (scoreboard alone 11/11), seed sweep 30/30, `xinit` 15/15 plus the mutant, `cfg-check` 3/3, ARB-BUG-001 reproduced, plan check 54 links.
- **2026-12-13: more units, each with its own checklist; zip 3 findings fixed.**
  - Assertions: the internal-state checker is split by the part of the state it checks: `wrr_credit_sva`, `wrr_select_sva`, `wrr_prio_sva`, `wrr_reset_sva`, all bound into the DUT, each with its own covers and counters. `a_consume` became `a_consume_credit` and `a_consume_pointer`; `a_state_frozen_without_ack` became `a_credit_frozen_without_ack` and `a_pointer_frozen_without_ack`. `a_hold_without_ack` (pin checker) now allows a held grant to move only to a newcomer before the held requestor in scan order from the pin-derived scan start.
  - Coverage: four collectors (`wrr_coverage`, `wrr_grant_coverage`, `wrr_temporal_coverage`, `wrr_fair_coverage`), always built, reading one shared pin history (`wrr_pin_history`) instead of each rebuilding it. New: `cg_round` illegal bin `cp_quota_overrun.overrun` (more grants in a round than the weight in force + 1) and `cg_round_mix` (two or three weight classes using their whole quota in the same round; `wrr_weights_test` adds a middle-and-highest weight pattern for it).
  - State scoreboard: a passive state agent (`wrr_state_if`, `wrr_state_agent`) publishes the debug-visible pointer, credits and weights each edge, and `wrr_state_scoreboard` compares them with its own reference-model instance every cycle. It skips cycles with `rst` high, like the pin scoreboard, and counts those where the state is already at reset values (`early_reset=`, ARB-BUG-001).
  - Test plan: D13 records the reading of the §9.2/§12.2 "1 cycle" latency.
  - CI run 49083899851 (commit 352281f): everything as expected, but `runs.txt` lacked the state scoreboard's summary lines; `evidence.sh` now captures them (commit 972e7e7).
  - CI run 49136832197 (commit 972e7e7) regenerated `results/`: 211 runs as expected (206 pass, 4 tracked XFAIL, 1 D6 run pass, 1 N/A not run), 1,447,544 cycles compared by each scoreboard, coverage 100% on all 9 builds (6 illegal bins, 0 hit; 30/30 cover properties), 11/11 mutants by the intended checker, 11/11 scoreboard alone, 9/11 also by the state scoreboard, sweep 30/30, xinit 15/15, cfg-check 3/3, ARB-BUG-001 reproduced.
- 2026-12-13: ARB-BUG-001 checked at every ordinary reset, with a counted waiver.
  - Assertions: the next-state rules in `wrr_credit_sva`, `wrr_select_sva` and `wrr_prio_sva` no longer accept any sampled reset (`##1 (rst || ...)`): a reset sampled at the next edge excuses the next state only with `+waive_ARB_BUG_001` and only when the register is already at its reset value (the bug's exact signature). New `a_reset_is_sync` (`wrr_reset_sva`): after a grant from a non-reset state, the state must not be at the reset values at the first edge that samples `rst`; cover `c_reset_after_grant`; waived edges counted (`waived_bug001=` on the WRR_SVA_COVER line).
  - State scoreboard: compares the state at the first edge that samples `rst` too (`rst_checked=`); a state already at its reset values there is a mismatch, or a counted waived edge with the plusarg (`waived_bug001=`, replacing `early_reset=`).
  - Runs: `scripts/run_test.sh` adds `+waive_ARB_BUG_001` to every run unless `WRR_WAIVE=` is empty. The regression adds one unwaived `wrr_reset_test` run (seed 1006) as a tracked expected failure (signature `a_reset_is_sync`, plus a state-scoreboard mismatch); `make known-bug` adds the same unwaived run (seed 1). Local: `a_reset_is_sync` ×4 and 4 SSB mismatches in `wrr_reset_test` seed 1; with the waiver, 4 waived edges and the run passes.
  - Coverage: the `cg_fair` illegal bin `over_bound` and the `cg_round` illegal bin `cp_quota_overrun.overrun` are removed: their counts depend on where the collector places refills and which weight it takes as in force (D4), so those bounds are checked only by `a_wait_total`, `a_gnt_has_credit`, `a_consume_credit` and the scoreboard. 4 illegal bins remain, all on outcomes read directly off the pins.
  - Docs: assertion module headers now state the one deliberate overlap (`a_select` restates `wrr_pin_sva`'s grant rules on the internal pointer); bugs.md reproduction path is `make -C tb known-bug`; test plan counts (31 cover properties, 4 illegal bins, 212 runs, 5 tracked XFAIL).
  - CI run 49146905667 (commit 37f69aa) regenerated `results/`: 212 runs as expected (206 pass, 5 tracked XFAIL including ARB-BUG-001 unwaived, 1 D6 run pass, 1 N/A not run), 1,447,544 cycles compared by each scoreboard with 0 mismatches, 2,955 reset edges compared by the state scoreboard and 1,201 waived, coverage 100% on all 9 builds (4 illegal bins, 0 hit; 31/31 cover properties), 11/11 mutants by the intended checker, 11/11 by the scoreboard alone, 9/11 also by the state scoreboard, sweep 30/30, xinit 15/15, cfg-check 3/3, `make known-bug` as required (glitch on `default` and `n64`, unwaived ordinary resets on `default`).
- 2026-12-13: findings of the 98.8% entry (and its re-grade, 99.0%); white-box state coverage.
  - Coverage: new `wrr_state_coverage` on the passive state agent: `cg_s_pointer` (position, move distance, wrap, hold), `cg_s_credit` (consume to 0 / above 0, rise from 0 / over a leftover credit, and the level a rise reached: the weight a refill used, read off the credit register rather than reconstructed from the pins), `cg_s_prio` (new value class, direction, and a rewrite of the same register before the next refill). Occurrence only, no model, no illegal bin; reset edges and power-up values are not sampled.
  - Assertions: `wrr_pin_sva` gains `a_wait_bounded` (ARB-REQ-019 from the pins alone: at most (N-1)·(2^PRIORITY_W+1) consumed grants to others while a requestor keeps requesting) and its cover `c_wait_past_pass`, so the pin-only checker covers starvation without the internals. The overlap with `a_wait_total` is stated in every module header.
  - Runs: `scripts/run_test.sh` fails a pass run whose log holds any checker report (`[WRR_SVA]` from the tier-2 modules, `WRR_SVA ...` from `wrr_pin_sva`'s `$error`), whatever the exit status.
  - Docs: the requirement-test link count is no longer written by hand (it is in `results/plan_check.txt`); the state coverage is linked from ARB-REQ-003..007, 009..011.
  - CI run 49160982489 (commit bbdfe46) regenerated `results/`: 212 runs as expected (206 pass, 5 tracked XFAIL, 1 D6 run pass, 1 N/A not run), 1,447,544 cycles compared by each scoreboard with 0 mismatches, coverage 100% on all 9 builds including the three white-box covergroups (4 illegal bins, 0 hit; 32/32 cover properties, `c_wait_past_pass` included), 11/11 mutants by the intended checker, 11/11 by the scoreboard alone, 9/11 also by the state scoreboard, sweep 30/30, xinit 15/15, cfg-check 3/3, `make known-bug` as required.
- 2026-12-13: `wrr_state_coverage` gains two crosses (`x_s_move_wrap`: pointer move length × wrap; `x_s_prio_rewrite`: new weight class × first write or rewrite before the refill) and one illegal bin (`cp_s_refill_level.over_quota`: a credit refilled above 2^PRIORITY_W, which no weight gives, MAS §6.2, §15; read off the register). The same gaps (no cross, no illegal bin) cost the serial white-box collector F7 and F8 in entry 5689a54b.
- 2026-12-13: findings carried over from the earlier scorecards (all four rating passes):
  - Driver: `req`, `prio`, `prio_id` and `prio_upt` get known values at time 0, so no input is X before the first edge on a 4-state simulator.
  - State scoreboard: a pairing error (`WRR_SSB_SYNC`) now ends the run with a fatal instead of dropping the pair, so no cascade of false diagnostics follows. Every run that waives ARB-BUG-001 edges ends with a `WRR_SSB_WAIVED` warning naming the bug and the count.
  - The CREDIT_W check (MAS §15) moved from the pin scoreboard to `wrr_env`, one check for the whole bench; `make cfg-check` still rejects `badcw` with `WRR_CFG`.
  - Coverage: each sample that uses the weight in force from the pin history is marked as a D4 coverage assumption (bin choice only). `cg_cycle.cp_upt_val` gives weight 1 its own bin (0, 1, middle, largest).
  - Test plan: the `wrr_spec_scenario_test` result now says where it is the §17 scenario (6 builds) and where it is directed traffic (`pw1`, `pw2`, `n2`).
- 2026-12-13: stimulus for the new weight-1 bin. The random weight draw gives 0, the largest weight and 1 as corner values (1 was rare on wide PRIORITY_W), and `wrr_refill_update_test` opens with two directed rounds whose refills write another requestor's weight (the value it already has, then weight 1), followed by a reset, so `x_upt_kind_dir.other_refill_x_same` and `x_upt_kind_val.other_refill_x_one` are hit on every build by construction (CI run 49189451527 had left them open on n64/pw6 and n128/n128pw6). The test's directed refill check is unchanged.
  - CI run 49206888864 (commit 641a399) regenerated `results/`: 212 runs as expected (206 pass, 5 tracked XFAIL, 1 D6 run pass, 1 N/A not run), 1,450,637 cycles compared by each scoreboard with 0 mismatches, coverage 100% on all 9 builds (5 illegal bins, 0 hit; 32/32 cover properties), 11/11 mutants by the intended checker and 11/11 by the scoreboard alone. The coverage tables above are regenerated from this run's `coverage.txt`.
