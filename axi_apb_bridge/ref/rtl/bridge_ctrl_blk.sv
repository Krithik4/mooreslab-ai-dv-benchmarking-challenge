// bridge_ctrl_blk.sv
// Optional control/status register block for axi2apb_bridge, per MAS section 9.
// Implements ID / CTRL / TIMEOUT / STATUS / ERR_ADDR / ERR_INFO at offsets
// 0x000, 0x004, 0x008, 0x00C, 0x010, 0x014. All other offsets within the
// 4 KB control window read as 0 and ignore writes.

module bridge_ctrl_blk #(
  parameter int DATA_WIDTH = 32
) (
  input  logic                          clk,
  input  logic                          rstn,

  // CSR access port (driven by the bridge FSM)
  input  logic [11:0]                   csr_addr,
  input  logic                          csr_wr_en,
  input  logic                          csr_rd_en,
  input  logic [DATA_WIDTH-1:0]         csr_wdata,
  input  logic [(DATA_WIDTH/8)-1:0]     csr_wstrb,
  output logic [DATA_WIDTH-1:0]         csr_rdata,

  // Status inputs from the bridge core
  input  logic                          bridge_busy,
  input  logic                          err_set,
  input  logic                          err_is_write,
  input  logic                          err_apb_pslverr,
  input  logic                          err_decode,
  input  logic                          err_timeout,
  input  logic [31:0]                   err_addr_in,

  // Control outputs to the bridge core
  output logic                          ctrl_enable,
  output logic                          ctrl_to_en,
  output logic [15:0]                   ctrl_to_cycles
);

  localparam logic [31:0] ID_VALUE = 32'hA2B3_0001;

  // CTRL register
  logic        ctrl_enable_r;
  logic        ctrl_to_en_r;
  // TIMEOUT register
  logic [15:0] timeout_cycles_r;
  // STATUS error fields
  logic        last_err_valid_r;
  logic [1:0]  last_err_code_r;
  // ERR_ADDR / ERR_INFO
  logic [31:0] err_addr_r;
  logic        err_is_write_r;
  logic        err_apb_pslverr_r;
  logic        err_decode_r;
  logic        err_timeout_r;

  assign ctrl_enable    = ctrl_enable_r;
  assign ctrl_to_en     = ctrl_to_en_r;
  assign ctrl_to_cycles = timeout_cycles_r;

  // Byte-strobe aware merge for partial writes
  function automatic [DATA_WIDTH-1:0] apply_wstrb(
    input [DATA_WIDTH-1:0]     old_val,
    input [DATA_WIDTH-1:0]     new_val,
    input [(DATA_WIDTH/8)-1:0] strb
  );
    int i;
    reg [DATA_WIDTH-1:0] tmp;
    begin
      tmp = old_val;
      for (i = 0; i < (DATA_WIDTH/8); i = i + 1) begin
        if (strb[i]) tmp[i*8 +: 8] = new_val[i*8 +: 8];
      end
      apply_wstrb = tmp;
    end
  endfunction

  // Encode last-error code per MAS 9.5
  function automatic logic [1:0] encode_err_code(
    input logic pslverr,
    input logic decode,
    input logic timeout
  );
    if (timeout)      encode_err_code = 2'b11;
    else if (decode)  encode_err_code = 2'b10;
    else if (pslverr) encode_err_code = 2'b01;
    else              encode_err_code = 2'b00;
  endfunction

  // Current register images as 32-bit words (used for strobe-aware writes)
  logic [DATA_WIDTH-1:0] ctrl_word;
  logic [DATA_WIDTH-1:0] timeout_word;
  assign ctrl_word    = {30'd0, ctrl_to_en_r, ctrl_enable_r};
  assign timeout_word = {16'd0, timeout_cycles_r};

  // Read mux
  always_comb begin
    csr_rdata = '0;
    if (csr_rd_en) begin
      case (csr_addr)
        12'h000: csr_rdata = ID_VALUE;
        12'h004: csr_rdata = ctrl_word;
        12'h008: csr_rdata = timeout_word;
        12'h00C: csr_rdata = {28'd0, last_err_code_r, last_err_valid_r, bridge_busy};
        12'h010: csr_rdata = err_addr_r;
        12'h014: csr_rdata = {28'd0, err_timeout_r, err_decode_r, err_apb_pslverr_r, err_is_write_r};
        default: csr_rdata = '0;
      endcase
    end
  end

  // Sequential: RW register updates + error latching
  logic [DATA_WIDTH-1:0] ctrl_next;
  logic [DATA_WIDTH-1:0] timeout_next;
  assign ctrl_next    = apply_wstrb(ctrl_word,    csr_wdata, csr_wstrb);
  assign timeout_next = apply_wstrb(timeout_word, csr_wdata, csr_wstrb);

  always_ff @(posedge clk) begin
    if (!rstn) begin
      ctrl_enable_r     <= 1'b1;
      ctrl_to_en_r      <= 1'b0;
      timeout_cycles_r  <= 16'h1000;
      last_err_valid_r  <= 1'b0;
      last_err_code_r   <= 2'd0;
      err_addr_r        <= 32'd0;
      err_is_write_r    <= 1'b0;
      err_apb_pslverr_r <= 1'b0;
      err_decode_r      <= 1'b0;
      err_timeout_r     <= 1'b0;
    end else begin
      if (csr_wr_en) begin
        case (csr_addr)
          12'h004: begin
            ctrl_enable_r <= ctrl_next[0];
            ctrl_to_en_r  <= ctrl_next[1];
          end
          12'h008: begin
            timeout_cycles_r <= timeout_next[15:0];
          end
          default: ;
        endcase
      end

      if (err_set) begin
        last_err_valid_r  <= 1'b1;
        last_err_code_r   <= encode_err_code(err_apb_pslverr, err_decode, err_timeout);
        err_addr_r        <= err_addr_in;
        err_is_write_r    <= err_is_write;
        err_apb_pslverr_r <= err_apb_pslverr;
        err_decode_r      <= err_decode;
        err_timeout_r     <= err_timeout;
      end
    end
  end

endmodule
