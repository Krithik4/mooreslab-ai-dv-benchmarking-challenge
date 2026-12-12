// Reference model of the WRR arbitration contract, written from the MAS text
// only (it never reads DUT state). Cycle-based: select() gives the grant the
// DUT must show for the current inputs, step() advances the state at the edge.
//
// Rules and the decisions taken where the MAS is ambiguous (docs/testplan.md):
//   ARB-REQ-003  scan from the pointer for the first req[i] && credit[i] > 0 (§6.3)
//   ARB-REQ-004  on a consumed grant the pointer moves to granted+1 mod N (§6.3)
//   ARB-REQ-005  credit decrements only for the granted requestor on ack (§6.2)
//   ARB-REQ-006  D3: without ack nothing changes, the grant is held
//   ARB-REQ-007  no eligible requestor: every credit := prio + 1 (§6.2, §8.2)
//   D2           prio = 0 refills to 1 (formula of §6.2), not "no refill" (§14.2)
//   D4           a prio update in the refill cycle is used by that refill
//   D5           the pointer is unchanged by a refill cycle
//   ARB-REQ-012  reset: prio = 0, credit = 1, pointer = 0 (§10.3)
// Alternative readings, for the tracked expected-failure runs of the
// regression (testplan FD-2..FD-5). A run that selects one prints a
// WRR_ALT_READING warning and can never end as TEST PASSED (wrr_base_test
// report_phase), so a stray plusarg cannot turn a weaker check into a pass:
//   +wrr_alt_fd2  §14.2 "weight 0 does not get replenished": refill = prio
//   +wrr_alt_fd3  §7.1 "always increment pointer after decision": a refill
//                 cycle also moves the pointer by one
//   +wrr_alt_fd4  §6.3 "If found ... Pointer moves to (i + 1) % N for next
//                 cycle" with no ack condition: a grant without ack still
//                 moves the pointer (the credit is kept, §6.2)
//   +wrr_alt_fd5  §14.2 "credited with prio + 1 tokens when its credit reaches
//                 0": a requestor that uses its last credit is refilled at
//                 once, on its own (D11)
class wrr_ref_model extends uvm_object;
  `uvm_object_utils(wrr_ref_model)

  int unsigned prio[N];
  int unsigned credit[N];
  int unsigned ptr;
  bit          valid;   // state known: set by the first reset
  bit          alt_fd2, alt_fd3, alt_fd4, alt_fd5;

  function new(string name = "wrr_ref_model");
    super.new(name);
    alt_fd2 = $test$plusargs("wrr_alt_fd2");
    alt_fd3 = $test$plusargs("wrr_alt_fd3");
    alt_fd4 = $test$plusargs("wrr_alt_fd4");
    alt_fd5 = $test$plusargs("wrr_alt_fd5");
    if (alt_fd2 || alt_fd3 || alt_fd4 || alt_fd5)
      `uvm_warning("WRR_ALT_READING", $sformatf("the model uses an alternative MAS reading: fd2=%0b fd3=%0b fd4=%0b fd5=%0b",
                                                alt_fd2, alt_fd3, alt_fd4, alt_fd5))
  endfunction

  function void reset();
    foreach (prio[i]) begin
      prio[i]   = 0;
      credit[i] = 1;
    end
    ptr   = 0;
    valid = 1;
  endfunction

  // Returns 1 and the winner if some requestor is eligible.
  function bit select(bit [N-1:0] req_v, output int unsigned idx);
    for (int unsigned k = 0; k < N; k++) begin
      int unsigned i = (ptr + k) % N;
      if (req_v[i] && credit[i] != 0) begin
        idx = i;
        return 1;
      end
    end
    idx = 0;
    return 0;
  endfunction

  // State update at the rising edge for the inputs of the current cycle.
  function void step(bit [N-1:0] req_v, bit ack, bit upt,
                     int unsigned upt_id, int unsigned upt_val);
    int unsigned idx;
    bit found = select(req_v, idx);
    if (upt) prio[upt_id] = upt_val;
    if (found && ack) begin
      credit[idx] -= 1;
      if (alt_fd5 && credit[idx] == 0) credit[idx] = prio[idx] + 1;   // FD-5 alternative only
      ptr = (idx + 1) % N;
    end else if (found && alt_fd4) begin
      ptr = (idx + 1) % N;            // FD-4 alternative only
    end else if (!found) begin
      foreach (credit[i]) credit[i] = alt_fd2 ? prio[i] : prio[i] + 1;
      if (alt_fd3) ptr = (ptr + 1) % N;
    end
  endfunction
endclass
