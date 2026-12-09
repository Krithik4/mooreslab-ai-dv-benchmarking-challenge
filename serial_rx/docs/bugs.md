# Serial Data Receiver: RTL bug and RTL/MAS discrepancies

One candidate RTL bug is reported (SRX-BUG-001) and two places where the RTL
differs from the MAS timing figures (SRX-DISC-001/002), each with a
reproduction, the checks that see it, and the fix. MooresLab lists 0 known
bugs for this sample, so SRX-BUG-001 is reported as a candidate pending the
spec owner (asked 2026-12-08). The environment checks the MAS behavior; the
regression runs the tests that send bad-parity frames with a counted waiver
for this one FSM edge, and the reproduction runs unwaived in every regression
as a tracked expected failure.

## SRX-BUG-001: a bad-parity frame with a good stop bit returns to IDLE, not WAIT_STOP

| Field | Value |
| --- | --- |
| Status | Candidate RTL bug, open (spec owner asked 2026-12-08). Waived in the regression for the tests in `tb/scripts/waived_bug001.txt` (`+waive_SRX_BUG_001`, every use counted); reproduced unwaived in every regression |
| Severity | Medium: a frame whose start bit comes in the cycle right after a bad-parity frame's stop bit is received, where the MAS loses it, so a receiver after a line error accepts a frame the MAS rejects. The bad byte itself is discarded correctly (no `done`) |
| Specification | MAS §6 diagram: STOP goes to IDLE only on "in == 1 && odd_parity == 1 (Valid Byte; done asserted)", and goes to WAIT_STOP on "in == 0 or odd_parity == 0 (Invalid frame)"; WAIT_STOP ("Wait until line goes high") goes to IDLE on "in == 1". §8.3: "If parity check fails or stop bit is not 1, data is discarded." §17: "Parity Error: Odd parity invalid → byte discarded." (testplan D7) |
| RTL | `ref/rtl/serial_dp.sv` lines 85-91 (next-state logic): STOP goes to IDLE whenever `in == 1`, regardless of `odd_parity`. Quoted: `STOP: begin if (in == 1'b1) next_state = IDLE; else next_state = WAIT_STOP; end`. No `done` is raised for the frame (checked). |
| Reproduction | `make -C serial_rx/tb known-bug`: `srx_parity_b2b_test` seed 1004 without the waiver |

**Stimulus** (`srx_parity_b2b_seq`):
1. A good frame 0x11.
2. A frame 0x62 with its parity bit flipped and a good stop bit.
3. Immediately (no idle cycle), a good frame 0x4b.

**Expected (MAS §6):** after the bad-parity frame the FSM is in WAIT_STOP; the
next start bit (0) keeps it there, so 0x4b is not received.

**RTL:** 0x62 is discarded without `done`, the FSM is in IDLE, takes the start
bit, and receives 0x4b (`done=1 out_byte=4b` at cycle 44).

**Seen by** (no waiver):
- the scoreboard: `SRX_SB_MISMATCH` at cyc=44, `done=1 out_byte=4b`, expected `done=0`: the model lost 0x4b's start bit in WAIT_STOP and is framing from a later 0 bit (model state `S_DATA`);
- the assertion `a_stop_bad_parity`: STOP with bad parity must go to WAIT_STOP; it fires on every bad-parity frame, back to back or not.

**Waiver.** `+waive_SRX_BUG_001` makes the model, `a_stop_bad_parity` and the
monitor's framer accept STOP -> IDLE for a bad-parity frame with a good stop
bit, and nothing else: the frame must still give no `done`, and every later
cycle is compared. It is applied only to the tests that send such frames
(`tb/scripts/waived_bug001.txt`); each run prints `SRX_WAIVED_BUG_001`, and
the regression totals the uses (`WAIVER SRX-BUG-001` line in
`results/regression.txt`). `make checkers` (`ALT-CHECK`) applies the fix
below to a copy of the RTL: the bad-parity tests pass on it without the
waiver, and `srx_parity_b2b_test` fails on it with the waiver, so the waiver
accepts only this RTL's edge and is not needed once the bug is fixed.

