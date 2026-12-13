#!/usr/bin/env python3
"""Merged functional coverage over a regression, per build configuration.

Every run writes its covergroup bin counts and cover-property hits to
<build>/<cfg>/<test>_s<seed>.dat (Verilator --coverage-user). For each
configuration this script merges those files with verilator_coverage into
<build>/<cfg>/merged_cov.dat, then prints, per covergroup, how many bins were
hit over the whole regression, and names every bin that no run hit (a hole).
Cover properties are listed with their total hit counts.

Bins whose value range is empty on a build are not holes: on the N=2 build,
for example, `cp_id_class.mid` = [1:N-2] = [1:0] holds no value. The ranges
below are copied from the four coverage files (src/wrr_*coverage.svh) and evaluated with the build's N and
MAX_PRIO (from CFG_DEFS_<cfg> in the Makefile). Such a bin, and every cross bin
built on it, is listed as "n/a" with its range and left out of the percentage.
A hit on one is reported as an error, since it would mean the range is wrong.
UNREACHABLE lists the few bins that have values but cannot occur on small
builds, each with the reason; they are handled the same way.

Counts are summed per bin path. A bin path that appears under more than one
point key (for example a .dat left over from an older build, whose points
carry other source lines) is reported as a key clash, so a stale file can
neither hide nor fake a hit. regress.sh deletes old .dat files before a
regression for the same reason.

  cov_merge.py [build_dir] [config ...]
Exit status: 0 always (holes are reported, not judged; see docs/testplan.md).
"""
import os
import re
import shutil
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

SKIP = {"mut", "probe", "badcw", "badn", "badid", "xinit", "xinit_mut"}  # xinit*: make xinit, not the regression
# Same tool location rule as the Makefile (OSS_CAD, default ~/oss-cad-suite).
TOOL = (shutil.which("verilator_coverage")
        or str(Path(os.environ.get("OSS_CAD", Path.home() / "oss-cad-suite")) / "bin" / "verilator_coverage"))
