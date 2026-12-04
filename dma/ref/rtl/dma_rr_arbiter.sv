module dma_rr_arbiter #(
  parameter int N = 32
)(
  input  logic                 clk,
  input  logic                 rstn,
  input  logic [N-1:0]         req,
  output logic [N-1:0]         grant,
  output logic [$clog2(N)-1:0] grant_idx,
  input  logic                 accept
);
  logic [$clog2(N)-1:0] rr_ptr;
  logic [N-1:0] rotated_req, rotated_grant;

  always_comb begin
    for (int i=0;i<N;i++) rotated_req[i] = req[(i+rr_ptr)%N];
  end

  function automatic [N-1:0] prienc(input logic [N-1:0] r);
    prienc = '0;
    for (int i=0;i<N;i++) if (r[i] && (prienc=='0)) prienc[i]=1'b1;
  endfunction

  assign rotated_grant = prienc(rotated_req);

  always_comb begin
    grant = '0;
    for (int i=0;i<N;i++) if (rotated_grant[i]) grant[(i+rr_ptr)%N]=1'b1;
  end

  always_comb begin
    grant_idx = '0;
    for (int i=0;i<N;i++) if (grant[i]) grant_idx = i[$clog2(N)-1:0];
  end

  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) rr_ptr <= '0;
    else if (accept) rr_ptr <= (rr_ptr == N-1) ? '0 : rr_ptr + 1'b1;
  end
endmodule
