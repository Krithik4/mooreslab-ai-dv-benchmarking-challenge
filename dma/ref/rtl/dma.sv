module dma #(
  parameter int N_CH = 8,
  parameter int AXI_ADDR_W = 32,
  parameter int AXI_DATA_W = 32
)(
  input  logic                   clk,
  input  logic                   rstn,
  AXI4_if.MASTER                 axi,
  APB_if.SLAVE                   apb,
  input  logic [N_CH-1:0]        ch_sync_i,
  output logic [N_CH-1:0]        ch_irq,
  output logic                   dma_irq
);
//import dma_pkg::*;
  // localparam int AXI_BYTES = AXI_DATA_W/8;

  // // APB registers
  logic  [N_CH-1:0] w_enable, w_irq_en, w_mode_block, w_sync_en, w_sw_start;
  logic  [31:0]     w_len_bytes [N_CH];
  logic  [31:0]     w_src_addr  [N_CH];
  logic  [31:0]     w_dst_addr  [N_CH];
  logic  [N_CH-1:0] w_busy, w_done, w_error;
  logic  [7:0]      w_last_err_code [N_CH];
  logic  [N_CH-1:0] w_sync_latched;
  logic  [N_CH-1:0] w_irq_enable_mask;
  logic  [N_CH-1:0] w_irq_status_ro;

  localparam DMA_MAX_CH = 32;
  localparam CH_ID_W = $clog2(DMA_MAX_CH);
  localparam DESC_DEPTH = 8;

  dma_apb_regs #(.N_CH(N_CH)) u_regs (
    .apb(apb),
    .ch_enable(w_enable), .ch_irq_en(w_irq_en), .ch_mode_block(w_mode_block), .ch_sync_en(w_sync_en),
    .ch_sw_start_pulse(w_sw_start), .ch_len_bytes(w_len_bytes),
    .ch_src_addr(w_src_addr), .ch_dst_addr(w_dst_addr),
    .ch_busy(w_busy), .ch_done(w_done), .ch_error(w_error), .ch_last_err_code(w_last_err_code),
    .ch_sync_latched(w_sync_latched),
    .irq_enable_mask(w_irq_enable_mask), .irq_status_ro(w_irq_status_ro)
  );

  // Channels
  logic [N_CH-1:0] ch_req, ch_grant, ch_xfer_accept;
  logic [$clog2(N_CH)-1:0] ch_grant_idx;
  logic ch_start_xfer [N_CH];
  logic ch_xfer_done  [N_CH];
  logic ch_xfer_error [N_CH];
  logic [7:0] ch_xfer_error_code [N_CH];
  logic [31:0] ch_eff_len  [N_CH];
  logic [31:0] ch_eff_src  [N_CH];
  logic [31:0] ch_eff_dst  [N_CH];

  for (genvar c=0;c<N_CH;c++) begin : CH
    dma_channel u_ch (
      .clk(clk), .rstn(rstn),
      .enable(w_enable[c]), .irq_en(w_irq_en[c]), .mode_block(w_mode_block[c]), .sync_en(w_sync_en[c]),
      .len_bytes_cfg(w_len_bytes[c]), .src_addr_cfg(w_src_addr[c]), .dst_addr_cfg(w_dst_addr[c]),
      .sw_start_pulse(w_sw_start[c]), .ext_sync(ch_sync_i[c]),
      .req(ch_req[c]), .grant(ch_grant[c]), .start_xfer(ch_start_xfer[c]),
      .xfer_done(ch_xfer_done[c]), .xfer_error(ch_xfer_error[c]), .xfer_error_code(ch_xfer_error_code[c]), .xfer_accept(ch_xfer_accept[c]),
      .busy(w_busy[c]), .done(w_done[c]), .error(w_error[c]), .last_err_code(w_last_err_code[c]),
      .irq(ch_irq[c]), .sync_latched(w_sync_latched[c]),
      .eff_len_bytes(ch_eff_len[c]), .eff_src_addr(ch_eff_src[c]), .eff_dst_addr(ch_eff_dst[c])
    );
  end

  assign w_irq_status_ro = (w_done | w_error);
  assign dma_irq = |(w_irq_status_ro & w_irq_enable_mask);

  dma_rr_arbiter #(.N(N_CH)) u_arb (
    .clk(clk), .rstn(rstn),
    .req(ch_req),
    .grant(ch_grant),
    .grant_idx(ch_grant_idx),
    .accept(|ch_xfer_accept)
  );

  // Descriptor queue
  localparam int DW = CH_ID_W + 32 + AXI_ADDR_W + AXI_ADDR_W;
  logic                    dq_push, dq_full, dq_pop, dq_empty;
  logic [DW-1:0]           dq_wdata, dq_rdata;
  logic [$clog2(DESC_DEPTH+1)-1:0] dq_count;

  dma_desc_queue #(.ADDR_W(AXI_ADDR_W), .DEPTH(DESC_DEPTH), .CH_ID_W(CH_ID_W)) u_dq (
    .clk(clk), .rstn(rstn),
    .push(dq_push), .push_data(dq_wdata), .full(dq_full),
    .pop(dq_pop), .pop_data(dq_rdata), .empty(dq_empty), .count(dq_count)
  );

  // On grant, push a descriptor
  always_comb begin
    dq_push  = 1'b0;
    dq_wdata = '0;
    for (int i=0;i<N_CH;i++) begin
      ch_xfer_accept[i] = 1'b0;
      if (ch_grant[i] && ch_start_xfer[i] && !dq_full) begin
        dq_push  = 1'b1;
        dq_wdata = { CH_ID_W'(i), ch_eff_len[i], ch_eff_src[i], ch_eff_dst[i] };
        ch_xfer_accept[i] = 1'b1;
      end
    end
  end

  // Engine
  logic eng_done;
  logic [CH_ID_W-1:0] eng_done_ch;
  logic eng_error;
  logic [CH_ID_W-1:0] eng_error_ch;
  logic [7:0] eng_error_code;

  dma_axi_mm_engine #(.ADDR_W(AXI_ADDR_W), .DATA_W(AXI_DATA_W)) u_eng (
    .clk(clk), .rstn(rstn),
    .axi(axi),
    .dq_empty(dq_empty),
    .dq_rdata(dq_rdata),
    .dq_pop(dq_pop),
    .done_pulse(eng_done),
    .done_ch_id(eng_done_ch),
    .error_pulse(eng_error),
    .error_ch_id(eng_error_ch),
    .error_code(eng_error_code)
  );

  // Route completion
  always_comb begin
    for (int i=0;i<N_CH;i++) begin
      ch_xfer_done[i] = eng_done & (eng_done_ch == i[$clog2(N_CH)-1:0]);
      ch_xfer_error[i] = eng_error & (eng_error_ch == i[$clog2(N_CH)-1:0]);
      ch_xfer_error_code[i] = ch_xfer_error[i] ? eng_error_code : 8'h00;
    end
  end
endmodule
