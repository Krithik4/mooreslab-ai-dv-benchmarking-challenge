// Build-time configuration (MAS §15; XML: 8 channels, 32-bit data).
`ifndef DMA_DATA_W
  `define DMA_DATA_W 32
`endif

package dma_params_pkg;
  localparam int N_CH    = 8;
  localparam int ADDR_W  = 32;
  localparam int DATA_W  = `DMA_DATA_W;
  localparam int BYTES   = DATA_W / 8;
  localparam int SIZE_LOG2 = $clog2(BYTES);                 // AxSIZE of a full-width beat
  localparam int ID_W    = 4;                 // AXI4_if default (addendum §23.1)
  localparam int MAX_BURST_BEATS = 16;        // RTL BURST_MAX; MAS: "maximum beats per AXI burst"
  localparam logic [31:0] MAX_BLOCK_BYTES = 32'd1048576;   // XML LENGTH_BYTES saturation

  // APB register map (dma_v2_register.xml): 0x100 stride per channel, global at 0xF00.
  localparam logic [11:0] R_CTRL = 12'h00, R_LEN = 12'h04, R_SRC = 12'h08, R_DST = 12'h0C,
                          R_STATUS = 12'h10, R_SYNC = 12'h14;
  localparam logic [11:0] R_IRQ_STATUS = 12'hF00, R_IRQ_MASK = 12'hF04;
  // CHANNEL_CONTROL fields.
  localparam int C_ENABLE = 0, C_IRQ_EN = 1, C_MODE_BLOCK = 2, C_SYNC_EN = 3, C_START = 4;

  function automatic logic [11:0] ch_reg(int ch, logic [11:0] off);
    return 12'(ch * 32'h100) | off;
  endfunction
endpackage
