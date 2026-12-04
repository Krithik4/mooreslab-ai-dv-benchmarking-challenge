// apb3_if.sv
// Simple APB3 interface (rolled-out signals, no structs)

interface apb3_if #(
  parameter int ADDR_WIDTH = 32,
  parameter int DATA_WIDTH = 32
) (
  input  logic PCLK,
  input  logic PRESETn
);

  logic [ADDR_WIDTH-1:0] PADDR;
  logic                 PSEL;
  logic                 PENABLE;
  logic                 PWRITE;
  logic [DATA_WIDTH-1:0] PWDATA;
  logic [DATA_WIDTH-1:0] PRDATA;
  logic                 PREADY;
  logic                 PSLVERR;

  // Master modport
  modport master (
    input  PCLK,
    input  PRESETn,

    output PADDR,
    output PSEL,
    output PENABLE,
    output PWRITE,
    output PWDATA,

    input  PRDATA,
    input  PREADY,
    input  PSLVERR
  );

  // Slave modport
  modport slave (
    input  PCLK,
    input  PRESETn,

    input  PADDR,
    input  PSEL,
    input  PENABLE,
    input  PWRITE,
    input  PWDATA,

    output PRDATA,
    output PREADY,
    output PSLVERR
  );

endinterface
