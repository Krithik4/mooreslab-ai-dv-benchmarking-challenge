// Binds the pin-level checker into every weighted_round_robin instance
// (tier 1). It connects to the MAS §5 ports only, by name (.*), so it reads
// nothing inside the block; the parameter expressions resolve in each bound
// instance. Shipped with wrr_pin_sva.sv.
bind weighted_round_robin wrr_pin_sva #(
  .N(N), .PRIORITY_W(PRIORITY_W), .ID_BITS(ID_BITS)
) u_pin_sva (.*);
