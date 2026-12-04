module dma_axi_mm_engine #(
  parameter int ADDR_W    = 32,
  parameter int DATA_W    = 32,
  parameter int AXI_ID_W  = 4,
  parameter int BURST_MAX = 16,
  parameter int OUTS_MAX  = 4,
  parameter int FIFO_D    = 64,
  parameter int CH_ID_W   = 5
)(
  input  logic                               clk,
  input  logic                               rstn,
  AXI4_if.MASTER                             axi,
  input  logic                               dq_empty,
  input  logic [CH_ID_W+32+ADDR_W+ADDR_W-1:0] dq_rdata,
  output logic                               dq_pop,
  output logic                               done_pulse,
  output logic [CH_ID_W-1:0]                 done_ch_id,
  output logic                               error_pulse,
  output logic [CH_ID_W-1:0]                 error_ch_id,
  output logic [7:0]                         error_code
);

  localparam int unsigned BYTES     = (DATA_W/8);
  localparam int unsigned SIZE_LOG2 = $clog2(BYTES);

  localparam logic [1:0] AXI_RESP_OKAY   = 2'b00;
  localparam logic [1:0] AXI_RESP_SLVERR = 2'b10;
  localparam logic [1:0] AXI_RESP_DECERR = 2'b11;
  localparam logic [7:0] ERR_CODE_ZERO_LEN   = 8'h01;
  localparam logic [7:0] ERR_CODE_R_SLVERR   = 8'h11;
  localparam logic [7:0] ERR_CODE_R_DECERR   = 8'h12;
  localparam logic [7:0] ERR_CODE_B_SLVERR   = 8'h21;
  localparam logic [7:0] ERR_CODE_B_DECERR   = 8'h22;

  function automatic logic [7:0] map_rresp_to_err_code(input logic [1:0] resp);
    case (resp)
      AXI_RESP_SLVERR: map_rresp_to_err_code = ERR_CODE_R_SLVERR;
      AXI_RESP_DECERR: map_rresp_to_err_code = ERR_CODE_R_DECERR;
      default:         map_rresp_to_err_code = 8'h00;
    endcase
  endfunction

  function automatic logic [7:0] map_bresp_to_err_code(input logic [1:0] resp);
    case (resp)
      AXI_RESP_SLVERR: map_bresp_to_err_code = ERR_CODE_B_SLVERR;
      AXI_RESP_DECERR: map_bresp_to_err_code = ERR_CODE_B_DECERR;
      default:         map_bresp_to_err_code = 8'h00;
    endcase
  endfunction

  function automatic logic [7:0] beats_for_bytes(input logic [31:0] bytes);
    logic [31:0] beats;
    begin
      beats = (bytes + BYTES - 1) / BYTES;
      if (beats > BURST_MAX) beats = BURST_MAX;
      beats_for_bytes = beats[7:0];
    end
  endfunction

  function automatic logic [7:0] beats_4kb_safe(
    input logic [ADDR_W-1:0] addr,
    input logic [7:0]        beats_in
  );
    logic [11:0] off;
    logic [31:0] room_bytes;
    logic [31:0] max_beats;
    begin
      off        = addr[11:0];
      room_bytes = 32'd4096 - off;
      max_beats  = room_bytes / BYTES;
      if (max_beats == 0) max_beats = 1;
      beats_4kb_safe = (beats_in > max_beats[7:0]) ? max_beats[7:0] : beats_in;
    end
  endfunction

  // ----------------------------
  // Descriptor lifecycle
  // ----------------------------
  logic [CH_ID_W-1:0]  cur_ch;
  logic               desc_active;
  logic               desc_load;
  logic [1:0]         desc_startup;

  logic [31:0]        desc_len;
  logic [ADDR_W-1:0]  desc_src, desc_dst;

  logic [31:0]        cur_len_rem;
  logic [ADDR_W-1:0]  cur_src;
  logic [ADDR_W-1:0]  cur_dst;
  logic [ADDR_W-1:0]  aw_addr_q;

  logic               fault_pending;
  logic [7:0]         fault_code;
  logic               read_fault_now;
  logic               write_fault_now;
  logic               fault_now;
  logic [7:0]         fault_now_code;

  logic [AXI_ID_W-1:0] axi_id;
  generate
    if (AXI_ID_W >= CH_ID_W) begin : g_id_ext
      assign axi_id = {{(AXI_ID_W-CH_ID_W){1'b0}}, cur_ch};
    end else begin : g_id_trunc
      assign axi_id = cur_ch[AXI_ID_W-1:0];
    end
  endgenerate

  // ----------------------------
  // Data FIFO
  // ----------------------------
  logic                         fifo_wr, fifo_rd;
  logic [DATA_W-1:0]            fifo_wdata, fifo_rdata;
  logic                         fifo_full, fifo_empty;
  logic [$clog2(FIFO_D+1)-1:0]  fifo_count;

  dma_fifo #(.WIDTH(DATA_W), .DEPTH(FIFO_D)) u_fifo (
    .clk(clk), .rstn(rstn),
    .wr_en(fifo_wr), .wr_data(fifo_wdata),
    .rd_en(fifo_rd), .rd_data(fifo_rdata),
    .full(fifo_full), .empty(fifo_empty), .count(fifo_count)
  );

  logic [15:0] rd_out_beats;
  logic [7:0]  wr_out_bursts;

  typedef enum logic [0:0] {RD_IDLE, RD_AR} rd_state_e;
  rd_state_e rd_state;
  logic [7:0] rd_beats_issue;
  logic [7:0] rd_arlen_reg;     // Registered ARLEN for stable BFM sampling
  logic [7:0] wr_awlen_reg;     // Registered AWLEN for stable BFM sampling
  logic       reg_arvalid;      // Registered ARVALID — 1 cycle after rd_state enters RD_AR
  logic       reg_awvalid;      // Registered AWVALID — 1 cycle after wr_state enters WR_AW

  // Pre-computed read burst parameters (pure assign — VCS-safe)
  logic [31:0] _rd_raw_beats;
  logic [7:0]  _rd_b4b;
  logic [11:0] _rd_off;
  logic [31:0] _rd_room, _rd_max;
  logic [7:0]  rd_next_beats;
  logic [31:0] rd_next_headroom;

  assign _rd_raw_beats = (cur_len_rem + BYTES - 1) / BYTES;
  assign _rd_b4b       = (_rd_raw_beats > BURST_MAX) ? BURST_MAX[7:0] : _rd_raw_beats[7:0];
  assign _rd_off        = cur_src[11:0];
  assign _rd_room       = 32'd4096 - {20'd0, _rd_off};
  assign _rd_max        = _rd_room / BYTES;
  // Cap _rd_max to BURST_MAX before 8-bit truncation (avoids losing high bits)
  wire [7:0] _rd_max_capped = (_rd_max == 0) ? 8'd1 : (_rd_max > BURST_MAX) ? BURST_MAX[7:0] : _rd_max[7:0];
  assign rd_next_beats  = (_rd_b4b > _rd_max_capped) ? _rd_max_capped : _rd_b4b;
  assign rd_next_headroom = FIFO_D - fifo_count - rd_out_beats;

  // Pre-computed write burst parameters (pure assign — VCS-safe)
  logic [7:0]  _wr_raw;
  logic [11:0] _wr_off;
  logic [31:0] _wr_room, _wr_max;
  logic [7:0]  wr_next_beats;

  assign read_fault_now  = axi.RVALID && axi.RREADY && (axi.RRESP != AXI_RESP_OKAY);
  assign write_fault_now = axi.BVALID && axi.BREADY && (axi.BRESP != AXI_RESP_OKAY);
  assign fault_now       = read_fault_now || write_fault_now;
  assign fault_now_code  = read_fault_now ? map_rresp_to_err_code(axi.RRESP) :
                           write_fault_now ? map_bresp_to_err_code(axi.BRESP) : 8'h00;

  assign _wr_raw       = (fifo_count > BURST_MAX) ? BURST_MAX[7:0] : fifo_count[$clog2(FIFO_D):0];
  assign _wr_off        = cur_dst[11:0];
  assign _wr_room       = 32'd4096 - {20'd0, _wr_off};
  assign _wr_max        = _wr_room / BYTES;
  wire [7:0] _wr_max_capped = (_wr_max == 0) ? 8'd1 : (_wr_max > BURST_MAX) ? BURST_MAX[7:0] : _wr_max[7:0];
  assign wr_next_beats  = (_wr_raw > _wr_max_capped) ? _wr_max_capped : _wr_raw;

  typedef enum logic [1:0] {WR_IDLE, WR_AW, WR_WDATA} wr_state_e;
  wr_state_e wr_state;
  logic [7:0] wr_beats_left;
  logic       wr_data_phase;

  logic [7:0]  wrq_len   [0:OUTS_MAX-1];
  int unsigned wrq_wptr, wrq_rptr;
  int unsigned wrq_count;

  // ----------------------------
  // AXI combinational outputs
  // ----------------------------
  always_comb begin
    axi.ARVALID = 1'b0;
    axi.ARADDR  = cur_src;
    axi.ARLEN   = rd_arlen_reg;
    axi.ARSIZE  = SIZE_LOG2[2:0];
    axi.ARBURST = 2'b01;
    axi.ARID    = axi_id;

    axi.AWVALID = 1'b0;
    // axi.AWADDR  = cur_dst;
    axi.AWADDR = aw_addr_q;
    axi.AWLEN   = wr_awlen_reg;
    axi.AWSIZE  = SIZE_LOG2[2:0];
    axi.AWBURST = 2'b01;
    axi.AWID    = axi_id;

    axi.WVALID  = 1'b0;
    axi.WDATA   = fifo_rdata;
    axi.WSTRB   = {BYTES{1'b1}};
    axi.WLAST   = 1'b0;

    axi.RREADY  = ~fifo_full;
    axi.BREADY  = 1'b1;

    fifo_rd     = 1'b0;

    if (rd_state == RD_AR) begin
      axi.ARVALID = 1'b1;
    end

    case (wr_state)
      WR_AW: begin
        axi.AWVALID = 1'b1;
      end
      WR_WDATA: begin
        axi.WVALID = wr_data_phase && ~fifo_empty;
        axi.WLAST  = wr_data_phase && (wr_beats_left == 8'd1) && ~fifo_empty;
        fifo_rd    = wr_data_phase && axi.WREADY && ~fifo_empty;
      end
      default: begin end
    endcase
  end

  // ----------------------------
  // Descriptor lifecycle
  // ----------------------------
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      desc_active  <= 1'b0;
      desc_load    <= 1'b0;
      desc_startup <= 2'd0;
      dq_pop       <= 1'b0;
      done_pulse   <= 1'b0;
      done_ch_id   <= '0;
      error_pulse  <= 1'b0;
      error_ch_id  <= '0;
      error_code   <= '0;
      cur_ch       <= '0;
      desc_len     <= '0;
      desc_src     <= '0;
      desc_dst     <= '0;
      fault_pending <= 1'b0;
      fault_code    <= '0;
    end else begin
      dq_pop      <= 1'b0;
      done_pulse  <= 1'b0;
      error_pulse <= 1'b0;
      desc_load   <= 1'b0;

      if (desc_startup != 0)
        desc_startup <= desc_startup - 1;

      if (!desc_active) begin
        if (!dq_empty) begin
          dq_pop <= 1'b1;
          {cur_ch, desc_len, desc_src, desc_dst} <= dq_rdata;
          desc_active   <= 1'b1;
          desc_load     <= 1'b1;
          desc_startup  <= 2'd2;
          fault_pending <= 1'b0;
          fault_code    <= '0;
        end
      end else begin
        if (!desc_load && !fault_pending && fault_now) begin
          fault_pending <= 1'b1;
          fault_code    <= fault_now_code;
        end
        if ((desc_startup == 0) &&
            (rd_out_beats == 0) &&
            (wr_out_bursts == 0) &&
            (wrq_count == 0) &&
            (fifo_count == 0) &&
            (wr_state == WR_IDLE) &&
            !fifo_wr &&
            !(axi.RVALID && axi.RREADY)) begin
          if (fault_pending || fault_now) begin
            error_pulse   <= 1'b1;
            error_ch_id   <= cur_ch;
            error_code    <= fault_pending ? fault_code : fault_now_code;
            desc_active   <= 1'b0;
            fault_pending <= 1'b0;
            fault_code    <= '0;
          end else if (cur_len_rem == 0) begin
            done_pulse <= 1'b1;
            done_ch_id <= cur_ch;
            desc_active <= 1'b0;
          end
        end
      end
    end
  end

  // ----------------------------
  // Read scheduler (THIS IS THE VERSION THAT PRODUCED WORKING READS AT 12:37)
  // Uses inline function calls in always_ff — works with VCS
  // ----------------------------
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      rd_state       <= RD_IDLE;
      rd_out_beats   <= '0;
      rd_beats_issue <= '0;
      rd_arlen_reg   <= '0;
      cur_len_rem    <= '0;
      cur_src        <= '0;
      fifo_wr        <= 1'b0;
      fifo_wdata     <= '0;
    end else begin
      fifo_wr    <= 1'b0;
      fifo_wdata <= '0;

      if (desc_load) begin
        cur_len_rem    <= desc_len;
        cur_src        <= desc_src;
        rd_state       <= RD_IDLE;
        rd_out_beats   <= '0;
        rd_beats_issue <= '0;
      end

      begin
        bit rd_issue_fire;
        bit r_data_fire;
        logic [15:0] rd_out_next;

        rd_issue_fire = 1'b0;
        r_data_fire   = 1'b0;
        rd_out_next   = rd_out_beats;

        case (rd_state)
          RD_IDLE: begin
            if (desc_active && (cur_len_rem != 0) && !desc_load && !fault_pending) begin
              if (rd_out_beats < (OUTS_MAX*BURST_MAX)) begin
                if ((rd_next_beats != 0) && (rd_next_headroom > 0) &&
                    (rd_next_beats <= rd_next_headroom)) begin
                  rd_beats_issue <= rd_next_beats;
                  rd_arlen_reg   <= rd_next_beats - 8'd1;
                  rd_state       <= RD_AR;
                end
              end
            end
          end

          RD_AR: begin
            if (axi.ARREADY) begin
              rd_issue_fire = 1'b1;
              cur_src       <= cur_src + 32'(rd_beats_issue) * 32'(BYTES);
              if (cur_len_rem <= 32'(rd_beats_issue) * 32'(BYTES))
                cur_len_rem <= 32'd0;
              else
                cur_len_rem <= cur_len_rem - 32'(rd_beats_issue) * 32'(BYTES);
              rd_state <= RD_IDLE;
            end
          end
        endcase

        if (axi.RVALID && axi.RREADY) begin
          fifo_wdata   <= axi.RDATA;
          fifo_wr      <= 1'b1;
          r_data_fire  = 1'b1;
        end

        if (rd_issue_fire) begin
          rd_out_next = rd_out_next + rd_beats_issue;
        end
        if (r_data_fire && (rd_out_next != 0)) begin
          rd_out_next = rd_out_next - 1'b1;
        end
        rd_out_beats <= rd_out_next;
      end
    end
  end

  // ----------------------------
  // Write scheduler — same inline pattern as read scheduler
  // ----------------------------
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      wr_state      <= WR_IDLE;
      wr_out_bursts <= '0;
      wr_beats_left <= '0;
      wr_data_phase <= 1'b0;
      wr_awlen_reg  <= '0;
      cur_dst       <= '0;
      wrq_wptr      <= 0;
      wrq_rptr      <= 0;
      wrq_count     <= 0;
    end else begin
      if (desc_load) begin
        cur_dst       <= desc_dst;
        wr_state      <= WR_IDLE;
        wr_out_bursts <= '0;
        wr_beats_left <= '0;
        wr_data_phase <= 1'b0;
        wrq_wptr      <= 0;
        wrq_rptr      <= 0;
        wrq_count     <= 0;
      end

      begin
        bit aw_issue_fire;
        bit b_resp_fire;
        logic [7:0] wr_out_next;
        int unsigned wrq_count_next;

        aw_issue_fire = 1'b0;
        b_resp_fire   = 1'b0;
        wr_out_next   = wr_out_bursts;
        wrq_count_next = wrq_count;

        case (wr_state)
          WR_IDLE: begin
            if (desc_active && (fifo_count != 0) && !desc_load &&
                (wr_out_bursts < OUTS_MAX) && (wrq_count < OUTS_MAX)) begin
              if (wr_next_beats != 0) begin
                wr_beats_left <= wr_next_beats;
                wr_awlen_reg  <= wr_next_beats - 8'd1;
                wr_state      <= WR_AW;
                aw_addr_q     <= cur_dst;
              end
            end
          end

          WR_AW: begin
            if (axi.AWREADY) begin
              aw_issue_fire        = 1'b1;
              wrq_len[wrq_wptr]    <= axi.AWLEN;
              wrq_wptr             <= (wrq_wptr == (OUTS_MAX-1)) ? 0 : (wrq_wptr + 1);
              wr_data_phase        <= 1'b1;
              wr_state             <= WR_WDATA;
            end
          end

          WR_WDATA: begin
            if (axi.WVALID && axi.WREADY) begin
              if (wr_beats_left != 0) wr_beats_left <= wr_beats_left - 1'b1;
              if (wr_beats_left == 8'd1) begin
                wr_data_phase <= 1'b0;
                wr_state      <= WR_IDLE;
              end
            end
          end

          default: wr_state <= WR_IDLE;
        endcase

        if (axi.BVALID && axi.BREADY) begin
          b_resp_fire = 1'b1;
          if (wrq_count != 0) begin
            wrq_rptr  <= (wrq_rptr == (OUTS_MAX-1)) ? 0 : (wrq_rptr + 1);
            cur_dst   <= cur_dst + ((wrq_len[wrq_rptr] + 1) * BYTES);
          end
        end

        if (aw_issue_fire) begin
          wr_out_next   = wr_out_next + 1'b1;
          wrq_count_next = wrq_count_next + 1;
        end
        if (b_resp_fire) begin
          if (wr_out_next != 0) begin
            wr_out_next = wr_out_next - 1'b1;
          end
          if (wrq_count_next != 0) begin
            wrq_count_next = wrq_count_next - 1;
          end
        end
        wr_out_bursts <= wr_out_next;
        wrq_count     <= wrq_count_next;
      end
    end
  end

`ifndef SYNTHESIS
  always_ff @(posedge clk) begin
    if (rstn) begin
      if (axi.BVALID && axi.BREADY)
        assert (axi.BID == axi_id)
          else $error("AXI BID mismatch: got %0h exp %0h", axi.BID, axi_id);
      if (axi.RVALID && axi.RREADY)
        assert (axi.RID == axi_id)
          else $error("AXI RID mismatch: got %0h exp %0h", axi.RID, axi_id);
    end
  end
`endif

endmodule
