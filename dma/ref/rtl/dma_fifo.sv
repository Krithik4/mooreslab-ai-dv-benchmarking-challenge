module dma_fifo #(
  parameter int WIDTH = 32,
  parameter int DEPTH = 64
)(
  input  logic             clk,
  input  logic             rstn,
  input  logic             wr_en,
  input  logic [WIDTH-1:0] wr_data,
  input  logic             rd_en,
  output logic [WIDTH-1:0] rd_data,
  output logic             full,
  output logic             empty,
  output logic [$clog2(DEPTH+1)-1:0] count
);
  localparam int AW = $clog2(DEPTH);
  logic [WIDTH-1:0] mem [DEPTH];
  logic [AW-1:0]    wptr, rptr;

  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      wptr <= '0; rptr <= '0; count <= '0;
    end else begin
      if (wr_en && !full) begin
        mem[wptr] <= wr_data;
        wptr <= (wptr == DEPTH-1) ? '0 : wptr + 1'b1;
        count <= count + 1'b1;
      end
      if (rd_en && !empty) begin
        rptr <= (rptr == DEPTH-1) ? '0 : rptr + 1'b1;
        count <= count - 1'b1;
      end
      if (wr_en && rd_en && !full && !empty) begin
        count <= count; // neutralize
      end
    end
  end

  assign rd_data = mem[rptr];
  assign empty   = (count == 0);
  assign full    = (count == DEPTH);
endmodule
