# AXI4-Lite to APB3 Bridge

Status: inputs extracted and MAS/register XML read. No testbench yet.

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `axi4lite-to-apb3-bridge`, id `4ed6353b-8cba-4d3e-85dc-05e7675edcdc`, difficulty Advanced |
| Archive | `axi4lite-to-apb3-bridge.zip` (kept locally in `ref/` and ignored by Git) |
| SHA-256 | `64d04ecf51831096ab4e40e2ae969a4ad72b3a817a580c7066631ba21e0253c9` |
| Obtained | 2026-12-04 through the user's account. Extraction checked byte-identical with per-file SHA-256 |
| Spec | `MAS_AXI_to_APB_Bridge.pdf` (13 pp, read), `axi2apb_bridge_registers.xml` (read), `AMBAaxi.pdf` (108 pp, ARM IHI 0022B AXI **v1.0**), `IHI0024D_amba_apb_protocol_spec.pdf` (46 pp) |
| RTL | `axi2apb_bridge.sv`, `bridge_ctrl_blk.sv`, `axi4lite_if.sv`, `apb3_if.sv`, `rtl.vf` (`+incdir+.`) |
| Top | `axi2apb_bridge` (ADDR_WIDTH=32, DATA_WIDTH=32), with SV interfaces rather than flat ports |
| Known bugs (site) | 3 |

License: the archive has no license file. The ARM PDFs carry ARM proprietary notices;
for example, IHI 0022B forbids reproduction without permission. Don't redistribute them.

The ARM protocol PDFs are not yet read in full; only their identification pages have
been checked. Read the relevant AXI/APB sections before writing protocol assertions.

## Spec ambiguities noted on first read (MAS v1.0/1.0a)

- The supplied AXI reference is AXI v1.0 (2004), which predates AXI4-Lite.
  AXI4-Lite rules need IHI 0022 issue E or later. The fabric sample ships IHI 0022G.
- An all-zero WSTRB write counts as "partial" under §5.1 wording (one or more bits
  deasserted). That implies a read-modify-write that writes back unchanged data. The
  spec never says so explicitly.
- §4.1 describes async assert / sync deassert through a two-flop synchronizer. Expected
  reset-release latency and AXI READY values during the synchronizer delay need confirming.
- ERR_ADDR/ERR_INFO/STATUS update and clear policy: the spec doesn't define when the
  error record is overwritten or cleared. The XML says ERR_ADDR's field breakdown was
  not given in the PDF.
- TIMEOUT: the exact comparison (counter reaches TO_CYCLES vs exceeds) and behavior
  for TO_CYCLES=0 are not stated.
- Unaligned addresses: low bits are ignored and the access returns OKAY (§5). Partial
  writes on 64-bit configurations use the same rule.
