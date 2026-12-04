/*
 * axi_nic_fabric_top
 *
 * ARM-NIC-450-style AXI4 interconnect: 6 subordinate (slave) ports -> 3 manager
 * (master) ports, address-routed all-to-all.  Wraps the Forencich `axi_crossbar`
 * (DATA_WIDTH=512, ADDR_WIDTH=40, S_COUNT=6, M_COUNT=3, slave ID_WIDTH=4).
 *
 *  - Slave ports 2/3/4 (128b/256b/256b) up-convert to 512b via `axi_adapter`.
 *  - Slave ports 0/1/5 (512b) connect directly.
 *  - Master ID width (crossbar) = 4 + clog2(6) = 7; zero-extended to the per-
 *    manager target width (14/18) on outputs, low 7 bits sliced back on B/R IDs.
 *
 * Single clock/reset domain: clk / rst (active-high), matching Forencich RTL.
 * Generated wrapper - do not hand-edit; see specs/.
 */
`timescale 1ns / 1ps
`default_nettype none

module axi_nic_fabric_top (
    input  wire clk,
    input  wire rst,

    // ---- Slave port 0: AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0  (DATA=512, ID=4) ----
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWID,
    input  wire [39:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWADDR,
    input  wire [7:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWLEN,
    input  wire [2:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWBURST,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWPROT,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWQOS,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWVALID,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWREADY,
    input  wire [511:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WDATA,
    input  wire [63:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WSTRB,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WLAST,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WVALID,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WREADY,
    output wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_BID,
    output wire [1:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_BRESP,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_BVALID,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_BREADY,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARID,
    input  wire [39:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARADDR,
    input  wire [7:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARLEN,
    input  wire [2:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARBURST,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARPROT,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARQOS,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARVALID,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARREADY,
    output wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RID,
    output wire [511:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RDATA,
    output wire [1:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RRESP,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RLAST,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RVALID,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RREADY,
    // ---- Slave port 1: AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1  (DATA=512, ID=4) ----
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWID,
    input  wire [39:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWADDR,
    input  wire [7:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWLEN,
    input  wire [2:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWBURST,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWPROT,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWQOS,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWVALID,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWREADY,
    input  wire [511:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WDATA,
    input  wire [63:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WSTRB,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WLAST,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WVALID,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WREADY,
    output wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_BID,
    output wire [1:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_BRESP,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_BVALID,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_BREADY,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARID,
    input  wire [39:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARADDR,
    input  wire [7:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARLEN,
    input  wire [2:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARBURST,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARPROT,
    input  wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARQOS,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARVALID,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARREADY,
    output wire [3:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RID,
    output wire [511:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RDATA,
    output wire [1:0] AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RRESP,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RLAST,
    output wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RVALID,
    input  wire AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RREADY,
    // ---- Slave port 2: AXI_SLAVE_IFS_NIC_FEACE_AXIM  (DATA=128, ID=4) ----
    input  wire [3:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWID,
    input  wire [39:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWADDR,
    input  wire [7:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWLEN,
    input  wire [2:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWBURST,
    input  wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWPROT,
    input  wire [3:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWQOS,
    input  wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWVALID,
    output wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWREADY,
    input  wire [127:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_WDATA,
    input  wire [15:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_WSTRB,
    input  wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_WLAST,
    input  wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_WVALID,
    output wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_WREADY,
    output wire [3:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_BID,
    output wire [1:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_BRESP,
    output wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_BVALID,
    input  wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_BREADY,
    input  wire [3:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARID,
    input  wire [39:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARADDR,
    input  wire [7:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARLEN,
    input  wire [2:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARBURST,
    input  wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARPROT,
    input  wire [3:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARQOS,
    input  wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARVALID,
    output wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARREADY,
    output wire [3:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_RID,
    output wire [127:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_RDATA,
    output wire [1:0] AXI_SLAVE_IFS_NIC_FEACE_AXIM_RRESP,
    output wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_RLAST,
    output wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_RVALID,
    input  wire AXI_SLAVE_IFS_NIC_FEACE_AXIM_RREADY,
    // ---- Slave port 3: AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR  (DATA=256, ID=4) ----
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWID,
    input  wire [39:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWADDR,
    input  wire [7:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWLEN,
    input  wire [2:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWBURST,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWPROT,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWQOS,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWVALID,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWREADY,
    input  wire [255:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WDATA,
    input  wire [31:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WSTRB,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WLAST,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WVALID,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WREADY,
    output wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_BID,
    output wire [1:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_BRESP,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_BVALID,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_BREADY,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARID,
    input  wire [39:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARADDR,
    input  wire [7:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARLEN,
    input  wire [2:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARBURST,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARPROT,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARQOS,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARVALID,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARREADY,
    output wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RID,
    output wire [255:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RDATA,
    output wire [1:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RRESP,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RLAST,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RVALID,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RREADY,
    // ---- Slave port 4: AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD  (DATA=256, ID=4) ----
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWID,
    input  wire [39:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWADDR,
    input  wire [7:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWLEN,
    input  wire [2:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWBURST,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWPROT,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWQOS,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWVALID,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWREADY,
    input  wire [255:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WDATA,
    input  wire [31:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WSTRB,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WLAST,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WVALID,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WREADY,
    output wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_BID,
    output wire [1:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_BRESP,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_BVALID,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_BREADY,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARID,
    input  wire [39:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARADDR,
    input  wire [7:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARLEN,
    input  wire [2:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARBURST,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARPROT,
    input  wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARQOS,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARVALID,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARREADY,
    output wire [3:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RID,
    output wire [255:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RDATA,
    output wire [1:0] AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RRESP,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RLAST,
    output wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RVALID,
    input  wire AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RREADY,
    // ---- Slave port 5: AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0  (DATA=512, ID=4) ----
    input  wire [3:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWID,
    input  wire [39:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWADDR,
    input  wire [7:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWLEN,
    input  wire [2:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWBURST,
    input  wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWPROT,
    input  wire [3:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWQOS,
    input  wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWVALID,
    output wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWREADY,
    input  wire [511:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WDATA,
    input  wire [63:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WSTRB,
    input  wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WLAST,
    input  wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WVALID,
    output wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WREADY,
    output wire [3:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_BID,
    output wire [1:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_BRESP,
    output wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_BVALID,
    input  wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_BREADY,
    input  wire [3:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARID,
    input  wire [39:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARADDR,
    input  wire [7:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARLEN,
    input  wire [2:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARSIZE,
    input  wire [1:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARBURST,
    input  wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARLOCK,
    input  wire [3:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARCACHE,
    input  wire [2:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARPROT,
    input  wire [3:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARQOS,
    input  wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARVALID,
    output wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARREADY,
    output wire [3:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RID,
    output wire [511:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RDATA,
    output wire [1:0] AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RRESP,
    output wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RLAST,
    output wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RVALID,
    input  wire AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RREADY,
    // ---- Master port 0: AXI_MASTER_IFM_NIC_FEBM_AXI4  (DATA=512, ID=14) ----
    output wire [13:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_AWID,
    output wire [39:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_AWADDR,
    output wire [7:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_AWLEN,
    output wire [2:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_AWSIZE,
    output wire [1:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_AWBURST,
    output wire AXI_MASTER_IFM_NIC_FEBM_AXI4_AWLOCK,
    output wire [3:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_AWCACHE,
    output wire [2:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_AWPROT,
    output wire [3:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_AWQOS,
    output wire AXI_MASTER_IFM_NIC_FEBM_AXI4_AWVALID,
    input  wire AXI_MASTER_IFM_NIC_FEBM_AXI4_AWREADY,
    output wire [511:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_WDATA,
    output wire [63:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_WSTRB,
    output wire AXI_MASTER_IFM_NIC_FEBM_AXI4_WLAST,
    output wire AXI_MASTER_IFM_NIC_FEBM_AXI4_WVALID,
    input  wire AXI_MASTER_IFM_NIC_FEBM_AXI4_WREADY,
    input  wire [13:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_BID,
    input  wire [1:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_BRESP,
    input  wire AXI_MASTER_IFM_NIC_FEBM_AXI4_BVALID,
    output wire AXI_MASTER_IFM_NIC_FEBM_AXI4_BREADY,
    output wire [13:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_ARID,
    output wire [39:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_ARADDR,
    output wire [7:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_ARLEN,
    output wire [2:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_ARSIZE,
    output wire [1:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_ARBURST,
    output wire AXI_MASTER_IFM_NIC_FEBM_AXI4_ARLOCK,
    output wire [3:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_ARCACHE,
    output wire [2:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_ARPROT,
    output wire [3:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_ARQOS,
    output wire AXI_MASTER_IFM_NIC_FEBM_AXI4_ARVALID,
    input  wire AXI_MASTER_IFM_NIC_FEBM_AXI4_ARREADY,
    input  wire [13:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_RID,
    input  wire [511:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_RDATA,
    input  wire [1:0] AXI_MASTER_IFM_NIC_FEBM_AXI4_RRESP,
    input  wire AXI_MASTER_IFM_NIC_FEBM_AXI4_RLAST,
    input  wire AXI_MASTER_IFM_NIC_FEBM_AXI4_RVALID,
    output wire AXI_MASTER_IFM_NIC_FEBM_AXI4_RREADY,
    // ---- Master port 1: AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM  (DATA=512, ID=18) ----
    output wire [17:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWID,
    output wire [39:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWADDR,
    output wire [7:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWLEN,
    output wire [2:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWSIZE,
    output wire [1:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWBURST,
    output wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWLOCK,
    output wire [3:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWCACHE,
    output wire [2:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWPROT,
    output wire [3:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWQOS,
    output wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWVALID,
    input  wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWREADY,
    output wire [511:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WDATA,
    output wire [63:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WSTRB,
    output wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WLAST,
    output wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WVALID,
    input  wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WREADY,
    input  wire [17:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_BID,
    input  wire [1:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_BRESP,
    input  wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_BVALID,
    output wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_BREADY,
    output wire [17:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARID,
    output wire [39:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARADDR,
    output wire [7:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARLEN,
    output wire [2:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARSIZE,
    output wire [1:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARBURST,
    output wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARLOCK,
    output wire [3:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARCACHE,
    output wire [2:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARPROT,
    output wire [3:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARQOS,
    output wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARVALID,
    input  wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARREADY,
    input  wire [17:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RID,
    input  wire [511:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RDATA,
    input  wire [1:0] AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RRESP,
    input  wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RLAST,
    input  wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RVALID,
    output wire AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RREADY,
    // ---- Master port 2: AXI_MASTER_IFM_NIC_DPS_ASLV1  (DATA=512, ID=18) ----
    output wire [17:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_AWID,
    output wire [39:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_AWADDR,
    output wire [7:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_AWLEN,
    output wire [2:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_AWSIZE,
    output wire [1:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_AWBURST,
    output wire AXI_MASTER_IFM_NIC_DPS_ASLV1_AWLOCK,
    output wire [3:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_AWCACHE,
    output wire [2:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_AWPROT,
    output wire [3:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_AWQOS,
    output wire AXI_MASTER_IFM_NIC_DPS_ASLV1_AWVALID,
    input  wire AXI_MASTER_IFM_NIC_DPS_ASLV1_AWREADY,
    output wire [511:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_WDATA,
    output wire [63:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_WSTRB,
    output wire AXI_MASTER_IFM_NIC_DPS_ASLV1_WLAST,
    output wire AXI_MASTER_IFM_NIC_DPS_ASLV1_WVALID,
    input  wire AXI_MASTER_IFM_NIC_DPS_ASLV1_WREADY,
    input  wire [17:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_BID,
    input  wire [1:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_BRESP,
    input  wire AXI_MASTER_IFM_NIC_DPS_ASLV1_BVALID,
    output wire AXI_MASTER_IFM_NIC_DPS_ASLV1_BREADY,
    output wire [17:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_ARID,
    output wire [39:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_ARADDR,
    output wire [7:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_ARLEN,
    output wire [2:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_ARSIZE,
    output wire [1:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_ARBURST,
    output wire AXI_MASTER_IFM_NIC_DPS_ASLV1_ARLOCK,
    output wire [3:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_ARCACHE,
    output wire [2:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_ARPROT,
    output wire [3:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_ARQOS,
    output wire AXI_MASTER_IFM_NIC_DPS_ASLV1_ARVALID,
    input  wire AXI_MASTER_IFM_NIC_DPS_ASLV1_ARREADY,
    input  wire [17:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_RID,
    input  wire [511:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_RDATA,
    input  wire [1:0] AXI_MASTER_IFM_NIC_DPS_ASLV1_RRESP,
    input  wire AXI_MASTER_IFM_NIC_DPS_ASLV1_RLAST,
    input  wire AXI_MASTER_IFM_NIC_DPS_ASLV1_RVALID,
    output wire AXI_MASTER_IFM_NIC_DPS_ASLV1_RREADY
);

    localparam S_COUNT    = 6;
    localparam M_COUNT    = 3;
    localparam DATA_WIDTH = 512;
    localparam ADDR_WIDTH = 40;
    localparam STRB_WIDTH = DATA_WIDTH/8;
    localparam S_ID_WIDTH = 4;
    localparam M_ID_WIDTH = S_ID_WIDTH + 3; // 4 + clog2(6) = 7

    // ---- crossbar slave-side (s_axi_*) concatenated buses ----
    wire [23:0] xs_awid;
    wire [239:0] xs_awaddr;
    wire [47:0] xs_awlen;
    wire [17:0] xs_awsize;
    wire [11:0] xs_awburst;
    wire [5:0] xs_awlock;
    wire [23:0] xs_awcache;
    wire [17:0] xs_awprot;
    wire [23:0] xs_awqos;
    wire [5:0] xs_awvalid;
    wire [5:0] xs_awready;
    wire [3071:0] xs_wdata;
    wire [383:0] xs_wstrb;
    wire [5:0] xs_wlast;
    wire [5:0] xs_wvalid;
    wire [5:0] xs_wready;
    wire [23:0] xs_bid;
    wire [11:0] xs_bresp;
    wire [5:0] xs_bvalid;
    wire [5:0] xs_bready;
    wire [23:0] xs_arid;
    wire [239:0] xs_araddr;
    wire [47:0] xs_arlen;
    wire [17:0] xs_arsize;
    wire [11:0] xs_arburst;
    wire [5:0] xs_arlock;
    wire [23:0] xs_arcache;
    wire [17:0] xs_arprot;
    wire [23:0] xs_arqos;
    wire [5:0] xs_arvalid;
    wire [5:0] xs_arready;
    wire [23:0] xs_rid;
    wire [3071:0] xs_rdata;
    wire [11:0] xs_rresp;
    wire [5:0] xs_rlast;
    wire [5:0] xs_rvalid;
    wire [5:0] xs_rready;

    // ---- crossbar master-side (m_axi_*) concatenated buses ----
    wire [20:0] xm_awid;
    wire [119:0] xm_awaddr;
    wire [23:0] xm_awlen;
    wire [8:0] xm_awsize;
    wire [5:0] xm_awburst;
    wire [2:0] xm_awlock;
    wire [11:0] xm_awcache;
    wire [8:0] xm_awprot;
    wire [11:0] xm_awqos;
    wire [2:0] xm_awvalid;
    wire [2:0] xm_awready;
    wire [1535:0] xm_wdata;
    wire [191:0] xm_wstrb;
    wire [2:0] xm_wlast;
    wire [2:0] xm_wvalid;
    wire [2:0] xm_wready;
    wire [20:0] xm_bid;
    wire [5:0] xm_bresp;
    wire [2:0] xm_bvalid;
    wire [2:0] xm_bready;
    wire [20:0] xm_arid;
    wire [119:0] xm_araddr;
    wire [23:0] xm_arlen;
    wire [8:0] xm_arsize;
    wire [5:0] xm_arburst;
    wire [2:0] xm_arlock;
    wire [11:0] xm_arcache;
    wire [8:0] xm_arprot;
    wire [11:0] xm_arqos;
    wire [2:0] xm_arvalid;
    wire [2:0] xm_arready;
    wire [20:0] xm_rid;
    wire [1535:0] xm_rdata;
    wire [5:0] xm_rresp;
    wire [2:0] xm_rlast;
    wire [2:0] xm_rvalid;
    wire [2:0] xm_rready;
    wire [M_COUNT*4-1:0] xm_awregion; // unused (no region on external ports)
    wire [M_COUNT*4-1:0] xm_arregion;

    // ---- Slave port 0 (AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0) direct 512b connection ----
    assign xs_awid[0*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWID;
    assign xs_awaddr[0*40 +: 40] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWADDR;
    assign xs_awlen[0*8 +: 8] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWLEN;
    assign xs_awsize[0*3 +: 3] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWSIZE;
    assign xs_awburst[0*2 +: 2] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWBURST;
    assign xs_awlock[0] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWLOCK;
    assign xs_awcache[0*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWCACHE;
    assign xs_awprot[0*3 +: 3] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWPROT;
    assign xs_awqos[0*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWQOS;
    assign xs_awvalid[0] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWVALID;
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_AWREADY = xs_awready[0];
    assign xs_wdata[0*512 +: 512] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WDATA;
    assign xs_wstrb[0*64 +: 64] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WSTRB;
    assign xs_wlast[0] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WLAST;
    assign xs_wvalid[0] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WVALID;
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_WREADY = xs_wready[0];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_BID = xs_bid[0*4 +: 4];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_BRESP = xs_bresp[0*2 +: 2];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_BVALID = xs_bvalid[0];
    assign xs_bready[0] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_BREADY;
    assign xs_arid[0*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARID;
    assign xs_araddr[0*40 +: 40] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARADDR;
    assign xs_arlen[0*8 +: 8] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARLEN;
    assign xs_arsize[0*3 +: 3] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARSIZE;
    assign xs_arburst[0*2 +: 2] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARBURST;
    assign xs_arlock[0] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARLOCK;
    assign xs_arcache[0*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARCACHE;
    assign xs_arprot[0*3 +: 3] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARPROT;
    assign xs_arqos[0*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARQOS;
    assign xs_arvalid[0] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARVALID;
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_ARREADY = xs_arready[0];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RID = xs_rid[0*4 +: 4];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RDATA = xs_rdata[0*512 +: 512];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RRESP = xs_rresp[0*2 +: 2];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RLAST = xs_rlast[0];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RVALID = xs_rvalid[0];
    assign xs_rready[0] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M0_RREADY;

    // ---- Slave port 1 (AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1) direct 512b connection ----
    assign xs_awid[1*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWID;
    assign xs_awaddr[1*40 +: 40] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWADDR;
    assign xs_awlen[1*8 +: 8] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWLEN;
    assign xs_awsize[1*3 +: 3] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWSIZE;
    assign xs_awburst[1*2 +: 2] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWBURST;
    assign xs_awlock[1] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWLOCK;
    assign xs_awcache[1*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWCACHE;
    assign xs_awprot[1*3 +: 3] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWPROT;
    assign xs_awqos[1*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWQOS;
    assign xs_awvalid[1] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWVALID;
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_AWREADY = xs_awready[1];
    assign xs_wdata[1*512 +: 512] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WDATA;
    assign xs_wstrb[1*64 +: 64] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WSTRB;
    assign xs_wlast[1] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WLAST;
    assign xs_wvalid[1] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WVALID;
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_WREADY = xs_wready[1];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_BID = xs_bid[1*4 +: 4];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_BRESP = xs_bresp[1*2 +: 2];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_BVALID = xs_bvalid[1];
    assign xs_bready[1] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_BREADY;
    assign xs_arid[1*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARID;
    assign xs_araddr[1*40 +: 40] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARADDR;
    assign xs_arlen[1*8 +: 8] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARLEN;
    assign xs_arsize[1*3 +: 3] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARSIZE;
    assign xs_arburst[1*2 +: 2] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARBURST;
    assign xs_arlock[1] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARLOCK;
    assign xs_arcache[1*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARCACHE;
    assign xs_arprot[1*3 +: 3] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARPROT;
    assign xs_arqos[1*4 +: 4] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARQOS;
    assign xs_arvalid[1] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARVALID;
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_ARREADY = xs_arready[1];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RID = xs_rid[1*4 +: 4];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RDATA = xs_rdata[1*512 +: 512];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RRESP = xs_rresp[1*2 +: 2];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RLAST = xs_rlast[1];
    assign AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RVALID = xs_rvalid[1];
    assign xs_rready[1] = AXI_SLAVE_IFS_FIS_NIC_NVME_DMA_M1_RREADY;

    // ---- Slave port 5 (AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0) direct 512b connection ----
    assign xs_awid[5*4 +: 4] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWID;
    assign xs_awaddr[5*40 +: 40] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWADDR;
    assign xs_awlen[5*8 +: 8] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWLEN;
    assign xs_awsize[5*3 +: 3] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWSIZE;
    assign xs_awburst[5*2 +: 2] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWBURST;
    assign xs_awlock[5] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWLOCK;
    assign xs_awcache[5*4 +: 4] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWCACHE;
    assign xs_awprot[5*3 +: 3] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWPROT;
    assign xs_awqos[5*4 +: 4] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWQOS;
    assign xs_awvalid[5] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWVALID;
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_AWREADY = xs_awready[5];
    assign xs_wdata[5*512 +: 512] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WDATA;
    assign xs_wstrb[5*64 +: 64] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WSTRB;
    assign xs_wlast[5] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WLAST;
    assign xs_wvalid[5] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WVALID;
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_WREADY = xs_wready[5];
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_BID = xs_bid[5*4 +: 4];
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_BRESP = xs_bresp[5*2 +: 2];
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_BVALID = xs_bvalid[5];
    assign xs_bready[5] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_BREADY;
    assign xs_arid[5*4 +: 4] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARID;
    assign xs_araddr[5*40 +: 40] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARADDR;
    assign xs_arlen[5*8 +: 8] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARLEN;
    assign xs_arsize[5*3 +: 3] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARSIZE;
    assign xs_arburst[5*2 +: 2] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARBURST;
    assign xs_arlock[5] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARLOCK;
    assign xs_arcache[5*4 +: 4] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARCACHE;
    assign xs_arprot[5*3 +: 3] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARPROT;
    assign xs_arqos[5*4 +: 4] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARQOS;
    assign xs_arvalid[5] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARVALID;
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_ARREADY = xs_arready[5];
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RID = xs_rid[5*4 +: 4];
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RDATA = xs_rdata[5*512 +: 512];
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RRESP = xs_rresp[5*2 +: 2];
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RLAST = xs_rlast[5];
    assign AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RVALID = xs_rvalid[5];
    assign xs_rready[5] = AXI_SLAVE_IFS_BEBM_NIC_AXI4_M0_RREADY;

    // ---- Slave port 2 (AXI_SLAVE_IFS_NIC_FEACE_AXIM) via axi_adapter 128b -> 512b ----
    axi_adapter #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .S_DATA_WIDTH(128),
        .S_STRB_WIDTH(16),
        .M_DATA_WIDTH(DATA_WIDTH),
        .M_STRB_WIDTH(STRB_WIDTH),
        .ID_WIDTH(S_ID_WIDTH),
        .CONVERT_BURST(1),
        .CONVERT_NARROW_BURST(0),
        .FORWARD_ID(1)
    ) adapter_s2 (
        .clk(clk),
        .rst(rst),
        .s_axi_awid(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWID),
        .s_axi_awaddr(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWADDR),
        .s_axi_awlen(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWLEN),
        .s_axi_awsize(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWSIZE),
        .s_axi_awburst(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWBURST),
        .s_axi_awlock(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWLOCK),
        .s_axi_awcache(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWCACHE),
        .s_axi_awprot(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWPROT),
        .s_axi_awqos(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWQOS),
        .s_axi_awvalid(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWVALID),
        .s_axi_awready(AXI_SLAVE_IFS_NIC_FEACE_AXIM_AWREADY),
        .s_axi_wdata(AXI_SLAVE_IFS_NIC_FEACE_AXIM_WDATA),
        .s_axi_wstrb(AXI_SLAVE_IFS_NIC_FEACE_AXIM_WSTRB),
        .s_axi_wlast(AXI_SLAVE_IFS_NIC_FEACE_AXIM_WLAST),
        .s_axi_wvalid(AXI_SLAVE_IFS_NIC_FEACE_AXIM_WVALID),
        .s_axi_wready(AXI_SLAVE_IFS_NIC_FEACE_AXIM_WREADY),
        .s_axi_bid(AXI_SLAVE_IFS_NIC_FEACE_AXIM_BID),
        .s_axi_bresp(AXI_SLAVE_IFS_NIC_FEACE_AXIM_BRESP),
        .s_axi_bvalid(AXI_SLAVE_IFS_NIC_FEACE_AXIM_BVALID),
        .s_axi_bready(AXI_SLAVE_IFS_NIC_FEACE_AXIM_BREADY),
        .s_axi_arid(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARID),
        .s_axi_araddr(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARADDR),
        .s_axi_arlen(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARLEN),
        .s_axi_arsize(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARSIZE),
        .s_axi_arburst(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARBURST),
        .s_axi_arlock(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARLOCK),
        .s_axi_arcache(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARCACHE),
        .s_axi_arprot(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARPROT),
        .s_axi_arqos(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARQOS),
        .s_axi_arvalid(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARVALID),
        .s_axi_arready(AXI_SLAVE_IFS_NIC_FEACE_AXIM_ARREADY),
        .s_axi_rid(AXI_SLAVE_IFS_NIC_FEACE_AXIM_RID),
        .s_axi_rdata(AXI_SLAVE_IFS_NIC_FEACE_AXIM_RDATA),
        .s_axi_rresp(AXI_SLAVE_IFS_NIC_FEACE_AXIM_RRESP),
        .s_axi_rlast(AXI_SLAVE_IFS_NIC_FEACE_AXIM_RLAST),
        .s_axi_rvalid(AXI_SLAVE_IFS_NIC_FEACE_AXIM_RVALID),
        .s_axi_rready(AXI_SLAVE_IFS_NIC_FEACE_AXIM_RREADY),
        .s_axi_awregion(4'd0),
        .s_axi_arregion(4'd0),
        .s_axi_awuser(1'b0),
        .s_axi_wuser(1'b0),
        .s_axi_aruser(1'b0),
        .s_axi_buser(),
        .s_axi_ruser(),
        .m_axi_awid(xs_awid[2*4 +: 4]),
        .m_axi_awaddr(xs_awaddr[2*40 +: 40]),
        .m_axi_awlen(xs_awlen[2*8 +: 8]),
        .m_axi_awsize(xs_awsize[2*3 +: 3]),
        .m_axi_awburst(xs_awburst[2*2 +: 2]),
        .m_axi_awlock(xs_awlock[2]),
        .m_axi_awcache(xs_awcache[2*4 +: 4]),
        .m_axi_awprot(xs_awprot[2*3 +: 3]),
        .m_axi_awqos(xs_awqos[2*4 +: 4]),
        .m_axi_awvalid(xs_awvalid[2]),
        .m_axi_awready(xs_awready[2]),
        .m_axi_wdata(xs_wdata[2*512 +: 512]),
        .m_axi_wstrb(xs_wstrb[2*64 +: 64]),
        .m_axi_wlast(xs_wlast[2]),
        .m_axi_wvalid(xs_wvalid[2]),
        .m_axi_wready(xs_wready[2]),
        .m_axi_bid(xs_bid[2*4 +: 4]),
        .m_axi_bresp(xs_bresp[2*2 +: 2]),
        .m_axi_bvalid(xs_bvalid[2]),
        .m_axi_bready(xs_bready[2]),
        .m_axi_arid(xs_arid[2*4 +: 4]),
        .m_axi_araddr(xs_araddr[2*40 +: 40]),
        .m_axi_arlen(xs_arlen[2*8 +: 8]),
        .m_axi_arsize(xs_arsize[2*3 +: 3]),
        .m_axi_arburst(xs_arburst[2*2 +: 2]),
        .m_axi_arlock(xs_arlock[2]),
        .m_axi_arcache(xs_arcache[2*4 +: 4]),
        .m_axi_arprot(xs_arprot[2*3 +: 3]),
        .m_axi_arqos(xs_arqos[2*4 +: 4]),
        .m_axi_arvalid(xs_arvalid[2]),
        .m_axi_arready(xs_arready[2]),
        .m_axi_rid(xs_rid[2*4 +: 4]),
        .m_axi_rdata(xs_rdata[2*512 +: 512]),
        .m_axi_rresp(xs_rresp[2*2 +: 2]),
        .m_axi_rlast(xs_rlast[2]),
        .m_axi_rvalid(xs_rvalid[2]),
        .m_axi_rready(xs_rready[2]),
        .m_axi_awregion(),
        .m_axi_arregion(),
        .m_axi_awuser(),
        .m_axi_wuser(),
        .m_axi_aruser(),
        .m_axi_buser(1'b0),
        .m_axi_ruser(1'b0)
    );

    // ---- Slave port 3 (AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR) via axi_adapter 256b -> 512b ----
    axi_adapter #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .S_DATA_WIDTH(256),
        .S_STRB_WIDTH(32),
        .M_DATA_WIDTH(DATA_WIDTH),
        .M_STRB_WIDTH(STRB_WIDTH),
        .ID_WIDTH(S_ID_WIDTH),
        .CONVERT_BURST(1),
        .CONVERT_NARROW_BURST(0),
        .FORWARD_ID(1)
    ) adapter_s3 (
        .clk(clk),
        .rst(rst),
        .s_axi_awid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWID),
        .s_axi_awaddr(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWADDR),
        .s_axi_awlen(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWLEN),
        .s_axi_awsize(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWSIZE),
        .s_axi_awburst(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWBURST),
        .s_axi_awlock(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWLOCK),
        .s_axi_awcache(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWCACHE),
        .s_axi_awprot(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWPROT),
        .s_axi_awqos(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWQOS),
        .s_axi_awvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWVALID),
        .s_axi_awready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_AWREADY),
        .s_axi_wdata(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WDATA),
        .s_axi_wstrb(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WSTRB),
        .s_axi_wlast(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WLAST),
        .s_axi_wvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WVALID),
        .s_axi_wready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_WREADY),
        .s_axi_bid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_BID),
        .s_axi_bresp(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_BRESP),
        .s_axi_bvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_BVALID),
        .s_axi_bready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_BREADY),
        .s_axi_arid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARID),
        .s_axi_araddr(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARADDR),
        .s_axi_arlen(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARLEN),
        .s_axi_arsize(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARSIZE),
        .s_axi_arburst(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARBURST),
        .s_axi_arlock(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARLOCK),
        .s_axi_arcache(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARCACHE),
        .s_axi_arprot(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARPROT),
        .s_axi_arqos(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARQOS),
        .s_axi_arvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARVALID),
        .s_axi_arready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_ARREADY),
        .s_axi_rid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RID),
        .s_axi_rdata(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RDATA),
        .s_axi_rresp(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RRESP),
        .s_axi_rlast(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RLAST),
        .s_axi_rvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RVALID),
        .s_axi_rready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_WR_RREADY),
        .s_axi_awregion(4'd0),
        .s_axi_arregion(4'd0),
        .s_axi_awuser(1'b0),
        .s_axi_wuser(1'b0),
        .s_axi_aruser(1'b0),
        .s_axi_buser(),
        .s_axi_ruser(),
        .m_axi_awid(xs_awid[3*4 +: 4]),
        .m_axi_awaddr(xs_awaddr[3*40 +: 40]),
        .m_axi_awlen(xs_awlen[3*8 +: 8]),
        .m_axi_awsize(xs_awsize[3*3 +: 3]),
        .m_axi_awburst(xs_awburst[3*2 +: 2]),
        .m_axi_awlock(xs_awlock[3]),
        .m_axi_awcache(xs_awcache[3*4 +: 4]),
        .m_axi_awprot(xs_awprot[3*3 +: 3]),
        .m_axi_awqos(xs_awqos[3*4 +: 4]),
        .m_axi_awvalid(xs_awvalid[3]),
        .m_axi_awready(xs_awready[3]),
        .m_axi_wdata(xs_wdata[3*512 +: 512]),
        .m_axi_wstrb(xs_wstrb[3*64 +: 64]),
        .m_axi_wlast(xs_wlast[3]),
        .m_axi_wvalid(xs_wvalid[3]),
        .m_axi_wready(xs_wready[3]),
        .m_axi_bid(xs_bid[3*4 +: 4]),
        .m_axi_bresp(xs_bresp[3*2 +: 2]),
        .m_axi_bvalid(xs_bvalid[3]),
        .m_axi_bready(xs_bready[3]),
        .m_axi_arid(xs_arid[3*4 +: 4]),
        .m_axi_araddr(xs_araddr[3*40 +: 40]),
        .m_axi_arlen(xs_arlen[3*8 +: 8]),
        .m_axi_arsize(xs_arsize[3*3 +: 3]),
        .m_axi_arburst(xs_arburst[3*2 +: 2]),
        .m_axi_arlock(xs_arlock[3]),
        .m_axi_arcache(xs_arcache[3*4 +: 4]),
        .m_axi_arprot(xs_arprot[3*3 +: 3]),
        .m_axi_arqos(xs_arqos[3*4 +: 4]),
        .m_axi_arvalid(xs_arvalid[3]),
        .m_axi_arready(xs_arready[3]),
        .m_axi_rid(xs_rid[3*4 +: 4]),
        .m_axi_rdata(xs_rdata[3*512 +: 512]),
        .m_axi_rresp(xs_rresp[3*2 +: 2]),
        .m_axi_rlast(xs_rlast[3]),
        .m_axi_rvalid(xs_rvalid[3]),
        .m_axi_rready(xs_rready[3]),
        .m_axi_awregion(),
        .m_axi_arregion(),
        .m_axi_awuser(),
        .m_axi_wuser(),
        .m_axi_aruser(),
        .m_axi_buser(1'b0),
        .m_axi_ruser(1'b0)
    );

    // ---- Slave port 4 (AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD) via axi_adapter 256b -> 512b ----
    axi_adapter #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .S_DATA_WIDTH(256),
        .S_STRB_WIDTH(32),
        .M_DATA_WIDTH(DATA_WIDTH),
        .M_STRB_WIDTH(STRB_WIDTH),
        .ID_WIDTH(S_ID_WIDTH),
        .CONVERT_BURST(1),
        .CONVERT_NARROW_BURST(0),
        .FORWARD_ID(1)
    ) adapter_s4 (
        .clk(clk),
        .rst(rst),
        .s_axi_awid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWID),
        .s_axi_awaddr(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWADDR),
        .s_axi_awlen(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWLEN),
        .s_axi_awsize(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWSIZE),
        .s_axi_awburst(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWBURST),
        .s_axi_awlock(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWLOCK),
        .s_axi_awcache(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWCACHE),
        .s_axi_awprot(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWPROT),
        .s_axi_awqos(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWQOS),
        .s_axi_awvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWVALID),
        .s_axi_awready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_AWREADY),
        .s_axi_wdata(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WDATA),
        .s_axi_wstrb(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WSTRB),
        .s_axi_wlast(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WLAST),
        .s_axi_wvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WVALID),
        .s_axi_wready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_WREADY),
        .s_axi_bid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_BID),
        .s_axi_bresp(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_BRESP),
        .s_axi_bvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_BVALID),
        .s_axi_bready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_BREADY),
        .s_axi_arid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARID),
        .s_axi_araddr(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARADDR),
        .s_axi_arlen(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARLEN),
        .s_axi_arsize(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARSIZE),
        .s_axi_arburst(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARBURST),
        .s_axi_arlock(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARLOCK),
        .s_axi_arcache(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARCACHE),
        .s_axi_arprot(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARPROT),
        .s_axi_arqos(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARQOS),
        .s_axi_arvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARVALID),
        .s_axi_arready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_ARREADY),
        .s_axi_rid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RID),
        .s_axi_rdata(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RDATA),
        .s_axi_rresp(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RRESP),
        .s_axi_rlast(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RLAST),
        .s_axi_rvalid(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RVALID),
        .s_axi_rready(AXI_SLAVE_IFS_BEACE_NIC_M_IF_RD_RREADY),
        .s_axi_awregion(4'd0),
        .s_axi_arregion(4'd0),
        .s_axi_awuser(1'b0),
        .s_axi_wuser(1'b0),
        .s_axi_aruser(1'b0),
        .s_axi_buser(),
        .s_axi_ruser(),
        .m_axi_awid(xs_awid[4*4 +: 4]),
        .m_axi_awaddr(xs_awaddr[4*40 +: 40]),
        .m_axi_awlen(xs_awlen[4*8 +: 8]),
        .m_axi_awsize(xs_awsize[4*3 +: 3]),
        .m_axi_awburst(xs_awburst[4*2 +: 2]),
        .m_axi_awlock(xs_awlock[4]),
        .m_axi_awcache(xs_awcache[4*4 +: 4]),
        .m_axi_awprot(xs_awprot[4*3 +: 3]),
        .m_axi_awqos(xs_awqos[4*4 +: 4]),
        .m_axi_awvalid(xs_awvalid[4]),
        .m_axi_awready(xs_awready[4]),
        .m_axi_wdata(xs_wdata[4*512 +: 512]),
        .m_axi_wstrb(xs_wstrb[4*64 +: 64]),
        .m_axi_wlast(xs_wlast[4]),
        .m_axi_wvalid(xs_wvalid[4]),
        .m_axi_wready(xs_wready[4]),
        .m_axi_bid(xs_bid[4*4 +: 4]),
        .m_axi_bresp(xs_bresp[4*2 +: 2]),
        .m_axi_bvalid(xs_bvalid[4]),
        .m_axi_bready(xs_bready[4]),
        .m_axi_arid(xs_arid[4*4 +: 4]),
        .m_axi_araddr(xs_araddr[4*40 +: 40]),
        .m_axi_arlen(xs_arlen[4*8 +: 8]),
        .m_axi_arsize(xs_arsize[4*3 +: 3]),
        .m_axi_arburst(xs_arburst[4*2 +: 2]),
        .m_axi_arlock(xs_arlock[4]),
        .m_axi_arcache(xs_arcache[4*4 +: 4]),
        .m_axi_arprot(xs_arprot[4*3 +: 3]),
        .m_axi_arqos(xs_arqos[4*4 +: 4]),
        .m_axi_arvalid(xs_arvalid[4]),
        .m_axi_arready(xs_arready[4]),
        .m_axi_rid(xs_rid[4*4 +: 4]),
        .m_axi_rdata(xs_rdata[4*512 +: 512]),
        .m_axi_rresp(xs_rresp[4*2 +: 2]),
        .m_axi_rlast(xs_rlast[4]),
        .m_axi_rvalid(xs_rvalid[4]),
        .m_axi_rready(xs_rready[4]),
        .m_axi_awregion(),
        .m_axi_arregion(),
        .m_axi_awuser(),
        .m_axi_wuser(),
        .m_axi_aruser(),
        .m_axi_buser(1'b0),
        .m_axi_ruser(1'b0)
    );

    // ---- Master port 0 (AXI_MASTER_IFM_NIC_FEBM_AXI4) ID 7b -> 14b ----
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWID = {{7{1'b0}}, xm_awid[0*7 +: 7]};
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWADDR = xm_awaddr[0*40 +: 40];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWLEN = xm_awlen[0*8 +: 8];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWSIZE = xm_awsize[0*3 +: 3];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWBURST = xm_awburst[0*2 +: 2];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWLOCK = xm_awlock[0];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWCACHE = xm_awcache[0*4 +: 4];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWPROT = xm_awprot[0*3 +: 3];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWQOS = xm_awqos[0*4 +: 4];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWVALID = xm_awvalid[0];
    assign xm_awready[0] = AXI_MASTER_IFM_NIC_FEBM_AXI4_AWREADY;
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_WDATA = xm_wdata[0*512 +: 512];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_WSTRB = xm_wstrb[0*64 +: 64];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_WLAST = xm_wlast[0];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_WVALID = xm_wvalid[0];
    assign xm_wready[0] = AXI_MASTER_IFM_NIC_FEBM_AXI4_WREADY;
    assign xm_bid[0*7 +: 7] = AXI_MASTER_IFM_NIC_FEBM_AXI4_BID[6:0];
    assign xm_bresp[0*2 +: 2] = AXI_MASTER_IFM_NIC_FEBM_AXI4_BRESP;
    assign xm_bvalid[0] = AXI_MASTER_IFM_NIC_FEBM_AXI4_BVALID;
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_BREADY = xm_bready[0];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARID = {{7{1'b0}}, xm_arid[0*7 +: 7]};
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARADDR = xm_araddr[0*40 +: 40];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARLEN = xm_arlen[0*8 +: 8];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARSIZE = xm_arsize[0*3 +: 3];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARBURST = xm_arburst[0*2 +: 2];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARLOCK = xm_arlock[0];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARCACHE = xm_arcache[0*4 +: 4];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARPROT = xm_arprot[0*3 +: 3];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARQOS = xm_arqos[0*4 +: 4];
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARVALID = xm_arvalid[0];
    assign xm_arready[0] = AXI_MASTER_IFM_NIC_FEBM_AXI4_ARREADY;
    assign xm_rid[0*7 +: 7] = AXI_MASTER_IFM_NIC_FEBM_AXI4_RID[6:0];
    assign xm_rdata[0*512 +: 512] = AXI_MASTER_IFM_NIC_FEBM_AXI4_RDATA;
    assign xm_rresp[0*2 +: 2] = AXI_MASTER_IFM_NIC_FEBM_AXI4_RRESP;
    assign xm_rlast[0] = AXI_MASTER_IFM_NIC_FEBM_AXI4_RLAST;
    assign xm_rvalid[0] = AXI_MASTER_IFM_NIC_FEBM_AXI4_RVALID;
    assign AXI_MASTER_IFM_NIC_FEBM_AXI4_RREADY = xm_rready[0];

    // ---- Master port 1 (AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM) ID 7b -> 18b ----
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWID = {{11{1'b0}}, xm_awid[1*7 +: 7]};
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWADDR = xm_awaddr[1*40 +: 40];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWLEN = xm_awlen[1*8 +: 8];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWSIZE = xm_awsize[1*3 +: 3];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWBURST = xm_awburst[1*2 +: 2];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWLOCK = xm_awlock[1];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWCACHE = xm_awcache[1*4 +: 4];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWPROT = xm_awprot[1*3 +: 3];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWQOS = xm_awqos[1*4 +: 4];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWVALID = xm_awvalid[1];
    assign xm_awready[1] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_AWREADY;
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WDATA = xm_wdata[1*512 +: 512];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WSTRB = xm_wstrb[1*64 +: 64];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WLAST = xm_wlast[1];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WVALID = xm_wvalid[1];
    assign xm_wready[1] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_WREADY;
    assign xm_bid[1*7 +: 7] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_BID[6:0];
    assign xm_bresp[1*2 +: 2] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_BRESP;
    assign xm_bvalid[1] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_BVALID;
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_BREADY = xm_bready[1];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARID = {{11{1'b0}}, xm_arid[1*7 +: 7]};
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARADDR = xm_araddr[1*40 +: 40];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARLEN = xm_arlen[1*8 +: 8];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARSIZE = xm_arsize[1*3 +: 3];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARBURST = xm_arburst[1*2 +: 2];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARLOCK = xm_arlock[1];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARCACHE = xm_arcache[1*4 +: 4];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARPROT = xm_arprot[1*3 +: 3];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARQOS = xm_arqos[1*4 +: 4];
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARVALID = xm_arvalid[1];
    assign xm_arready[1] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_ARREADY;
    assign xm_rid[1*7 +: 7] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RID[6:0];
    assign xm_rdata[1*512 +: 512] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RDATA;
    assign xm_rresp[1*2 +: 2] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RRESP;
    assign xm_rlast[1] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RLAST;
    assign xm_rvalid[1] = AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RVALID;
    assign AXI_MASTER_IFM_NIC_CPUSS_R82_ACELS_TCM_LLRAM_RREADY = xm_rready[1];

    // ---- Master port 2 (AXI_MASTER_IFM_NIC_DPS_ASLV1) ID 7b -> 18b ----
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWID = {{11{1'b0}}, xm_awid[2*7 +: 7]};
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWADDR = xm_awaddr[2*40 +: 40];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWLEN = xm_awlen[2*8 +: 8];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWSIZE = xm_awsize[2*3 +: 3];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWBURST = xm_awburst[2*2 +: 2];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWLOCK = xm_awlock[2];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWCACHE = xm_awcache[2*4 +: 4];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWPROT = xm_awprot[2*3 +: 3];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWQOS = xm_awqos[2*4 +: 4];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWVALID = xm_awvalid[2];
    assign xm_awready[2] = AXI_MASTER_IFM_NIC_DPS_ASLV1_AWREADY;
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_WDATA = xm_wdata[2*512 +: 512];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_WSTRB = xm_wstrb[2*64 +: 64];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_WLAST = xm_wlast[2];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_WVALID = xm_wvalid[2];
    assign xm_wready[2] = AXI_MASTER_IFM_NIC_DPS_ASLV1_WREADY;
    assign xm_bid[2*7 +: 7] = AXI_MASTER_IFM_NIC_DPS_ASLV1_BID[6:0];
    assign xm_bresp[2*2 +: 2] = AXI_MASTER_IFM_NIC_DPS_ASLV1_BRESP;
    assign xm_bvalid[2] = AXI_MASTER_IFM_NIC_DPS_ASLV1_BVALID;
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_BREADY = xm_bready[2];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARID = {{11{1'b0}}, xm_arid[2*7 +: 7]};
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARADDR = xm_araddr[2*40 +: 40];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARLEN = xm_arlen[2*8 +: 8];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARSIZE = xm_arsize[2*3 +: 3];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARBURST = xm_arburst[2*2 +: 2];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARLOCK = xm_arlock[2];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARCACHE = xm_arcache[2*4 +: 4];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARPROT = xm_arprot[2*3 +: 3];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARQOS = xm_arqos[2*4 +: 4];
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_ARVALID = xm_arvalid[2];
    assign xm_arready[2] = AXI_MASTER_IFM_NIC_DPS_ASLV1_ARREADY;
    assign xm_rid[2*7 +: 7] = AXI_MASTER_IFM_NIC_DPS_ASLV1_RID[6:0];
    assign xm_rdata[2*512 +: 512] = AXI_MASTER_IFM_NIC_DPS_ASLV1_RDATA;
    assign xm_rresp[2*2 +: 2] = AXI_MASTER_IFM_NIC_DPS_ASLV1_RRESP;
    assign xm_rlast[2] = AXI_MASTER_IFM_NIC_DPS_ASLV1_RLAST;
    assign xm_rvalid[2] = AXI_MASTER_IFM_NIC_DPS_ASLV1_RVALID;
    assign AXI_MASTER_IFM_NIC_DPS_ASLV1_RREADY = xm_rready[2];

    // ================= crossbar instance =================
    axi_crossbar #(
        .S_COUNT(S_COUNT),
        .M_COUNT(M_COUNT),
        .DATA_WIDTH(DATA_WIDTH),
        .ADDR_WIDTH(ADDR_WIDTH),
        .STRB_WIDTH(STRB_WIDTH),
        .S_ID_WIDTH(S_ID_WIDTH),
        .M_ID_WIDTH(M_ID_WIDTH),
        .AWUSER_ENABLE(0),
        .WUSER_ENABLE(0),
        .BUSER_ENABLE(0),
        .ARUSER_ENABLE(0),
        .RUSER_ENABLE(0),
        .M_REGIONS(1),
        .M_BASE_ADDR({40'h8000000000, 40'h4000000000, 40'h0000000000}),
        .M_ADDR_WIDTH({32'd38, 32'd38, 32'd38})
    ) crossbar_inst (
        .clk(clk),
        .rst(rst),
        .s_axi_awid(xs_awid),
        .s_axi_awaddr(xs_awaddr),
        .s_axi_awlen(xs_awlen),
        .s_axi_awsize(xs_awsize),
        .s_axi_awburst(xs_awburst),
        .s_axi_awlock(xs_awlock),
        .s_axi_awcache(xs_awcache),
        .s_axi_awprot(xs_awprot),
        .s_axi_awqos(xs_awqos),
        .s_axi_awvalid(xs_awvalid),
        .s_axi_awready(xs_awready),
        .s_axi_wdata(xs_wdata),
        .s_axi_wstrb(xs_wstrb),
        .s_axi_wlast(xs_wlast),
        .s_axi_wvalid(xs_wvalid),
        .s_axi_wready(xs_wready),
        .s_axi_bid(xs_bid),
        .s_axi_bresp(xs_bresp),
        .s_axi_bvalid(xs_bvalid),
        .s_axi_bready(xs_bready),
        .s_axi_arid(xs_arid),
        .s_axi_araddr(xs_araddr),
        .s_axi_arlen(xs_arlen),
        .s_axi_arsize(xs_arsize),
        .s_axi_arburst(xs_arburst),
        .s_axi_arlock(xs_arlock),
        .s_axi_arcache(xs_arcache),
        .s_axi_arprot(xs_arprot),
        .s_axi_arqos(xs_arqos),
        .s_axi_arvalid(xs_arvalid),
        .s_axi_arready(xs_arready),
        .s_axi_rid(xs_rid),
        .s_axi_rdata(xs_rdata),
        .s_axi_rresp(xs_rresp),
        .s_axi_rlast(xs_rlast),
        .s_axi_rvalid(xs_rvalid),
        .s_axi_rready(xs_rready),
        .s_axi_awuser({S_COUNT{1'b0}}),
        .s_axi_wuser({S_COUNT{1'b0}}),
        .s_axi_buser(),
        .s_axi_aruser({S_COUNT{1'b0}}),
        .s_axi_ruser(),
        .m_axi_awid(xm_awid),
        .m_axi_awaddr(xm_awaddr),
        .m_axi_awlen(xm_awlen),
        .m_axi_awsize(xm_awsize),
        .m_axi_awburst(xm_awburst),
        .m_axi_awlock(xm_awlock),
        .m_axi_awcache(xm_awcache),
        .m_axi_awprot(xm_awprot),
        .m_axi_awqos(xm_awqos),
        .m_axi_awvalid(xm_awvalid),
        .m_axi_awready(xm_awready),
        .m_axi_wdata(xm_wdata),
        .m_axi_wstrb(xm_wstrb),
        .m_axi_wlast(xm_wlast),
        .m_axi_wvalid(xm_wvalid),
        .m_axi_wready(xm_wready),
        .m_axi_bid(xm_bid),
        .m_axi_bresp(xm_bresp),
        .m_axi_bvalid(xm_bvalid),
        .m_axi_bready(xm_bready),
        .m_axi_arid(xm_arid),
        .m_axi_araddr(xm_araddr),
        .m_axi_arlen(xm_arlen),
        .m_axi_arsize(xm_arsize),
        .m_axi_arburst(xm_arburst),
        .m_axi_arlock(xm_arlock),
        .m_axi_arcache(xm_arcache),
        .m_axi_arprot(xm_arprot),
        .m_axi_arqos(xm_arqos),
        .m_axi_arvalid(xm_arvalid),
        .m_axi_arready(xm_arready),
        .m_axi_rid(xm_rid),
        .m_axi_rdata(xm_rdata),
        .m_axi_rresp(xm_rresp),
        .m_axi_rlast(xm_rlast),
        .m_axi_rvalid(xm_rvalid),
        .m_axi_rready(xm_rready),
        .m_axi_awregion(xm_awregion),
        .m_axi_arregion(xm_arregion),
        .m_axi_awuser(),
        .m_axi_wuser(),
        .m_axi_buser({M_COUNT{1'b0}}),
        .m_axi_aruser(),
        .m_axi_ruser({M_COUNT{1'b0}})
    );

endmodule

`default_nettype wire