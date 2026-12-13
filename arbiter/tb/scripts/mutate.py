#!/usr/bin/env python3
"""Checker efficacy: each mutant must be caught by the intended checker.

Every mutant is one exact text edit applied to a COPY of the supplied RTL in
build/mut/<name>/ref/rtl/ (the original in ../ref is never touched). The copy
is built with the normal testbench, the listed test is run, and the run must
exit nonzero with the listed signature in its log. A mutant that passes, fails
for another reason, or whose edit does not apply exactly once is reported.
Exit status: number of mutants not detected as intended.

M3/M3b need no rebuild: the supplied RTL already contains the pre-fix refill
path behind the +bug plusarg ("Fitz: original code"), so the unmodified build
is run with +bug.
"""
import shutil
import subprocess
import sys
from pathlib import Path

TB = Path(__file__).resolve().parent.parent
RTL = TB.parent / "ref" / "rtl"

# name: (original text, mutated text, test, seed, expected log signature, what it breaks)
MUTANTS = {
    "M1_scan_from_zero": (
        "idx   = (pointer_r + k) % N;", "idx   = k % N;",
        "wrr_random_test", 1, "WRR_SB_MISMATCH",
        "fixed-priority scan from index 0 instead of the round-robin pointer (ARB-REQ-003)"),
    "M2_consume_without_ack": (
        "if (ack || (gnt_w == 0)) begin", "if (1'b1) begin",
        "wrr_ack_stall_test", 1, "a_credit_frozen_without_ack",
        "credits and pointer advance on every grant, ack ignored (ARB-REQ-005/006)"),
    "M4_gnt_id_off_by_one": (
        "gnt_id     = idx[ID_BITS-1:0];", "gnt_id     = idx[ID_BITS-1:0] + 1'b1;",
        "wrr_smoke_test", 1, "a_gnt_id_match",
        "encoded grant id disagrees with the one-hot grant (ARB-REQ-001)"),
    "M5_refill_without_plus1": (
        "credit_n[index] = prio_current[index] + 1;", "credit_n[index] = prio_current[index];",
        "wrr_smoke_test", 1, "a_progress_after_refill",
        "refill to prio instead of prio+1: weight-0 requestors starve (ARB-REQ-007/008)"),
    "M6_pointer_stuck": (
        "pointer_n = (idx + 1) % N;\n            $display(\n                \"%t RTL: LOST CREDIT",
        "pointer_n = pointer_r;\n            $display(\n                \"%t RTL: LOST CREDIT",
        "wrr_random_test", 1, "a_consume_pointer",
        "pointer not moved past the consumed winner (ARB-REQ-004)"),
    "M7_update_on_stall": (
        "if (ack || (gnt_w == 0)) begin", "if (!ack || (gnt_w == 0)) begin",
        "wrr_ack_stall_test", 1, "a_hold_without_ack",
        "state advances when ack is withheld, so the grant moves away (ARB-REQ-006)"),
    "M8_refill_moves_pointer": (
        "pointer_n = (idx + 1) % N;\n            $display(\n                \"%t RTL: REPLENISH",
        "pointer_n = (idx + 2) % N;\n            $display(\n                \"%t RTL: REPLENISH",
        "wrr_random_test", 1, "a_refill_pointer",
        "a refill cycle moves the pointer (D5, MAS §6.3)"),
    "M9_consume_refills_others": (
        "end else begin\n                    credit_n[index] = credit_r[index];",
        "end else begin\n                    credit_n[index] = prio_current[index] + 1;",
        "wrr_smoke_test", 1, "a_consume_frame",
        "a consumed grant also refills every other credit (ARB-REQ-005 frame)"),
    "M10_gnt_id_nonzero_idle": (
        "gnt_id = '0;  // No grant id", "gnt_id = '1;  // No grant id",
        "wrr_smoke_test", 1, "a_gnt_id_idle",
        "gnt_id non-zero on a no-grant cycle (ARB-REQ-001, D6)"),
}
PLUSARG_MUTANTS = {
    "M3_refill_ignores_same_cycle_update": (
        "+bug", "wrr_prio_update_test", 1, "a_refill",
        "refill uses the stored weight, dropping a same-cycle update (ARB-REQ-010, D4)"),
    "M3b_refill_update_in_grant_order": (
        "+bug", "wrr_refill_update_test", 1, "WRR_SB_MISMATCH",
        "same fault as M3, now visible to the scoreboard in the grant order (ARB-REQ-010, D4)"),
}


