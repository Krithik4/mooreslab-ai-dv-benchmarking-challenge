# AXI4 NIC Fabric

Status: inputs extracted and MAS/RM/XML read. No testbench yet.

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `axi4-nic-fabric`, id `cbb7ddf6-58c9-4cdb-aaa6-0efa20e6c55f`, difficulty Expert |
| Archive | `axi4-nic-fabric.zip` (kept locally in `ref/` and ignored by Git) |
| SHA-256 | `025a14892255bc68d52c5c267573ad8f60c11a6fa49165500e32b06d482d860a` |
| Obtained | 2026-12-04 through the user's account. Extraction checked byte-identical with per-file SHA-256 |
| Spec | `axi_nic_fabric_MAS.pdf` (5 pp, read), `axi_nic_fabric_RM.md` and `axi_nic_fabric_registers.xml` (read; no registers), `IHI0022G_AMBA_AXI_protocol_spec_SP.pdf` (470 pp) |
| RTL | `axi_nic_fabric_top.sv` and Forencich verilog-axi: `axi_crossbar*.v`, `axi_adapter*.v`, `axi_register_{rd,wr}.v`, `arbiter.v`, `priority_encoder.v`, `rtl.vf` |
| Top | `axi_nic_fabric_top`: 6 subordinate ports (512/512/128/256/256/512b, ID4) to 3 manager ports (512b, ID14/18/18), 40-bit addresses, sync active-high `rst` |
| Known bugs (site) | 4 |

License: the verilog-axi files carry the MIT notice "Copyright (c) 2018 Alex
Forencich" in each file header. Keep those headers intact. The MAS and the ARM PDF
carry no open license.

The IHI 0022G AXI spec is not yet read in full. Read the sections on handshake,
bursts, WRAP/FIXED, ordering, and responses before writing assertions.

## Spec ambiguities noted on first read (MAS Rev 1.0)

- The MAS names the top `axi_nic_fabric`, but the RTL, RM, and site use `axi_nic_fabric_top`.
  The MAS cites `specs/supporting_specs/AXI_protocol.pdf`, which is not in the bundle.
- §9 says WRAP/FIXED bursts on ports 2/3/4 "must be issued non-modifiable", calling the
  modifiable case an inherited limitation. Decide whether that is a legal-stimulus
  constraint or a defect to report.
- §5.1 gives each subordinate port a "Primary dir", but Appendix A says every port
  carries all signals. The legal traffic directions per port are unclear.
- §8.4 passes EXOKAY through, while Appendix A lists BRESP as OKAY/SLVERR/DECERR only.
- §5.4 says that during reset "the fabric holds no in-flight state". §12.3 asks for
  mid-transaction reset recovery. The expected behavior of external agents is unspecified.
- §8.3 lists outstanding depths (2 ID threads, 16 accepted, 4 issued) as "crossbar
  defaults". Check them against the RTL parameters before using them as checks.
