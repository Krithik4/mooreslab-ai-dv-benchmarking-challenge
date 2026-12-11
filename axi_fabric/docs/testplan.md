# AXI4 NIC Fabric: test plan

Sources: `axi_nic_fabric_MAS.pdf` Rev 1.0 (cited as §n) and ARM IHI 0022G (cited as
A3.x / A5.x / A7.x) for AXI4 handshake, burst, ordering and exclusive-access rules.
The RTL was read only to locate a defect after a check failed. No expected value is
taken from it.

## Environment (`tb/src`)

| File | Role |
| --- | --- |
| `fab_params_pkg.sv` | widths per port (§5.1, §5.2), address windows (§6) |
| `fab_axi_if.sv` | one AXI4 port at the widest data/ID width with a `#1step` monitor clocking block; `fab_ctl_if` drives reset (mid-test pulses) |
| `fab_types.svh` | AXI4 burst arithmetic (beat address, byte lanes, write byte map; A3.4), transaction item, configuration, waiver switch, traffic layout |
| `fab_agents.svh` | initiator driver per subordinate port (independent AW/W/AR state machines, many outstanding, W before AW, random B/R back-pressure, abandons its queue on reset); reactive memory responder per manager port (random READYs and gaps, per-ID ordering with reordering across IDs, R interleaving across IDs, delayed B, SLVERR/DECERR pages, exclusive monitor); passive monitor (both sides; requests, completions, and transactions dropped by reset) |
| `fab_scoreboard.svh` | end-to-end model (below) |
| `fab_coverage.svh` | covergroups (below) |
| `fab_port_sva.sv` | assertions, cover properties and cover counters on all 9 ports (below). Failures are `$error` reports (waived symptoms `$warning`) carrying the sampled operands, so the checker needs no UVM; the Makefile compiles with `+define+FAB_SVA_UVM`, which routes the same text to the UVM report server (UVM_ERROR, id `FAB_SVA`) so each test's error count includes it |
| `fab_env_tests.svh` | environment, end-of-test checks, traffic sequences, tests |
| `tb_top.sv` | wiring of the 335 flat ports onto 9 interface instances (Appendix A) |

### Scoreboard model

The model does not mirror the crossbar or adapters. Expected behavior comes from the
address, the AXI4 rules and the MAS.

**Correlation.** Every request accepted on a manager port is linked to the
subordinate request it came from. The manager ID names the source port and its 4-bit
ID (§10). The oldest unlinked request of that port, ID and direction whose address
lies in this manager's window is taken. A manager request with no such source is an
error, and so is a mapped request that never reaches its manager.

**Per link (request checks):**
- Window (§6) and zero-extended 7-bit ID (§10); no INCR burst crosses 4 KB (A3.4.1).
- AxBURST, AxLOCK, AxPROT, AxQOS, AxCACHE forwarded unchanged (§2, Appendix A).
- Shape (§9): address, length and size unchanged, or, only where merging is allowed
  (adapted port, AxCACHE[1]=1, INCR, full narrow size), merged into 512-bit beats
  covering exactly the same 64-byte lines (start address equal or line-aligned).
  Merging is allowed, not required (D8).
- Ports 2/3/4: at most one write and one read outstanding at the managers (§8.3).
- Arbitration (§11): for a request from a port that had nothing else outstanding in
  that direction when its VALID rose, the number of other ports' requests accepted
  at the same manager between that VALID and its own acceptance there is at most 10
  (2 × (6 − 1), round-robin with slack; D10), and no single other port is among
  them more than 4 times (2 in `fab_fairness_test`): the grant order, not only the
  total (`max_port_passes=`).
- D9 bound: a 512-bit port never accepts a request with 8 or more others of that
  direction outstanding (`FAB_SB_BOUND`; an error when FAB-BUG-005 is not waived or
  with `+fab_signoff`; while waived each excess is a counted FAB-BUG-005 warning,
  `bound_waived=`).

**Per completed subordinate transaction:**
- Unmapped address: DECERR on B or on every R beat (§6), and no manager request.
- Mapped: the response equals the target's response for the same bytes (§8.4,
  OKAY/SLVERR/EXOKAY/DECERR pass-through), per beat for reads (a merged beat maps to
  every narrow beat in its line). It must come after the target's response.
- Write data: the bytes written at the manager port (address → value, WSTRB applied)
  equal the bytes the initiator wrote, with none missing and none extra (§9
  "byte-for-byte").
- Read data: every beat's valid byte lanes (A3.4.3, at the port's width) equal the
  reference memory.
- Framing: LAST on exactly the last beat, beat count, B after the last W (A3.3.1).
  The returned ID (§10) is checked where it is seen: the monitor pairs each B/R
  with the oldest outstanding request of that ID and reports a response no request
  of that ID is waiting for, and `a_b_id` / `a_r_id` do the same per cycle; a
  response carrying another outstanding ID shows as a data or response mismatch. The same framing is checked on
  the fabric's own write at the manager port: AWLEN + 1 W beats, WLAST on the last
  only, B after it.
- A merged read beat that maps to a target beat the target never returned is an
  error (no fallback value is compared).