def run(cmd, **kw):
    return subprocess.run(cmd, cwd=TB, text=True, capture_output=True, **kw)


def judge(bdir, test, seed, sig, extra=()):
    r = run(["scripts/run_test.sh", str(bdir), test, str(seed), f"fail:{sig}", *extra])
    return r.returncode == 0, r.stdout.strip()


def main():
    missed = 0
    base_vf = RTL / "rtl.vf"
    for name, (orig, mut, test, seed, sig, what) in MUTANTS.items():
        mdir = TB / "build" / "mut" / name
        rtl_copy = mdir / "ref" / "rtl"
        if rtl_copy.exists():
            shutil.rmtree(rtl_copy)
        rtl_copy.mkdir(parents=True)
        for f in RTL.iterdir():
            if f.suffix in (".sv", ".vf"):
                shutil.copy2(f, rtl_copy / f.name)
        src = rtl_copy / "weighted_round_robin.sv"
        text = src.read_text()
        if text.count(orig) != 1:
            print(f"BROKEN   {name}: edit applies {text.count(orig)} times (need 1)")
            missed += 1
            continue
        src.write_text(text.replace(orig, mut))
        b = run(["make", "--no-print-directory", "build", "CFG=default",
                 f"BDIR=build/mut/{name}/obj", f"RTL_VF=build/mut/{name}/ref/rtl/rtl.vf"])
        if b.returncode != 0:
            print(f"BROKEN   {name}: mutant does not build\n{b.stdout[-800:]}{b.stderr[-800:]}")
            missed += 1
            continue
        ok, out = judge(TB / "build" / "mut" / name / "obj", test, seed, sig)
        print(f"{'DETECTED' if ok else 'MISSED  '} {name}: {what}\n         {out}")
        missed += not ok
    for name, (plusarg, test, seed, sig, what) in PLUSARG_MUTANTS.items():
        bdir = TB / "build" / "default"
        if not (bdir / "Vtb_top").exists():
            run(["make", "--no-print-directory", "build", "CFG=default"])
        ok, out = judge(bdir, test, seed, sig, extra=(plusarg,))
        print(f"{'DETECTED' if ok else 'MISSED  '} {name}: {what}\n         {out}")
        missed += not ok
    total = len(MUTANTS) + len(PLUSARG_MUTANTS)
    print(f"CHECKERS: {total - missed}/{total} mutants detected by the intended checker")
    # Scoreboard alone: every mutant again with all assertion failures
    # silenced (+wrr_sva_silent), first on its own test, then on
    # wrr_random_test seed 1. Informational: a fault that only an assertion
    # can see (state that never reaches the pins in these tests) is listed,
    # not counted as a miss.
    sb_alone = 0
    ssb_alone = 0   # of those runs, how many the state scoreboard (WRR_SSB_MISMATCH) flagged too
    runs = [(n, TB / "build" / "mut" / n / "obj", t, s, ()) for n, (_, _, t, s, _, _) in MUTANTS.items()]
    runs += [(n, TB / "build" / "default", t, s, (p,)) for n, (p, t, s, _, _) in PLUSARG_MUTANTS.items()]
    for name, bdir, test, seed, extra in runs:
        hit = None
        ssb_hit = False
        for t, s in ((test, seed), ("wrr_random_test", 1)):
            ok, _ = judge(bdir, t, s, "WRR_SB_MISMATCH", extra=extra + ("+wrr_sva_silent",))
            log = Path(bdir) / f"{t}_s{s}.log"
            ssb_hit = ssb_hit or (log.exists() and "WRR_SSB_MISMATCH" in log.read_text(errors="replace"))
            if ok:
                hit = f"{t} seed {s}"
                break
        sb_alone += hit is not None
        ssb_alone += ssb_hit
        print(f"{'SB-ALONE' if hit else 'SVA-ONLY'} {name}: " +
              (f"WRR_SB_MISMATCH with every assertion silenced ({hit})" if hit else
               "no scoreboard mismatch with assertions silenced (own test, wrr_random_test seed 1)"))
        print(f"         state scoreboard: {'WRR_SSB_MISMATCH' if ssb_hit else 'no state mismatch'} ({name})")
    print(f"SCOREBOARD-ALONE: {sb_alone}/{total} mutants caught by the scoreboard with every assertion silenced")
    print(f"STATE-SCOREBOARD: {ssb_alone}/{total} mutants also flagged by the state scoreboard in those runs")
    sys.exit(missed)


if __name__ == "__main__":
    main()
