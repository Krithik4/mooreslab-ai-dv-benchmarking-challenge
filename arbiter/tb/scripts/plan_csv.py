#!/usr/bin/env python3
"""Machine-readable copies of the test plan's traceability tables.

Reads ../docs/testplan.md and writes, next to it:
  testplan_requirements.csv  the requirements table (ID, priority, requirement,
                             spec section, checkers, coverage, tests)
  testplan_tests.csv         the test table (spec section, checkers, coverage,
                             pass/fail criterion, requirements, last result)
The Markdown plan is the source; the CSV files are regenerated from it by
`make plan-csv`, so the two cannot disagree. Markdown backticks are dropped.

Both tables state which tests exercise which requirement (the requirement
row's Tests column, the test row's Requirements column), and each test class
in ../src/*_tests.svh states it a third time in its reqs() string (printed in
the test's log). The script checks that all three agree, in both directions,
and exits 1, naming each one-sided link, if they do not.

The test table's "Last regression" column is not typed by hand: it is
filled from the evidence files in ../docs/results (regression.txt,
known_bugs.txt, cfg_check.txt) each time this script runs, so it always
states the counts of the last recorded run. --check reports a plan whose
column disagrees with those files.

  plan_csv.py [testplan.md]     (default: ../docs/testplan.md)
  plan_csv.py --check           exit 1 if the CSV files are out of date or the
                                two tables disagree
"""
import csv
import io
import re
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
    """Cells as plain text: Markdown code and bold markers are dropped."""
    return [c.strip().replace("`", "").replace("**", "") for c in line.strip().strip("|").split("|")]


def enrich_tests(req_hdr, req_rows, test_hdr, test_rows):
    """The test table plus three self-contained columns: the highest priority
    of the requirements the test covers, their full IDs, and the pass
    criterion (the common pass rule plus the row's own minimums)."""
    col = test_hdr.index("Requirements" if "Requirements" in test_hdr else "REQs")
    mins = next((i for i, h in enumerate(test_hdr) if h.startswith("Min")), None)
    prefix = req_rows[0][0].rsplit("-", 1)[0]
    pri = {r[0].rsplit("-", 1)[1]: r[1] for r in req_rows}
    rows = []
    for r in test_rows:
        if r[col].startswith("none (model check)"):
            ids, p = [], "P1"
            crit = "exit 0, TEST PASSED, every hand-worked case gives its expected values"
        else:
            ids = sorted(req_ids(r[col]))
            p = min((pri[i] for i in ids if i in pri), default="")
            crit = ("exit 0, TEST PASSED, 0 UVM_ERROR and 0 UVM_FATAL, 0 scoreboard mismatches, "
                    "every assertion passes")
            neg = next((c for c in r if c.startswith("must fail")), None)
            if neg:
                crit = f"expected failure: {neg}"
            elif mins is not None and r[mins] not in ("", "—"):
                crit += f"; {test_hdr[mins].lower()}: {r[mins]}"
        rows.append(r + [p, "; ".join(f"{prefix}-{i}" for i in ids) or "none (model check)", crit])
    hdr = test_hdr + ["Priority", "Requirement IDs", "Pass criteria"]
    # The CSV is read on its own: drop the short requirement list (repeated
    # in full as Requirement IDs) and the Markdown's "pass criteria above"
    # column (replaced by the self-contained Pass criteria column).
    drop = {col} | {i for i, h in enumerate(test_hdr) if h == "Pass/fail"}
    keep = [i for i in range(len(hdr)) if i not in drop]
    return [hdr[i] for i in keep], [[r[i] for i in keep] for r in rows]


STATUS = re.compile(r"^(?:\[(\S+)\s*\]\s+)?(PASS|FAIL|XFAIL|UNEXPECTED)\s+(\w+)", re.M)


def last_results(results):
    """Short test name -> counts from the recorded evidence files."""
    out = {}
    for fname in ("regression.txt", "known_bugs.txt", "cfg_check.txt"):
        f = results / fname
        if not f.exists():
            continue
        for m in STATUS.finditer(f.read_text(encoding="utf-8", errors="replace")):
            key = "cfg-check" if fname == "cfg_check.txt" else short(m.group(3))
            d = out.setdefault(key, {"PASS": 0, "XFAIL": 0, "BAD": 0, "builds": set()})
            d[m.group(2) if m.group(2) in ("PASS", "XFAIL") else "BAD"] += 1
            d["builds"].add(m.group(1) or "default")
    return out


def last_cell(key, negative, res):
    d = res.get(key)
    if d is None:
        return "not run"
    n = d["PASS"] + d["XFAIL"] + d["BAD"]
    bad = f"; {d['BAD']} NOT AS EXPECTED" if d["BAD"] else ""
    if key == "cfg-check":
        return f"{d['XFAIL']}/{n} rejected as expected{bad}"
    if negative:
        return f"failed as required {d['XFAIL']}/{n}{bad}"
    nb = len(d["builds"])
    cell = f"pass {d['PASS']}/{d['PASS'] + d['BAD']} on {nb} build{'s' if nb != 1 else ''}"
    if d["XFAIL"]:
        cell += f"; tracked XFAIL {d['XFAIL']}/{d['XFAIL']}"
    return cell + bad