**Reference memory:** one byte-addressed memory behind all three managers (the
windows are disjoint). It is updated with the bytes the target performed: an OKAY
write, or an EXOKAY exclusive write. A failed exclusive write (OKAY) writes nothing
(A7.2). Bytes of a write that got an error response, or that a reset abandoned, are
undefined until written again and are not compared. Unwritten bytes read as a fixed
function of their address. A write is in flight from the target's response to the
subordinate B: a read overlapping its bytes in that window may return the old or
the new value, and both are accepted (`inflight_new=` counts reads that saw the new
one). The sequences read a region only after its B (D2), so this window is a
guard for other stimulus, not a relaxation of the regression's checks.

**Monitor:** W beats are buffered until their AW arrives (AXI4 allows W first) and go
in order to the oldest write still missing data. B and R go to the oldest outstanding
request with the same ID. A reset drops every outstanding transaction (reported to the
scoreboard). A response after it with no outstanding match is an error: an orphaned
response (§12.3). A manager request whose subordinate handshake a reset prevented
is counted and logged (`orphan_dropped=`, D12).

**Sign-off mode:** `+fab_signoff` makes every waived symptom an error, in the
scoreboard (`FAB_SB_SIGNOFF`) and the SVA, so a regression on fixed RTL can be
run with the waiver switches still on and prove that nothing was waived.
**This is the release gate:** the design is signed off only by `make regress
EXTRA=+fab_signoff` passing (every waived count 0) together with `make known-bug`
failing on none of the reproductions. The waived regression on this RTL is the
evidence that everything outside the five recorded defects works, not a sign-off.
A test that passes only through a waived symptom is listed as `WAIVED`, not
`PASS`, by `scripts/run_test.sh` (today `fab_recovery_test`, `stuck=` > 0), and
the regression total counts them separately.

**End of test:** no transaction outstanding on any port, no request left unaccepted,
and every mapped request linked. At least `min_txns` transactions must be checked.

### Assertions (`fab_port_sva.sv`, every port)

| Property | Rule |
| --- | --- |
| `a_aw_hold`, `a_w_hold`, `a_ar_hold`, `a_b_hold`, `a_r_hold` | VALID held with every payload field stable (AW/AR include LOCK/CACHE/PROT/QOS) until READY (A3.2.1, §8.1) |
| `a_reset_quiet` | VALIDs driven by the fabric are low while reset is held (§5.4); not disabled by reset |
| `a_aw_legal`, `a_ar_legal` | no reserved burst type; WRAP of 2/4/8/16 beats starting at an address aligned to the beat size; FIXED of at most 16 beats; an INCR burst stays within the 4 KB page of its first byte; size within the port width (A3.4.1, §8.2). On a manager port this judges the fabric's (possibly width-converted) requests |
| `a_aw_window`, `a_ar_window`, `a_id_extend` | manager ports: address in the window, ID zero-extended from 7 bits (§6, §10) |
| `a_w_beats` | each W burst has AWLEN+1 beats (WLAST), matched in AW order (A3.4.1) |
| `a_rlast`, `a_r_id` | per ID, RLAST on beat ARLEN+1 exactly; no R beat for an ID with no read outstanding (A3.4.1, A5.3). Only reads accepted in an earlier cycle count: an R beat in the same cycle as its AR handshake is an error (A3.3.1 dependency) |
| `a_b_after_w` | per transaction: each B is attributed to the oldest unanswered AW of its ID (same-ID responses are ordered, A5.3), and that AW's own W burst (W follows AW order) must have completed with WLAST in an earlier cycle (A3.3.1). The FAB-BUG-001 waiver applies only to a DECERR B for an AW to an unmapped address on a subordinate port |
| `a_wstrb_lanes` | every W beat strobes only byte lanes of that beat (A3.4.3): the lanes run from the beat address (FIXED repeats the start address; INCR/WRAP step by the size from the aligned start; WRAP wraps at its total size) to the end of its size-aligned block, modulo the bus width; sparse strobes inside are legal. W beats that arrive before their AW are held and checked when it arrives. On a manager port this judges the fabric's width converter |
| `a_aw_excl`, `a_ar_excl` | an exclusive request transfers a power-of-2 number of bytes, at most 128, from an address aligned to that total, in at most 16 beats (A7.2.4); on a manager port this judges the fabric's exclusive requests |
| `a_b_id` | a B response carries the ID of a write outstanding on this port (A3.3.1, A5.3); checked on the first BVALID cycle against AWs accepted in earlier cycles (a B in the same cycle as its AW handshake is an error; `a_b_after_w` likewise) |
| `a_exokay`, `a_r_exokay` | EXOKAY on B only for an exclusive write; EXOKAY on R only for an exclusive read (A7.2) |
| `a_issue_limit` | manager ports: at most 4 writes and 4 reads outstanding (§8.3) |
| `a_aw_accept`, `a_ar_accept`, `a_w_accept`, `a_b_live`, `a_r_live` | subordinate ports: requests and data accepted within 3000 cycles, responses within 6000 (§6 "never hangs") |
| `a_bready_live`, `a_rready_live`, `a_w_live` | manager ports: the fabric takes responses and delivers owed W data |

