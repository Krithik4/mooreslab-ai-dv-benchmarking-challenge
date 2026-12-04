module dma_desc_queue #(
  parameter int ADDR_W = 32,
  parameter int DEPTH  = 8,
  parameter int CH_ID_W = 5
)(
  input  logic                        clk,
  input  logic                        rstn,
  // Push
  input  logic                        push,
  input  logic [CH_ID_W+32+ADDR_W+ADDR_W-1:0] push_data,
  output logic                        full,
  // Pop
  input  logic                        pop,
  output logic [CH_ID_W+32+ADDR_W+ADDR_W-1:0] pop_data,
  output logic                        empty,
  output logic [$clog2(DEPTH+1)-1:0]  count
);
  localparam int W = CH_ID_W+32+ADDR_W+ADDR_W;
  localparam int AW = $clog2(DEPTH);

  logic [W-1:0] mem [DEPTH];
  logic [AW-1:0] wptr, rptr;

  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      wptr <= '0; rptr <= '0; count <= '0;
    end else begin
      if (push && !full) begin
        mem[wptr] <= push_data;
        wptr <= (wptr == DEPTH-1) ? '0 : (wptr + 1'b1);
        count <= count + 1'b1;
      end
      if (pop && !empty) begin
        rptr <= (rptr == DEPTH-1) ? '0 : (rptr + 1'b1);
        count <= count - 1'b1;
      end
      if (push && pop && !full && !empty) begin
        count <= count;
      end
    end
  end

  assign pop_data = mem[rptr];
  assign empty    = (count == 0);
  assign full     = (count == DEPTH);
endmodule
