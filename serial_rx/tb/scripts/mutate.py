#!/usr/bin/env python3
"""Checker efficacy: each mutant must be caught by the intended checker.

Every mutant is one exact text edit applied to a COPY of the supplied RTL in
build/mut/<name>/ref/rtl/ (the original in ../ref is never touched). The copy
is built with the normal testbench, the listed test is run (as in the
regression, with the SRX-BUG-001 waiver on the listed tests), and the run must exit nonzero with
the listed signature in its log. Exit status: number of mutants not detected.

Each line also records which other checkers fired in the same run (scoreboard
SRX_SB_MISMATCH or SRX_SB_OUT_BYTE_VALUE, assertions SRX_SVA, an illegal coverage bin), so the
scoreboard's own kill rate is visible per mutant, not only the intended
checker's. Only the intended checker decides DETECTED/MISSED.
"""
import re
import shutil
import subprocess
import sys
from pathlib import Path

TB = Path(__file__).resolve().parent.parent
RTL = TB.parent / "ref" / "rtl"

# name: (original text, mutated text, test, seed, expected signature, what it breaks)
MUTANTS = {
    "M1_msb_first": (
        "out_byte <= {in, out_byte[7:1]};", "out_byte <= {out_byte[6:0], in};",
        "srx_all_bytes_test", 1, "SRX_SB_MISMATCH",
        "bits shifted MSB first instead of LSB first (SRX-REQ-003)"),
    "M2_even_parity": (
        "if (in == 1'b1 && odd_parity == 1'b1) begin", "if (in == 1'b1 && odd_parity == 1'b0) begin",
        "srx_smoke_test", 1, "a_stop_valid",
        "accepts even parity instead of odd (SRX-REQ-005)"),
    "M3_stop_bit_ignored": (
        "if (in == 1'b1 && odd_parity == 1'b1) begin", "if (odd_parity == 1'b1) begin",
        "srx_stop_error_test", 1, "a_stop_missing",
        "done raised although the stop bit is 0 (SRX-REQ-006)"),
    "M4_seven_data_bits": (
        "if (bit_count == 4'd7)", "if (bit_count == 4'd6)",
        "srx_smoke_test", 1, "a_data_continue",
        "DATA ends after 7 bits (SRX-REQ-002)"),
    "M5_done_sticks": (
        "done         <= 1'b0;\n            parity_reset <= 1'b0;", "parity_reset <= 1'b0;",
        "srx_smoke_test", 1, "a_done_one_cycle",
        "done is never cleared after a frame (SRX-REQ-004)"),
    "M6_wait_stop_exits_early": (
        "// Stay here until the line goes high to re-sync\n                if (in == 1'b1)",
        "// Stay here until the line goes high to re-sync\n                if (1'b1)",
        "srx_stop_error_test", 1, "a_wait_hold",
        "WAIT_STOP left while the line is still low (SRX-REQ-006)"),
    "M7_parity_not_restarted": (
        "if (in == 1'b0)\n                        parity_reset <= 1'b1;",
        "if (1'b0)\n                        parity_reset <= 1'b1;",
        "srx_random_test", 1, "a_parity_matches",
        "parity accumulator not cleared at the start bit (SRX-REQ-005)"),
    "M8_shift_in_parity": (
        "// No need to store it in out_byte.",
        "out_byte <= {in, out_byte[7:1]};",
        "srx_smoke_test", 1, "a_done_byte",
        "the parity bit is shifted into out_byte as well (SRX-REQ-003)"),
    "M9_reset_ignored_in_stop": (
        "if (reset) begin", "if (reset && state != STOP) begin",
        "srx_reset_test", 1, "a_reset",
        "a reset in the STOP cycle is ignored (SRX-REQ-009)"),
    "M10_out_byte_drifts_in_idle": (
        "// Clear counters, outputs\n                    bit_count <= 4'd0;",
        "// Clear counters, outputs\n                    out_byte <= ~out_byte;\n                    bit_count <= 4'd0;",
        "srx_smoke_test", 1, "SRX_SB_OUT_BYTE_VALUE",
        "out_byte changes while idle between frames; the delivered byte stays right (D2)"),
    "M11_out_byte_corrupted_at_stop": (
        "done <= 1'b1;  // Good frame + correct parity",
        "done <= 1'b1; out_byte <= ~out_byte;  // Good frame + correct parity",
        "srx_smoke_test", 1, "a_out_byte_stop",
        "the verified stop bit writes a wrong value into out_byte (SRX-REQ-014)"),
}