Cover properties on every port (all must be hit on all 9 ports, `coverage.txt`):
a handshake on each of AW, W, AR, R and B, a stall on each channel, WLAST and
RLAST, EXOKAY on B and on R separately, an exclusive AW and AR, a W beat with
some bus lanes strobed off (the antecedent of `a_wstrb_lanes` doing work), a
reset, and a reset held for a second cycle (the antecedent of `a_reset_quiet`). Cover counters (`FAB_SVA_COVER` line per port): handshakes, stalls on every
channel, W before AW, R interleaving, EXOKAY, DECERR, outstanding ≥ 4, maximum
depth, reset cycles, resets with traffic outstanding, W beats checked by
`a_wstrb_lanes` (`wstrb_checked=`, of which `wstrb_early=` arrived before their
AW), and B responses attributed to their AW (`b_matched=`).

Every property in `fab_port_sva.sv` has an Intent / Failure / Cover comment (rule
and source, what fires it, which counter or cover property shows its antecedent
ran). Each instance registers itself; `tb_top` stops the run at 1 ns unless
exactly 6 + 3 instances are attached. The FAB-BUG-003 waiver applies to a
subordinate channel only while its last completion was a DECERR: a later
completion with any other response ends the window, so a stall on a port that
has recovered is an error. (An AW/AR handshake does not end it: on ports 2–4 the
width converter accepts the request before the crossbar's address stage, which is
the part that hangs.)

## Requirements

| ID | Requirement | Source | Checks | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| FAB-REQ-001 | Each address reaches the manager whose window holds it; full 6 × 3 connectivity; window edges | §6, §12.2 | SB link (window); `a_aw_window`, `a_ar_window` | `cg_route.x_matrix`, `x_edge`, `x_line` (first and last 64-byte line of each window) | smoke, routing, error, random |
| FAB-REQ-002 | Unmapped addresses complete with DECERR on B / every R beat, never hang, and later traffic is unaffected | §6, §12.3 | SB response; `a_b_after_w`; liveness SVA; recovery sequence | `cg_resp` fabric_decerr, `cg_resp.x_decerr_len_dir` (1, 2–16, 17–64, 65–256 beats), `cp_dst.unmapped` | routing, error, decerr, recovery (**FAB-BUG-001, FAB-BUG-003**) |
| FAB-REQ-003 | Read data byte-exact on every port, all burst types (INCR 1–256, WRAP 2/4/8/16, FIXED 1–16), all legal sizes, aligned and unaligned starts | §8.2, §9, A3.4 | SB read data | `cg_shape_*`, `cg_convert` | smoke, burst, random, narrow_burst (**FAB-BUG-002**) |
| FAB-REQ-004 | Write data byte-exact at the target, WSTRB steering on ports 2/3/4, partial strobes | §9 | SB write byte map (manager side); SB manager-side W framing | `cg_convert.cp_strb`, `cg_wstrb`, `cg_wlanes` | burst, concurrency, random, narrow_burst (**FAB-BUG-002**) |
| FAB-REQ-005 | ID management: manager ID = zero-extended {port, ID}; responses return the original 4-bit ID to the issuing port only | §10 | SB link; `a_id_extend`; `a_r_id`; `a_b_id`; monitor (response with no outstanding match) | `cg_id` | concurrency, same_id, ordering, r_interleave (**FAB-BUG-004**) |
| FAB-REQ-006 | Target responses (OKAY, SLVERR, DECERR, EXOKAY) passed through unchanged on B and every R beat | §8.4 | SB response pass-through, per beat | `cg_resp`, `cg_resp_mix` | error, exclusive, random |
| FAB-REQ-007 | Handshake: VALID held with stable payload until READY on every channel of every port; the fabric's VALID does not wait for READY | §8.1, A3.2 | `a_*_hold`; liveness SVA and sequence timeouts with READY only after VALID | `FAB_SVA_COVER` stall counters | all, ready_after_valid |
| FAB-REQ-008 | Burst length, size and byte count preserved, or merged only where §9 allows; no 4 KB crossing | §9, A3.4.1 | SB link shape; SB beat count; `a_w_beats`; `a_aw_legal`/`a_ar_legal` (4 KB, WRAP alignment) | `cg_convert.x_port_path` | burst, random |
| FAB-REQ-009 | Reset: no VALID during reset; a mid-transaction reset leaves no orphaned response and new traffic runs cleanly on every port | §5.4, §12.3 | `a_reset_quiet`; monitor (orphaned response); SB end-of-test checks; manager requests dropped before their handshake counted (D12) | `cg_reset` | reset |
| FAB-REQ-010 | Same-ID transactions complete in order; different IDs may complete out of order and interleave | §8.3, A5.3 | monitor matches each response to the oldest outstanding request with that ID; a reorder shows as a data/response mismatch; `a_rlast`, `a_r_id` | `cg_conc.cp_ooo`, `cp_ilv`, `cg_id.cp_other_win`, `cg_time` | ordering, same_id, concurrency, r_interleave |
| FAB-REQ-011 | AxPROT, AxQOS, AxLOCK, AxCACHE forwarded unmodified | §2, Appendix A | SB link attributes | `cg_attr` (incl. all 10 AxCACHE types) | all |
| FAB-REQ-012 | Exclusive accesses: AxLOCK reaches the target; EXOKAY / failed-exclusive OKAY passed through | §2, §8.4, A7.2 | SB link (lock) and response; `a_exokay`, `a_r_exokay`; reference memory follows the target | `cg_attr.x_lock_dir`, `x_lock_src_dir` (every source port), `cg_resp` exokay | exclusive, random |
| FAB-REQ-013 | Round-robin arbitration per manager: no source starves | §11, §12.2 | SB starvation bound (`cfg.starve_max`: 2 × (S_COUNT − 1) = 10 other requests ahead by default; one round, S_COUNT − 1 = 5, in `fab_fairness_test`); grant order: no one other port ahead more than 4 times (2 in `fab_fairness_test`) | `cg_arb` (`cp_others` incl. `near_bound`, illegal `over_bound`; per-manager cross of the one-round bins) | fairness (every manager), concurrency, perf, all |
| FAB-REQ-014 | Outstanding limits: ports 2/3/4 one write and one read at the managers; at most 4 issued per manager | §8.3 | SB link (adapted ports); `a_issue_limit`; `FAB_SB_BOUND` (D9) | `cg_conc.cp_outst_*`, `cg_issue` (depth 1–4 at each manager, per direction) | outstanding (**FAB-BUG-005**) |
| FAB-REQ-015 | Throughput and fairness measured for single sources and the §7 reference flows | §12.5 | `FAB_PERF` reported; `FAB_PERF_BOUND`: every uncontended source (each port alone, flow 6) within [85 %, 100 %] of its port width (D11); starvation bound | `cg_arb.cp_flow345` (flows 3–5 contending on M1); `FAB_PERF` lines | perf |

