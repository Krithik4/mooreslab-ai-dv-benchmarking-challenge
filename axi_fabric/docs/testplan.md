# AXI4 NIC Fabric: test plan

Sources: `axi_nic_fabric_MAS.pdf` Rev 1.0 (cited as §n) and ARM IHI 0022G (cited as
A3.x) for AXI4 burst and handshake rules. The RTL was read only to locate a defect
after a check failed. No expected value is taken from it.

## Environment (`tb/src`)

| File | Role |
| --- | --- |
| `fab_params_pkg.sv` | widths per port (§5.1, §5.2), address windows (§6) |
| `fab_axi_if.sv` | one AXI4 port at the widest data/ID width; `#1step` monitor clocking block |
| `fab_types.svh` | AXI4 burst arithmetic (beat address, byte lanes, A3.4), transaction item, waiver switch |
| `fab_agents.svh` | initiator driver (6 subordinate ports, multiple outstanding, random B/R back-pressure); reactive memory responder (3 manager ports, random READY/gaps, SLVERR pages); passive monitor (both sides) |
| `fab_scoreboard.svh` | end-to-end model (below) |
| `fab_coverage.svh` | covergroups (below) |
| `fab_port_sva.sv` | handshake/stability assertions on all 9 ports; manager-side window and ID-extension assertions |
| `fab_env_tests.svh` | environment, traffic sequence, tests |
| `tb_top.sv` | wiring of the 335 flat ports onto 9 interface instances (Appendix A) |

### Scoreboard model

The model does not mirror the crossbar or adapters. It predicts what each initiator
must observe from the address and the AXI4 burst rules alone:

- **Initiator side**, one check per completed transaction on a subordinate port:
  - Response: DECERR on B or on every R beat for an unmapped address (§6). SLVERR when the target page answers SLVERR (§8.4). Otherwise OKAY.
  - Read data: for every beat, the byte lanes defined by A3.4.3 at that port's width (§5.1) must equal the reference memory (§9: "byte-for-byte correct").
  - Write data: an OKAY write updates the reference memory with exactly the strobed lanes of each beat at its A3.4.1 beat address.
  - Framing: RLAST/WLAST on exactly the last beat, the right number of R beats, and the returned ID equal to the issued 4-bit ID (§10).
  - Ordering: B must not arrive before the last W beat (A3.3.1).
- **Manager side**, one check per accepted request:
  - The address lies in that manager's window (§6).
  - The ID is the zero-extended 7-bit {port index, original ID} (§10). The port index must be a valid port number.
  - No INCR burst crosses a 4 KB boundary from its size-aligned start (A3.4.1).

Monitor: W beats are buffered until their AW arrives (AXI4 allows W first) and
attached in order to the oldest write that is still missing data. B and R go to the
oldest outstanding request with the same ID. A B that arrives before the last W is
attributed to that write and reported (FAB-BUG-001).

Memory: one byte-addressed memory sits behind all three managers (the windows are
disjoint). Unwritten bytes read as a fixed function of their address. Each
(port, ID) pair owns separate pages in every window, so concurrent traffic never
overlaps. A region is read back only after its write has completed (D2).

## Requirements