def fill_last(text, res):
    """Rewrite the test table's Last regression cells from the evidence."""
    lines = text.split("\n")
    for i, line in enumerate(lines):
        if not (line.startswith("| Test |") and "Last regression" in line):
            continue
        last = cells(line).index("Last regression")
        j = i + 2
        while j < len(lines) and lines[j].startswith("|"):
            parts = lines[j].split("|")
            row = cells(lines[j])
            negative = any(c.startswith("must fail") for c in row)
            parts[last + 1] = f" {last_cell(short(row[0]), negative, res)} "
            lines[j] = "|".join(parts)
            j += 1
    return "\n".join(lines)


def render(hdr, rows):
    buf = io.StringIO()
    w = csv.writer(buf, lineterminator="\n")
    w.writerow(hdr)
    w.writerows(rows)
    return buf.getvalue()


def short(test_cell):
    """wrr_smoke_test -> smoke; the illegal-configuration row keeps its name, cfg-check."""
    if test_cell.startswith("cfg-check"):
        return "cfg-check"
    name = test_cell.split()[0]
    return re.sub(r"_test$", "", name.split("_", 1)[1])


def req_ids(text):
    """'001–005, 007' -> {'001', ..., '005', '007'}."""
    ids = set()
    for a, b in re.findall(r"(\d{3})(?:\s*[–-]\s*(\d{3}))?", text):
        ids.update(f"{n:03d}" for n in range(int(a), int(b or a) + 1))
    return ids


def trace_pairs(req_hdr, req_rows, test_hdr, test_rows):
    """(requirement, test) links as each table states them. The model self-test
    checks the reference model, not the DUT, so it is linked to no requirement."""
    col = test_hdr.index("Requirements" if "Requirements" in test_hdr else "REQs")
    by_test = set()
    for r in test_rows:
        if r[col].startswith("none (model check)"):
            continue
        by_test.update((i, short(r[0])) for i in req_ids(r[col]))
    known = {t for _, t in by_test}
    tcol = req_hdr.index("Tests")
    by_req = set()
    for r in req_rows:
        rid = r[0].rsplit("-", 1)[1]
        cell = r[tcol]
        for tok in re.split(r"[,;]", cell):
            name = tok.strip()
            if name != "cfg-check" and not re.fullmatch(r"[a-z]+_\w+_test", name):
                sys.exit(f"plan_csv: requirement {rid}: '{name}' is not a test name of the test table")
            if short(name) not in known:
                sys.exit(f"plan_csv: requirement {rid} names {name}, which has no row in the test table")
            by_req.add((rid, short(name)))
    return by_req, by_test


def main():
    args = [a for a in sys.argv[1:] if a != "--check"]
    check = "--check" in sys.argv[1:]
    plan = Path(args[0]) if args else HERE.parent.parent / "docs" / "testplan.md"
    want = {}
    parsed = {}
    original = plan.read_text(encoding="utf-8")
    res = last_results(plan.parent / "results")
    text = fill_last(original, res) if res else original
    for hdr, rows in tables(text):
        if hdr[:2] == ["ID", "Pri"]:
            want["testplan_requirements.csv"] = render(hdr, rows)
            parsed["req"] = (hdr, rows)
        elif hdr[0] == "Test" and "Requirements" in hdr or hdr[0] == "Test" and "REQs" in hdr:
            parsed["test"] = (hdr, rows)
    if "req" in parsed and "test" in parsed:
        want["testplan_tests.csv"] = render(*enrich_tests(*parsed["req"], *parsed["test"]))
    if len(want) != 2:
        sys.exit(f"plan_csv: expected a requirements and a test table in {plan}, found {sorted(want)}")
    # Both tables state the requirement <-> test mapping; they must agree in
    # both directions, or the plan is not traceable.
    by_req, by_test = trace_pairs(*parsed["req"], *parsed["test"])
    for rid, t in sorted(by_req - by_test):
        print(f"plan_csv: requirement {rid} lists test {t}, but that test's row does not list {rid}")
    for rid, t in sorted(by_test - by_req):
        print(f"plan_csv: test {t} lists requirement {rid}, but that requirement's row does not list {t}")
    # Third copy: each test class's reqs() string, which the test prints in its
    # log. It must name exactly the requirements its plan row names.
    in_src = set()
    srcs = sorted((HERE.parent / "src").glob("*_tests.svh"))
    for src in srcs:
        for chunk in src.read_text(encoding="utf-8").split("\nclass ")[1:]:
            m = re.search(r'function string reqs\(\); return "([^"]*)"', chunk)
            if m and m.group(1) != "model":
                in_src.update((i, short(chunk.split()[0])) for i in req_ids(m.group(1)))
    plan_dut = {p for p in by_test if p[1] != "cfg-check"}
    for rid, t in sorted(plan_dut - in_src):
        print(f"plan_csv: plan links test {t} to {rid}, but the test's reqs() in the source does not")
    for rid, t in sorted(in_src - plan_dut):
        print(f"plan_csv: the test {t}'s reqs() names {rid}, but the plan does not link them")
    if by_req != by_test or (srcs and in_src != plan_dut):
        sys.exit(1)
    print(f"plan_csv: requirement table, test table and tests' reqs() agree "
          f"({len(by_req)} links, both directions)")
    stale = 0
    if text != original:
        if check:
            print(f"plan_csv: {plan} Last regression column differs from docs/results (run make plan-csv)")
            stale = 1
        else:
            plan.write_text(text, encoding="utf-8")
            print(f"updated the Last regression column of {plan} from docs/results")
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
