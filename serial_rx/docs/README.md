# Serial Data Receiver

Status: inputs extracted and spec read. No testbench yet.

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `serial-data-receiver`, id `4134b0c6-629b-45df-ae99-39139c4e7d7d`, difficulty Starter |
| Archive | `serial-data-receiver.zip` (kept locally in `ref/` and ignored by Git) |
| SHA-256 | `ee789edfee6d3089678bb3c04449c9a0ea5cd3618b2cc1fb322895408c21f995` |
| Obtained | 2026-12-04 through the user's account. Extraction checked byte-identical with per-file SHA-256 |
| Files | `spec/serial_dp_mas.pdf` (12 pp), `rtl/serial_dp.sv`, `rtl/parity.sv`, `rtl/rtl.vf` |
| Top | `serial_dp` (clk, in, reset, out_byte[7:0], done) |
| Known bugs (site) | 0 (scorecards show "0 of 0") |

License: the archive has no license file. The MAS is marked "Internal Use Only – Confidential" (§1.5).

## Spec ambiguities noted on first read (MAS v1.0)

- Frame length: §5.4 says "10 cycles (1 start + 8 data + 1 parity + 1 stop)". Those
  bits add up to 11. §9.2 and §12 also say 10.
- §6.2 calls the shift register "left-shifting", but §2.1 and §3.2 require LSB-first
  reception. Check the observed byte order against LSB-first only.
- §6 FSM figure: STOP goes to WAIT_STOP on `in==0 || odd_parity==0`, and WAIT_STOP
  returns to IDLE on `in==1`. Recovery timing after a parity-only error (stop bit = 1)
  is implied but never stated.
- §6.1 labels WAIT_STOP an "Output stage", but the figure uses it as the error wait state.
- Start-bit handling: IDLE→START on `in==0`, then START→DATA "next clock". The spec
  doesn't say whether START re-samples the line.
- §4.3 names `top_module.sv`, but the supplied file is `serial_dp.sv`.
