// Binds the four internal-state checkers (tier 2) into every
// weighted_round_robin instance: wrr_credit_sva (credits, MAS §6.2),
// wrr_select_sva (selection, pointer and bounded waits, §6.3, §4.1, §14.2),
// wrr_prio_sva (weight register, §6.1) and wrr_reset_sva (reset values,
// §10.2, §10.3). Ports connect by name (.*) to the DUT's pins and its
// debug-visible registers (pointer_r, credit_r, prio_reg); the parameter
// expressions resolve in each bound instance, so every instance is checked
// with its own N, PRIORITY_W, ID_BITS and CREDIT_W. Shipped with the four
// modules, so they are reused by adding these files to a compile.
bind weighted_round_robin wrr_credit_sva #(
  .N(N), .PRIORITY_W(PRIORITY_W), .ID_BITS(ID_BITS), .CREDIT_W(CREDIT_W)
) u_credit_sva (.*);
bind weighted_round_robin wrr_select_sva #(
  .N(N), .PRIORITY_W(PRIORITY_W), .ID_BITS(ID_BITS), .CREDIT_W(CREDIT_W)
) u_select_sva (.*);
bind weighted_round_robin wrr_prio_sva #(
  .N(N), .PRIORITY_W(PRIORITY_W), .ID_BITS(ID_BITS)
) u_prio_sva (.*);
bind weighted_round_robin wrr_reset_sva #(
  .N(N), .PRIORITY_W(PRIORITY_W), .ID_BITS(ID_BITS), .CREDIT_W(CREDIT_W)
) u_reset_sva (.*);
