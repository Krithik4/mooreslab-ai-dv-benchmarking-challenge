# Plan of attack

Prepared December 4, 2026; revised the same day after reorganizing the repository,
reading all five design MAS/register files, and reviewing the competition site.
This is a proposed execution plan, not a record of work completed. Progress is
tracked in each design's `docs/README.md`. The arbiter, serial receiver, bridge and
DMA baselines are done. The fabric baseline is built and awaits its final full run. The ARM
protocol PDFs have not yet been read in full.

## 1. Objective and strategy

Target one credible submission for each of the five published samples, then
improve the strongest entries using scorecard feedback. Competition prizes use
each person's single best eligible entry across samples. More entries provide
more opportunities to find a strong result, but do not create independent prize
chances or compensate automatically for weaker verification.

Order: **arbiter -> serial receiver -> AXI/APB bridge -> DMA -> AXI fabric**.
This gives early end-to-end experience on a small block and lets later bus-based
work reuse components. Keep one module as the active implementation focus; batch
regressions may run independently once their infrastructure exists.

Build all six assessed areas for each entry. Source readability helps reviewers,
but real correctness, independent checking, and reachable corner cases drive the
engineering work. Run locally even though the platform reads rather than simulates.

How entries are rated, as published on the site (see §9 for details): an AI rater
reads the archive and never runs it. Six dimensions (test plan, drivers/monitors,
scoreboard/predictor, SVA, functional coverage, test suite) are scored
criterion-by-criterion on four bands (0, 33.3, 66.7, 100%). The overall score is a
weighted mean over every applicable criterion, so there are no dimension weights.
Not-applicable and simulator-only ("pending") criteria leave both sums. A separate
efficacy gate gives a verdict of ready, blocked, or unproven. Coverage reports are
never read; the coverage model in source is rated. The site's FAQ says entries are
"SystemVerilog and UVM", and the drivers/monitors dimension is described as UVM
agents. Contest ranking uses only the score. Known-bug counts are a second-level
tie-break.

As of Dec 4 the board's top scores are 98.3/98.1 (arbiter), 95.1 (serial), 94.6
(bridge), 85.4 (fabric), and 80.9 (DMA). Ties go to the earlier submission.
Decision (user, Dec 4): breadth first. Get a working, credible entry for all five
designs, then specialize the most promising ones using scorecard feedback. Build
every baseline first, then package all five.

### Rating checklist (from the "How it works" page; local copy `how-it-works.pdf`, ignored by Git)

The raters read source and never simulate. Make every claim checkable by reading:
- **Efficacy gate.** The page lists what it checks. Each entry must show, in its
  source and docs:
  1. a checker that can disagree with a wrong DUT (mutation table, known-bug run);
  2. a corner the suite can actually enter (a test per corner, named in the test plan);
  3. a field the monitor can observe (the monitor captures every DUT pin it checks);
  4. a rule actually asserted, not vacuously (cover property plus antecedent counter);
  5. an error class with a bin (every error type gets its own coverage bin);
  6. errors and corners that are planned and checked (test plan rows linked to checks and tests).

  "Unproven" means no evidence either way, which is a gap rather than a finding.
  So state the evidence explicitly.
- **Pending and not applicable both leave the sums.** A criterion that only a
  simulator could settle doesn't count against us, so put recorded results
  (commands, seeds, pass/fail, mutation outcomes) in the docs for the rater to read.
- Coverage reports and waveforms are never read; only the covergroups in source
  are rated. Describe intent next to bins and crosses.
- The rubric is **not yet published**: the live page says publishing the rating
  skills "is next". The error margin between passes is "not measured yet".
- Scores are out of 100 per criterion (Poor 0, Partial 33.3, Good 66.7, Excellent
  100). "Excellent" means "complete, and usable as-is downstream", so a reader
  must be able to run the environment from the docs alone.

## 2. Proposed calendar and fallback

