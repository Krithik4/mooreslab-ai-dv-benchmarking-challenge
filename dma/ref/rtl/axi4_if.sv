// axi4_if.sv : AXI4 memory-mapped interface with MASTER/SLAVE modports
// Added ID signals (AWID/ARID/RID/BID) to support multiple outstanding and/or
// out-of-order transactions, as allowed by AXI4.
interface AXI4_if #(
  parameter int ADDR_W = 32,
  parameter int DATA_W = 32,
  parameter int ID_W   = 4
);
  localparam int STRB_W = DATA_W/8;

  // CLK and reset
  logic               ACLK;
  logic               ARESETn;

  // Write address
  logic [ID_W-1:0]    AWID;
  logic [ADDR_W-1:0]  AWADDR;
  logic [7:0]         AWLEN;
  logic [2:0]         AWSIZE;
  logic [1:0]         AWBURST;
  logic               AWVALID;
  logic               AWREADY;

  // Write data
  logic [DATA_W-1:0]  WDATA;
  logic [STRB_W-1:0]  WSTRB;
  logic               WLAST;
  logic               WVALID;
  logic               WREADY;

  // Write response
  logic [ID_W-1:0]    BID;
  logic [1:0]         BRESP;
  logic               BVALID;
  logic               BREADY;

  // Read address
  logic [ID_W-1:0]    ARID;
  logic [ADDR_W-1:0]  ARADDR;
  logic [7:0]         ARLEN;
  logic [2:0]         ARSIZE;
  logic [1:0]         ARBURST;
  logic               ARVALID;
  logic               ARREADY;

  // Read data
  logic [ID_W-1:0]    RID;
  logic [DATA_W-1:0]  RDATA;
  logic [1:0]         RRESP;
  logic               RLAST;
  logic               RVALID;
  logic               RREADY;

  modport MASTER (
    input  ACLK, ARESETn,
           AWREADY, WREADY,
           BVALID, BID, BRESP,
           ARREADY,
           RVALID, RID, RDATA, RRESP, RLAST,
    output AWID, AWADDR, AWLEN, AWSIZE, AWBURST, AWVALID,
           WDATA, WSTRB, WLAST, WVALID,
           BREADY,
           ARID, ARADDR, ARLEN, ARSIZE, ARBURST, ARVALID,
           RREADY
  );

  modport SLAVE (
    input  ACLK, ARESETn,
           AWID, AWADDR, AWLEN, AWSIZE, AWBURST, AWVALID,
           WDATA, WSTRB, WLAST, WVALID,
           BREADY,
           ARID, ARADDR, ARLEN, ARSIZE, ARBURST, ARVALID,
           RREADY,
    output AWREADY, WREADY,
           BVALID, BID, BRESP,
           ARREADY,
           RVALID, RID, RDATA, RRESP, RLAST
  );
endinterface
