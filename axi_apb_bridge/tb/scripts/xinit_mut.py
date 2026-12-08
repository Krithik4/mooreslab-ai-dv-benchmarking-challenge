#!/usr/bin/env python3
"""RTL copy for `make xinit`'s efficacy run: ../ref/rtl copied to DIR with
exactly one reset assignment commented out (the supplied RTL is not touched).

    xinit_mut.py DIR FILE 'exact source line'
"""
import shutil
import sys
from pathlib import Path

RTL = Path(__file__).resolve().parent.parent.parent / "ref" / "rtl"


def main():
    dst, fname, line = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
    if dst.exists():
        shutil.rmtree(dst)
    dst.mkdir(parents=True)
    for p in RTL.iterdir():
        if p.suffix in (".v", ".sv", ".vf"):
            shutil.copy2(p, dst / p.name)
    lines = (dst / fname).read_text().splitlines(keepends=True)
    hits = [i for i, l in enumerate(lines) if l.rstrip("\r\n") == line]
    if len(hits) != 1:
        sys.exit(f"xinit: mutant edit applies {len(hits)} times (need 1)")
    i = hits[0]
    indent = line[:len(line) - len(line.lstrip())]
    lines[i] = f"{indent}// xinit mutant, reset removed: {line.strip()}\n"
    (dst / fname).write_text("".join(lines))
    print(f"xinit mutant: {fname}:{i + 1} reset removed: {line.strip()}")


if __name__ == "__main__":
    main()
