// Binds the assertion checker into every weighted_round_robin instance.
// Shipped with wrr_sva.sv so the checker is reused by adding both files to a
// compile; the parameter expressions resolve in each bound instance, so every
// instance is checked with its own N, PRIORITY_W, ID_BITS and CREDIT_W.
bind weighted_round_robin wrr_sva #(
  .N(N), .PRIORITY_W(PRIORITY_W), .ID_BITS(ID_BITS), .CREDIT_W(CREDIT_W)
) u_wrr_sva (.*);
