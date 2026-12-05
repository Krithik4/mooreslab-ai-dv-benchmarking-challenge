# AXI4 NIC Fabric: bug reports

All three are reproduced locally with `make -C axi_fabric/tb known-bug` (seed 1).
They are not yet confirmed by MooresLab; the site lists 4 known bugs for this sample.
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

## Checked and not reported

- The MAS (§9) states that a modifiable full-size WRAP/FIXED burst on an adapted port is mis-packed, an inherited limitation. Stimulus follows the stated constraint (testplan D1).
