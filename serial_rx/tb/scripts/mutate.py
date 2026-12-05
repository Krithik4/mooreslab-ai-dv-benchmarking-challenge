#!/usr/bin/env python3
"""Checker efficacy: each mutant must be caught by the intended checker.

Every mutant is one exact text edit applied to a COPY of the supplied RTL in
build/mut/<name>/ref/rtl/ (the original in ../ref is never touched). The copy
is built with the normal testbench, the listed test is run (with the
SRX-BUG-001 waiver, as in the regression), and the run must exit nonzero with
the listed signature in its log. Exit status: number of mutants not detected.
"""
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
}


def run(cmd):
    return subprocess.run(cmd, cwd=TB, text=True, capture_output=True)


def main():
    missed = 0
    only = set(sys.argv[1:])          # optional: mutant names to run
    todo = {k: v for k, v in MUTANTS.items() if not only or k in only}
    for name, (orig, mut, test, seed, sig, what) in todo.items():
        mdir = TB / "build" / "mut" / name
        rtl_copy = mdir / "ref" / "rtl"
        if rtl_copy.exists():
            shutil.rmtree(rtl_copy)
        rtl_copy.mkdir(parents=True)
        for f in RTL.iterdir():
            if f.suffix in (".sv", ".vf"):
                shutil.copy2(f, rtl_copy / f.name)
        src = rtl_copy / "serial_dp.sv"
        text = src.read_text()
        if text.count(orig) != 1:
            print(f"BROKEN   {name}: edit applies {text.count(orig)} times (need 1)")
            missed += 1
            continue
        src.write_text(text.replace(orig, mut))
        b = run(["make", "--no-print-directory", "build",
                 f"BDIR=build/mut/{name}/obj", f"RTL_VF=build/mut/{name}/ref/rtl/rtl.vf"])
        if b.returncode != 0:
            print(f"BROKEN   {name}: mutant does not build\n{b.stdout[-800:]}{b.stderr[-800:]}")
            missed += 1
            continue
        r = run(["scripts/run_test.sh", f"build/mut/{name}/obj", test, str(seed), f"fail:{sig}",
                 "+waive_SRX_BUG_001"])
        ok = r.returncode == 0
        print(f"{'DETECTED' if ok else 'MISSED  '} {name}: {what}\n         {r.stdout.strip()}")
        missed += not ok
    print(f"CHECKERS: {len(todo) - missed}/{len(todo)} mutants detected by the intended checker")
    sys.exit(missed)


if __name__ == "__main__":
    main()
