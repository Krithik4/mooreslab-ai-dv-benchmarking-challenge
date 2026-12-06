# AXI4 NIC Fabric: bug reports

All five are reproduced locally with `make -C axi_fabric/tb known-bug` (seed 1).
FAB-BUG-001..003 were found in the first iteration, FAB-BUG-004 and FAB-BUG-005
in the second (target-side read interleaving and the manager issue-limit check
were added then). The site lists 7 known bugs for this sample; the first
scorecard (2026-12-05) matched FAB-BUG-001..003 to known bugs. FAB-BUG-004 and
FAB-BUG-005 are not yet reviewed.
RTL line numbers refer to the supplied files in `../ref/rtl/`.

## FAB-BUG-001: a write to an unmapped address gets its DECERR B response before the last W beat

| Field | Value |
| --- | --- |
| Specification | MAS §6: unmapped accesses are "completed by the fabric's internal decode-error responder with DECERR on BRESP". AXI4 (IHI 0022G A3.3.1, write response dependency): the B response follows the last write data transfer (WLAST). |
| RTL | `axi_crossbar_wr.v` lines 344–372: the decode-error responder raises `decerr_m_axi_bvalid` as soon as the decoder's response command is valid (`m_rc_valid && m_rc_ready`, line 358). The W beats are still being dropped (`w_drop_reg`, lines 311–341), and the B does not wait for them. |
| Test | `fab_decerr_test` (multi-beat INCR writes to 0xC0_0000_0000 and up from ports 0, 1, 5), without `+waive_FAB_BUG_001` |
| Actual | Port 0, AWID 0xE, AWADDR 0xC00E00356E, 5 beats: `B(id=e resp=3)` is handshaken on the cycle of the 3rd W beat; W beats 4 and 5 follow. Scoreboard: `DECERR B response after 3 of 5 W beats (must follow the last W, A3.3.1) (FAB-BUG-001)`. |
| Fix | Raise the decode-error B only after the dropped burst's WLAST handshake. |

## FAB-BUG-002: FIXED and short WRAP bursts on the width-adapted ports (2, 3, 4) move data on the wrong byte lanes

| Field | Value |
| --- | --- |
| Specification | MAS §9: the adapter "places each narrow beat on the correct byte lanes of the 512-bit fabric and steers WSTRB by the low address bits, so data is byte-for-byte correct". Non-modifiable bursts pass through un-merged, and "Non-modifiable WRAP/FIXED and all INCR traffic are unaffected". §8.2: FIXED and WRAP are supported. AXI4 A3.4.1: every beat of a FIXED burst uses the same address; a WRAP burst wraps at (beats × size). |
| RTL | Pass-through path of the adapters: `axi_adapter_rd.v` line 375 and `axi_adapter_wr.v` line 423, `addr_next = addr_reg + (1 << burst_size_reg)`. The lane-select address always advances as for INCR and ignores AxBURST. The 512-bit lane segment is chosen from it (`axi_adapter_rd.v` STATE_DATA, `axi_adapter_wr.v` line 419). |
| Test | `fab_narrow_burst_test` (non-modifiable FIXED and WRAP, all legal sizes, on ports 2, 3, 4), without `+waive_FAB_BUG_002` |
| Actual | Port 2 (128 b), FIXED, ARADDR 0x020C000E11, size 1 B, 16 beats: the manager side returns the same 64-byte line on all 16 beats. The port-2 data comes from segment 1 (the correct one) on beats 0–14. On beat 15 it comes from segment 2 (the advanced address 0x...E20). Scoreboard: `adapted-port FIXED/WRAP data: beat 15 lane 1 (addr 020c000e11) = 8a, expected ba`. Writes are affected the same way, so later reads also see misplaced data, e.g. `beat 0 lane 0 (addr 4307004480) = c8, expected 4f` (port 3, FIXED). WRAP bursts are affected when they span less than 64 bytes (the wrap boundary is inside one fabric beat). WRAP bursts of 64 bytes or more and single-beat FIXED bursts pass. |
| Fix | In the pass-through states, step the lane-select address per AxBURST: hold it for FIXED, wrap it at (len+1) << size for WRAP. |

## FAB-BUG-003: after one unmapped access, the port accepts no further request on that channel

| Field | Value |
| --- | --- |
| Specification | MAS §6: DECERR completion means "an errant access never hangs". §12.3: "Unmapped-address access mixed into a legal stream -- confirm only that transaction gets DECERR". |
| RTL | `axi_crossbar_addr.v`: the decode-error branch (line 363) admits the transaction without `trans_start`, so `trans_count_reg` is not incremented. Its DECERR response is still reported as a completion (`trans_complete = s_cpl_valid`, line 385; `s_cpl_valid` is every B handshake, `axi_crossbar_wr.v` line 417, and every RLAST handshake, `axi_crossbar_rd.v` line 369). `trans_count_reg` is decremented from 0 (line 407) and wraps to its maximum, so `trans_limit` (line 265) stays set. |
| Test | `fab_recovery_test` (every port: unmapped single-beat write, then a mapped write; unmapped read, then a mapped read), without `+waive_FAB_BUG_003` |
| Actual | All 12 cases fail: `port 0: mapped write not completed within 2000 cycles after a DECERR write (FAB-BUG-003)`, and the same for reads and for ports 1–5. Waveform (port 0 write decoder): `s_cpl_valid` pulses at 385 ns for the DECERR write; `trans_count_reg` goes from 0 to 0x1F and `trans_limit` stays 1. The next AW (ID 0xD to M1, 575 ns) is never accepted. |
| Fix | Count decode-error transactions in `trans_count_reg` (assert `trans_start` in the decode-error branch), or exclude decode-error responses from `s_cpl_valid`. |

