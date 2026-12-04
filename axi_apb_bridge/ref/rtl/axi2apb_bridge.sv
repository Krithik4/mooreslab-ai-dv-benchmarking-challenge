// axi2apb_bridge.sv
// AXI4-Lite to APB3 bridge with optional control/status register block.
//   - Single outstanding transaction.
//   - AXI addresses 0x0000..0x0FFF target the internal CSR block (MAS section 9).
//   - AXI addresses 0x1000..0xFFFFFFFF forward to APB as PADDR = AXI_ADDR.
//   - DECERR (2'b11) returned when CTRL.ENABLE = 0 and request is in APB window.
//   - SLVERR (2'b10) returned on APB PSLVERR or on optional PREADY timeout.

module axi2apb_bridge #(
  parameter int ADDR_WIDTH = 32,
  parameter int DATA_WIDTH = 32
) (
  axi4lite_if.slave axi4_lite,
  apb3_if.master    apb3
);

  localparam logic [1:0] RESP_OKAY   = 2'b00;
  localparam logic [1:0] RESP_SLVERR = 2'b10;
  localparam logic [1:0] RESP_DECERR = 2'b11;

  localparam int STRB_WIDTH = DATA_WIDTH/8;

  typedef enum logic [3:0] {
    ST_IDLE,
    ST_CTRL_W,
    ST_CTRL_R,
    ST_APB_SETUP_RMW,
    ST_APB_ENABLE_RMW,
    ST_APB_SETUP_W,
    ST_APB_ENABLE_W,
    ST_AXI_BRESP,
    ST_APB_SETUP_R,
    ST_APB_ENABLE_R,
    ST_AXI_RRESP
  } state_t;

  state_t state;

  // Latches for AXI write/read
  logic                      aw_seen;
  logic [ADDR_WIDTH-1:0]     aw_addr;
  logic                      w_seen;
  logic [DATA_WIDTH-1:0]     w_data;
  logic [STRB_WIDTH-1:0]     w_strb;
  logic                      ar_seen;
  logic [ADDR_WIDTH-1:0]     ar_addr;

  // Response and read-data latches
  logic [DATA_WIDTH-1:0]     rdata_lat;
  logic [1:0]                resp_lat;

  // Timeout counter
  logic [15:0]               to_cnt;
  logic                      to_expired;

  // CSR block interface
  logic [11:0]               csr_addr;
  logic                      csr_wr_en;
  logic                      csr_rd_en;
  logic [DATA_WIDTH-1:0]     csr_wdata;
  logic [STRB_WIDTH-1:0]     csr_wstrb;
  logic [DATA_WIDTH-1:0]     csr_rdata;
  logic                      ctrl_enable;
  logic                      ctrl_to_en;
  logic [15:0]               ctrl_to_cycles;

  // Error reporting to CSR block
  logic                      err_set;
  logic                      err_is_write;
  logic                      err_apb_pslverr;
  logic                      err_decode;
  logic                      err_timeout;
  logic [31:0]               err_addr_q;

  // Address decode helper: control block is the bottom 4 KB.
  function automatic logic is_ctrl_blk(input logic [ADDR_WIDTH-1:0] a);
    is_ctrl_blk = (a[ADDR_WIDTH-1:12] == '0);
  endfunction

  bridge_ctrl_blk #(
    .DATA_WIDTH(DATA_WIDTH)
  ) u_ctrl (
    .clk             (axi4_lite.ACLK),
    .rstn            (axi4_lite.ARESETn),

    .csr_addr        (csr_addr),
    .csr_wr_en       (csr_wr_en),
    .csr_rd_en       (csr_rd_en),
    .csr_wdata       (csr_wdata),
    .csr_wstrb       (csr_wstrb),
    .csr_rdata       (csr_rdata),

    .bridge_busy     (state != ST_IDLE),
    .err_set         (err_set),
    .err_is_write    (err_is_write),
    .err_apb_pslverr (err_apb_pslverr),
    .err_decode      (err_decode),
    .err_timeout     (err_timeout),
    .err_addr_in     (err_addr_q),

    .ctrl_enable     (ctrl_enable),
    .ctrl_to_en      (ctrl_to_en),
    .ctrl_to_cycles  (ctrl_to_cycles)
  );

  assign to_expired = ctrl_to_en && (to_cnt >= ctrl_to_cycles);

  // Default outputs
  always_comb begin
    axi4_lite.AWREADY = 1'b0;
    axi4_lite.WREADY  = 1'b0;
    axi4_lite.ARREADY = 1'b0;

    axi4_lite.BRESP   = resp_lat;
    axi4_lite.BVALID  = 1'b0;

    axi4_lite.RDATA   = rdata_lat;
    axi4_lite.RRESP   = resp_lat;
    axi4_lite.RVALID  = 1'b0;

    apb3.PADDR   = '0;
    apb3.PSEL    = 1'b0;
    apb3.PENABLE = 1'b0;
    apb3.PWRITE  = 1'b0;
    apb3.PWDATA  = '0;

    csr_addr  = 12'd0;
    csr_wr_en = 1'b0;
    csr_rd_en = 1'b0;
    csr_wdata = '0;
    csr_wstrb = '0;

    case (state)
      ST_IDLE: begin
        if (!aw_seen)                        axi4_lite.AWREADY = 1'b1;
        if (!w_seen)                         axi4_lite.WREADY  = 1'b1;
        if (!aw_seen && !w_seen && !ar_seen) axi4_lite.ARREADY = 1'b1;
      end

      ST_CTRL_W: begin
        csr_addr  = aw_addr[11:0];
        csr_wr_en = 1'b1;
        csr_wdata = w_data;
        csr_wstrb = w_strb;
      end

      ST_CTRL_R: begin
        csr_addr  = ar_addr[11:0];
        csr_rd_en = 1'b1;
      end

      // Read leg of a partial-write read-modify-write: APB read at aw_addr.
      ST_APB_SETUP_RMW: begin
        apb3.PADDR   = aw_addr;
        apb3.PSEL    = 1'b1;
        apb3.PENABLE = 1'b0;
        apb3.PWRITE  = 1'b0;
      end

      ST_APB_ENABLE_RMW: begin
        apb3.PADDR   = aw_addr;
        apb3.PSEL    = 1'b1;
        apb3.PENABLE = 1'b1;
        apb3.PWRITE  = 1'b0;
      end

      ST_APB_SETUP_W: begin
        apb3.PADDR   = aw_addr;
        apb3.PSEL    = 1'b1;
        apb3.PENABLE = 1'b0;
        apb3.PWRITE  = 1'b1;
        apb3.PWDATA  = w_data;
      end

      ST_APB_ENABLE_W: begin
        apb3.PADDR   = aw_addr;
        apb3.PSEL    = 1'b1;
        apb3.PENABLE = 1'b1;
        apb3.PWRITE  = 1'b1;
        apb3.PWDATA  = w_data;
      end

      ST_AXI_BRESP: begin
        axi4_lite.BVALID = 1'b1;
      end

      ST_APB_SETUP_R: begin
        apb3.PADDR   = ar_addr;
        apb3.PSEL    = 1'b1;
        apb3.PENABLE = 1'b0;
        apb3.PWRITE  = 1'b0;
      end

      ST_APB_ENABLE_R: begin
        apb3.PADDR   = ar_addr;
        apb3.PSEL    = 1'b1;
        apb3.PENABLE = 1'b1;
        apb3.PWRITE  = 1'b0;
      end

      ST_AXI_RRESP: begin
        axi4_lite.RVALID = 1'b1;
      end

      default: begin
      end
    endcase
  end

  // Sequential FSM and state latches
  always_ff @(posedge axi4_lite.ACLK) begin
    if (!axi4_lite.ARESETn) begin
      state           <= ST_IDLE;

      aw_seen         <= 1'b0;
      aw_addr         <= '0;
      w_seen          <= 1'b0;
      w_data          <= '0;
      w_strb          <= '0;
      ar_seen         <= 1'b0;
      ar_addr         <= '0;

      rdata_lat       <= '0;
      resp_lat        <= RESP_OKAY;
      to_cnt          <= 16'd0;

      err_set         <= 1'b0;
      err_is_write    <= 1'b0;
      err_apb_pslverr <= 1'b0;
      err_decode      <= 1'b0;
      err_timeout     <= 1'b0;
      err_addr_q      <= 32'd0;
    end else begin
      // err_set is a one-cycle pulse to the CSR block.
      err_set <= 1'b0;

      // Capture AXI handshakes while in IDLE
      if (state == ST_IDLE) begin
        if (axi4_lite.AWVALID && axi4_lite.AWREADY) begin
          aw_seen <= 1'b1;
          aw_addr <= axi4_lite.AWADDR;
        end
        if (axi4_lite.WVALID && axi4_lite.WREADY) begin
          w_seen <= 1'b1;
          w_data <= axi4_lite.WDATA;
          w_strb <= axi4_lite.WSTRB;
        end
        if (axi4_lite.ARVALID && axi4_lite.ARREADY) begin
          ar_seen <= 1'b1;
          ar_addr <= axi4_lite.ARADDR;
        end
      end

      case (state)
        ST_IDLE: begin
          resp_lat <= RESP_OKAY;
          to_cnt   <= 16'd0;

          if (aw_seen && w_seen) begin
            if (is_ctrl_blk(aw_addr)) begin
              state <= ST_CTRL_W;
            end else if (!ctrl_enable) begin
              resp_lat        <= RESP_DECERR;
              err_set         <= 1'b1;
              err_is_write    <= 1'b1;
              err_apb_pslverr <= 1'b0;
              err_decode      <= 1'b1;
              err_timeout     <= 1'b0;
              err_addr_q      <= aw_addr;
              state           <= ST_AXI_BRESP;
            end else if (&w_strb) begin
              // Full-word write: drive APB directly.
              state <= ST_APB_SETUP_W;
            end else begin
              // Partial write: APB has no byte strobes, so read-modify-write
              // (MAS section 5.1). Read the word first, then merge and write.
              state <= ST_APB_SETUP_RMW;
            end
          end else if (ar_seen) begin
            if (is_ctrl_blk(ar_addr)) begin
              state <= ST_CTRL_R;
            end else if (!ctrl_enable) begin
              resp_lat        <= RESP_DECERR;
              err_set         <= 1'b1;
              err_is_write    <= 1'b0;
              err_apb_pslverr <= 1'b0;
              err_decode      <= 1'b1;
              err_timeout     <= 1'b0;
              err_addr_q      <= ar_addr;
              rdata_lat       <= '0;
              state           <= ST_AXI_RRESP;
            end else begin
              state <= ST_APB_SETUP_R;
            end
          end
        end

        ST_CTRL_W: begin
          state <= ST_AXI_BRESP;
        end

        ST_CTRL_R: begin
          rdata_lat <= csr_rdata;
          state     <= ST_AXI_RRESP;
        end

        ST_APB_SETUP_RMW: begin
          state <= ST_APB_ENABLE_RMW;
        end

        ST_APB_ENABLE_RMW: begin
          if (apb3.PREADY) begin
            if (apb3.PSLVERR) begin
              // Read leg failed: abort the write and report SLVERR.
              resp_lat        <= RESP_SLVERR;
              err_set         <= 1'b1;
              err_is_write    <= 1'b1;
              err_apb_pslverr <= 1'b1;
              err_decode      <= 1'b0;
              err_timeout     <= 1'b0;
              err_addr_q      <= aw_addr;
              state           <= ST_AXI_BRESP;
            end else begin
              // Merge: keep WSTRB-selected bytes from w_data, take the rest
              // from the freshly read APB word, then perform the write leg.
              for (int i = 0; i < STRB_WIDTH; i++) begin
                if (!w_strb[i]) w_data[i*8 +: 8] <= apb3.PRDATA[i*8 +: 8];
              end
              to_cnt <= 16'd0;            // restart timeout for the write leg
              state  <= ST_APB_SETUP_W;
            end
          end else if (to_expired) begin
            resp_lat        <= RESP_SLVERR;
            err_set         <= 1'b1;
            err_is_write    <= 1'b1;
            err_apb_pslverr <= 1'b0;
            err_decode      <= 1'b0;
            err_timeout     <= 1'b1;
            err_addr_q      <= aw_addr;
            state           <= ST_AXI_BRESP;
          end else if (ctrl_to_en) begin
            to_cnt <= to_cnt + 16'd1;
          end
        end

        ST_APB_SETUP_W: begin
          state <= ST_APB_ENABLE_W;
        end

        ST_APB_ENABLE_W: begin
          if (apb3.PREADY) begin
            if (apb3.PSLVERR) begin
              resp_lat        <= RESP_SLVERR;
              err_set         <= 1'b1;
              err_is_write    <= 1'b1;
              err_apb_pslverr <= 1'b1;
              err_decode      <= 1'b0;
              err_timeout     <= 1'b0;
              err_addr_q      <= aw_addr;
            end else begin
              resp_lat <= RESP_OKAY;
            end
            state <= ST_AXI_BRESP;
          end else if (to_expired) begin
            resp_lat        <= RESP_SLVERR;
            err_set         <= 1'b1;
            err_is_write    <= 1'b1;
            err_apb_pslverr <= 1'b0;
            err_decode      <= 1'b0;
            err_timeout     <= 1'b1;
            err_addr_q      <= aw_addr;
            state           <= ST_AXI_BRESP;
          end else if (ctrl_to_en) begin
            to_cnt <= to_cnt + 16'd1;
          end
        end

        ST_AXI_BRESP: begin
          if (axi4_lite.BVALID && axi4_lite.BREADY) begin
            aw_seen <= 1'b0;
            w_seen  <= 1'b0;
            state   <= ST_IDLE;
          end
        end

        ST_APB_SETUP_R: begin
          state <= ST_APB_ENABLE_R;
        end

        ST_APB_ENABLE_R: begin
          if (apb3.PREADY) begin
            rdata_lat <= apb3.PRDATA;
            if (apb3.PSLVERR) begin
              resp_lat        <= RESP_SLVERR;
              err_set         <= 1'b1;
              err_is_write    <= 1'b0;
              err_apb_pslverr <= 1'b1;
              err_decode      <= 1'b0;
              err_timeout     <= 1'b0;
              err_addr_q      <= ar_addr;
            end else begin
              resp_lat <= RESP_OKAY;
            end
            state <= ST_AXI_RRESP;
          end else if (to_expired) begin
            rdata_lat       <= '0;
            resp_lat        <= RESP_SLVERR;
            err_set         <= 1'b1;
            err_is_write    <= 1'b0;
            err_apb_pslverr <= 1'b0;
            err_decode      <= 1'b0;
            err_timeout     <= 1'b1;
            err_addr_q      <= ar_addr;
            state           <= ST_AXI_RRESP;
          end else if (ctrl_to_en) begin
            to_cnt <= to_cnt + 16'd1;
          end
        end

        ST_AXI_RRESP: begin
          if (axi4_lite.RVALID && axi4_lite.RREADY) begin
            ar_seen <= 1'b0;
            state   <= ST_IDLE;
          end
        end

        default: state <= ST_IDLE;
      endcase
    end
  end

endmodule
