# Weighted Round Robin Arbiter: bug reports

## ARB-BUG-001: reset is asynchronous, but the specification requires a synchronous reset

| Field | Value |
| --- | --- |
| Status | Reproduced locally (not yet confirmed by MooresLab) |
| Severity | High: a short reset glitch that never meets a clock edge erases the programmed weights, the credits and the round-robin pointer |
| Specification | MAS §5 port table: `rst` is an "Active-high synchronous reset". §10.2: "Synchronous reset (rst) active high"; "All internal state (credits, priorities, pointer) is reset synchronously". |
| RTL | `ref/rtl/weighted_round_robin.sv` line 142: `always_ff @(posedge clk or posedge rst)` with `if (rst)` makes every state register reset asynchronously. |
| Reproduction | `make -C arbiter/tb known-bug`, which runs `wrr_reset_glitch_test`, seed 1, configuration `default` (N=32, PRIORITY_W=4, CREDIT_W=8) |

**Stimulus** (`wrr_reset_glitch_seq`):
1. Reset, then set all 32 weights to 2.
2. Consume five grants with every requestor active. The pointer is now at 5, and requestors 0..4 have 2 credits left.
3. In the next cycle, pulse `rst` high from 3 ns to 4 ns after the rising edge (the driver applies inputs at 1 ns, then waits 2 ns). The pulse never overlaps a rising edge.
4. Continue requesting with all requestors active.

**Expected** (synchronous reset): no rising edge samples `rst` high, so nothing changes. The next grant goes to requestor 5 (pointer 5, credit 3).

**Actual**: the DUT is reset by the pulse. The next grant goes to requestor 0, and grants then follow reset weights (0) instead of the programmed 2. From the log (`build/default/wrr_reset_glitch_test_s1.log`):

```
UVM_ERROR @ 405000: reporter [WRR_SVA] tb_top.dut.u_credit_sva.g_credit[31].a_consume_frame: credit[31] changed 3 -> 1 while id 4 was consumed
UVM_ERROR @ 405000: reporter [WRR_SVA] tb_top.dut.u_prio_sva.g_prio[31].a_prio_frame: prio_reg[31] changed 2 -> 0 without an update or a reset edge
...
UVM_ERROR src/wrr_scoreboard.svh(47) @ 405000: uvm_test_top.env.sb [WRR_SB_MISMATCH] cyc=40 rst=0 req=ffffffff ack=0
          gnt_w=00000001 gnt_id=0 upt=0 id=0 prio=0 | expected gnt_w=00000020 gnt_id=5
```

At the edge after the pulse, the assertions flag 32 weight registers and 31 credits
that changed with no reset edge and no update (`a_prio_frame` ×32,
`a_consume_frame` ×31, `a_consume_credit` ×1, `a_consume_pointer` ×1, and
`a_wait_eligible` ×15 for the requestors whose wait count the pulse broke). The scoreboard then reports 101 mismatches
in that run (`mismatches=101` in the scoreboard summary, printed in `known_bugs.txt`); every later grant is misordered. Log lines from the run of 2026-12-13 (assertions split into four modules); first reported 2026-12-05.

**Detected by:**
- the scoreboard (`WRR_SB_MISMATCH`, spec reference model);
- the state scoreboard (`WRR_SSB_MISMATCH`): at the same edge, the debug-visible pointer,
  credits and weights hold the reset values instead of the model's state. In every ordinary
  reset it also counts the cycles where the state is already at its reset values before
  the reset edge (`early_reset=` in its summary), the same asynchronous reset seen without a glitch;
- the frame assertions `u_prio_sva.g_prio[i].a_prio_frame` and `u_credit_sva.g_credit[i].a_consume_frame`:
  a weight or credit changed at a clock edge where `rst` was low and no update or
  refill applied to it;
- `a_consume_credit` and `a_consume_pointer`: the consumed requestor's credit and the pointer took the wrong values;
- `a_wait_eligible`: requestors that had waited with credit lost their place in the scan.

**Suggested fix:** use `always_ff @(posedge clk)` (synchronous reset, as specified).