## Coverage plan (`fab_coverage.svh`, merged over the regression)

Closure goals: 100% of the bins in every covergroup, 0 illegal-bin hits, and every
`cover property` hit at least once on every port where it applies. Coverage is
merged over all regression runs (`make cov-summary`, `--coverage-user` databases
combined with `verilator_coverage`); a single run is not expected to close. An unhit
bin is closed with more seeds or a directed sequence, never by removing the bin.
The only accepted exception is the 9 `cg_shape_128/256` bins for the FIXED and short
WRAP shapes that FAB-BUG-002 corrupts: the regression keeps them out of its
stimulus while that bug's waiver is on, and `fab_narrow_burst_test` (known-bug run)
drives them. Each run also prints one `FCOV fab_cov.<covergroup> samples=<n> pct=<p>`
line per covergroup, so a covergroup that was never sampled is visible.

| Covergroup | What | Source |
| --- | --- | --- |
| `cg_route` | 6 sources × (3 managers + unmapped) × R/W; lowest / interior / highest 1 MB of each window; the exact first and last 64-byte line of each mapped window (`x_line`) | §6, §12.2 |
| `cg_shape_128/256/512` | burst type × every legal size of the port width; INCR lengths 1, 2, 3–15, 16, 17–255, 256; WRAP 2/4/8/16; FIXED 1, 2–15, 16; aligned/unaligned; INCR ending at the page end / last 64 B / inside. Illegal bins: reserved burst, size over width, WRAP not 2/4/8/16, FIXED over 16, 4 KB crossing | §8.2, §12.2, A3.4 |
| `cg_attr` | lock, all 8 AxPROT values, QoS 0 / mid / 15, modifiable or not, per direction; exclusive × every source port × direction (`x_lock_src_dir`) | Appendix A, A7.2 |
| `cg_convert` | ports 2/3/4 × path at the manager (pass-through / merged), modifiable, full/narrow size, aligned/unaligned, partial strobes | §9, §12.2 |
| `cg_resp` | OKAY, EXOKAY, SLVERR, target DECERR, fabric DECERR × R/W; target errors from every manager; fabric DECERR by burst length (1, 2–16, 17–64, 65–256 beats) × R/W | §6, §8.4, §12.2 |
| `cg_id` | 16 IDs × 6 sources at the managers; same ID outstanding on a port; same ID from several ports at one manager | §10, §12.2 |
| `cg_conc` | outstanding at acceptance (wide ports 0, 1, 2–3, 4–7; 8 or more is checked by the scoreboard, `FAB_SB_BOUND`, D9; adapted ports 0 / more); out-of-order completion; W before AW; R interleaving; request wait and latency buckets | §8.3, §12.3 |
| `cg_mgr` | manager × direction × burst type; exclusive per manager | §6 |
| `cg_arb` | other ports' requests that reached the manager first: 0, 1–2, 3–5 (one round) per manager; 6–10 (near the bound) over all managers; illegal above 10; flows 3–5 contending on M1 | §11, §12.2 |
| `cg_reset` | reset with nothing / reads / writes / both outstanding | §12.3 |
| `cg_issue` | transactions outstanding at a manager when one more is issued (1, 2, 3, the limit 4) × manager and × direction; 5 or more is the FAB-BUG-005 symptom, ignored here (checked by `a_issue_limit`) | §8.3 |
| `cg_attr.cp_cache` | each of the 10 AXI4 AxCACHE memory types × R/W; the 6 reserved encodings are illegal | A4.4 Table A4-5 |
| `cg_shape_*.cp_wrap_align` | WRAP start aligned (illegal: unaligned) | A3.4.1 |
| `cg_wstrb` | per W beat, on every subordinate and manager port: WSTRB none / single byte / one contiguous partial run / sparse / full, relative to the beat's valid lanes; illegal: a strobe outside them | A3.4.3, §9 |
| `cg_wlanes` | each 4-byte lane group of every port (16 on 512-bit, 8 on 256-bit, 4 on 128-bit) written at least once, and per group its WSTRB shape within the valid lanes: none / partial / full (`x_group_shape`); its FCOV line counts `cg_wlanes.sample()` calls | §9 |
| `cg_resp_mix` | mapped reads: all OKAY / mixed / all error per burst × wide/adapted × manager; first error on the first, a middle or the last beat | §8.4, A3.4.4 |
| `cg_time` | per transaction: request gap (minimum 4 / 5–8 / ≥ 9; 1–3 ignored, D13; the smallest gap seen is reported as `min_gap=`); burst type (FIXED / INCR / WRAP) × data stall and × request wait; × R/W; largest beat gap; data and B stall; other direction outstanding × R/W; burst-type transition (prev × cur) × R/W; length class × request wait and × completion overhead | §8.3, §12.3 |
| `cg_id.cp_other_win` | same ID from one port outstanding at two managers × R/W | §10, A5.3 |
| `cg_mgr.cp_size/cp_len` | each manager × size and × length class (as issued by the fabric) | §6, §9 |