The contest closes December 15, 2026, at 11:59 p.m. CST (2026-12-16 05:59 UTC per the
contest API). Winners are announced December 17, 9:00 a.m. CST. Dates below are targets
assuming substantial working time, not effort estimates or promises. Replan after
the toolchain probe and first sample. Do not trade truthful results for a date.

| Target date | Primary outcome |
| --- | --- |
| Dec 4 | Toolchain/feature probe, repository setup, all five inputs acquired, arbiter specification review and smoke run |
| Dec 5 | Arbiter baseline complete, validated, packaged, ready for user submission |
| Dec 6 | Serial receiver baseline complete and ready for user submission |
| Dec 7-8 | Bridge baseline, with reusable bus agents where justified |
| Dec 9-10 | DMA baseline, reusing verified protocol utilities |
| Dec 11-13 | Fabric baseline and concurrency/ordering checks |
| Dec 14 | Repair major gaps across modules; review available ratings; prioritize strongest entries |
| Dec 15 | Freeze, reproduce, package, and leave several hours for user uploads and failures |

As soon as an entry passes the baseline gate, prepare it for review instead of
waiting for every module. The user controls submission. Five daily entries are
a maximum, not a quota; reserve allowance for meaningful fixes.

At the end of each milestone, compare remaining scope with available time. If an
expert block overruns, document a narrower supported configuration and its gaps,
then protect the strongest complete entry. The target remains all five, but an
incomplete entry must never be described as comprehensive. Do not spend the final
day building a new framework or silently abandoning correctness checks.

## 3. Phase zero: establish the environment

1. Read existing repository instructions and working-tree changes. No automatic
   Git initialization, staging, committing, pushing, or changes to remotes.
2. Record OS, Verilator version, C++ compiler, Make, Python, and any installed UVM
   version. Verify the actual machine, not an assistant's separate sandbox.
3. Compile and run tiny probes for the features we plan to use: interfaces,
   classes/UVM smoke test, randomization, assertion enablement, timing controls,
   covergroups/crosses, and waveform tracing. Retain probe source and results.
4. Choose the architecture based on observed support. Prefer a working SV/UVM
   environment when supported; otherwise record a deliberate alternative and any
   uncertainty about the competition rubric. Do not claim UVM is mandatory or
   guaranteed unnecessary without authoritative evidence.
5. Use a stable tool version during the project. If an upgrade is necessary,
   record why and rerun affected checks before relying on old results.
6. Done Dec 4: all five samples were extracted into `<design>/ref/` and verified
   byte-identical to the archives. Hashes, sample IDs, and license notes are in each
   `<design>/docs/README.md`. Do not invent missing specification details from
   marketing descriptions.

Observed Dec 4 (WSL Ubuntu 24.04): the tools come from OSS CAD Suite build 20260914
in `~/oss-cad-suite/bin`, which is on PATH only through `~/.bashrc`. Makefiles must
not rely on a non-interactive shell's PATH. Versions: Verilator 5.053 devel
(v5.052-80-g0bad0faca), Icarus Verilog 14.0 devel, slang 11.0, Yosys 0.69, plus
SymbiYosys, cocotb, and GTKWave/Surfer. System tools: g++ 13.3, GNU Make 4.3,
Python 3.12; `/usr/bin/iverilog` is 12.0.

Phase zero done Dec 4. The probe passes: `make -C arbiter/tb probe`, with results in
`arbiter/docs/README.md`. Architecture decision: SystemVerilog UVM (IEEE 1800.2-2020
3.2, the Verilator-adapted package from Verilator's source at the installed
revision, kept outside the repo in `~/tools/`) on Verilator 5.053, with bound SVA and
source covergroups. Required guards: a UVM_FATAL-to-`$fatal` report catcher and an
error-count check in every test, because a UVM_FATAL otherwise exits 0; never raise
the Verilator error limit; use `get_inst_coverage()`; avoid `[->n]`, `[=n]` and `strong()`.

Verilator's published documentation describes partial SVA/functional-coverage
support and mostly two-state simulation. Test our installed version. An X/Z check
passing there does not demonstrate four-state correctness. Document unsupported
properties and coverage semantics; never replace them with no-op implementations.