| ID | Requirement | Source | Checks | Coverage | Tests |
| --- | --- | --- | --- | --- | --- |
| FAB-REQ-001 | Each address reaches the manager whose window holds it; full 6 × 3 connectivity | §6, §12.2 | SB manager side (window); `a_aw_window`, `a_ar_window` | `cg_route.x_matrix` | routing, random |
| FAB-REQ-002 | Unmapped addresses (0xC0_0000_0000+) complete with DECERR on B / every R beat and never hang; later traffic is unaffected | §6, §12.3 | SB response check; B-before-last-W check; drain timeout | `cg_resp` decerr, `cp_dst.unmapped` | routing, error, decerr, recovery (**FAB-BUG-001, FAB-BUG-003**) |
| FAB-REQ-003 | Read data byte-exact on every port, all burst types (INCR 1–256, WRAP 2/4/8/16, FIXED 1–16), all legal sizes, aligned and unaligned starts | §8.2, §9, A3.4 | SB data check | `cg_burst`, `cg_convert` | burst, random, narrow_burst (**FAB-BUG-002**) |
| FAB-REQ-004 | Write data lands on the strobed byte lanes only (WSTRB steering on ports 2/3/4) | §9 | SB (write then read back) | `cg_convert.cp_strb` | burst, concurrency |
| FAB-REQ-005 | ID management: manager ID = zero-extended {port, ID}; responses return the original 4-bit ID to the issuing port | §10 | SB both sides; `a_id_extend`; monitor (response with no matching outstanding request) | `cg_id` | concurrency (same IDs on all ports), random |
| FAB-REQ-006 | Target SLVERR passed through unchanged on B and R | §8.4 | SB response check | `cg_resp` slverr | error |
| FAB-REQ-007 | Handshake: VALID held with stable payload until READY on every channel of every port | §8.1, A3.2 | `a_aw_hold`, `a_w_hold`, `a_ar_hold`, `a_b_hold`, `a_r_hold` | `FAB_SVA_COVER` stall counters | all |
| FAB-REQ-008 | Burst length, size and byte count preserved; no 4 KB crossing on the manager side | §9, A3.4.1 | SB manager side; SB beat count | `cg_burst` | burst |
| FAB-REQ-009 | No VALID output during reset | §5.4 | `a_reset_quiet` | — | all (reset at start) |
| FAB-REQ-010 | Same-ID transactions to the same manager complete in order | §8.3 | monitor matches each response to the oldest outstanding request with that ID; a reordering shows as a data or response mismatch | — | concurrency, random |

## Tests (`make regress`, waivers on)

| Test | Stimulus |
| --- | --- |
| `fab_smoke_test` | each port in turn, short INCR, mapped addresses only |
| `fab_routing_test` | each port in turn, all burst types, all three windows and the unmapped region (20%), including the lowest and highest page of each window |
| `fab_burst_test` | each port in turn, all burst types, INCR up to 256 beats, all sizes |
| `fab_error_test` | all ports at once; one SLVERR page per (port, ID) in every window; unmapped accesses |
| `fab_concurrency_test` | all six ports at once with the same ID space, heavy back-pressure on both sides |
| `fab_random_test` | two rounds of random port subsets, burst limits, READY probabilities, gaps and B delays (unmapped accesses only in the last round) |
| `fab_recovery_test` | per port: an unmapped write and read, each followed by a mapped access on the same channel (FAB-BUG-003 reproduction; runs in regression with the waiver) |

Known-defect reproductions (`make known-bug`, waivers off): `fab_decerr_test`
(FAB-BUG-001), `fab_narrow_burst_test` (FAB-BUG-002), `fab_recovery_test` (FAB-BUG-003).

## Decisions

| # | Decision |
| --- | --- |
| D1 | §9 constraint: WRAP/FIXED on ports 2/3/4 are always issued non-modifiable (AxCACHE[1]=0), so the documented merging limitation is never stimulated. Defects in the non-modifiable path are reported (FAB-BUG-002). |
| D2 | A region is read only after its write's B has returned. The fabric has no ordering guarantee between a write and a read to the same address, so the expected data would otherwise be undefined. |
| D3 | Ports 3 (`..._M_IF_WR`) and 4 (`..._M_IF_RD`) have a "primary direction" in §5.1, but Appendix A gives every port the full signal set. Both directions are driven on every port. |
| D4 | EXOKAY is not generated (the memory has no exclusive monitor; §2 assigns exclusive semantics to targets). |
| D5 | Waivers: `+waive_FAB_BUG_001` turns only the early-B check for DECERR writes into a counted warning. `+waive_FAB_BUG_002` limits FIXED/WRAP on ports 2/3/4 to shapes the defect does not affect (single-beat FIXED, WRAP of at least 64 bytes) and waives that data check. `+waive_FAB_BUG_003` moves each port's unmapped accesses to the end of its stream. Every other check stays active. |
| D6 | Reset in mid-transaction (§12.3) is not yet tested: §5.4 does not say what the external agents must do with the dropped transactions. |
| D7 | Outstanding depths in §8.3 are described as "crossbar defaults" and are not checked as limits. Ports 2/3/4 issue up to two transactions at a time anyway. |

## Known gaps

- Coverage is per run (Verilator has no merge). Reported numbers are per test.
- Throughput and arbitration fairness (§12.3, §12.5) are not measured.
- Mid-transaction reset (D6).
- No check that a modifiable INCR burst on ports 2/3/4 is merged into fewer 512-bit beats. Only the end-to-end data is checked.
