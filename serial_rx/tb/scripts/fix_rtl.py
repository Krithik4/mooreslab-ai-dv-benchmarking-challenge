#!/usr/bin/env python3
"""Reference-fixed RTL: a copy of the supplied RTL with the reported bugs fixed.

The supplied RTL in ../ref/rtl is never edited. This script copies it to an
output directory and applies the fixes given in docs/bugs.md:

  SRX-BUG-001  STOP returns to IDLE only when the stop bit is 1 AND the parity
               is odd (MAS §6 diagram: STOP -> WAIT_STOP on "in == 0 or
               odd_parity == 0").
  SRX-BUG-002  The START cycle samples the first data bit (MAS §5.4, §9.2,
               §12.2, §17: a one-cycle start bit, D0 in the next cycle, done
               10 cycles after the start bit). START shifts D0 in and counts
               it, so DATA takes D1..D7; the parity checker is fed in START,
               DATA and PARITY, and is held reset while the line idles and
               after each frame, so nothing resets it once D0 is counted.
  SRX-BUG-003  out_byte is latched when the stop bit is verified (MAS §7.1)
               and holds between done pulses: the bits are shifted into an
               internal register, and out_byte is loaded from it together
               with done.

Every fixed line carries a "[FIX SRX-BUG-00n]" comment, so `diff -r
../ref/rtl <out>` shows exactly these edits.

  fix_rtl.py [out_dir] [--keep BUG-00n ...]

--keep leaves the named bug(s) in place (the "one bug alone" builds of
`make known-bug`: each bug is reproduced with the other two fixed).
"""
import shutil
import sys
from pathlib import Path

TB = Path(__file__).resolve().parent.parent
RTL = TB.parent / "ref" / "rtl"
FNAME = "serial_dp.sv"


def rep(text, old, new, bug):
    if text.count(old) != 1:
        sys.exit(f"fix_rtl: an {bug} edit applies {text.count(old)} times to {FNAME} (need 1):\n{old}")
    return text.replace(old, new)


def fix_001(t):
    return rep(t, "if (in == 1'b1)\n                    next_state = IDLE;   // If line is high, go idle",
               "if (in == 1'b1 && odd_parity == 1'b1)   // [FIX SRX-BUG-001] bad parity -> WAIT_STOP\n"
               "                    next_state = IDLE;   // If line is high, go idle", "SRX-BUG-001")


def fix_003(t):
    t = rep(t, "    reg [3:0] bit_count;\n",
            "    reg [3:0] bit_count;\n"
            "    reg [7:0] shreg;   // [FIX SRX-BUG-003] receive register; out_byte is loaded from it with done\n",
            "SRX-BUG-003")
    t = rep(t, "            out_byte    <= 8'd0;\n            done        <= 1'b0;\n",
            "            out_byte    <= 8'd0;\n            shreg       <= 8'd0;   // [FIX SRX-BUG-003]\n"
            "            done        <= 1'b0;\n", "SRX-BUG-003")
    t = rep(t, "                    out_byte    <= 8'd0;\n",
            "                    shreg       <= 8'd0;   // [FIX SRX-BUG-003] out_byte keeps the last byte\n",
            "SRX-BUG-003")
    t = rep(t, "                    out_byte <= {in, out_byte[7:1]};\n",
            "                    shreg <= {in, shreg[7:1]};   // [FIX SRX-BUG-003]\n", "SRX-BUG-003")
    t = rep(t, "                        done <= 1'b1;  // Good frame + correct parity\n",
            "                        done <= 1'b1;  // Good frame + correct parity\n"
            "                        out_byte <= shreg;   // [FIX SRX-BUG-003] latched when the stop bit is verified\n",
            "SRX-BUG-003")
    return t


def fix_002(t, reg):
    # START: the cycle after the start bit carries D0.
    old_start = ("                    shreg       <= 8'd0;   // [FIX SRX-BUG-003] out_byte keeps the last byte\n"
                 if reg == "shreg" else "                    out_byte    <= 8'd0;\n")
    t = rep(t, old_start,
            f"                    {reg} <= {{in, 7'd0}};   // [FIX SRX-BUG-002] D0 is sampled in START\n"
            "                    bit_count <= 4'd1;   // [FIX SRX-BUG-002] D0 counted: DATA takes D1..D7\n",
            "SRX-BUG-002")
    t = rep(t, "assign parity_in = ( (state == DATA) || (state == PARITY) ) ? in : 1'b0;",
            "assign parity_in = ( (state == START) || (state == DATA) || (state == PARITY) ) ? in : 1'b0;"
            "   // [FIX SRX-BUG-002] D0 in START", "SRX-BUG-002")
    # Parity checker restart: held reset while idling high, released by the
    # start bit (so D0 in START is counted), and reset after every frame.
    t = rep(t, "                    if (in == 1'b0)\n                        parity_reset <= 1'b1;\n",
            "                    parity_reset <= in;   // [FIX SRX-BUG-002] reset while idle; released by the start bit\n",
            "SRX-BUG-002")
    t = rep(t, "                    // If stop bit == 1 and the overall parity was correct (odd_parity == 1),\n",
            "                    parity_reset <= 1'b1;   // [FIX SRX-BUG-002] restart the checker for the next frame\n"
            "                    // If stop bit == 1 and the overall parity was correct (odd_parity == 1),\n",
            "SRX-BUG-002")
    t = rep(t, "                    // Wait until line is high, then we",
            "                    parity_reset <= 1'b1;   // [FIX SRX-BUG-002] restart the checker for the next frame\n"
            "                    // Wait until line is high, then we", "SRX-BUG-002")
    return t


def main():
    args = sys.argv[1:]
    keep = set()
    if "--keep" in args:
        i = args.index("--keep")
        keep = set(args[i + 1:])
        args = args[:i]
    bad = keep - {"BUG-001", "BUG-002", "BUG-003"}
    if bad:
        sys.exit(f"fix_rtl: unknown bug(s) {sorted(bad)}")
    out = TB / (args[0] if args else "build/fixed_rtl")
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    for f in RTL.iterdir():
        if f.suffix in (".sv", ".vf"):
            shutil.copy2(f, out / f.name)
    src = out / FNAME
    t = src.read_text()
    if "BUG-001" not in keep:
        t = fix_001(t)
    if "BUG-003" not in keep:
        t = fix_003(t)
    if "BUG-002" not in keep:
        t = fix_002(t, "out_byte" if "BUG-003" in keep else "shreg")
    src.write_text(t)
    fixed = [b for b in ("SRX-BUG-001", "SRX-BUG-002", "SRX-BUG-003") if b[4:] not in keep]
    kept = [f"SRX-{b}" for b in sorted(keep)]
    print(f"fix_rtl: {out.relative_to(TB)} = ../ref/rtl with {', '.join(fixed) or 'no'} fixed"
          + (f"; {', '.join(kept)} left in" if kept else ""))


if __name__ == "__main__":
    main()