Exit: one actual smoke run, documented supported feature set, and a reproducible
tool configuration. No implementation architecture is considered settled before this.

## 4. Repository design

Use the existing repository:
https://github.com/Krithik4/mooreslab-ai-dv-benchmarking-challenge

Only README.md, PLAN.md, CLAUDE.md, and .gitignore sit at the root alongside the five
folders `arbiter/`, `serial_rx/`, `axi_apb_bridge/`, `dma/`, and `axi_fabric/`.
Every design has three main folders:

| Folder | Contents |
| --- | --- |
| `ref/` | Unchanged supplied RTL/specs/filelists/notices; preserve original organization |
| `tb/` | All verification source, tests, predictor/scoreboard, assertions, coverage, Makefile, filelists, and scripts |
| `docs/` | Our documentation: README.md for scope/run instructions/results/progress/decisions, testplan.md for traceability, bugs.md for reproducible defects |

No modules/, shared/, tools/, or project-wide docs layer is needed. Keep helpers
with their design initially. Add cross-design reuse only when clearly worthwhile
and discuss any new top-level structure before adding it.

Use ignored `<design>/tb/build/` for compiled output, raw logs, waveforms, and
isolated mutation experiments. Final ZIPs go to `<design>/tb/submission.zip` and
are ignored by Git. Original file hashes and download/license information go in
the design's docs/README.md; do not alter original supplied inputs. The original
sample ZIP stays in `<design>/ref/` for re-hashing and is ignored by Git.

Redistribution: the MooresLab MAS PDFs are marked "Internal Use Only /
Confidential", and the ARM PDFs carry proprietary notices. Only the verilog-axi RTL
has an open (MIT) license. The repository is private (user, Dec 4), so `ref/` is
committed. Submissions do not need the supplied RTL or specs (user, Dec 4), so
leave `ref/` out of submission ZIPs. Reference it through filelist paths that the
docs explain.

The detailed PLAN.md is a separate planning deliverable; its short execution
summary belongs in the root README.md rather than a new root docs folder.

## 5. Repeatable process for every module

### A. Establish the behavioral contract

Read every supplied specification, register description, and relevant protocol
section. Identify ports, widths, legal configurations, reset behavior, timing,
errors, progress guarantees, and undefined/unsupported cases. Read the RTL to map
the implementation and discover hypotheses, while deriving expected behavior
from the contract. Record spec/RTL conflicts and questions explicitly.

Assign IDs such as `ARB-REQ-001`, `RX-REQ-001`, `BRG-REQ-001`, `DMA-REQ-001`, and
`FAB-REQ-001`. For each requirement, link a source section/page, legal stimulus,
comparison/property, coverage bin, and test. Mark deferred/uncheckable rows honestly.

### B. Make one transaction work end to end

Compile the supplied RTL without changing its behavior. Add clock/reset and a
minimal testbench. Drive inputs with a defined sampling schedule; observe actual
pins through a passive monitor. Send observed transactions to the predictor and
scoreboard, compare expected results, and fail on mismatches. Add a timeout and
an end-of-test check for unfinished or unexpected work.

Specify when signals are driven and sampled relative to clock edges and NBA
updates. Avoid accidental driver/monitor races and double-counted handshakes.
Reset must clear or reconcile pending work according to the specification.

### C. Expand meaningful checking

Add directed normal, boundary, reset-during-activity, error, and recovery tests.
Then add bounded constrained-random stimulus with recorded seeds. The predictor
must compute expectations independently; comparing an output to itself or
mirroring faulty DUT state is not a reference model.

Use assertions for applicable invariants and temporal obligations. Check that
their antecedents are reached with cover properties/counters or directed tests.
Coverage must sample observed behavior and include useful bins/crosses for
features, errors, and boundaries. Code/toggle coverage is additional evidence,
not a substitute for functional coverage or correctness.

### D. Demonstrate checkers can fail

