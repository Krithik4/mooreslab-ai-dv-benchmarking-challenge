# Serial Data Receiver: RTL/MAS discrepancies

Three RTL defects are reported against MAS statements, each with a
reproduction that fails on an RTL copy with only that defect left in. Every
check follows the readings recorded in the test plan (DEC-1 frame timing,
DEC-2 `out_byte`); nothing is waived. One MAS statement no RTL can meet is
reported as a spec issue for the owner (ISSUE-001).

MooresLab lists 0 known bugs for this sample, so the owner may rule that the
RTL's behavior is intended. For SRX-BUG-002 and SRX-BUG-003 the supplied RTL
follows a different reading of the MAS (the §6 diagram's START cycle without
a line sample, and §4.2's shift register driving `out_byte`). The regression
runs the supplied RTL under those readings too (`+srx_rtl_frame
+srx_ob_shreg`): then only SRX-BUG-001 is left. So each of SRX-BUG-002 and
SRX-BUG-003 is exactly that reading, and a ruling either way changes one
plusarg, not the checkers. The same question went to MooresLab on 2026-12-08
(no ruling yet).

| ID | Summary | MAS | Reproduction (`make known-bug`) | Fix |
| --- | --- | --- | --- | --- |
| SRX-BUG-001 | bad parity with a good stop bit returns to IDLE, not WAIT_STOP | §6 STOP arcs | `srx_parity_b2b_test` seed 1 on `build/bug001` | one condition |
| SRX-BUG-002 | the cycle after the start bit is not sampled, so every frame is one bit late | §5.4, §9.2, §12.2, §17 | `srx_spec_as_drawn_test` seed 1 on `build/bug002` | sample D0 in START |
| SRX-BUG-003 | `out_byte` shows the shift register between `done` pulses | §7.1, §5.2 | `srx_smoke_test` seed 1 on `build/bug003` | separate receive register |
| ISSUE-001 | §12.1 "1 byte every 10 cycles" with 11-bit frames | §12.1 vs §5.4 | `a_done_spacing`, `done_period_min=` (11) | erratum request |

`build/bug00n` is the reference-fixed RTL with only SRX-BUG-00n left in
(`tb/scripts/fix_rtl.py --keep BUG-00n`); `build/fixed` has all three fixes.
Every fixed line carries a `[FIX SRX-BUG-00n]` comment, so
`diff ref/rtl/serial_dp.sv tb/build/fixed_rtl/serial_dp.sv` shows each fix.

## SRX-BUG-001: a bad-parity frame returns to IDLE instead of WAIT_STOP, so the next back-to-back frame is accepted

| Field | Value |
| --- | --- |
| Status | Open, reproduced. Checked on every run; no waiver |
| Severity | Low: the RTL recovers sooner than specified, and a frame that MAS §6 drops is received |
| Specification | MAS §6 FSM diagram: STOP goes to IDLE only on "in == 1 && odd_parity == 1 (Valid Byte; done asserted)", and to WAIT_STOP on "in == 0 or odd_parity == 0 (Invalid frame)". WAIT_STOP goes to IDLE only when in == 1. |
| RTL | `ref/rtl/serial_dp.sv` lines 85-91 (next-state logic): STOP goes to IDLE whenever `in == 1`, whatever `odd_parity` is. Quoted: `STOP: begin if (in == 1'b1) next_state = IDLE; else next_state = WAIT_STOP; end` |
| Reproduction | `make -C serial_rx/tb known-bug`: `srx_parity_b2b_test`, seed 1, fails on `build/bug001` and passes on `build/fixed` |

**Stimulus** (`srx_parity_b2b_seq`):
1. A good frame 0x11.
2. A frame 0x62 with its parity bit flipped and a good stop bit.
3. Immediately (no idle cycle), a good frame 0x4b.

**Expected** (MAS §6):
- After the bad-parity frame, the FSM is in WAIT_STOP.
- The next start bit (0) keeps it in WAIT_STOP, so frame 0x4b is not received as a frame.

**Actual**: the RTL goes straight to IDLE, sees the start bit, and receives 0x4b (`done=1, out_byte=4b` at cycle 41).

**Detected by:**
- the scoreboard:
  `[SRX_SB_MISMATCH] cyc=41 reset=0 in=1 done=1 out_byte=4b | expected done=0 out_byte=11 (model state S_DATA)`;
- the assertion `a_stop_bad_parity` (`srx_stop_sva.sv`), which requires STOP with bad parity to go to WAIT_STOP;
- the state scoreboard, at the transition itself (cycle 30, 11 cycles before the pin scoreboard):
  `[SRX_SSB_MISMATCH] cyc=30 state=0 odd_parity=0 | expected state 5 (S_WAIT_STOP) after a bad-parity frame (SRX-BUG-001: ...)`.

The assertion fires on every bad-parity frame, even when the frames are not
back to back. The pin scoreboard fires only when the next frame starts in the
cycle after the bad-parity stop bit, which is when the behaviors differ on the
outputs. In the regression, the nine tests whose stimulus has a bad-parity
frame with a good stop bit fail on `build/bug001` and must meet the
expected-failure contract (`bug_contract` in `tb/scripts/regress.sh`): only
`a_stop_bad_parity` fails, nothing fails earlier, and the state scoreboard's
first mismatch names SRX-BUG-001.

**Fix:** in STOP use `if (in == 1'b1 && odd_parity == 1'b1) next_state = IDLE; else next_state = WAIT_STOP;`.

## SRX-BUG-002: the cycle after the start bit is not sampled, so every frame is received one bit late

| Field | Value |
| --- | --- |
| Status | Open, reproduced against DEC-1. The supplied RTL follows the other reading of the §6 diagram (a START cycle that ignores the line); the alternative-reading runs (`+srx_rtl_frame`) show that this is the only frame-timing difference |
| Severity | High under DEC-1: a line framed as the MAS draws it is received with every bit shifted by one, and the latency is one cycle over the stated figure |
| Specification | §5.4 "Data is captured over 10 cycles (1 start + 8 data + 1 parity + 1 stop)": the 11 bits sampled on 11 consecutive edges, 10 cycles from the start bit's edge to the stop bit's. §9.2 "Nominal: 10 cycles from start to done signal"; §12.2 "Fixed latency: 10 cycles". §17 waveforms: the first data bit is in the cycle right after a one-cycle start bit, labelled 0x4b and 0x62. The §6 diagram's START → DATA "next clock" holds under this reading: START is the cycle that takes D0 (DEC-1). |
| RTL | `ref/rtl/serial_dp.sv` lines 132-137: START clears `out_byte` and samples nothing; line 43: the parity checker is fed only in DATA and PARITY. So the cycle after the start bit is dropped, DATA takes 8 cycles, and `done` is raised 11 cycles after the start bit, not 10. |
| Reproduction | `make -C serial_rx/tb known-bug`: `srx_spec_as_drawn_test`, seed 1, on `build/bug002` drives both §17 examples exactly as drawn and fails: `[SRX_SB_GOLDEN] MAS §17 frames as drawn: expected 4b 62 4b (waveform labels), received a5 a5 b1`. It passes on `build/fixed`. |

Every other test fails on `build/bug002` too: the scoreboard (`SRX_SB_LATENCY`,
`SRX_SB_MISMATCH`) and the state scoreboard (DATA one cycle too long) see it
on the first frame.

**Fix** (`fix_rtl.py`, `[FIX SRX-BUG-002]`): sample D0 in START (`shreg <= {in, 7'd0}; bit_count <= 4'd1;`), feed the parity checker in START as well, and hold the checker in reset while IDLE sees a high line (`parity_reset <= in;`), restarting it from STOP and WAIT_STOP, so its count is fresh when D0 arrives in the cycle right after the start bit. The FSM state path is unchanged.

## SRX-BUG-003: `out_byte` shows the shift register between `done` pulses instead of holding the delivered byte

| Field | Value |
| --- | --- |
| Status | Open, reproduced against DEC-2. The supplied RTL drives `out_byte` from its shift register (the §4.2 block diagram); the alternative-reading runs (`+srx_ob_shreg`) show that this is the only `out_byte` difference |
| Severity | Medium: a consumer that reads `out_byte` outside the `done` cycle sees bits of the frame being received, and after a rejected frame it sees the discarded data |
| Specification | §7.1 "out_byte latched when STOP bit is verified"; §5.2 "out_byte (8-bit): Parallel byte output after successful reception"; §8.3 "If parity check fails or stop bit is not 1, data is discarded". |
| RTL | `ref/rtl/serial_dp.sv` line 136: START clears `out_byte` (`out_byte <= 8'd0;`); line 141: DATA shifts the line into it (`out_byte <= {in, out_byte[7:1]};`). The output register is the shift register, so it changes on every frame, valid or not. |
| Reproduction | `make -C serial_rx/tb known-bug`: `srx_smoke_test`, seed 1, on `build/bug003` fails at the first frame: `[SRX_SB_OUT_BYTE] cyc=9 reset=0 in=0 done=0 out_byte=80 \| out_byte left 00, its value after the reset, with no byte delivered`; `a_out_byte_hold` fires in the same cycle. It passes on `build/fixed`. |

**Fix** (`fix_rtl.py`, `[FIX SRX-BUG-003]`): a separate receive register
`shreg` takes the start-clear and the DATA shifts, and `out_byte <= shreg;`
is loaded only with `done` at the verified stop bit.

## ISSUE-001 (spec erratum request): §12.1 throughput

| Field | Value |
| --- | --- |
| Status | Reported to the spec owner; not an RTL defect and not gating sign-off |
| Specification | §12.1 "Processes 1 byte every 10 cycles". §5.4 and §17 define an 11-bit frame (start, 8 data, parity, stop), one bit per cycle (§2.1). |
| Observation | Back-to-back frames occupy 11 line cycles, so no receiver of this frame format can deliver more than one byte every 11 cycles. With all fixes, back-to-back `done` pulses are exactly 11 cycles apart (`done_period_min=` in `srx_back_to_back_test`; `a_done_spacing` holds on every `done`). |
| Requested change | §12.1: "1 byte every 11 cycles" (one frame time), or a statement of what "10 cycles" counts. Until then the plan checks the frame time (DEC-3). |
