module dma_apb_regs #(
  parameter int N_CH = 8
)(
  APB_if.SLAVE apb,
  // To channels
  output logic  [N_CH-1:0] ch_enable,
  output logic  [N_CH-1:0] ch_irq_en,
  output logic  [N_CH-1:0] ch_mode_block,
  output logic  [N_CH-1:0] ch_sync_en,
  output logic  [N_CH-1:0] ch_sw_start_pulse,
  output logic  [31:0]     ch_len_bytes   [N_CH],
  output logic  [31:0]     ch_src_addr    [N_CH],
  output logic  [31:0]     ch_dst_addr    [N_CH],
  input  logic  [N_CH-1:0] ch_busy,
  input  logic  [N_CH-1:0] ch_done,
  input  logic  [N_CH-1:0] ch_error,
  input  logic  [7:0]      ch_last_err_code [N_CH],
  input  logic  [N_CH-1:0] ch_sync_latched,
  // IRQ mask/status
  output logic  [N_CH-1:0] irq_enable_mask,
  input  logic  [N_CH-1:0] irq_status_ro
);
  localparam MAX_BLOCK_BYTES = 32'd1048576;

  assign apb.Pready = 1'b1;

  logic [N_CH-1:0] r_enable, r_irq_en, r_mode_block, r_sync_en;
  logic [31:0]     r_len_bytes [N_CH];
  logic [31:0]     r_src_addr  [N_CH];
  logic [31:0]     r_dst_addr  [N_CH];
  logic [N_CH-1:0] w1p_sw_start;
  logic [N_CH-1:0] r_irq_enable_mask;

  // Sticky done/error bits (read-to-clear)
  logic [N_CH-1:0] r_done_sticky, r_error_sticky;
  logic [N_CH-1:0] r_irq_pending_sticky;

  // Detect read of STATUS/IRQ_STATUS registers (for read-to-clear)
  logic        status_read;
  logic [3:0]  status_read_ch;
  logic        irq_status_read;
  always_comb begin
    status_read    = apb.Psel & apb.Penable & ~apb.Pwrite
                     & (apb.Paddr[11:8] < N_CH)
                     & (apb.Paddr[7:0] == 8'h10);
    status_read_ch = apb.Paddr[11:8];
    irq_status_read = apb.Psel & apb.Penable & ~apb.Pwrite
                      & (apb.Paddr[11:8] == 4'hF)
                      & (apb.Paddr[7:0] == 8'h00);
  end

  // Sticky done/error bits and IRQ pending bits. CHANNEL_STATUS is per-channel
  // read-to-clear; IRQ_STATUS is global read-to-clear.
  always_ff @(posedge apb.Pclk or negedge apb.Presetn) begin
    if (!apb.Presetn) begin
      r_done_sticky       <= '0;
      r_error_sticky      <= '0;
      r_irq_pending_sticky <= '0;
    end else begin
      for (int i = 0; i < N_CH; i++) begin
        if (ch_done[i])  r_done_sticky[i]  <= 1'b1;
        if (ch_error[i]) r_error_sticky[i] <= 1'b1;
        if (irq_status_ro[i]) r_irq_pending_sticky[i] <= 1'b1;
        if (status_read && (status_read_ch == i[3:0])) begin
          r_done_sticky[i]  <= ch_done[i];
          r_error_sticky[i] <= ch_error[i];
        end
        if (irq_status_read) begin
          r_irq_pending_sticky[i] <= irq_status_ro[i];
        end
      end
    end
  end

  function automatic [31:0] rd_ch_ctrl(int idx);
    return {27'd0, 1'b0, 1'b0, r_sync_en[idx], r_mode_block[idx], r_irq_en[idx], r_enable[idx]};
  endfunction

  // Status: busy[0], done[1], error[2], reserved[3], err_code[11:4]
  function automatic [31:0] rd_ch_status(int idx);
    return {20'd0, ch_last_err_code[idx], 1'b0, r_error_sticky[idx], r_done_sticky[idx], ch_busy[idx]};
  endfunction

  function automatic [31:0] rd_ch_sync(int idx);
    return {31'd0, ch_sync_latched[idx]};
  endfunction

  // Read (combinational)
  always_comb begin
    apb.Prdata = 32'd0;
    if (apb.Psel & ~apb.Pwrite) begin
      if (apb.Paddr[11:8] == 4'hF) begin
        if (apb.Paddr[7:0] == 8'h00) apb.Prdata = r_irq_pending_sticky;
        else if (apb.Paddr[7:0] == 8'h04) apb.Prdata = r_irq_enable_mask;
      end else if (apb.Paddr[11:8] < N_CH) begin
        int ch;
        ch = int'(apb.Paddr[11:8]);
        case (apb.Paddr[7:0])
          8'h00: apb.Prdata = rd_ch_ctrl(ch);
          8'h04: apb.Prdata = r_len_bytes[ch];
          8'h08: apb.Prdata = r_src_addr[ch];
          8'h0C: apb.Prdata = r_dst_addr[ch];
          8'h10: apb.Prdata = rd_ch_status(ch);
          8'h14: apb.Prdata = rd_ch_sync(ch);
          default: apb.Prdata = 32'd0;
        endcase
      end
    end
  end

  // Write
  always_ff @(posedge apb.Pclk or negedge apb.Presetn) begin
    if (!apb.Presetn) begin
      r_enable <= '0; r_irq_en <= '0; r_mode_block <= '0; r_sync_en <= '0; r_irq_enable_mask <= '0;
      for (int i=0;i<N_CH;i++) begin
        r_len_bytes[i] <= 32'd0; r_src_addr[i] <= 32'd0; r_dst_addr[i] <= 32'd0;
      end
      w1p_sw_start <= '0;
    end else begin
      w1p_sw_start <= '0;
      if (apb.Psel & apb.Penable & apb.Pwrite) begin
        if (apb.Paddr[11:8] == 4'hF) begin
          if (apb.Paddr[7:0] == 8'h04) r_irq_enable_mask <= apb.Pwdata[N_CH-1:0];
        end else if (apb.Paddr[11:8] < N_CH) begin
          int ch;
          ch = int'(apb.Paddr[11:8]);
          case (apb.Paddr[7:0])
            8'h00: begin
              r_enable     [ch] <= apb.Pwdata[0];
              r_irq_en     [ch] <= apb.Pwdata[1];
              r_mode_block [ch] <= apb.Pwdata[2];
              r_sync_en    [ch] <= apb.Pwdata[3];
              if (apb.Pwdata[4]) w1p_sw_start[ch] <= 1'b1;
            end
            8'h04: r_len_bytes[ch] <= (apb.Pwdata > MAX_BLOCK_BYTES) ? MAX_BLOCK_BYTES : apb.Pwdata;
            8'h08: r_src_addr [ch] <= apb.Pwdata;
            8'h0C: r_dst_addr [ch] <= apb.Pwdata;
            8'h14: if (apb.Pwdata[0]) w1p_sw_start[ch] <= 1'b1;
            default: ;
          endcase
        end
      end
    end
  end

  // Outputs
  assign ch_enable         = r_enable;
  assign ch_irq_en         = r_irq_en;
  assign ch_mode_block     = r_mode_block;
  assign ch_sync_en        = r_sync_en;
  assign ch_sw_start_pulse = w1p_sw_start;
  for (genvar g=0; g<N_CH; g++) begin : GEN_OUTS
    assign ch_len_bytes[g] = r_len_bytes[g];
    assign ch_src_addr [g] = r_src_addr[g];
    assign ch_dst_addr [g] = r_dst_addr[g];
  end
  assign irq_enable_mask = r_irq_enable_mask;
endmodule
