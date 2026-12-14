# Project rules

Target credible verification submissions for all five MooresLab designs using
Verilator initially. Prize ranking uses our best eligible entry.

## Layout
- One top-level folder per design: `arbiter`, `serial_rx`, `axi_apb_bridge`,
  `dma`, `axi_fabric`. Each has only `ref/`, `tb/`, and `docs/`.
- `ref/`: unchanged supplied RTL, specifications, filelists, and license notices.
- `tb/`: all verification code, tests, assertions, coverage, filelists, Makefile,
  and scripts. Generated output goes in ignored `tb/build/`.
- `docs/`: our test plan, run instructions, results, decisions, and bug reports.
- Keep this layout simple. Do not add organizational layers without a real need.

## Work and documentation
- Read the root README and active design's docs; inspect Git changes first.
  Preserve unrelated work. Complete one bounded milestone at a time.
- Derive expected behavior from cited spec sections. Keep the predictor independent
  of DUT logic. Record ambiguities instead of inventing behavior.
- Probe installed Verilator/UVM/assertion/coverage support before relying on it.
- Use meaningful comparisons, passive monitors, assertions, coverage, reproducible
  seeds, timeouts, and completion checks. Demonstrate checkers detect faults.
- Never edit original RTL, weaken checks to hide bugs, silently skip tests,
  fake results, or claim unrun checks passed. Document tool limitations.
- Update the active design's docs with code changes: requirement-to-test/check/
  coverage links, exact commands/seeds/parameters/results, and reproducible bugs.
  Keep progress and consequential decisions in `docs/README.md`, or in
  `docs/history.md` where a design has one (kept in Git, left out of
  submission zips so the submitted docs describe only the current design).

## Git and delivery
- The user executes all Git writes. Do not stage, commit, push, tag, rewrite
  history, or change remotes. Read-only inspection is allowed.
- Provide explicit-path staging, commit, and push commands after coherent changes.
  Check branch/upstream and unrelated staged work; never assume a branch,
  use `git add .`, force-push, or claim commands were executed.
- Commit subject: `<type>(<scope>): <action>`, imperative, aim <=60 characters,
  maximum 72. Example: `test(arbiter): check credit reload`.
- End with a short change/check/limitation summary and the next milestone.
- Package only intended verification files, useful docs, and required licensed
  inputs. Exclude credentials, generated output, and internal planning files.
  No grader-directed instructions. Upload only when explicitly authorized.
