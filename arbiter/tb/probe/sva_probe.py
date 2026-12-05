#!/usr/bin/env python3
"""Toolchain probe: which SVA constructs the installed Verilator enforces.

Each case pairs a property with stimulus that VIOLATES it, plus the outcome
observed on Verilator 5.053 devel (v5.052-80):
  fires   - violation reported and the run exits nonzero (construct usable)
  silent  - compiles but no failure reported (construct unreliable/unsupported)
  nocomp  - rejected at compile time (unsupported syntax)
  legal   - property is not violated by design (weak semantics), must stay silent
The script exits nonzero if any observed outcome differs from the expectation,
so a tool upgrade that changes behavior is noticed.

Usage: python3 -I sva_probe.py <verilator> <work_dir>
"""
import subprocess
import sys
from pathlib import Path

NEVER = "req = 1; repeat (3) @(negedge clk); req = 0; repeat (5) @(negedge clk);"
BASIC = ("req = 1; data = 8'd5; repeat (4) @(negedge clk) data = data + 8'd3; "
         "req = 0; @(negedge clk) gnt = 1; @(negedge clk) gnt = 0; repeat (4) @(negedge clk);")
LATE_GNT = ("req = 1; @(negedge clk); req = 0; repeat (3) @(negedge clk); "
            "gnt = 1; @(negedge clk); gnt = 0; repeat (3) @(negedge clk);")
FOLLOW = "req = 1; repeat (6) @(negedge clk);"   # gnt follows req by one cycle

# name: (property, stimulus, gnt_follows_req, expected)
CASES = {
    "implication_overlap": ("req |-> gnt", BASIC, False, "fires"),
    "implication_next":    ("req |=> gnt", BASIC, False, "fires"),
    "delay_range":         ("req |-> ##[1:3] gnt", BASIC, False, "fires"),
    "rose_fell":           ("$rose(req) |=> $fell(req)", BASIC, False, "fires"),
    "stable":              ("req |=> $stable(data)", BASIC, False, "fires"),
    "past_n":              ("gnt |-> $past(req, 2)", LATE_GNT, False, "fires"),
    "throughout":          ("$rose(req) |-> (req throughout ##3 gnt)", BASIC, False, "fires"),
    "local_var":           ("(req, v = data) |=> (data == v + 1)", BASIC, False, "fires"),
    "consecutive_rep":     ("req |-> req[*6]", BASIC, False, "fires"),
    "onehot0":             ("$onehot0({req, gnt, 1'b1})", BASIC, False, "fires"),
    "s_eventually":        ("req |-> s_eventually gnt", NEVER, False, "fires"),
    "plain_seq":           ("$rose(req) |-> ##1 gnt ##1 !req", FOLLOW, True, "fires"),
    "or_consequent_delay1": ("req |-> ##1 (!req || gnt)", NEVER, False, "fires"),
    "bitor_consequent_next": ("req |=> (!req | gnt)", NEVER, False, "fires"),
    "weak_unbounded":      ("req |-> ##[1:$] gnt", NEVER, False, "legal"),
    # Tool defect: a logical || in a |=> consequent never fails.
    "or_consequent_next":  ("req |=> (!req || gnt)", NEVER, False, "silent"),
    "goto_rep":            ("$rose(req) |-> ##1 gnt[->1] ##1 !req", FOLLOW, True, "silent"),
    "strong_op":           ("req |-> strong(##[1:$] gnt)", NEVER, False, "nocomp"),
    "nonconsec_rep":       ("$rose(req) |-> ##1 gnt[=1] ##1 !req", FOLLOW, True, "nocomp"),
}

TEMPLATE = """
module t;
  logic clk; initial clk = 0; always #5 clk = ~clk;
  logic req = 0; logic [7:0] data = 0;
  {gnt_decl}
  property p; {decl} @(posedge clk) {prop}; endproperty
  a: assert property (p) else $error("FIRED");
  initial begin repeat (2) @(negedge clk); {stim} $finish; end
endmodule
"""


def run_case(verilator, work, name, prop, stim, follow):
    src = work / f"{name}.sv"
    src.write_text(TEMPLATE.format(
        gnt_decl=("logic gnt; always_ff @(posedge clk) gnt <= req;" if follow
                  else "logic gnt = 0;"),
        decl="int v;" if "v = " in prop else "",
        prop=prop, stim=stim))
    mdir = work / f"o_{name}"
    comp = subprocess.run([verilator, "--binary", "--timing", "--assert", "-Wno-fatal",
                           "-Mdir", str(mdir), "-o", "Vt", str(src)],
                          capture_output=True, text=True)
    if comp.returncode != 0:
        return "nocomp"
    run = subprocess.run([str(mdir / "Vt")], capture_output=True, text=True)
    fired = "FIRED" in run.stdout + run.stderr
    if fired and run.returncode != 0:
        return "fires"
    if fired:
        return "fired-but-rc0"
    return "silent"


def main():
    verilator, work = sys.argv[1], Path(sys.argv[2])
    work.mkdir(parents=True, exist_ok=True)
    mismatches = 0
    for name, (prop, stim, follow, exp) in CASES.items():
        got = run_case(verilator, work, name, prop, stim, follow)
        want = "silent" if exp == "legal" else exp
        ok = got == want
        mismatches += not ok
        print(f"{'ok  ' if ok else 'DIFF'} {name:20s} expected {exp:6s} observed {got}")
    if mismatches:
        print(f"PROBE sva: {mismatches} outcome(s) differ from the recorded tool behavior")
        sys.exit(1)
    print("PROBE sva: PASS (all outcomes match recorded tool behavior)")


if __name__ == "__main__":
    main()
