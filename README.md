# mooreslab-ai-dv-benchmarking-challenge

Verification collateral for the five MooresLab AI benchmark samples, for the
[Moores Lab AI Benchmarking Challenge](https://benchmark.mooreslab.ai/contests/benchmarking-challenge-2026).
Submissions close 2026-12-15 23:59 CST.

## Layout

| Folder | Sample | Difficulty |
| --- | --- | --- |
| `arbiter/` | Weighted Round Robin Arbiter | Intermediate |
| `serial_rx/` | Serial Data Receiver | Starter |
| `axi_apb_bridge/` | AXI4-Lite to APB3 Bridge | Advanced |
| `dma/` | Multi-Channel DMA Controller | Expert |
| `axi_fabric/` | AXI4 NIC Fabric | Expert |

Each design folder has three subfolders:
- `ref/`: unchanged supplied `spec/` and `rtl/`, plus the original ZIP (ignored by Git).
- `tb/`: verification code. Output goes to the ignored `tb/build/`.
- `docs/`: our notes, test plan, results, and bug reports.

`PLAN.md` holds the detailed plan and competition findings. `CLAUDE.md` holds the
project rules.

## Status (2026-12-04)

- All five samples are extracted into `ref/` and hash-verified (see each `docs/README.md`).
- The design MAS and register files have been read, and first-pass ambiguities are
  recorded per design. The ARM protocol PDFs are not yet read in full.
- Toolchain probe passes (`make -C arbiter/tb probe`): UVM 1800.2-2020 runs on
  Verilator 5.053 (OSS CAD Suite 20260914). Limitations and the coding rules they
  require are in `arbiter/docs/README.md`.
- Setup on a new machine: OSS CAD Suite in `~/oss-cad-suite`, plus
  `git clone https://github.com/verilator/verilator ~/tools/verilator-src && git -C ~/tools/verilator-src checkout 0bad0fac`
  for the UVM package.
- **Arbiter baseline done (2026-12-04):** UVM environment with a spec-based
  model, bound SVA and covergroups. Regression 108/108 passing; 7/7 mutants
  caught; one RTL bug reproduced (asynchronous reset, `arbiter/docs/bugs.md`).
  Not yet packaged.
- **Serial receiver, bridge, DMA baselines done (2026-12-04):**
  - Serial receiver: 30/30 runs, 7/7 mutants caught, 1 bug.
  - Bridge: 54/54 runs, 7/7 mutants caught, 3 bugs.
  - DMA: 54/54 runs, 7/7 mutants caught, 5 bugs.
  - Details are in each design's `docs/README.md` and `docs/bugs.md`.
- **Fabric baseline done (2026-12-05):** 21/21 runs, 7/7 mutants caught, 3 bugs.
- **Packages (2026-12-05):** `./package.sh <design>...` writes `<design>/tb/submission.zip`
  (ignored by Git). The zip holds `<design>/tb` and `<design>/docs` only: no build
  output, supplied RTL or spec. The arbiter, serial receiver, bridge and DMA packages
  are built. An unpacked package plus the supplied RTL in `ref/rtl/` builds and passes.
- **Submitted (2026-12-05, by the user):** arbiter, serial receiver, bridge and DMA
  packages as built above. Ratings pending.
- Fabric package built and submitted by the user (2026-12-05).
- **First ratings (2026-12-05):** arbiter 81.3%, serial receiver 79.9%, bridge
  69.8%, DMA 66.4%, fabric 66.0%; efficacy "unproven" for all five.
- **Arbiter second iteration (2026-12-05):** scorecard findings addressed (SVA,
  coverage model, test plan, tests). Coverage is now merged across runs
  (`--coverage-user` + `verilator_coverage`, `make cov-summary`). Regression
  180/180 over 6 configs, 10/10 mutants caught, merged coverage 100% on every legal
  build. Package rebuilt; to be submitted by the user.
- **Bridge second iteration (2026-12-05):** 63 runs, 0 failed; 11/11 mutants
  caught; d32 merged coverage 100% on all 9 covergroups. Package rebuilt; to be
  submitted by the user.
- **DMA second iteration (2026-12-05):** regression 78/78; 14/14 mutants
  caught; merged coverage 100% on all 7 covergroups at d32 and d64. New defect
  DMA-BUG-006 (round-robin pointer rotates by one). Package to be rebuilt after
  commit and submitted by the user.
- **Fabric second iteration (2026-12-05):** regression 39/39 (13 tests × 3
  seeds); merged coverage 100% on 10 of 12 covergroups (holes: the FAB-BUG-002
  shapes); 5/5 known-bug reproductions fail as expected; 13/13 mutants caught.
  New defects FAB-BUG-004 (interleaved read data duplicated to another port) and
  FAB-BUG-005 (five reads or writes issued to a manager). Submitted by the user
  after the run evidence below is committed.
- **Run evidence (2026-12-05):** `make evidence` in each design's `tb/` runs the
  regression, merged coverage, known-bug reproductions and mutation checks and
  writes the captured output to `<design>/docs/results/` (packaged), so every
  reported number has its run output in the archive. All five were regenerated on
  the final code; every result reproduced. Documented figures corrected from the
  evidence: serial compared cycles (70,079, not 70,128), fabric waived
  runs (FAB-BUG-003 in 3, FAB-BUG-005 in 18) and the fabric reset-test scale figures. Also: bridge test table gained Type and
  pass-criterion columns; fabric test plan states closure goals and its coverage
  report prints one line per covergroup with sample counts.
- **Spec traceability (2026-12-06):** decided not to quote the confidential MAS
  (the raters have the spec; the benchmark guide says it ships with the sample).
  Instead, the 11 spec-related decisions that lacked a citation (arbiter D6; bridge
  D1, D4, D5, D8; DMA D3, D4, D5, D7, D8, D11) now name their MAS/XML sections and
  say in our own words what the spec states or leaves out.
- **Round-2 ratings (2026-12-06, submitted by the user):** serial 95.4%, arbiter
  92.4%, bridge 87.3%, fabric 86.4%, DMA 85.3%.
- **Serial third iteration (2026-12-06):** every round-2 card finding addressed
  (`serial_rx/docs/README.md`, progress). Regression 39/39 plus the tracked
  SRX-BUG-001 failure; merged coverage 100% (418/418 bins, 0 illegal hits, 14/14
  cover properties); 9/9 mutants caught; SRX-BUG-001 fix check 3/3.
- **Arbiter third iteration (2026-12-06):** every round-2 card finding addressed
  (`arbiter/docs/README.md`, progress). Regression 154/154 over 7 builds (new
  `n128pw6`); merged coverage 100% on every build with 0 stale-run key clashes;
  10/10 mutants caught; `badcw` and `badn` rejected. Plan tables also exported to
  CSV (`make plan-csv`, arbiter and serial).
- **Coverage merge fix (2026-12-06, arbiter and serial):** `.dat` files left from an
  older build were merged and overwrote live bins (found as false holes on the
  arbiter). `regress.sh` now deletes old `.dat` files, and `cov_merge.py` sums
  counts and reports key clashes. Bridge, DMA and fabric (rechecked 2026-12-06):
  their `regress.sh` already deleted old `.dat` files; the hardened `cov_merge.py`
  is now in all five, and re-merging their committed regressions gave the same bin
  counts with 0 key clashes.
- **Bridge third iteration (2026-12-06):** every round-2 card finding addressed
  (`axi_apb_bridge/docs/README.md`, progress). The register map is now modelled at
  DATA_W = 64 too, which found BRG-BUG-004 (registers in lanes 4–7 unreachable).
  Regression 78/78 at d32 and d64; merged coverage 100% on both except d64
  `cg_errrec` (unreachable through BUG-004, stated in the plan); 16 illegal bins,
  0 hit; 20/20 cover properties; 5/5 known-bug reproductions; 17/17 mutants caught.
- **DMA third iteration (2026-12-06):** round-2 card findings addressed
  (`dma/docs/README.md`, progress). New defect DMA-BUG-007 (WVALID withheld until
  AWREADY), confirmed by a deadlock against a legal memory that waits for WVALID.
  Regression 90/90 at d32 and d64 (now with a 1 MB transfer); merged coverage 100%
  of all 8 covergroups on both; cover properties 11/12 (the 12th is unreachable
  through DMA-BUG-007); 7/7 known-bug reproductions; 16/16 mutants caught.
- **DMA fourth iteration and bridge SVA bind (2026-12-06):** remaining round-2
  findings. DMA: white-box FIFO assertions bound to `dma_fifo` (DMA-BUG-005 now
  reported where the beat is dropped), `ch_irq` pulse assertion, `cg_axi_time` and
  burst coverage sampled from raw monitor events, peak-outstanding × result,
  `dma_fifo_fill_test`, decision D14. Regression 96/96; 9 covergroups at 100% on
  both widths; covers 14/15; 7/7 reproductions; 16/16 mutants. Bridge: `brg_sva`
  bound to the DUT; all evidence rerun with unchanged results (78/78, 17/17).
- **Fabric third iteration, first part (2026-12-06):** new assertions (B ID, EXOKAY
  on reads, 4 KB and WRAP alignment), arbitration near-bound/over-bound bins,
  fairness at every manager, mutant M14. Regression 39/39; coverage unchanged except
  `cg_arb` 24/24 (the 9 FAB-BUG-002 shape holes remain, as before); 5/5 known-bug
  reproductions; 14/14 mutants caught.
- **Fabric third iteration complete (2026-12-07):** the rest of the round-2 card:
  write-strobe shape and lane coverage, mixed per-beat responses, one ID outstanding
  to two managers, request/response timing coverage, AxCACHE with reserved values
  illegal, manager-side W framing, the FAB-BUG-003 waiver narrowed to its window,
  sign-off mode, `fab_same_id_test`, decisions D12–D14. Regression 42/42; 15 of 17
  covergroups at 100% (the 9 FAB-BUG-002 shape holes remain); 81/81 covers; 5/5
  reproductions; 14/14 mutants. ccache and bounded parallel mutant builds.
- **Serial fourth iteration (2026-12-07):** from a local mock rating of all six
  dimensions. SRX-REQ-013 (throughput) with `a_done_spacing`; formal deviations
  FD-4..6 (§7.1 `out_byte` latching, §12.1 throughput, §6.1 START wording) with the
  spec sentences quoted in the plan; per-test target-event minimums; D1 result
  checked; reset phase × length and line-during-reset coverage; `cp_out_byte`;
  duplicate coverage `done` check removed; SVA usable without UVM and reset-aware
  state check; regression fails on any never-hit assertion antecedent; seed sweep
  on fresh seeds. Regression 39/39, sweep 65/65, coverage 100%, covers 16/16.
- Next: resubmit (user); then the same mock-rating pass on the arbiter.

## Key competition facts (details in PLAN.md §1 and §9)

- An AI rater reads the archive and never simulates it. It scores six dimensions on
  a published four-band scale, and the overall score is a weighted mean over all
  applicable criteria. A separate efficacy gate gives ready, blocked, or unproven.
- The prize ranks each person's single best entry across all samples, by score.
  Ties go to the earlier submission, then to the higher known-bug count.
- Limits: five entries a day, one .zip of at most 128 MiB (1 GiB unpacked, 20,000
  files). Identical archives are refused. Each entry gets one appeal.
- This repository is private. The supplied MAS PDFs are marked confidential, so
  keep `ref/` out of submissions; they don't need it (PLAN.md §4).
- Strategy: breadth first, with a working entry for every design, then specialize.
