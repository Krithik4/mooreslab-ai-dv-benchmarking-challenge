// axi4lite_if.sv
// Simple AXI4-Lite interface (rolled-out signals, no structs)

interface axi4lite_if #(
  parameter int ADDR_WIDTH = 32,
  parameter int DATA_WIDTH = 32
) (
  input  logic ACLK,
  input  logic ARESETn
);

  // Write address channel
  logic [ADDR_WIDTH-1:0] AWADDR;
  logic                 AWVALID;
  logic                 AWREADY;

  // Write data channel
  logic [DATA_WIDTH-1:0] WDATA;
  logic [(DATA_WIDTH/8)-1:0] WSTRB;
  logic                 WVALID;
  logic                 WREADY;

  // Write response channel
  logic [1:0]           BRESP;
  logic                 BVALID;
  logic                 BREADY;

  // Read address channel
  logic [ADDR_WIDTH-1:0] ARADDR;
  logic                 ARVALID;
  logic                 ARREADY;

  // Read data channel
  logic [DATA_WIDTH-1:0] RDATA;
  logic [1:0]           RRESP;
  logic                 RVALID;
  logic                 RREADY;

  // Master modport
  modport master (
    input  ACLK,
    input  ARESETn,

    output AWADDR,
    output AWVALID,
    input  AWREADY,

    output WDATA,
    output WSTRB,
    output WVALID,
    input  WREADY,

    input  BRESP,
    input  BVALID,
    output BREADY,

    output ARADDR,
    output ARVALID,
    input  ARREADY,

    input  RDATA,
    input  RRESP,
    input  RVALID,
    output RREADY
  );

  // Slave modport
  modport slave (
    input  ACLK,
    input  ARESETn,

    input  AWADDR,
    input  AWVALID,
    output AWREADY,

    input  WDATA,
    input  WSTRB,
    input  WVALID,
    output WREADY,

    output BRESP,
    output BVALID,
    input  BREADY,

    input  ARADDR,
    input  ARVALID,
    output ARREADY,

    output RDATA,
    output RRESP,
    output RVALID,
    input  RREADY
  );

endinterface
