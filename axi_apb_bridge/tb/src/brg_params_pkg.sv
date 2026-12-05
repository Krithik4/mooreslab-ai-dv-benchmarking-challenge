// Build-time configuration (MAS §10: AXI_DATA_W = APB_DATA_W = 32 or 64).
`ifndef BRG_DATA_W
  `define BRG_DATA_W 32
`endif

package brg_params_pkg;
  localparam int ADDR_W   = 32;
  localparam int DATA_W   = `BRG_DATA_W;
  localparam int STRB_W   = DATA_W / 8;
  localparam int LSB_W    = $clog2(STRB_W);        // address bits ignored for PADDR (§5)
  localparam logic [31:0] APB_BASE = 32'h0000_1000; // APB window starts here (§9.1)

  localparam logic [1:0] RESP_OKAY   = 2'b00;
  localparam logic [1:0] RESP_SLVERR = 2'b10;
  localparam logic [1:0] RESP_DECERR = 2'b11;

  // Control block offsets and reset values (§9.2).
  localparam logic [11:0] OFF_ID = 12'h000, OFF_CTRL = 12'h004, OFF_TIMEOUT = 12'h008,
                          OFF_STATUS = 12'h00C, OFF_ERR_ADDR = 12'h010, OFF_ERR_INFO = 12'h014;
  localparam logic [31:0] ID_VALUE = 32'hA2B3_0001;
endpackage
