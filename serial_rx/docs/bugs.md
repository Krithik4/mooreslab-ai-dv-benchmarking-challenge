# Serial Data Receiver: bug reports

## SRX-BUG-001: a bad-parity frame returns to IDLE instead of WAIT_STOP, so the next back-to-back frame is accepted

| Field | Value |
| --- | --- |
| Status | Reproduced locally (not confirmed by MooresLab; the site lists 0 known bugs for this sample) |
| Severity | Low: the RTL recovers faster than specified, but its behavior differs from the specified FSM |
| Specification | MAS §6 FSM diagram: STOP goes to IDLE only on "in == 1 && odd_parity == 1 (Valid Byte; done asserted)", and goes to WAIT_STOP on "in == 0 or odd_parity == 0 (Invalid frame)". WAIT_STOP goes to IDLE only when in == 1. |
| RTL | `ref/rtl/serial_dp.sv` lines 85-91: STOP goes to IDLE whenever `in == 1`, regardless of `odd_parity`. |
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

**Waiver used by the regression** (`+waive_SRX_BUG_001`; testplan D7): the waiver covers only this signature, and every use is counted.
- The reference model is pure specification: after a bad-parity stop bit it sets `bad_parity_stop` and goes to WAIT_STOP.
- The scoreboard checks the exception at the compare. In the cycle after such a stop bit, if the line is 0 and the model is in WAIT_STOP, it logs `SRX_WAIVED_BUG_001`, counts it in `waived_bug001=`, and moves the model to IDLE before stepping. Any other difference is still `SRX_SB_MISMATCH`.
- `a_stop_bad_parity` turns into a counted `SRX_WAIVED_BUG_001` warning. The count is printed in the `SRX_SVA_COVER` line.

`make known-bug` runs the reproduction without the waiver and expects `SRX_SB_MISMATCH`. The regression also runs `srx_parity_b2b_test` without the waiver as a tracked expected failure.

**Suggested fix:** in the STOP state use `if (in == 1'b1 && odd_parity == 1'b1) next_state = IDLE; else next_state = WAIT_STOP;`, or amend the MAS diagram if the RTL behavior is intended.

## Specification inconsistency (not claimed as an RTL bug)

The MAS §17 waveforms show each frame's first data bit in the cycle right after a one-cycle start bit. The §6 FSM, and the RTL that follows it, ignore that cycle (state START).

With waveform-style framing the RTL receives 0x4b as 0xa5 and loses the next frame. This was checked with a stand-alone Icarus simulation during bring-up. The testbench follows the §6 FSM (testplan decision D1).
