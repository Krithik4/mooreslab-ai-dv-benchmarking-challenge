#!/usr/bin/env python3
"""Checker efficacy: each mutant must be caught by the intended checker.

Every mutant is one exact text edit applied to a COPY of the supplied RTL in
build/mut/<name>/ref/rtl/ (the original in ../ref is never touched). The copy
is built with the normal testbench, the listed test is run (with the
SRX-BUG-001 waiver, as in the regression), and the run must exit nonzero with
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
    "M12_out_byte_drifts_after_reject": (
        "// Wait until line is high, then we",
        "out_byte <= ~out_byte;\n                    // Wait until line is high, then we",
        "srx_stop_error_test", 1, "SRX_SB_OUT_BYTE_VALUE",
        "out_byte changes in WAIT_STOP after a rejected frame: neither the delivered byte nor the rejected bits (D2)"),
    "M13_wait_stop_to_start": (
        "// Stay here until the line goes high to re-sync\n                if (in == 1'b1)\n                    next_state = IDLE;",
        "// Stay here until the line goes high to re-sync\n                if (in == 1'b1)\n                    next_state = START;",
        "srx_stop_error_test", 1, "a_wait_exit",
        "WAIT_STOP goes to START instead of IDLE when the line rises (SRX-REQ-006, MAS §6)"),
    "M14_start_two_cycles": (
        "// Move to DATA after 1 cycle in START\n                next_state = DATA;",
        "// Move to DATA after 1 cycle in START\n                next_state = (out_byte == 8'd0) ? DATA : START;",
        "srx_smoke_test", 1, "a_start_to_data",
        "START lasts two cycles when the previous byte was nonzero (SRX-REQ-002, MAS §6)"),
    "M15_illegal_state": (
        "// Single parity bit. Next cycle, check stop bit.\n                next_state = STOP;",
        "// Single parity bit. Next cycle, check stop bit.\n                next_state = state_t'(3'd6);",
        "srx_smoke_test", 1, "a_state_legal",
        "PARITY moves to the unused encoding 6 and the FSM sticks there (MAS §6.1)"),
    # Three edits (a delay register): done one cycle after the STOP cycle.
    "M16_done_one_cycle_late": (
        ("reg [3:0] bit_count;",
         "done         <= 1'b0;\n            parity_reset <= 1'b0;",
         "done <= 1'b1;  // Good frame + correct parity"),
        ("reg [3:0] bit_count;\n    reg done_d = 1'b0;",
         "done         <= done_d;\n            done_d       <= 1'b0;\n            parity_reset <= 1'b0;",
         "done_d <= 1'b1;  // Good frame + correct parity"),
        "srx_smoke_test", 1, "a_done_after_valid_stop",
        "done rises one cycle late, after the post-stop cycle (SRX-REQ-004, MAS §5.4)"),
    "M17_parity_sticky": (
        "else if (in) odd <= ~odd;", "else if (in) odd <= 1'b1;",
        "srx_smoke_test", 1, "a_par_toggle",
        "the parity checker sets odd on a 1 instead of toggling it (MAS §6.3)"),
    "M18_bit_count_not_cleared": (
        "// Clear counters, outputs\n                    bit_count <= 4'd0;",
        "// Clear counters, outputs",
        "srx_smoke_test", 1, "a_bc_first",
        "bit_count is not cleared between frames, so a later frame starts at 8 (MAS §6 guards)"),
    "M19_stop_bit_into_parity": (
        "assign parity_in = ( (state == DATA) || (state == PARITY) ) ? in : 1'b0;",
        "assign parity_in = ( (state == DATA) || (state == PARITY) || (state == STOP) ) ? in : 1'b0;",
        "srx_smoke_test", 1, "a_pp_gate",
        "the stop bit is also fed to the parity checker (MAS §6.3, §7.1); the verdict at STOP is still right"),
}

# RTL file each mutant edits (default serial_dp.sv).
MUTANT_FILE = {"M17_parity_sticky": "parity.sv"}


# Fix check (not a mutant): the fix suggested in docs/bugs.md for SRX-BUG-001,
# applied to a copy of the RTL. With it, the waived regression tests must pass
# with waived_bug001=0 and bug001_spec>0 (the scoreboard's waiver retires
# itself when the DUT follows MAS §6), and the known-bug reproduction must
# pass without the waiver. This shows the waiver cannot hide a correct DUT
# and that the suggested fix is right.
FIX = ("F1_bug001_fixed",
       "if (in == 1'b1)\n                    next_state = IDLE;   // If line is high, go idle",
       "if (in == 1'b1 && odd_parity == 1'b1)\n                    next_state = IDLE;   // If line is high, go idle")
FIX_RUNS = [("srx_invalid_b2b_test", ["+waive_SRX_BUG_001", "+srx_rtl_fixed"], True),
            ("srx_random_test", ["+waive_SRX_BUG_001", "+srx_rtl_fixed"], True),
            ("srx_parity_b2b_test", [], False)]


def run(cmd):
    return subprocess.run(cmd, cwd=TB, text=True, capture_output=True)


def build_copy(name, orig, mut, fname="serial_dp.sv"):
    """Copy the RTL, apply the edit(s), build. Returns an error string or None.

    orig/mut are one text each, or equal-length tuples of texts (applied in
    order, each must occur exactly once)."""
    rtl_copy = TB / "build" / "mut" / name / "ref" / "rtl"
    if rtl_copy.exists():
        shutil.rmtree(rtl_copy)
    rtl_copy.mkdir(parents=True)
    for f in RTL.iterdir():
        if f.suffix in (".sv", ".vf"):
            shutil.copy2(f, rtl_copy / f.name)
    src = rtl_copy / fname
    text = src.read_text()
    origs, muts = (orig, mut) if isinstance(orig, tuple) else ((orig,), (mut,))
    for o, m in zip(origs, muts):
        if text.count(o) != 1:
            return f"edit applies {text.count(o)} times (need 1)"
        text = text.replace(o, m)
    src.write_text(text)
    b = run(["make", "--no-print-directory", "build",
             f"BDIR=build/mut/{name}/obj", f"RTL_VF=build/mut/{name}/ref/rtl/rtl.vf"])
    if b.returncode != 0:
        return f"does not build\n{b.stdout[-800:]}{b.stderr[-800:]}"
    return None


def fix_check():
    name, orig, fixed = FIX
    err = build_copy(name, orig, fixed)
    if err:
        print(f"FIX-CHECK BROKEN {name}: {err}")
        return 1
    bad = 0
    for test, args, waived in FIX_RUNS:
        r = run(["scripts/run_test.sh", f"build/mut/{name}/obj", test, "1", "pass"] + args)
        log = (TB / "build" / "mut" / name / "obj" / f"{test}_s1.log").read_text(errors="replace")
        m = re.search(r"waived_bug001=(\d+) bug001_spec=(\d+)", log)
        waived_n, spec_n = (int(m.group(1)), int(m.group(2))) if m else (-1, -1)
        ok = r.returncode == 0 and (not waived or (waived_n == 0 and spec_n > 0))
        bad += not ok
        print(f"{'OK  ' if ok else 'FAIL'}      {name} {test} {'waiver on' if waived else 'no waiver'}: "
              f"waived_bug001={waived_n} bug001_spec={spec_n}\n         {r.stdout.strip()}")
    print(f"FIX-CHECK: {len(FIX_RUNS) - bad}/{len(FIX_RUNS)} runs as expected with SRX-BUG-001 fixed")
    return bad


# Stimulus-contract check (not an RTL mutant): the driver's fault knob
# changes `in` once exactly at a rising edge; srx_env_sva must fail the run.
ENV_FAULT = ("srx_smoke_test", "+srx_drv_fault_edge", "a_env_drive_time")


def env_check():
    test, arg, sig = ENV_FAULT
    # Own build of the unchanged RTL (a no-op edit), so the failing run's log
    # and coverage never land in build/default.
    err = build_copy("E1_env_fault", "module serial_dp(", "module serial_dp(")
    if err:
        print(f"ENV-CHECK BROKEN: {err}")
        return 1
    r = run(["scripts/run_test.sh", "build/mut/E1_env_fault/obj", test, "1", f"fail:{sig}",
             "+waive_SRX_BUG_001", arg])
    ok = r.returncode == 0
    print(f"{'OK  ' if ok else 'FAIL'}      ENV {test} {arg}: {sig} must fire\n         {r.stdout.strip()}")
    print(f"ENV-CHECK: {int(ok)}/1 stimulus-contract fault detected")
    return int(not ok)


def main():
    missed = 0
    sb_hits = 0
    ssb_hits = []
    only = set(sys.argv[1:])          # optional: mutant names to run (or "fix")
    todo = {k: v for k, v in MUTANTS.items() if not only or k in only}
    for name, (orig, mut, test, seed, sig, what) in todo.items():
        err = build_copy(name, orig, mut, MUTANT_FILE.get(name, "serial_dp.sv"))
        if err:
            print(f"BROKEN   {name}: {err}")
            missed += 1
            continue
        r = run(["scripts/run_test.sh", f"build/mut/{name}/obj", test, str(seed), f"fail:{sig}",
                 "+waive_SRX_BUG_001"])
        ok = r.returncode == 0
        log = TB / "build" / "mut" / name / "obj" / f"{test}_s{seed}.log"
        text = log.read_text(errors="replace") if log.exists() else ""
        # The scoreboard's default compare: done/out_byte on done cycles
        # (SRX_SB_MISMATCH) and out_byte between dones (SRX_SB_OUT_BYTE_VALUE).
        sb = "[SRX_SB_MISMATCH]" in text or "[SRX_SB_OUT_BYTE_VALUE]" in text
        # The state scoreboard (DUT FSM state and parity verdict against the
        # MAS §6 model) sees only mutants that change the state path or the
        # parity checker, not those that change done/out_byte alone.
        ssb = "[SRX_SSB_MISMATCH]" in text
        also = [lbl for lbl, hit in (("scoreboard", sb), ("state scoreboard", ssb),
                                     ("assertions", "[SRX_SVA]" in text),
                                     ("illegal-bin", "Illegal bin" in text)) if hit]
        sb_hits += sb
        if ssb:
            ssb_hits.append(name)
        print(f"{'DETECTED' if ok else 'MISSED  '} {name}: {what}\n         {r.stdout.strip()}"
              f"\n         checkers that fired: {', '.join(also) or 'none'}")
        missed += not ok
    if todo:
        print(f"CHECKERS: {len(todo) - missed}/{len(todo)} mutants detected by the intended checker; "
              f"scoreboard also fired on {sb_hits}/{len(todo)}")
        print(f"STATE-SCOREBOARD: fired on {len(ssb_hits)}/{len(todo)} mutants "
              f"({', '.join(ssb_hits) or 'none'}); not flagged: "
              f"{', '.join(n for n in todo if n not in ssb_hits) or 'none'}")
    fix_bad = fix_check() if (not only or "fix" in only) else 0
    env_bad = env_check() if (not only or "env" in only) else 0
    sys.exit(missed + fix_bad + env_bad)


if __name__ == "__main__":
    main()