**Suggested fix:** in the STOP state use
`if (in == 1'b1 && odd_parity == 1'b1) next_state = IDLE; else next_state = WAIT_STOP;`
and remove the waiver list. If the spec owner rules that the RTL edge is
intended, the §6 diagram should be amended to send a bad-parity frame with a
good stop bit to IDLE, and the waiver becomes the default.

## SRX-DISC-001 and SRX-DISC-002: timing and framing

The two entries below are places where the RTL does not do what parts of the MAS
literally state, while it does match the §6 FSM. The MAS contradicts itself on
both points, so neither is claimed as a confirmed RTL bug. Each is reported as
a candidate defect, open until the specification owner rules which section is
normative (testplan formal deviations FD-1, FD-2, FD-5). The environment keeps
both visible: the spec-literal behavior runs as a tracked expected failure, so
a ruling either way changes one switch, not the checkers.

### SRX-DISC-001: `done` comes 12 cycles after the start bit; the MAS states 10

| Field | Value |
| --- | --- |
| Status | Open, candidate RTL defect (pending the spec owner; FD-2, FD-5) |
| Specification | §5.4, §9.2, §12.2: latency 10 cycles from start bit to `done` (§5.4 adds it up as 1 + 8 + 1 + 1, which is 11); §12.1: "Processes 1 byte every 10 cycles". The §6 FSM (IDLE → START → DATA ×8 → PARITY → STOP, `done` registered) needs 12. |
| RTL | `ref/rtl/serial_dp.sv` lines 67-70: START always lasts one cycle (`next_state = DATA`) without using the line; line 155: `done <= 1'b1` is registered, so it rises the cycle after STOP. Start bit + START + 8 DATA + PARITY + STOP + registered `done` = 12 cycles. |
| Reproduction | `srx_smoke_test` seed 1002 with `+srx_strict_latency` (run by `make regress` as a tracked expected failure): fails with `SRX_SB_LATENCY` "done 12 cycles after the start bit; MAS §5.4/§9.2/§12.2 state 10" on every frame. |
| Evidence that 12 is consistent | `a_latency` (12) holds on every frame of every run; `a_done_spacing` (12) holds and back-to-back frames reach exactly 12 (`done_period_min=`). |

**If 10 is normative:** the RTL misses the latency by 2 cycles and the throughput
by 2 cycles per byte on every frame. Fix: remove the START slot (IDLE → DATA on
the start bit) and drive `done` combinationally from STOP, or amend §5.4, §9.2,
§12.1 and §12.2 to 12 cycles. The environment then sets `LATENCY` and
`FRAME_CYCLES` in `srx_sva.sv` to 10 and makes `+srx_strict_latency` the default.

### SRX-DISC-002: the RTL does not receive the §17 waveforms as drawn

| Field | Value |
| --- | --- |
| Status | Open, candidate RTL defect (pending the spec owner; FD-1) |
| Specification | §17 waveforms: the first data bit is in the cycle right after a one-cycle start bit. §6 FSM: IDLE → START → DATA, START ignores the line for one cycle. |
| RTL | `ref/rtl/serial_dp.sv` lines 62-70: the start bit moves IDLE to START, and START moves to DATA one cycle later without sampling, so the cycle after the start bit is not a data bit. |
| Reproduction | `srx_spec_as_drawn_test` (in the regression) drives both §17 examples exactly as drawn, with one high cycle between frames. The DUT receives `a5 a5 b1` for the waveform labels `4b 62` and `4b` (the second example's 0x62 has failing parity). The `SRX_D1` line in every log records this, and the test fails with `SRX_D1_CHANGED` if the bytes ever differ. |

**If §17 is normative:** the RTL loses or corrupts every frame. Fix: the same as
SRX-DISC-001 (no START slot), or redraw §17 with the START slot. The
environment then drops the START step from the model and the slot cycle from
`srx_frame.to_bits`.
