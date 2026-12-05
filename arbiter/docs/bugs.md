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
3. In the next cycle, pulse `rst` high from 4 ns to 5 ns after the rising edge. The pulse never overlaps a rising edge.
4. Continue requesting with all requestors active.

**Expected** (synchronous reset): no rising edge samples `rst` high, so nothing changes. The next grant goes to requestor 5 (pointer 5, credit 3).

**Actual**: the DUT is reset by the pulse. The next grant goes to requestor 0, and grants then follow reset weights (0) instead of the programmed 2. From the log (`build/default/wrr_reset_glitch_test_s1.log`):

```
UVM_ERROR @ 405000: reporter [WRR_SVA] a_consume: credit/pointer update wrong
UVM_ERROR ... [WRR_SB_MISMATCH] cyc=40 rst=0 req=ffffffff ack=0 gnt_w=00000001 gnt_id=0 ...
          | expected gnt_w=00000020 gnt_id=5 (ptr=5 credit[exp]=3)
```

The scoreboard reports 101 mismatches in that run; every later grant is misordered.

**Detected by:**
- the scoreboard (`WRR_SB_MISMATCH`, spec reference model);
- the assertion `a_consume`: the credit/pointer state changed without a consumed grant at a clock edge.

**Suggested fix:** use `always_ff @(posedge clk)` (synchronous reset, as specified).
