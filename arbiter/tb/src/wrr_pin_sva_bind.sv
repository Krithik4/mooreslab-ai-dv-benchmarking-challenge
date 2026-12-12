// Binds the pin-level checker into every wrr_if instance (tier 1: the MAS §5
// ports only). Shipped with wrr_pin_sva.sv; the parameters resolve in the
// interface, which imports them from wrr_params_pkg.
bind wrr_if wrr_pin_sva #(
  .N(N), .PRIORITY_W(PRIORITY_W), .ID_BITS(ID_BITS)
) u_pin_sva (.*);