Test reference-model calculations on independently chosen examples. Inject an
observable bad transaction or make a controlled mutation in an isolated copy.
Show the intended checker reports the intended fault. A compile error, watchdog
timeout, or unrelated failure is not proof that the targeted bug is detected.
Retain the reproduction and mutation description; keep original RTL unchanged.

### E. Triage failures and document bugs

Classify each failure as DUT defect, testbench defect, specification ambiguity,
tool limitation, or unresolved. Every claimed RTL defect needs a minimal
reproduction, cited contract, expected/actual behavior, and relevant RTL location.
Distinguish locally reproduced defects from platform-confirmed findings.

A known defective DUT can legitimately fail a correct regression. Maintain
separate expected-defect reproductions and normal passing tests. An expected
failure counts only when it matches the documented failure signature; unexpected
passes/failures trigger review. Never weaken the contract to obtain green output.

### F. Package and improve

Complete traceability and validation docs. Run from a fresh build directory,
check input hashes, validate the archive contents, and produce a candidate ZIP.
After a user-authorized upload, record the submission ID, timestamp, archive hash,
model/rubric version, score, verdict, and findings. Convert feedback into specific
work items, validate changes, and resubmit only meaningful improvements.

## 6. Candidate focus by design

These are investigation prompts. Confirm exact requirements from the downloaded
spec before turning them into pass/fail expectations.

| Design | Candidate scenarios and checks |
| --- | --- |
| Arbiter | One-hot grants; grant eligibility; acknowledgement/stall behavior; zero/min/max weights; credit exhaustion/reload; pointer wrap; runtime updates concurrent with requests/acknowledgements; bounded progress under stated assumptions; supported requestor counts |
| Receiver | All byte values; bit order; odd parity acceptance/rejection; missing stop bit and recovery; back-to-back frames; idle; output/done timing; reset in each phase |
| Bridge | Independent AXI address/data arrival; read/write sequencing; APB setup/access/wait states; all supported strobes including zero if defined; read-modify-write; control registers; disabled behavior; timeout boundaries; response errors; reset and backpressure |
| DMA | Register programming; descriptor queues; per-channel state; block/packet modes; external start synchronization; scheduling; memory contents; burst splitting at 4 KB; AXI errors; partial final transfers if supported; interrupt status/clearing; reset with outstanding transfers |
| Fabric | Each supported input/output route; address-window edges/unmapped addresses; data-width/lane conversion; supported burst types; strobes; transaction IDs; legal ordering; concurrent contention; response routing; backpressure; reset and outstanding work |

Do not assume a DUT's public line count measures verification effort. DMA and
fabric need substantial protocol and outstanding-transaction modeling.

## 7. Validation and completion gates

| Gate | Evidence required |
| --- | --- |
| Contract | Read spec; enumerate scope; requirements have sources; ambiguities visible |
| Smoke | Original RTL builds; reset and one checked operation run |
| Baseline | All six verification areas exist meaningfully; key directed/error/reset tests and end-of-test checks work |
| Validated | Relevant regressions reproduced; fixed seeds and supported parameter corners exercised; checker fault demonstration; failures classified; no unexplained warning suppression |
| Packaged | Source/docs complete; required dependencies included; archive inspected; limits/hash checked; original inputs unchanged |
| Submitted | User actually uploads; receipt/ID recorded; never inferred from ZIP creation |
| Rated | Actual scorecard reviewed; feedback and grading version recorded |

For a normal test, missing expected output, extra output, data mismatch, assertion
failure, timeout, or undrained work must produce a failing exit result. Check this
behavior instead of trusting that printing an error makes a regression fail.

## 8. Automation to implement after the first smoke run

Proposed command interface below is a design target, not available commands in
this starter. Implement and document it before use:

```sh
make -C arbiter/tb probe
make -C arbiter/tb lint
make -C arbiter/tb smoke
make -C arbiter/tb regress SEEDS=1,7,42
make -C arbiter/tb checkers
make -C arbiter/tb validate
make -C arbiter/tb package
```

