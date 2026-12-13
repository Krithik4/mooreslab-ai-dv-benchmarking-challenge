# Serial Data Receiver: RTL/MAS discrepancies

No confirmed RTL bug is claimed for this sample (MooresLab lists 0 known bugs).
Three places where the RTL differs from the MAS are reported below, each with a
reproduction, the checks that see it, and the fix if the MAS is normative.
The checks stay strict: each one fails without its waiver or switch, and runs
in every regression as a tracked expected failure.

## SRX-BUG-001: a bad-parity frame returns to IDLE instead of WAIT_STOP, so the next back-to-back frame is accepted

| Field | Value |
| --- | --- |
| Status | Open discrepancy with the MAS §6 diagram, reproduced locally. Not claimed as a confirmed RTL bug: MooresLab lists 0 known bugs for this sample, so the RTL behavior may be intended. The ID is kept because the waiver and log tags use it (`+waive_SRX_BUG_001`, `SRX_WAIVED_BUG_001`). |
| Severity | Low: the RTL recovers faster than specified, but its behavior differs from the specified FSM |
| Specification | MAS §6 FSM diagram: STOP goes to IDLE only on "in == 1 && odd_parity == 1 (Valid Byte; done asserted)", and goes to WAIT_STOP on "in == 0 or odd_parity == 0 (Invalid frame)". WAIT_STOP goes to IDLE only when in == 1. |
| RTL | `ref/rtl/serial_dp.sv` lines 85-91 (next-state logic): STOP goes to IDLE whenever `in == 1`, regardless of `odd_parity`. Quoted: `STOP: begin if (in == 1'b1) next_state = IDLE; else next_state = WAIT_STOP; end` |
| Reproduction | `make -C serial_rx/tb known-bug`, which runs `srx_parity_b2b_test`, seed 1, without the waiver |

**Stimulus** (`srx_parity_b2b_seq`):
1. A good frame 0x11.
2. A frame 0x62 with its parity bit flipped and a good stop bit.
3. Immediately (no idle cycle), a good frame 0x4b.

**Expected** (MAS §6):
- After the bad-parity frame, the FSM is in WAIT_STOP.
- The next start bit (0) keeps it in WAIT_STOP, so frame 0x4b is not received as a frame.

**Actual**: the RTL goes straight to IDLE, detects the start bit, and receives 0x4b (`done=1, out_byte=4b` at cycle 44).

**Detected by:**
- the scoreboard:
  `[SRX_SB_MISMATCH] cyc=44 reset=0 in=1 done=1 out_byte=4b | expected done=0 out_byte=11 (model state S_DATA)`;
- the assertion `a_stop_bad_parity` (`srx_stop_sva.sv`), which requires STOP with bad parity to go to WAIT_STOP;
- the state scoreboard, at the transition itself (cycle 32, 12 cycles before the pin scoreboard):
  `[SRX_SSB_MISMATCH] cyc=32 state=0 odd_parity=0 | expected state 5 (S_WAIT_STOP) after a bad-parity frame (SRX-BUG-001)`.

The assertion fires on every bad-parity frame, even when the frames are not back to back. The scoreboard fires only when the next frame starts in the cycle after the bad-parity stop bit, which is when the behaviors differ on the outputs.

**Waiver used by the regression** (`+waive_SRX_BUG_001`; testplan D7): the waiver covers only this signature, every use is counted, and it retires itself.
- The reference model is pure specification: after a bad-parity stop bit it sets `bad_parity_stop` and goes to WAIT_STOP.
- The scoreboard handles the exception at the compare. In the cycle after such a stop bit, if the line is 0, it starts a second model that takes the RTL path (IDLE, so this bit is a start bit) and checks the outputs against both. It counts a waived use (`SRX_WAIVED_BUG_001`, `waived_bug001=`) only when the outputs match the RTL path and not MAS §6; the DUT must then match that path on every cycle until the MAS §6 model, which is never overwritten, starts the same frame. If they match MAS §6, the use is counted as `bug001_spec=` and nothing is waived. If they match neither, the result is `SRX_SB_MISMATCH`.
- `a_stop_bad_parity` turns into a counted `SRX_WAIVED_BUG_001` warning only for the exact signature: state IDLE with `done` low. Any other wrong outcome is still an error. The count is printed in the `SRX_SVA_COVER [srx_stop_sva]` line as `sva_waived_bug001=`; on this RTL it equals `bad_parity=` (every bad-parity frame with a good stop bit takes the defective transition), while the scoreboard's `waived_bug001=` counts only the frames where the outputs differ (at most `bug001_windows=`, checked).
- The state scoreboard decides from the DUT state itself, so it has no undecided window: at the signature (the model just rejected a bad-parity frame with a good stop bit) a DUT in IDLE is a counted waived use (`waived_bug001=` in its `SRX_SSB` line), after which it follows an RTL-path copy of the model until both models are in the same state; a DUT in WAIT_STOP is counted as `bug001_spec=`. Any other state is `SRX_SSB_MISMATCH`.
- The coverage framer follows MAS §6 only and stops sampling until the two paths agree (testplan D8).

**Fix check** (`make checkers`, `scripts/mutate.py`): the suggested fix below is applied to a copy of the RTL. Then:
- `srx_invalid_b2b_test` and `srx_random_test` pass with the waiver on, with `waived_bug001=0` and `bug001_spec` above 0;
- `srx_parity_b2b_test` passes without the waiver.

This shows that the fix is correct, and that the waiver cannot hide a DUT that follows the spec.

`make known-bug` runs the reproduction without the waiver and expects `SRX_SB_MISMATCH`. The regression also runs `srx_parity_b2b_test` without the waiver as a tracked expected failure.

**If §6 is normative, suggested fix:** in the STOP state use `if (in == 1'b1 && odd_parity == 1'b1) next_state = IDLE; else next_state = WAIT_STOP;`, or amend the MAS diagram if the RTL behavior is intended.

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
`FRAME_CYCLES` in `srx_timing_sva.sv` (and `LATENCY` in `srx_reset_sva.sv`) to 10 and makes `+srx_strict_latency` the default.

### SRX-DISC-002: the RTL does not receive the §17 waveforms as drawn

| Field | Value |
| --- | --- |
| Status | Open, candidate RTL defect (pending the spec owner; FD-1) |
| Specification | §17 waveforms: the first data bit is in the cycle right after a one-cycle start bit. §6 FSM: IDLE → START → DATA, START ignores the line for one cycle. |
| RTL | `ref/rtl/serial_dp.sv` lines 62-70: the start bit moves IDLE to START, and START moves to DATA one cycle later without sampling, so the cycle after the start bit is not a data bit. |
| Reproduction | `srx_spec_as_drawn_test` (in the regression) drives both §17 examples exactly as drawn, with one high cycle between the two frames of an example and 6 idle cycles between the examples (`srx_spec_as_drawn_seq`). The DUT receives `a5 a5 b1` for the waveform labels `4b 62` and `4b` (the second example's 0x62 has failing parity). The `SRX_D1` line in every log records this, and the test fails with `SRX_D1_CHANGED` if the bytes ever differ. |

**If §17 is normative:** the RTL loses or corrupts every frame. Fix: the same as
SRX-DISC-001 (no START slot), or redraw §17 with the START slot. The
environment then drops the START step from the model and the slot cycle from
`srx_frame.to_bits`.
