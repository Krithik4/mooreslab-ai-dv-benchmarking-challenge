# Weighted Round Robin Arbiter

Status: toolchain probe complete (applies to all five designs). No arbiter testbench yet.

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

## Spec ambiguities noted on first read (MAS v1.2)

- §6.3/§7.1 describe a pointer scan for `req && credit>0`, but Scenarios D/E (§17)
  say a requestor "wins — highest weight" at a point where the scan would pick a
  different requestor. The examples don't match the algorithm as written.
- §6.2/§14.2: refill sets credit to `prio+1`, but §14.2 also says "priority = 0 do
  not get replenished". These conflict, since `0+1 = 1`.
- §6.3 "pointer moves to (i+1)%N" vs §7.1 step 5 "always increment pointer after
  decision". Pointer behavior on a no-grant/refill cycle and without `ack` is unclear.
- §6.2 decrements credit only "upon ack=1", while §7.1 says "decrement credit,
  issue grant". The relationship between ack and grant hold/stall is not specified.
- §9.2 gives 2-cycle worst-case latency with refill. §16.1 "req != 0 -> gnt_w != 0" is
  stated as a same-cycle assertion, which conflicts with a refill cycle that has no grant.
- §15 requires N to be a power of 2. Behavior for `prio_id >= N` is left to the integrator (§8.3, §16.1).
- Doc control: dated 2025-04-22 but the revision table lists v1.2 on 2025-04-28. The §4.3
  file names (`wrr_*.sv`) don't match the single supplied RTL file.

Resolve each item into a documented decision before writing predictor expectations.
