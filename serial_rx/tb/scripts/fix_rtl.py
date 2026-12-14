#!/usr/bin/env python3
"""Reference-fixed RTL: a copy of the supplied RTL with SRX-BUG-001 corrected.

The supplied RTL in ../ref/rtl is never edited. This script copies it to
build/fixed_rtl/ and applies exactly one edit, the fix given in
docs/bugs.md (SRX-BUG-001): STOP returns to IDLE only when the stop bit is 1
AND the parity is odd (MAS §6 diagram: STOP -> WAIT_STOP on "in == 0 or
odd_parity == 0"). Nothing else differs, so a test that passes on this copy
and fails on the supplied RTL fails because of SRX-BUG-001 alone.

The regression's passing baseline, coverage, seed sweep, xinit runs and
mutants use this copy; the supplied RTL is run too and must fail exactly the
tests whose stimulus contains a bad-parity frame (scripts/regress.sh).
  fix_rtl.py [out_dir]        default build/fixed_rtl
"""
import shutil
import sys
from pathlib import Path

TB = Path(__file__).resolve().parent.parent
RTL = TB.parent / "ref" / "rtl"

# (file, supplied text, fixed text): the only edit.
FIX = ("serial_dp.sv",
       "if (in == 1'b1)\n                    next_state = IDLE;   // If line is high, go idle",
       "if (in == 1'b1 && odd_parity == 1'b1)\n                    next_state = IDLE;   // If line is high, go idle")


def main():
    out = TB / (sys.argv[1] if len(sys.argv) > 1 else "build/fixed_rtl")
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    for f in RTL.iterdir():
        if f.suffix in (".sv", ".vf"):
            shutil.copy2(f, out / f.name)
    fname, orig, fixed = FIX
    src = out / fname
    text = src.read_text()
    if text.count(orig) != 1:
        sys.exit(f"fix_rtl: the SRX-BUG-001 fix applies {text.count(orig)} times to {fname} (need 1)")
    src.write_text(text.replace(orig, fixed))
    print(f"fix_rtl: {out.relative_to(TB)} = ../ref/rtl with the SRX-BUG-001 fix in {fname} (1 edit)")


if __name__ == "__main__":
    main()
