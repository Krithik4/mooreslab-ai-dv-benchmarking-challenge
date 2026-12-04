# Multi-Channel DMA Controller

Status: inputs extracted and MAS/register XML read. No testbench yet.

## Supplied inputs (`../ref/`)

| Item | Value |
| --- | --- |
| Sample | `multi-channel-dma-controller`, id `33516d8d-86ce-42d6-8b9a-4db3e741eb87`, difficulty Expert |
| Archive | `multi-channel-dma-controller.zip` (kept locally in `ref/` and ignored by Git) |
| SHA-256 | `c51170413166f511b59e4f03afa0b0bb8e1edfca814bee7880c134f12aee107f` |
| Obtained | 2026-12-04 through the user's account. Extraction checked byte-identical with per-file SHA-256 |
| Spec | `dma_v2_mas.pdf` (15 pp incl. v1.3 AXI-ID addendum, read), `dma_v2_register.xml` (read), `AMBAaxi.pdf` (ARM IHI 0022B AXI **v1.0**), `IHI0024D_amba_apb_protocol_spec.pdf` |
| RTL | `dma.sv`, `dma_apb_regs.sv`, `dma_axi_mm_engine.sv`, `dma_channel.sv`, `dma_desc_queue.sv`, `dma_fifo.sv`, `dma_rr_arbiter.sv`, `apb_if.sv`, `axi4_if.sv`, `rtl.vf` |
| Top | `dma` (N_CH=8, AXI_ADDR_W=32, AXI_DATA_W=32), with `AXI4_if.MASTER` and `APB_if.SLAVE` interfaces |
| Known bugs (site) | 7 |

License: the archive has no license file. The MAS is marked "Internal Use Only" and the
ARM PDFs carry proprietary notices. Don't redistribute them.

The ARM protocol PDFs are not yet read in full.

## Spec ambiguities noted on first read

- The MAS is "abstracted from RTL" (§1, revision history) and leaves register bit
  layouts "implementation-defined" (§11.2). Only the IP-XACT XML gives bit fields,
  a 0x100 channel stride, and a global block at 0xF00.
- Status semantics conflict. The MAS (§8.1, site text) says DONE/ERROR are "sticky".
  The XML says CHANNEL_STATUS DONE/ERROR are read-to-clear, and IRQ_STATUS reads clear
  "back to the current live IRQ state".
- START appears twice: CHANNEL_CONTROL bit 4 and SYNC_LATCH bit 0 write-one (XML only).
- LENGTH_BYTES saturates above 1,048,576 (XML only). The MAS calls the block cap
  "implementation-defined". Packet-mode semantics are only "packet-aligned operation
  based on the AXI data bus granularity" (§6.1).
- Error codes: ERR_CODE is 8 bits, but its values aren't enumerated. Zero length
  is the only named configuration error.
- The base MAS references AXI4 and the addendum adds IDs, but the supplied AXI PDF
  is v1.0 (2004).
- The addendum says one descriptor executes at a time and all outstanding
  transactions share one ID.