Cover properties: every `cover property` in `fab_port_sva.sv` on all 9 ports.

Each covergroup in `fab_coverage.svh` states its vacuity condition (which
samples it counts) in a `Vacuity:` comment. Coverage only counts; every
correctness check is in the scoreboard or the SVA.

## Tests (`make regress`, waivers on)

All tests pass only with exit code 0, "TEST PASSED", zero UVM errors (scoreboard,
monitor, SVA, end-of-test checks) and at least `min_txns` checked transactions.

| Test | Type | Spec | Priority, status | Stimulus | Extra pass criterion (min_txns) | Checkers | Coverage targets | Requirements |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `fab_smoke_test` | directed, **smoke** (first test to run after any change) | §6, §8.1, §12.2 | P1, regression | each port in turn, short INCR, one at a time, mapped only | 60 | SB data, response and link; monitor; all SVA | `cg_route` (mapped), `cg_attr` | 001, 003, 007 |
| `fab_routing_test` | directed-random | §6, §12.2 | P1, regression | each port in turn, all burst types, all windows, unmapped 20%, window-edge pages 30% | 300; first `fab_edge_line_seq`: port 0 writes and reads back the first and the last 64-byte line of every window (before any unmapped access, which stalls the port's channel under FAB-BUG-003) | SB link window and response; `a_aw_window`, `a_ar_window`; liveness SVA | `cg_route` incl. `x_edge`, `x_line` | 001, 002 |
| `fab_burst_test` | directed-random | §8.2, §9, A3.4 | P1, regression | each port in turn, all burst types, INCR up to 256 beats, all sizes | 300 | SB read data and write byte map; SB link shape and beat count; `a_w_beats`, `a_wstrb_lanes` | `cg_shape_*`, `cg_convert` | 003, 004, 008 |
| `fab_error_test` | directed-random | §6, §8.4, §12.3 | P1, regression | all ports; SLVERR pages at the top and DECERR pages at the bottom of every window; unmapped accesses; every target also answers 8% of beats with a random SLVERR/DECERR, so bursts mix OKAY and error beats | 300 | SB response per beat (pass-through, fabric DECERR); `a_b_after_w`; liveness SVA | `cg_resp`, `cg_resp_mix` | 001, 002, 006 |
| `fab_concurrency_test` | random stress | §8.3, §10, §11 | P1, regression | all six ports at once, IDs 0–3 on every port, up to 6 per batch, heavy back-pressure on both sides | 400 | SB data; monitor ID matching; `a_b_id`, `a_r_id`; starvation and grant-order bounds; `FAB_SB_BOUND` | `cg_id`, `cg_arb`, `cg_conc` | 004, 005, 010, 013 |
| `fab_same_id_test` | random stress | §8.3, §10, A5.3 | P2, regression | every port with 2 IDs picks the manager afresh per request, so one ID is outstanding at two managers; targets reorder (70%) with different B delays and R gaps | 400 | monitor (oldest same-ID match); SB data and response; `a_r_id`, `a_b_id` | `cg_id.cp_other_win` | 005, 010 |
| `fab_ordering_test` | random stress | §8.3, §10, A5.3 | P1, regression | all ports to one manager, two IDs per port, up to 16 outstanding; the target reorders (70%) and interleaves (50%) across IDs | 400 | monitor (same-ID order); SB data; `a_rlast`, `a_r_id` | `cg_conc.cp_ooo`, `cp_ilv`, `cg_id.cp_same_port` | 005, 010 |
| `fab_outstanding_test` | directed stress | §8.3 | P2, regression | all ports with 16 IDs and a slow target; then each port alone with its two ID threads on two managers, writes then reads only | 300 | `a_issue_limit`; `FAB_SB_BOUND` (D9); SB link (adapted-port limit) | `cg_conc.cp_outst_*` | 014 |
| `fab_exclusive_test` | directed-random | §2, §8.4, A7.2 | P2, regression | exclusive read/write pairs (A7.2.4 shapes), exclusive writes without a reservation, normal writes to reserved bytes | 300 | SB link (AxLOCK) and response; `a_exokay`, `a_r_exokay`; reference memory follows the target | `cg_attr.x_lock_dir`, `cg_resp` exokay | 006, 011, 012 |
| `fab_reset_test` | directed-random | §5.4, §12.3 | P1, regression | five resets (1 cycle, then 2–6) at random points of full traffic with a slow target; one while every manager has an AW and an AR waiting (targets not ready); one with reads only outstanding; one idle; then traffic on every port | 200; no orphaned response | `a_reset_quiet`; monitor (orphaned response); SB end-of-test; D12 count | `cg_reset` | 009 |
| `fab_perf_test` | performance | §7, §11, §12.5 | P3, regression | each port alone with back-to-back 4 KB INCR bursts (write then read throughput), then the six §7 flows at once; burst counts, ID pool and start skew are drawn from the seed | 200; throughput reported | `FAB_PERF_BOUND` (uncontended throughput in [85 %, 100 %], D11); starvation bound | `cg_arb.cp_flow345` | 013, 015 |
| `fab_fairness_test` | directed stress | §11, §12.2 | P2, regression | for each manager in turn: the other five ports keep it saturated with back-to-back 64-byte bursts (writes, then reads); a victim port issues single requests to it, one at a time. The victim rotates: port 5 at M0, port 1 at M1, port 3 (adapted) at M2 | 900; the victim never passed by more than S_COUNT − 1 = 5 requests of other ports (one round-robin round; `cfg.starve_max`), nor by any one port more than twice (`cfg.starve_port_max`) | starvation bound (`cfg.starve_max`) and grant order (`cfg.starve_port_max`) | `cg_arb` | 013 |
| `fab_ready_after_valid_test` | directed-random, robustness | §8.1, A3.2.1 | P1, regression | every agent raises its READYs (AWREADY/WREADY/ARREADY at the managers, BREADY/RREADY at the initiators) only in a cycle after the fabric's VALID was sampled high and not taken; all ports, all burst types, up to 4 outstanding | 300; a fabric VALID that waited for READY would never appear: liveness SVA and the sequences' completion timeout | liveness SVA (`a_r_live` and the other channels); sequence completion timeout; SB | stall counters, `cg_route` | 007 |
| `fab_random_test` | constrained random | all | P1, regression | three rounds: random port subsets, batch size, ID pool, W-before-AW, exclusive share, burst limits, READY/gap/B-delay/reorder/interleave settings, per-beat target errors 0–6% on half the targets (unmapped only in the last round) | 100 | all | all | all |
| `fab_recovery_test` | directed | §6, §12.3 | P1, regression (waived) and known-bug | per port: unmapped write and read, each followed by a mapped access on the same channel (FAB-BUG-003; in regression with the waiver) | all 2 × 6 cases accounted for (`FAB_RECOVERY recovered= stuck=`): a case passes if the mapped access completes, or, only with `+waive_FAB_BUG_003`, as a counted FAB-BUG-003 stall. On this RTL all 12 stall, so the regression lists the run as `WAIVED`, not `PASS`: it shows the defect's extent, not recovery; without the waiver it must fail (`make known-bug`) | `FAB_RECOVERY` accounting; liveness SVA | `cg_resp` fabric_decerr | 002 |
| `fab_decerr_test` | negative (known-bug reproduction, not in `make regress`) | §6, A3.3.1 | P1, known-bug (expected to fail) | ports 0, 1 and 5, unmapped and mapped single requests one at a time (FAB-BUG-001) | 30; must fail with `FAB-BUG-001` (`make known-bug`, waiver off) | SB response (FAB-BUG-001) | `cg_resp` fabric_decerr, `cp_decerr_len` (not merged: the run fails) | 002 |
| `fab_narrow_burst_test` | negative (known-bug reproduction, not in `make regress`) | §9 | P1, known-bug (expected to fail) | ports 2–4, narrow and full-size non-modifiable FIXED/WRAP bursts (§9: unaffected by the width adaptation) | 60; must fail with `FAB-BUG-002` (`make known-bug`, waiver off) | SB read data and write byte map (FAB-BUG-002) | the 9 FAB-BUG-002 bins of `cg_shape_128/256` (not merged: the run fails) | 003, 004 |
| `fab_r_interleave_test` | negative (known-bug reproduction, not in `make regress`) | §8.3, A5.3.5 | P1, known-bug (expected to fail) | ports 0 and 5 read from manager 0 at once; the target reorders and interleaves the R beats of the two IDs (A5.3.5; §8.3) | 16; must fail with "with no outstanding read" (FAB-BUG-004: a beat reaches the wrong port; `make known-bug`, waiver off) | monitor (R with no outstanding read); `a_r_id` (FAB-BUG-004) | `cg_conc.cp_ilv` interleaved across ports (not merged: the run fails) | 005, 010 |

Every sequence issues requests in batches without waiting for earlier ones (IDs from
a pool, so an ID can be outstanding several times), reads back each region after its
write completed (D2), and randomizes AxPROT, AxQOS and AxCACHE (non-modifiable for
WRAP/FIXED on ports 2/3/4, D1). Write strobes per beat: 55% all valid lanes, 5% none,
10% one lane, 15% one contiguous run, 15% a random subset (A3.4.3 allows any).

Method: constrained-random traffic with an address-based reference model checks
every transaction end to end, so directed tests are used only where a condition
needs a precise setup (recovery after DECERR, a reset with requests waiting, the
starvation victim, exclusive pairs, the known-bug reproductions). Assertions check
the per-cycle protocol rules that the transaction-level model cannot see.

Known-defect reproductions (`make known-bug`, the defect's waiver off): `fab_decerr_test`
(FAB-BUG-001), `fab_narrow_burst_test` (FAB-BUG-002), `fab_recovery_test` (FAB-BUG-003),
`fab_r_interleave_test` (FAB-BUG-004), `fab_outstanding_test` (FAB-BUG-005).

## Decisions

| # | Decision |
| --- | --- |
| D1 | §9 constraint: WRAP/FIXED on ports 2/3/4 are always issued non-modifiable (AxCACHE[1]=0), so the documented merging limitation is never stimulated. Defects in the non-modifiable path are reported (FAB-BUG-002). |
| D2 | A region is read only after its write's B has returned. The fabric gives no ordering between a write and a read of the same address. |
| D3 | Ports 3 (`..._M_IF_WR`) and 4 (`..._M_IF_RD`) have a "primary direction" in §5.1, but Appendix A gives every port the full signal set. Both directions are driven on every port. |
| D4 | Exclusive accesses: §2 leaves exclusive semantics to the targets. The responder implements an A7.2 monitor (one reservation per ID, set by an exclusive read, cleared by an overlapping write). The fabric is only required to forward AxLOCK and pass EXOKAY/OKAY back. |
| D5 | Waivers (regression only): `+waive_FAB_BUG_001` turns only the early-B check for DECERR writes into a counted warning. `+waive_FAB_BUG_002` limits FIXED/WRAP on ports 2/3/4 to shapes the defect does not affect (single-beat FIXED, WRAP of at least 64 bytes) and waives the data check only for the exact defect signature. `+waive_FAB_BUG_003` moves each port's unmapped accesses to the end of its stream and classifies a port stuck after a DECERR. `+waive_FAB_BUG_004` lets the target interleave R beats only among reads of the same source port. `+waive_FAB_BUG_005` turns only the issue-limit check into a counted warning. Every other check stays active. |
| D6 | Mid-transaction reset (§5.4, §12.3): every agent abandons its outstanding transactions; any response for one of them afterwards is an orphan and an error. Bytes of abandoned writes are undefined until written again. |
| D7 | Same ID to different managers: AXI4 requires responses with the same ID in issue order, but §8.3 says only that same-ID transactions to the same manager complete in order and that "different managers may complete out of order". Most sequences send each ID to one manager within a batch; `fab_same_id_test` sends one ID to several managers at once (`cg_id.cp_other_win`). The monitor matches each response to the oldest outstanding request with that ID (the AXI4 rule); the crossbar's ID threads keep that order, and no mismatch arose. Same ID from several ports at one manager is covered (`cg_id`). Open spec question for the MAS owner: whether §8.3 intends to relax the AXI4 same-ID ordering across managers; the AXI4 rule is kept (it is the stricter one, and the RTL meets it). |
| D8 | Burst merging on ports 2/3/4 (§9) is allowed, not required. The check accepts both forms, and `cg_convert` records which one the fabric used. |
| D9 | §8.3 depths are "crossbar defaults". With 2 ID threads per port and 4 issued per manager, a port can hold at most 8 transactions per direction, so 16 accepted is not reachable; coverage bins stop at 4–7 others outstanding, and 8 or more is a scoreboard error (`FAB_SB_BOUND`), so the bound is enforced rather than assumed. Open spec question: §8.3 does not say whether "crossbar defaults" are a requirement or only this build's settings; the bound follows the configured RTL parameters and is recorded here rather than assumed to be the specification. FAB-BUG-005 (a fifth transaction issued to a manager) breaks the bound, so while that symptom is waived an excess is counted (`bound_waived=`, a FAB-BUG-005 warning) instead of failing; it is an error with the waiver off or with `+fab_signoff`. The bound is provisional until the spec owner rules on §8.3: §8.3 also says a port accepts "up to 16" outstanding, which this configuration cannot reach; the observed depth is covered (`cg_conc.cp_outst_wide`, 0 to 7 others) and every excess is counted (`bound_waived=`, seen only with the FAB-BUG-005 symptom). If 16 is a requirement, the RTL's parameters (2 ID threads, 4 issued per manager) do not meet it and that is a spec deviation to report, not a testbench limit. The 4-per-manager limit is checked (`a_issue_limit`). |
| D10 | Starvation bound: §11 specifies round-robin arbitration per manager. A request from a port with nothing else outstanding in that direction must not be passed, from its VALID to its acceptance at the manager, by more than 2 × (6 − 1) = 10 requests of other ports (one round plus slack for requests already granted). The condition excludes waits caused by the port's own ID threads. Every request carries a random AxQOS (0–15) in every test, `fab_fairness_test` included, so the bound is checked with QoS values that differ between the victim and the other ports: §11 arbitration ignores AxQOS, and an arbiter that favoured high QoS would let the victim be passed beyond the bound. Grant order is checked per port: no one other port may pass the victim more than 4 times (2 in `fab_fairness_test`: one request already in the pipeline when the victim's VALID rose, one in the round), so a fixed-priority arbiter fails even when the total stays within the bound; the victim rotates over ports 5, 1 and 3, so no fixed port order passes by accident. The exact grant sequence of the RTL's arbiter is not modeled. The largest value seen on the correct RTL is 6. |
| D11 | Throughput (§12.5) is measured and reported (`FAB_PERF` lines). The MAS gives the ceiling (data width × clock) but no required efficiency, so only sanity bounds are checked (`FAB_PERF_BOUND`): an uncontended source (each port alone, and flow 6, the only source at M2) must reach at least 85 % of its port width and never exceed 100 %. 85 % is a testbench bound, below the measured 94–98 %, that catches a stall per beat or per burst; contended flows are reported only. |
| D12 | A manager request can be issued before its subordinate handshake: the address stage forwards a decoded request and raises AWREADY/ARREADY only after the manager (and the W path) took it (AXI lets a destination act on VALID before READY). A reset in that window leaves a manager request with no subordinate request. It is counted and logged (`orphan_dropped=`), not an error. Seen in `fab_reset_test` (1–3 per seed). |
| D13 | Request spacing: a subordinate port accepts at most one request per direction every 4 cycles (the address stage passes IDLE → DECODE → READY → IDLE). The MAS states no request rate; AXI allows back-to-back requests. This bound is implementation-derived (from `axi_crossbar_addr.v`, not the MAS). Because the MAS does not require it, it is not a check: `cg_time.cp_gap` ignores gaps of 1–3 cycles (a faster fabric would be correct), its first bin is the 4-cycle minimum, and the smallest gap seen is reported (`min_gap=` on the FCOV output), so a change in pacing is visible without failing a correct design. The other implementation-derived bins are the D9 bound (`cp_outst_wide`) and D12. |
| D15 | Illegal AXI stimulus is out of scope: AxSIZE wider than the port, the reserved AxBURST = 2'b11, an unaligned WRAP start, an INCR crossing 4 KB, and an exclusive access breaking A7.2.4. The MAS specifies no fabric response to them (§8.2 says only that requests are AXI4-legal), so there is nothing to check the DUT against. The environment never drives them: `a_aw_legal` / `a_ar_legal` and `a_aw_excl` / `a_ar_excl` on every subordinate port check the testbench's own requests, and the `cg_shape_*` illegal bins (reserved burst, oversize, unaligned WRAP) would flag one. |
| D16 | READY before VALID: AXI lets a destination raise READY before VALID, and most agents here do (random READY). A fabric whose VALID waited for READY would pass those tests. `fab_ready_after_valid_test` puts every agent in the opposite mode (READY only after VALID was seen), so such a dependency stalls the run. |
| D17 | Exclusive stimulus (A7.2.4): INCR or WRAP (WRAP when 2/4/8/16 beats and at least 64 bytes; shorter WRAPs on ports 2/3/4 are FAB-BUG-002 shapes), 1–128 bytes, aligned to the total; AxCACHE device, bufferable or not. Modifiable exclusives are not driven: §9 lets ports 2/3/4 upsize a modifiable burst, and a trial run showed the upsized exclusive at the manager breaking A7.2.4 (a 64-byte beat at an address not aligned to 64, `a_aw_excl`). Whether a modifiable exclusive may be upsized, or must pass unchanged, is not stated by the MAS; open question for the spec owner rather than a reported bug. |
| D14 | MAS §9 WRAP/FIXED characterization: the MAS says a modifiable WRAP/FIXED burst on an adapted port is mis-packed. Every such burst is issued non-modifiable (D1), so that limitation is never driven; the non-modifiable WRAP/FIXED shapes that still fail are FAB-BUG-002, driven by `fab_narrow_burst_test`. |

## Known gaps

- FIXED of more than one beat and WRAP spanning less than 64 bytes on ports 2/3/4
  (FAB-BUG-002 shapes; 9 bins of `cg_shape_128/256`) run only in the reproduction,
  which fails, so they are not in the merged regression coverage.
- With the FAB-BUG-004 waiver, target interleaving across source ports runs only in
  `fab_r_interleave_test`.
- The arbiter's exact grant sequence is not modeled; the starvation bound and the per-port grant bound are checked (D10).
- Two-state simulation: X and Z on the inputs are not checked. Uninitialized state is (`make xinit`,
  FAB-REQ-009): registers without a declared initial value, and every X the RTL assigns, start at a
  random value per seed, and `fab_smoke_test`, `fab_reset_test` and `fab_random_test` must pass on
  seeds 1, 7, 42, 1001 and 2002. The upstream RTL declares a power-up value for its control registers
  (e.g. `reg m_axi_avalid_reg = 1'b0`), so random power-up reaches only data registers; a missing
  reset of a control register shows after a mid-traffic reset instead. An RTL copy whose reset leaves
  the crossbar address stage's request valid alone must fail `fab_reset_test` (`a_w_beats`).
- A response with an ID the subordinate port never issued is caught by the monitor
  and SVA. A corrupted response that matches another outstanding read of the same
  port and ID is caught only through the data/response checks.