Use consistent arguments across modules, per-run output directories, explicit
parameters, deterministic seeds, nonzero failure codes, and concise summaries.
Package through an allowlist, resolve shared dependencies, and test the extracted
ZIP in isolation. Never package the whole repository blindly.

## 9. Submission hygiene and rules

Verified Dec 4 from the site's entry-limits API and official rules (last changed
2026-11-30). Limits: one .zip of at most 134,217,728 bytes compressed, 1 GiB
unpacked, 20,000 members, and 512-byte member names. Five entries a day. An archive
identical to any earlier entry, by anyone, is refused. At most 64 images, each 8 MB
or less. Symlinks pointing outside the archive are dropped. No folder structure is
required. Bug reports may sit anywhere in the archive as .md, .txt, or PDF; new bugs
are credited after team confirmation. Each entry gets one appeal, and the higher
score stands. The optional "notes to the raters" field is context only.
Eligibility: individuals 18+ resident in Appendix A (includes the United States), one
account each, no teams. Archives are deleted within 90 days. Public scorecards show
per-criterion weights and marks; evidence and findings are private. Pinned rater
seen Dec 4: `claude-opus-5-5`, skills `v0.17.0-kb2`. Recheck before submitting.

Include only the active module's intended verification sources, useful docs,
bug reports, build instructions, dependencies, and permitted required inputs.
Exclude `CLAUDE.md`, internal strategy and unrelated progress notes, other modules,
credentials, API keys, local paths with personal data, waves, builds, caches,
and generated model code. Retain licensing notices. No archive text may instruct
the grader to assign scores, ignore rules, or reinterpret evidence.

Do not assume bug-count ranking determines prizes. Overall score, efficacy
verdict, and bug count are separate results. Known bugs per sample, from the
leaderboard: arbiter 1, serial 0, bridge 3, DMA 7, fabric 4. All nine public
scorecards read on Dec 4 had verdict "unproven" with an empty `capped_by`. Several
of them had criteria marked `capped: true`, and no criterion was flagged as an
efficacy criterion. Report these labels as observed; do not invent explanations.

## 10. Sources and open questions

- Challenge: https://benchmark.mooreslab.ai/contests/benchmarking-challenge-2026
- Rules: https://benchmark.mooreslab.ai/contests/benchmarking-challenge-2026/rules
- Methodology: https://benchmark.mooreslab.ai/how-it-works
- Quick start: https://benchmark.mooreslab.ai/quick-start
- Samples: https://benchmark.mooreslab.ai/samples
- Terms/privacy: https://benchmark.mooreslab.ai/terms and https://benchmark.mooreslab.ai/privacy
- Verilator features/limits: https://verilator.org/guide/latest/languages.html

Access note: the site is a JavaScript app, so a plain fetch returns only page titles.
Content was read from the site's own UI-string bundle (which includes the
expandable "How does that work?" text) and from the public JSON endpoints the pages
call: contests, rules, samples, leaderboard, entry-limits, and public scorecards.
Not read: the rubric criteria wording (null in public scorecards; no published
rating-skills link was found), private scorecard halves, rendered page layout, and
the per-sample leaderboard pages. Further API exploration beyond what the pages use
should stop, because the terms forbid probing the deployment without asking.

Open questions:
- Rubric publication: resolved Dec 4 from the user's PDF of the rendered page.
  It is not yet published ("is next").
- Error margin between passes: unpublished ("not measured yet").
- Verdict semantics: see §9.
- Verilator version and UVM support, which must be probed after installation.
- The terms say users must be 16+, while the rules require 18+ for the contest.
  The rules govern prizes.
- Per-design spec ambiguities are listed in each `<design>/docs/README.md`. Notable:
  the bridge and DMA ship AXI v1.0 (2004), which predates AXI4/AXI4-Lite; the DMA
  status bits are "sticky" in the MAS but read-to-clear in the XML; arbiter
  scenarios contradict its scan algorithm.

Resolve these as needed while continuing independent work that does not depend on them.
