# Serial Data Receiver: bug reports

## SRX-BUG-001: a bad-parity frame returns to IDLE instead of WAIT_STOP, so the next back-to-back frame is accepted

| Field | Value |
| --- | --- |
| Status | Reproduced locally (not confirmed by MooresLab; the site lists 0 known bugs for this sample) |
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
- the assertion `a_stop_bad_parity` (`srx_sva.sv`), which requires STOP with bad parity to go to WAIT_STOP.

The assertion fires on every bad-parity frame, even when the frames are not back to back. The scoreboard fires only when the next frame starts in the cycle after the bad-parity stop bit, which is when the behaviors differ on the outputs.

**Waiver used by the regression** (`+waive_SRX_BUG_001`; testplan D7): the waiver covers only this signature, every use is counted, and it retires itself.
- The reference model is pure specification: after a bad-parity stop bit it sets `bad_parity_stop` and goes to WAIT_STOP.
- The scoreboard handles the exception at the compare. In the cycle after such a stop bit, if the line is 0, it starts a second model that takes the RTL path (IDLE, so this bit is a start bit) and checks the outputs against both. It counts a waived use (`SRX_WAIVED_BUG_001`, `waived_bug001=`) only when the outputs match the RTL path and not MAS §6. If they match MAS §6, the use is counted as `bug001_spec=` and nothing is waived. If they match neither, the result is `SRX_SB_MISMATCH`.
- `a_stop_bad_parity` turns into a counted `SRX_WAIVED_BUG_001` warning only for the exact signature: state IDLE with `done` low. Any other wrong outcome is still an error. The count is printed in the `SRX_SVA_COVER` line as `sva_waived_bug001=`; on this RTL it equals `bad_parity=` (every bad-parity frame with a good stop bit takes the defective transition), while the scoreboard's `waived_bug001=` counts only the frames where the outputs differ (at most `bug001_windows=`, checked).
- The coverage framer follows MAS §6 only and stops sampling until the two paths agree (testplan D8).

**Fix check** (`make checkers`, `scripts/mutate.py`): the suggested fix below is applied to a copy of the RTL. Then:
- `srx_invalid_b2b_test` and `srx_random_test` pass with the waiver on, with `waived_bug001=0` and `bug001_spec` above 0;
- `srx_parity_b2b_test` passes without the waiver.

This shows that the fix is correct, and that the waiver cannot hide a DUT that follows the spec.

`make known-bug` runs the reproduction without the waiver and expects `SRX_SB_MISMATCH`. The regression also runs `srx_parity_b2b_test` without the waiver as a tracked expected failure.

**Suggested fix:** in the STOP state use `if (in == 1'b1 && odd_parity == 1'b1) next_state = IDLE; else next_state = WAIT_STOP;`, or amend the MAS diagram if the RTL behavior is intended.

## Specification inconsistencies (not claimed as RTL bugs)

**§17 waveforms vs the §6 FSM** (testplan D1, formal deviation FD-1). The MAS §17 waveforms show each frame's first data bit in the cycle right after a one-cycle start bit. The §6 FSM, and the RTL that follows it, ignore that cycle (state START).

`srx_spec_as_drawn_test` drives both §17 examples exactly as drawn, with one high cycle between frames. The DUT matches the §6 reference model on every cycle. It receives `a5 a5 b1` for the waveform labels `4b 62` and `4b` (the second example's 0x62 has failing parity). The `SRX_D1` line in every regression log records this, and the test fails (`SRX_D1_CHANGED`) if the bytes ever differ. The testbench follows the §6 FSM.

**Latency** (testplan D9, formal deviation FD-2). §5.4, §9.2 and §12.2 give 10 cycles; §5.4 counts them as 1 + 8 + 1 + 1, which is 11. Under the §6 FSM, `done` comes 12 cycles after the start bit is sampled: START, 8 DATA, PARITY, STOP, then the registered `done`. `a_latency` checks 12 on every frame, and it holds in every run.
