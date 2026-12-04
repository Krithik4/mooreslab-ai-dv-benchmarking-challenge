# axi_nic_fabric — Register Map (RM)
_Source-derived. The top `axi_nic_fabric_top` is a pure AXI4 datapath (crossbar fabric): it
exposes **no** software-visible memory-mapped register block. Its behavior is fixed at elaboration
by module parameters, and its routing is set by the compiled-in address map — not by addressable
registers. There is no configuration port, no APB/AXI4-Lite sideband, and no interrupt output._

## axi_nic_fabric_top — no SW-visible register block
Nothing in this IP is programmable at runtime. Every subordinate port is a pure AXI4 slave
interface carrying traffic; there is no address inside the fabric that decodes to a control
register. All addresses presented on a subordinate port are treated as routing targets and
forwarded to a manager port (or answered with `DECERR`).

## Configuration (elaboration-time parameters)
| Parameter | Value | Meaning |
|---|---|---|
| `S_COUNT` | 6 | Number of subordinate ports (external initiators connect here) |
| `M_COUNT` | 3 | Number of manager ports (external responders connect here) |
| `DATA_WIDTH` | 512 | Internal crossbar data width; narrow ports are up-converted to it |
| `ADDR_WIDTH` | 40 | Address width on every port (1 TB space) |
| `ID_WIDTH` | 4 | Subordinate-side AXI ID width |
| `M_BASE_ADDR` | `{40'h80_0000_0000, 40'h40_0000_0000, 40'h00_0000_0000}` | Per-manager region base |
| `M_ADDR_WIDTH` | `{32'd38, 32'd38, 32'd38}` | Per-manager region size (2^38 = 256 GB each) |

Per-port data widths are fixed by the port list, not by a parameter: subordinate ports
0/1/5 = 512 b, port 2 = 128 b, ports 3/4 = 256 b; all three manager ports = 512 b.

## Address map (the routing "map", in place of a register map)
| Manager | Port prefix | Base | End (inclusive) | Size |
|---|---|---|---|---|
| 0 | `AXI_MASTER_IFM_NIC_FEBM_AXI4` | `0x00_0000_0000` | `0x3F_FFFF_FFFF` | 256 GB |
| 1 | `AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM` | `0x40_0000_0000` | `0x7F_FFFF_FFFF` | 256 GB |
| 2 | `AXI_MASTER_IFM_NIC_DPS_ASLV1` | `0x80_0000_0000` | `0xBF_FFFF_FFFF` | 256 GB |

Addresses `0xC0_0000_0000 … 0xFF_FFFF_FFFF` are **unmapped** — the fabric completes the
transaction with a `DECERR` response on B (writes) or R (reads). Routing is full any-to-any:
any subordinate port reaches any manager port by driving an address in that manager's window.

## ID management (not register-visible, but affects observed traffic)
The crossbar prepends `$clog2(S_COUNT) = 3` bits to the 4-bit subordinate ID, giving a 7-bit
manager-side ID. Each manager port presents that ID at its own width (14 / 18 / 18 b) by
zero-extending; the low 7 bits of the returned B/R ID are fed back for response routing. A
responder must echo the ID per AXI4, so the zeroed upper bits round-trip unchanged.

## Clock / reset
Single clock domain: `clk` (all logic on the rising edge) and `rst` (synchronous, active-high).
No clock-gating, power, or reset-control registers.

Machine-readable form: `axi_nic_fabric_registers.xml` (IP-XACT IEEE 1685-2022, schema-validated —
same address map and parameters; declares no registers).
Protocol semantics: `IHI0022G_AMBA_AXI_protocol_spec_SP.pdf`.
Full micro-architecture detail: `axi_nic_fabric_MAS.pdf`.