# (coverpoint, bin) -> (low, high) as functions of N and MAX_PRIO (M).
RANGES = {
    ("cp_req_pop", "some"):            lambda N, M: (2, N - 1),
    ("cp_busy_req_pop", "some"):       lambda N, M: (2, N - 1),
    ("cp_upt_val", "one"):             lambda N, M: (1, 1 if M > 1 else 0),
    ("cp_upt_val", "mid"):             lambda N, M: (2, M - 1),
    ("cp_upt_id", "mid"):              lambda N, M: (1, N - 2),
    ("cp_id_class", "mid"):            lambda N, M: (1, N - 2),
    ("cp_weight", "mid"):              lambda N, M: (1, M - 1),
    ("cp_quota_complete", "mid"):      lambda N, M: (1, M - 1),
    ("cp_skip", "one"):                lambda N, M: (1, 1 if N > 2 else 0),
    ("cp_skip", "near"):               lambda N, M: (2, N // 2),
    ("cp_skip", "far"):                lambda N, M: (N // 2 + 1, N - 2),
    ("cp_wait_grants", "within_pass"): lambda N, M: (1, N - 2),
    ("cp_fair_weight", "mid"):         lambda N, M: (1, M - 1),
    ("cp_round_full", "mid"):          lambda N, M: (1, M - 1),
    ("cp_round_full_mixed", "mid"):    lambda N, M: (1, M - 1),
    ("cp_round_partial", "mid"):       lambda N, M: (1, M - 1),
    # wrr_state_coverage (white-box)
    ("cp_s_ptr", "middle"):            lambda N, M: (1, N - 2),
    ("cp_s_ptr_dist", "several"):      lambda N, M: (2, N - 1),
    ("cp_s_move", "several"):          lambda N, M: (2, N - 1),
    ("cp_s_refill_level", "weight_mid"): lambda N, M: (2, M),
    ("cp_s_prio_new", "mid"):          lambda N, M: (1, M - 1),
}
# (coverpoint or cross, bin) -> (condition on N, MAX_PRIO for "unreachable", reason).
UNREACHABLE = {
    ("cp_full_classes", "zero_mid"): (lambda N, M: M < 2, "MAX_PRIO=1: no weight between 0 and the maximum"),
    ("cp_full_classes", "mid_max"):  (lambda N, M: M < 2, "MAX_PRIO=1: no weight between 0 and the maximum"),
    ("cp_full_classes", "all"):      (lambda N, M: M < 2 or N < 3,
                                      "three weight classes need MAX_PRIO >= 2 and at least three requestors"),
    ("x_stall_end_pop", "by_preempted_x_many"): (
        lambda N, M: N < 3,
        "N=2: the held requestor's only competitor already requests when the stall "
        "starts, and without an ack neither eligibility nor scan order changes"),
}
# cross -> its two coverpoints, in declaration order.
CROSSES = {
    "x_upt_kind_val": ("cp_upt_kind", "cp_upt_val"),
    "x_upt_kind_dir": ("cp_upt_kind", "cp_upt_dir"),
    "x_req_event": ("cp_busy_req_pop", "cp_busy_event"),
    "x_refill_skip": ("cp_refill_first", "cp_skip"),
    "x_refill_wrap": ("cp_refill_first", "cp_wrap"),
    "x_id_weight": ("cp_id_class", "cp_weight"),
    "x_weight_wait": ("cp_weight", "cp_grant_wait"),
    "x_fair_weight": ("cp_wait_grants", "cp_fair_weight"),
    "x_s_move_wrap": ("cp_s_move", "cp_s_ptr_wrap"),
    "x_s_prio_rewrite": ("cp_s_prio_new", "cp_s_prio_rewrite"),
}


def build_params(cfg):
    """(N, MAX_PRIO) of a build, from CFG_DEFS_<cfg> in the Makefile, or None."""
    mk = (Path(__file__).resolve().parent.parent / "Makefile").read_text()
    m = re.search(rf"^CFG_DEFS_{re.escape(cfg)}\s*:=(.*)$", mk, re.M)
    if not m:
        return None
    d = dict(re.findall(r"WRR_(\w+)=(\d+)", m.group(1)))
    return int(d["N"]), (1 << int(d["PRIORITY_W"])) - 1


def empty_range(path, params):
    """The empty value range that makes this bin path unreachable, or None."""
    if params is None:
        return None
    parts = path.split(".")
    if len(parts) < 3:
        return None
    cp, b = parts[-2], parts[-1]
    if (cp, b) in UNREACHABLE and UNREACHABLE[(cp, b)][0](*params):
        return f"{cp}.{b} unreachable ({UNREACHABLE[(cp, b)][1]})"
    pairs = [(cp, b)]
    if cp in CROSSES and "_x_" in b:
        pairs = list(zip(CROSSES[cp], b.split("_x_", 1)))
    for key in pairs:
        if key in RANGES:
            lo, hi = RANGES[key](*params)
            if lo > hi:
                return f"{key[0]}.{key[1]} = [{lo}:{hi}]"
    return None


def parse(path):
    """Yield (fields dict, count) for every point in a coverage .dat file."""
    for line in path.read_text(errors="replace").splitlines():
        if not line.startswith("C '"):
            continue
        key, _, cnt = line[3:].rpartition("' ")
        fields = {}
        for part in key.split("\x01"):
            if "\x02" in part:
                k, v = part.split("\x02", 1)
                fields[k] = v
        yield fields, int(cnt)


def main():
    bdir = Path(sys.argv[1] if len(sys.argv) > 1 else "build")
    only = set(sys.argv[2:])
    for cfg in sorted(p for p in bdir.iterdir() if p.is_dir()):
        if cfg.name in SKIP or (only and cfg.name not in only):
            continue
        dats = sorted(d for d in cfg.glob("*_s*.dat"))
        if not dats:
            continue
        merged = cfg / "merged_cov.dat"
        subprocess.run([TOOL, "--write", str(merged), *map(str, dats)],
                       check=True, capture_output=True)
        bins = defaultdict(lambda: defaultdict(int))   # covergroup -> {bin path: count}
        keys = defaultdict(set)      # bin path -> distinct (file, line, column) keys
        illegal = {}                 # illegal bin path -> count (must stay 0)
        covers = {}
        for f, n in parse(merged):
            if f.get("t") == "covergroup":
                cg = f.get("page", "").split("/")[-1].replace("__vlAnonCG_", "")
                path = f.get("h", "?").replace("__vlAnonCG_", "")
                kind = f.get("bin_type", "")
                keys[path].add((f.get("f"), f.get("l"), f.get("n")))
                if kind == "illegal":
                    illegal[path] = illegal.get(path, 0) + n
                elif kind != "ignore":
                    bins[cg][path] += n
            else:
                name = f.get("h", f.get("o", "?"))
                covers[name] = covers.get(name, 0) + n
        print(f"== {cfg.name}: {len(dats)} runs merged into {merged}")
        params = build_params(cfg.name)
        for cg in sorted(bins):
            pts = bins[cg]
            na = {p: empty_range(p, params) for p in pts}
            na = {p: r for p, r in na.items() if r}
            live = {p: n for p, n in pts.items() if p not in na}
            hit = sum(1 for n in live.values() if n > 0)
            extra = f"  ({len(na)} n/a: empty range or unreachable on this build)" if na else ""
            print(f"   {cg:<12} {hit:>4}/{len(live):<4} bins hit  {100.0 * hit / len(live):5.1f}%{extra}")
            for b in sorted(p for p, n in live.items() if n == 0):
                print(f"      HOLE {b}")
            for b in sorted(na):
                state = "ERROR: hit" if pts[b] else "n/a"
                print(f"      {state} {b} ({na[b]})")
        clashes = sorted(p for p, k in keys.items() if len(k) > 1)
        print(f"   key clashes (same bin from different builds): {len(clashes)}")
        for p in clashes:
            print(f"      CLASH {p}")
        bad = [p for p, n in illegal.items() if n]
        print(f"   illegal bins: {len(illegal)} defined, {len(bad)} hit")
        for p in bad:
            print(f"      ILLEGAL HIT {p}: {illegal[p]}")
        for name in sorted(covers):
            if covers[name] == 0:
                print(f"   cover {name}: NEVER HIT")
        hit_cov = sum(1 for n in covers.values() if n > 0)
        if covers:
            print(f"   cover properties: {hit_cov}/{len(covers)} hit")


if __name__ == "__main__":
    main()