## FAB-BUG-004: read data interleaved by a target is also delivered to another subordinate port

| Field | Value |
| --- | --- |
| Specification | AXI4 (IHI 0022G A5.3.5 / A6): a target may interleave read data of transactions with different IDs. MAS §8.3: transactions with different IDs or to different managers may complete out of order; "responses carry the originating ID so an initiator re-associates them". §10: the fabric "uses the low 7 bits to route the response back to the originating subordinate port". |
| RTL | `axi_crossbar_rd.v` line 354, read response mux of subordinate port m: `m_axi_rvalid_mux = ({decerr_m_axi_rvalid_reg, int_m_axi_rvalid} >> r_grant_encoded) & r_grant_valid`. `int_m_axi_rvalid[n]` is manager n's RVALID whatever the beat's destination. The per-destination valid, `int_axi_rvalid[n*S_COUNT+m]` (line 501, decoded from RID), is used for the request (line 361) but not for the output. Port m's grant on manager n is held until RLAST (`ARB_BLOCK`), so while it is held every beat manager n presents, including beats routed to another port, also appears on port m. |
| Test | `fab_r_interleave_test` (ports 0 and 5 read from manager 0 at once; the target interleaves R beats of different IDs on every beat), without `+waive_FAB_BUG_004` |
| Actual | Manager 0 returns R beats of manager ID 0x53 (port 5, ID 3) and 0x01 (port 0, ID 1) interleaved. At 215 ns port 0 receives an R beat with RID 3, although its only ID-3 read completed at 155 ns: it is port 5's beat. Monitor: `S[0]: R id=3 with no outstanding read`; SVA: `S[0] a_r_id: R beat id=3 with no outstanding read of that ID`. In `fab_error_test` the same defect delivers a DECERR burst of port 2 (manager ID 0x22) to port 5 as five beats of RID 2, and ends port 5's own burst with RLAST on the wrong beat. Without target interleaving (`+fab_interleave_pct=0`) all tests pass. |
| Fix | Select the per-destination valid in the mux: `m_axi_rvalid_mux = ({decerr_m_axi_rvalid_reg, int_axi_rvalid[...+m]} >> r_grant_encoded) & r_grant_valid` (manager n's bit for port m, as in the request at line 361). |

## FAB-BUG-005: a manager port can have five reads or five writes outstanding (MAS: four)

| Field | Value |
| --- | --- |
| Specification | MAS §8.3: "crossbar defaults are 2 ID threads, up to 16 accepted per subordinate port, and 4 issued per manager". |
| RTL | `axi_crossbar_wr.v` (manager interface n): the issue limit only masks new requests (`a_request`, line 555: `!trans_limit`; `trans_limit`, line 495). The arbiter (`ARB_BLOCK_ACK`) registers its next grant on the cycle the previous AW is acknowledged, when `trans_count_reg` still holds the old value. The granted AW is then accepted on the next cycle (`trans_start`, line 559, does not check `trans_limit`), with the count already at 4. The read path has the same structure (`axi_crossbar_rd.v` lines 436, 492, 496) and the same effect. |
| Test | `fab_outstanding_test` (all ports, 16 IDs, slow target B), without `+waive_FAB_BUG_005` |
| Actual | Manager 2: AWs with IDs 0x2E, 0x39, 0x45 and 0x5C are accepted at 6765–6915 ns while ID 0x19 (accepted at 6485 ns) has no B yet: 5 writes outstanding. Internally, at 6905 ns `trans_count_reg = 4`, `trans_limit = 1` and `trans_start = 1`, and the count becomes 5. SVA: `M[2] a_issue_limit: AW accepted with 4 writes already outstanding (limit 4, MAS §8.3) (FAB-BUG-005)`. Reads: in `fab_ordering_test` seed 1, 25 ARs are accepted at a manager with 4 reads already outstanding; the first is at M[1], 2985 ns, in `fab_concurrency_test` seed 1 (`M[1] a_issue_limit: AR accepted with 4 reads already outstanding`). Over the regression (39 runs, waiver on) the issue limit is exceeded in 18 runs (`waived005` counters in `results/runs.txt`), on both the read and the write path. Data and responses stay correct. A target sized for four outstanding transactions would see five. |
| Fix | Block the handshake as well as the request: include `!trans_limit` in the AW valid toward the manager (`s_axi_awvalid_mux`), or count the grant, not the handshake, against the limit. |

## Checked and not reported

- The MAS (§9) states that a modifiable full-size WRAP/FIXED burst on an adapted port is mis-packed, an inherited limitation. Stimulus follows the stated constraint (testplan D1).
- Outstanding depth per subordinate port peaks at 8 (2 ID threads x 4 issued per manager), not 16: `S_ACCEPT` = 16 is not reachable with 2 threads and `M_ISSUE` = 4. This follows from the stated defaults (testplan D9).
- Ports 2/3/4 have at most one write and one read outstanding at the managers (§8.3); checked on every request, no violation.
