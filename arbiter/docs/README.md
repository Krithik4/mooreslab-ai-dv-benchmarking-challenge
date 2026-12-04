# Weighted Round Robin Arbiter

Status: inputs extracted and spec read. No testbench yet.

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `weighted-round-robin-arbiter`, id `912b8015-ce47-4bdc-a7c2-3193c31782e3`, difficulty Intermediate |
| Archive | `weighted-round-robin-arbiter.zip` (kept locally in `ref/` and ignored by Git) |
| SHA-256 | `5f8f9e0a780af5c4db1118954bf47c9661ebb5137ed8fb786fff06b4da62421c` |
| Obtained | 2026-12-04 through the user's account. Extraction checked byte-identical with per-file SHA-256 |
| Files | `spec/weighted_round_robin_mas.pdf` (21 pp), `rtl/weighted_round_robin.sv`, `rtl/rtl.vf` |
| Top / params | `weighted_round_robin`; N=32, PRIORITY_W=4, ID_BITS=$clog2(N), CREDIT_W=8 |
| Known bugs (site) | 1 |

License: the archive has no license file. The MAS is marked "Internal Use Only;
Confidential and proprietary — Not for external distribution" (§1.5). Don't
redistribute or publish it until that is clarified.

## Spec ambiguities noted on first read (MAS v1.2)

- §6.3/§7.1 describe a pointer scan for `req && credit>0`, but Scenarios D/E (§17)
  say a requestor "wins — highest weight" at a point where the scan would pick a
  different requestor. The examples don't match the algorithm as written.
- §6.2/§14.2: refill sets credit to `prio+1`, but §14.2 also says "priority = 0 do
  not get replenished". These conflict, since `0+1 = 1`.
- §6.3 "pointer moves to (i+1)%N" vs §7.1 step 5 "always increment pointer after
  decision". Pointer behavior on a no-grant/refill cycle and without `ack` is unclear.
- §6.2 decrements credit only "upon ack=1", while §7.1 says "decrement credit,
  issue grant". The relationship between ack and grant hold/stall is not specified.
- §9.2 gives 2-cycle worst-case latency with refill. §16.1 "req != 0 -> gnt_w != 0" is
  stated as a same-cycle assertion, which conflicts with a refill cycle that has no grant.
- §15 requires N to be a power of 2. Behavior for `prio_id >= N` is left to the integrator (§8.3, §16.1).
- Doc control: dated 2025-04-22 but the revision table lists v1.2 on 2025-04-28. The §4.3
  file names (`wrr_*.sv`) don't match the single supplied RTL file.

Resolve each item into a documented decision before writing predictor expectations.
