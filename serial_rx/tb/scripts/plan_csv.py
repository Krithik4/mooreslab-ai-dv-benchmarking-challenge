#!/usr/bin/env python3
"""Machine-readable copies of the test plan's traceability tables.

Reads ../docs/testplan.md and writes, next to it:
  testplan_requirements.csv  the requirements table (ID, priority, requirement,
                             spec section, checkers, coverage, tests)
  testplan_tests.csv         the test table (spec section, checkers, coverage,
                             pass/fail criterion, requirements, last result)
The Markdown plan is the source; the CSV files are regenerated from it by
`make plan-csv`, so the two cannot disagree. Markdown backticks are dropped.

  plan_csv.py [testplan.md]     (default: ../docs/testplan.md)
  plan_csv.py --check           exit 1 if the CSV files are out of date
"""
import csv
import io
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def tables(text):
    """Yield (header cells, rows of cells) for every Markdown table."""
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        if lines[i].startswith("|") and i + 1 < len(lines) and lines[i + 1].startswith("| ---"):
            hdr = cells(lines[i])
            rows = []
            i += 2
            while i < len(lines) and lines[i].startswith("|"):
                rows.append(cells(lines[i]))
                i += 1
            yield hdr, rows
        else:
            i += 1


def cells(line):
    return [c.strip().replace("`", "") for c in line.strip().strip("|").split("|")]


def render(hdr, rows):
    buf = io.StringIO()
    w = csv.writer(buf, lineterminator="\n")
    w.writerow(hdr)
    w.writerows(rows)
    return buf.getvalue()


def main():
    args = [a for a in sys.argv[1:] if a != "--check"]
    check = "--check" in sys.argv[1:]
    plan = Path(args[0]) if args else HERE.parent.parent / "docs" / "testplan.md"
    want = {}
    for hdr, rows in tables(plan.read_text(encoding="utf-8")):
        if hdr[:2] == ["ID", "Pri"]:
            want["testplan_requirements.csv"] = render(hdr, rows)
        elif hdr[0] == "Test" and "Requirements" in hdr or hdr[0] == "Test" and "REQs" in hdr:
            want["testplan_tests.csv"] = render(hdr, rows)
    if len(want) != 2:
        sys.exit(f"plan_csv: expected a requirements and a test table in {plan}, found {sorted(want)}")
    stale = 0
    for name, text in want.items():
        out = plan.parent / name
        if check:
            if not out.exists() or out.read_text(encoding="utf-8") != text:
                print(f"plan_csv: {out} is out of date (run make plan-csv)")
                stale = 1
        else:
            out.write_text(text, encoding="utf-8")
            print(f"wrote {out}")
    sys.exit(stale)


if __name__ == "__main__":
    main()
