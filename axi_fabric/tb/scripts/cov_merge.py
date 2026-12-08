#!/usr/bin/env python3
"""Merged functional coverage over a regression, per build configuration.

Every run writes its covergroup bin counts and cover-property hits to
<build>/<cfg>/<test>_s<seed>.dat (Verilator --coverage-user). For each
configuration this script merges those files with verilator_coverage into
<build>/<cfg>/merged_cov.dat, then prints, per covergroup, how many bins were
hit over the whole regression, and names every bin that no run hit (a hole).
Cover properties are listed with their total hit counts.

Counts are summed per bin path. A bin path that appears under more than one
point key (for example a .dat left over from an older build, whose points
carry other source lines) is reported as a key clash, so a stale file can
neither hide nor fake a hit. regress.sh deletes old .dat files before a
regression for the same reason.

  cov_merge.py [build_dir] [config ...]
Exit status: 0 always (holes are reported, not judged; see docs/testplan.md).
"""
import os
import shutil
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

SKIP = {"mut", "probe", "badcw", "xinit", "xinit_mut"}  # xinit*: make xinit, not the regression
# Same tool location rule as the Makefile (OSS_CAD, default ~/oss-cad-suite).
TOOL = (shutil.which("verilator_coverage")
        or str(Path(os.environ.get("OSS_CAD", Path.home() / "oss-cad-suite")) / "bin" / "verilator_coverage"))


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
        for cg in sorted(bins):
            pts = bins[cg]
            hit = sum(1 for n in pts.values() if n > 0)
            print(f"   {cg:<12} {hit:>4}/{len(pts):<4} bins hit  {100.0 * hit / len(pts):5.1f}%")
            for b in sorted(p for p, n in pts.items() if n == 0):
                print(f"      HOLE {b}")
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
