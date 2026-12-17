# Serial Data Receiver: RTL/MAS discrepancies

Three RTL discrepancies are reported against MAS statements, each with a
reproduction that fails on an RTL copy with only that one left in: two
defects (SRX-BUG-001, -002) and one candidate defect that depends on a spec
clarification (SRX-BUG-003, ISSUE-003). Every check follows the readings
recorded in the test plan (DEC-1 frame timing, DEC-2 `out_byte`); nothing is
waived. MAS statements that conflict or that no RTL can meet are reported to
the owner as erratum and clarification requests (ISSUE-001..003).

For SRX-BUG-002 and SRX-BUG-003 the supplied RTL implements a weaker reading
of the MAS (a START cycle that takes no bit, and §4.2's shift register driving
`out_byte`), which contradicts the latency, waveform and output statements
cited below. The MAS sentences that reading rests on (§6.1 "DATA: Shifts 8
bits", §7.1) are sent to the owner as erratum requests (ISSUE-001).

| ID | Summary | MAS | Reproduction (`make known-bug`) | Fix |
| --- | --- | --- | --- | --- |
| SRX-BUG-001 | bad parity with a good stop bit returns to IDLE, not WAIT_STOP | §6 STOP arcs | `srx_parity_b2b_test` seed 1 on `build/bug001` | one condition |
| SRX-BUG-002 | the cycle after the start bit is not sampled, so every frame is one bit late | §5.4, §9.2, §12.2, §17 | `srx_spec_as_drawn_test` seed 1 on `build/bug002` | sample D0 in START |
| SRX-BUG-003 (candidate) | `out_byte` shows the shift register between `done` pulses; a defect only if the owner upholds §7.1 over §17's don't-care (ISSUE-003) | §7.1, §5.2, §8.3 | `srx_smoke_test` seed 1 on `build/bug003` | separate receive register |
| ISSUE-001 | §12.1 "1 byte every 10 cycles" with 11-bit frames; §6.1 "DATA: Shifts 8 bits" and §7.1 against the 10-cycle latency | §12.1 vs §5.4; §6.1, §7.1 vs §5.4, §9.2, §12.2, §17 | `a_done_spacing`, `done_period_min=` (11); `srx_spec_as_drawn_test`, `a_latency` | erratum request |
| ISSUE-002 | §17's first waveform draws a 10-bit frame (start, 8 data, stop) with no parity cycle | §17 fig. 1 vs §5.4, §6, §17 text | `srx_spec_as_drawn_test` (re-frames the drawn bytes with parity) | erratum request |
| ISSUE-003 | `out_byte` between `done` pulses: §17 draws it as don't-care, §7.1 latches it at the verified stop bit | §17 vs §7.1, §5.2, §8.3 | `SRX_SB_OUT_BYTE`, `a_out_byte_hold` (DEC-2) | clarification request |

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

**Actual**: the RTL goes straight to IDLE (cycle 30), so it would see the start bit and receive 0x4b.

**Detected by**, all at the transition itself (cycle 30):
- the assertion `a_stop_bad_parity` (`srx_stop_sva.sv`), which requires STOP with bad parity to go to WAIT_STOP:
  `a_stop_bad_parity: bad-parity frame went to state=0 done=0, not WAIT_STOP (SRX-BUG-001)`;
- the state scoreboard:
  `[SRX_SSB_MISMATCH] cyc=30 state=0 odd_parity=0 | expected state 5 (S_WAIT_STOP) after a bad-parity frame (SRX-BUG-001: ...)`;
- the coverage illegal bin `cg_stop_exit.cp_exit_verdict.idle_after_fail` (STOP → IDLE with a failed parity check), which stops the run there. The pin scoreboard would see the wrongly received 0x4b 11 cycles later; the run ends before it.

The assertion fires on every bad-parity frame, even when the frames are not
back to back. The pin scoreboard fires only when the next frame starts in the
cycle after the bad-parity stop bit, which is when the behaviors differ on the
outputs. In the regression, the nine tests whose stimulus has a bad-parity
frame with a good stop bit fail on `build/bug001` and must meet the
expected-failure contract (`bug_contract` in `tb/scripts/regress.sh`): the
only white-box assertion that fails is `a_stop_bad_parity` (the pin-level
checkers, which frame the line by MAS §6, may fail after it on the frame
the RTL receives), nothing fails before it, and the state scoreboard's first
mismatch names SRX-BUG-001.

**Fix:** in STOP use `if (in == 1'b1 && odd_parity == 1'b1) next_state = IDLE; else next_state = WAIT_STOP;`.

## SRX-BUG-002: the cycle after the start bit is not sampled, so every frame is received one bit late

| Field | Value |
| --- | --- |
| Status | Open, reproduced. The fix below (START samples D0) is the only frame-timing change between `build/bug002` and `build/fixed`, and every test passes on `build/fixed` |
| Severity | High: a line framed as the MAS draws it is received with every bit shifted by one, and the latency is one cycle over the stated figure |
| Specification | §5.4 "Data is captured over 10 cycles (1 start + 8 data + 1 parity + 1 stop)": the 11 bits sampled on 11 consecutive edges, 10 cycles from the start bit's edge to the stop bit's. §9.2 "Nominal: 10 cycles from start to done signal"; §12.2 "Fixed latency: 10 cycles". §17 waveforms: the first data bit is in the cycle right after a one-cycle start bit, labelled 0x4b and 0x62. The §6 diagram's START → DATA "next clock" holds under this reading: START is the cycle that takes D0 (DEC-1). |
| RTL | `ref/rtl/serial_dp.sv` lines 132-137: START clears `out_byte` and samples nothing; line 43: the parity checker is fed only in DATA and PARITY. So the cycle after the start bit is dropped, DATA takes 8 cycles, and `done` is raised 11 cycles after the start bit, not 10. |
| Reproduction | `make -C serial_rx/tb known-bug`: `srx_spec_as_drawn_test`, seed 1, on `build/bug002` drives the bytes both §17 examples label, re-framed with parity (ISSUE-002) and with the drawn spacing. In the first frame's START cycle (D0 = 1) it fails: `a_pp_feed: state=1 in=1 but parity_in=0` (D0 not taken), `a_pp_no_reset_midframe: parity_reset=1 in state=1` (the checker restarted where D0 belongs), and the coverage illegal bin `cg_pck_event.cp_restart_ctx.mid_frame`, which stops the run there. It passes on `build/fixed`, where the test receives the labelled bytes `4b 62 4b` (`SRX_SB_GOLDEN`). |

The defect shows in the first frame of any test that drives the DUT: on the
supplied RTL every such test fails in the first frame's START cycle with
`a_pp_no_reset_midframe` and the illegal bin `mid_frame` (regression step 4,
`results/regression.txt`).

**Fix** (`fix_rtl.py`, `[FIX SRX-BUG-002]`): sample D0 in START (`shreg <= {in, 7'd0}; bit_count <= 4'd1;`), feed the parity checker in START as well, and hold the checker in reset while IDLE sees a high line (`parity_reset <= in;`), restarting it from STOP and WAIT_STOP, so its count is fresh when D0 arrives in the cycle right after the start bit. The FSM state path is unchanged.

## SRX-BUG-003 (candidate, pending ISSUE-003): `out_byte` shows the shift register between `done` pulses instead of holding the delivered byte

| Field | Value |
| --- | --- |
| Status | Candidate defect, reproduced; it stands only if the spec owner upholds §7.1 (ISSUE-003). The plan checks the §7.1 reading (DEC-2, plan-imposed SRX-REQ-014/015). The fix below (a separate receive register) is the only `out_byte` change between `build/bug003` and `build/fixed`, and every test passes on `build/fixed` |
| Severity | Medium if upheld: a consumer that reads `out_byte` outside the `done` cycle sees bits of the frame being received, and after a rejected frame it sees the discarded data. None if the owner rules `out_byte` don't-care outside `done`, as §17 draws it |
| Specification | §7.1 "out_byte latched when STOP bit is verified"; §5.2 "out_byte (8-bit): Parallel byte output after successful reception"; §8.3 "If parity check fails or stop bit is not 1, data is discarded". Against it: the §17 waveforms draw `out_byte` hatched (don't-care) everywhere except the `done` cycle (ISSUE-003). |
| RTL | `ref/rtl/serial_dp.sv` line 136: START clears `out_byte` (`out_byte <= 8'd0;`); line 141: DATA shifts the line into it (`out_byte <= {in, out_byte[7:1]};`). The output register is the shift register, so it changes on every frame, valid or not. |
| Reproduction | `make -C serial_rx/tb known-bug`: `srx_smoke_test`, seed 1, on `build/bug003` fails at the first frame: `[SRX_SB_OUT_BYTE] cyc=9 reset=0 in=0 done=0 out_byte=80 \| out_byte left 00, its value after the reset, with no byte delivered`; `a_out_byte_hold` fires in the same cycle. It passes on `build/fixed`. |

**Fix** (`fix_rtl.py`, `[FIX SRX-BUG-003]`): a separate receive register
`shreg` takes the start-clear and the DATA shifts, and `out_byte <= shreg;`
is loaded only with `done` at the verified stop bit.

## ISSUE-001 (spec erratum requests): §12.1 throughput; §6.1 and §7.1 data-bit wording

| Field | Value |
| --- | --- |
| Status | Spec erratum request; not an RTL defect and not gating sign-off |
| Specification | §12.1 "Processes 1 byte every 10 cycles". §5.4 and §17 define an 11-bit frame (start, 8 data, parity, stop), one bit per cycle (§2.1). |
| Observation | Back-to-back frames occupy 11 line cycles, so no receiver of this frame format can deliver more than one byte every 11 cycles. With all fixes, back-to-back `done` pulses are exactly 11 cycles apart (`done_period_min=` in `srx_back_to_back_test`; `a_done_spacing` holds on every `done`). |
| Requested change | §12.1: "1 byte every 11 cycles" (one frame time), or a statement of what "10 cycles" counts. Until then the plan checks the frame time (DEC-3). |
| Specification (2) | §6.1 "DATA: Shifts 8 bits" and §7.1 (the shift register filled by the DATA state), against §5.4 "Data is captured over 10 cycles (1 start + 8 data + 1 parity + 1 stop)", §9.2 "Nominal: 10 cycles from start to done signal", §12.2 "Fixed latency: 10 cycles" and the §17 waveforms (first data bit right after a one-cycle start bit). |
| Observation (2) | If all 8 data bits are shifted in the DATA state, the START cycle carries no bit and `done` comes 11 cycles after the start bit (the supplied RTL, SRX-BUG-002), which breaks the four latency and waveform statements. The plan reads the frame as 8 data bits shifted in, D0 in the START cycle and D1..D7 in DATA (DEC-1), which meets all four and keeps every §6 arc. |
| Requested change (2) | §6.1: "START: Validates start bit and samples D0; DATA: shifts D1..D7" (or state that START takes no bit and change §5.4, §9.2, §12.2 and §17 to 11 cycles). §7.1: name the cycles in which the shift register is loaded. |

## ISSUE-002 (spec erratum request): §17's first waveform has no parity cycle

| Field | Value |
| --- | --- |
| Status | Spec erratum request; not an RTL defect and not gating sign-off |
| Specification | §17 "Valid Reception: Start → 8 data bits → Parity → Stop → done", §5.4 "1 start + 8 data + 1 parity + 1 stop" and the §6 FSM (a PARITY state) define an 11-bit frame. |
| Observation | The first §17 waveform ("Error-free") labels idle, start, data and stop, with the stop bit right after the 8 data bits: a 10-bit frame with no parity cycle. The second waveform labels a parity cycle but no stop cycle. A 10-bit drawing may be where the "10 cycles" of §5.4, §9.2, §12.1 and §12.2 come from (ISSUE-001). |
| Plan | `srx_spec_as_drawn_test` drives the bytes the waveforms label (0x4b, 0x62 / 0x4b, 0x62 with failing parity), re-framed with a parity bit, with the drawn spacing (one high cycle between the first waveform's frames; the second waveform's frames back to back), and checks the labelled bytes (`SRX_SB_GOLDEN`). |
| Requested change | Redraw §17 with the parity cycle (start, 8 data, parity, stop) and state the cycle count the 10-cycle figures refer to. |

## ISSUE-003 (spec clarification request): `out_byte` between `done` pulses

| Field | Value |
| --- | --- |
| Status | Spec clarification request; decides whether SRX-BUG-003 is a defect. Until the owner rules, the plan checks DEC-2 (SRX-REQ-014/015, plan-imposed) |
| Specification | §7.1 "out_byte latched when STOP bit is verified"; §5.2 "Parallel byte output after successful reception"; §8.3 "data is discarded". The §17 waveforms draw `out_byte` hatched (don't-care) everywhere except the `done` cycle; §4.2's block diagram shows the shift register feeding `out_byte`. |
| Observation | The supplied RTL drives `out_byte` from the shift register, so it changes during every frame and shows a rejected frame's bits; that meets §17's don't-care, but not §7.1's "latched" or §8.3's "discarded". |
| Requested change | State whether `out_byte` must hold the last delivered byte between `done` pulses (§7.1, as the plan checks), or is valid only in the `done` cycle (§17). In the second case SRX-BUG-003 is withdrawn and SRX-REQ-014/015 are dropped. |