# Fix check (not a mutant): the RTL edited with the SRX-BUG-001 fix (STOP ->
# WAIT_STOP on bad parity, MAS §6; docs/bugs.md). Without the waiver these
# tests must pass on the fixed RTL, so the environment needs no waiver once
# the bug is fixed; with the waiver srx_parity_b2b_test must fail on it, so
# the waiver accepts only the RTL's edge and cannot hide a correct DUT.
FIX = ("F1_bug001_fix",
       "if (in == 1'b1)\n                    next_state = IDLE;   // If line is high, go idle",
       "if (in == 1'b1 && odd_parity == 1'b1)\n                    next_state = IDLE;   // If line is high, go idle")
FIX_RUNS = [("srx_invalid_b2b_test", [], True),
            ("srx_random_test", [], True),
            ("srx_parity_b2b_test", [], True),
            ("srx_parity_b2b_test", ["+waive_SRX_BUG_001"], False)]
# Mutant runs use the same waiver as the regression for the listed tests.
WAIVED = {l.strip() for l in (TB / "scripts" / "waived_bug001.txt").read_text().splitlines()
          if l.strip() and not l.startswith("#")}

def run(cmd):
    return subprocess.run(cmd, cwd=TB, text=True, capture_output=True)


def build_copy(name, orig, mut):
    """Copy the RTL, apply one edit, build. Returns an error string or None."""
    rtl_copy = TB / "build" / "mut" / name / "ref" / "rtl"
    if rtl_copy.exists():
        shutil.rmtree(rtl_copy)
    rtl_copy.mkdir(parents=True)
    for f in RTL.iterdir():
        if f.suffix in (".sv", ".vf"):
            shutil.copy2(f, rtl_copy / f.name)
    src = rtl_copy / "serial_dp.sv"
    text = src.read_text()
    if text.count(orig) != 1:
        return f"edit applies {text.count(orig)} times (need 1)"
    src.write_text(text.replace(orig, mut))
    b = run(["make", "--no-print-directory", "build",
             f"BDIR=build/mut/{name}/obj", f"RTL_VF=build/mut/{name}/ref/rtl/rtl.vf"])
    if b.returncode != 0:
        return f"does not build\n{b.stdout[-800:]}{b.stderr[-800:]}"
    return None


def fix_check():
    name, orig, fixed = FIX
    err = build_copy(name, orig, fixed)
    if err:
        print(f"ALT-CHECK BROKEN {name}: {err}")
        return 1
    bad = 0
    for test, args, must_pass in FIX_RUNS:
        r = run(["scripts/run_test.sh", f"build/mut/{name}/obj", test, "1",
                 "pass" if must_pass else "fail:SRX_SB_MISMATCH"] + args)
        ok = r.returncode == 0
        bad += not ok
        print(f"{'OK  ' if ok else 'FAIL'}      {name} {test} {' '.join(args) or 'no waiver'}: "
              f"{'must pass' if must_pass else 'must fail'}\n         {r.stdout.strip()}")
    print(f"ALT-CHECK: {len(FIX_RUNS) - bad}/{len(FIX_RUNS)} runs as expected on the RTL with the SRX-BUG-001 fix")
    return bad

def main():
    missed = 0
    sb_hits = 0
    only = set(sys.argv[1:])          # optional: mutant names to run (or "fix")
    todo = {k: v for k, v in MUTANTS.items() if not only or k in only}
    for name, (orig, mut, test, seed, sig, what) in todo.items():
        err = build_copy(name, orig, mut)
        if err:
            print(f"BROKEN   {name}: {err}")
            missed += 1
            continue
        r = run(["scripts/run_test.sh", f"build/mut/{name}/obj", test, str(seed), f"fail:{sig}"]
                + (["+waive_SRX_BUG_001"] if test in WAIVED else []))
        ok = r.returncode == 0
        log = TB / "build" / "mut" / name / "obj" / f"{test}_s{seed}.log"
        text = log.read_text(errors="replace") if log.exists() else ""
        # The scoreboard's default compare: done/out_byte on done cycles
        # (SRX_SB_MISMATCH) and out_byte between dones (SRX_SB_OUT_BYTE_VALUE).
        sb = "[SRX_SB_MISMATCH]" in text or "[SRX_SB_OUT_BYTE_VALUE]" in text
        also = [lbl for lbl, hit in (("scoreboard", sb), ("assertions", "[SRX_SVA]" in text),
                                     ("illegal-bin", "Illegal bin" in text)) if hit]
        sb_hits += sb
        print(f"{'DETECTED' if ok else 'MISSED  '} {name}: {what}\n         {r.stdout.strip()}"
              f"\n         checkers that fired: {', '.join(also) or 'none'}")
        missed += not ok
    if todo:
        print(f"CHECKERS: {len(todo) - missed}/{len(todo)} mutants detected by the intended checker; "
              f"scoreboard also fired on {sb_hits}/{len(todo)}")
    fix_bad = fix_check() if (not only or "fix" in only) else 0
    sys.exit(missed + fix_bad)


if __name__ == "__main__":
    main()
