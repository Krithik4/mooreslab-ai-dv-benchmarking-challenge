`timescale 1ns/1ps
// AXI4 checks on one fabric port (IHI0022G A3, A5, A7; MAS §5.4, §6, §8,
// §10). Both directions are checked; the properties that judge the fabric
// are those on the signals it drives: B, R and the READYs of AW/W/AR on a
// subordinate port; AW, W, AR and BREADY/RREADY on a manager port. The
// others check the testbench's own agents.
//
// Failures are $error reports carrying the port and the sampled operands
// (UVM_ERRORs, id FAB_SVA, when compiled with +define+FAB_SVA_UVM as the
// Makefile does). Two exact defect symptoms are downgraded to counted warnings when
// their waiver is on (docs/bugs.md): a DECERR B before the last W
// (FAB-BUG-001); a subordinate port whose channel stalls after a DECERR
// completed on it (FAB-BUG-003; the waiver lapses as soon as that channel
// completes another transaction with a non-DECERR response); and a fifth request
// outstanding at a manager (FAB-BUG-005). Every other failure stays an
// error, and with +fab_signoff a waived symptom is an error too.
//
// Each property below has an Intent (rule and source), Failure (what fires
// it) and Cover (the counter or cover property that shows its antecedent was
// exercised) comment. Every instance registers itself (fab_sva_count), and
// tb_top checks that one is attached to each of the 6 + 3 ports.
//
// Bookkeeping uses clocked counters and queues (Verilator: no [->n], cover
// action blocks do not run); antecedents are counted and printed at the end
// (FAB_SVA_COVER).
// Instances attached so far (checked by tb_top against S_COUNT + M_COUNT).
class fab_sva_count;
  static int n;
endclass

module fab_port_sva #(parameter bit IS_MGR = 0, parameter int PORT = 0) (fab_axi_if p);
  import fab_params_pkg::*;
  localparam int NID   = IS_MGR ? 128 : 16;             // IDs in use: 7-bit on managers, 4-bit on subordinates
  localparam int BYTES = IS_MGR ? MAX_SB : S_DW[PORT] / 8;
  // Liveness bounds (cycles). Generous: a burst of 256 beats behind five
  // other sources with random READYs completes well inside them.
  localparam int unsigned ACCEPT_MAX = 3000;            // VALID waiting for READY
  localparam int unsigned RESP_MAX   = 6000;            // outstanding with no response activity
  localparam int M_ISSUE_MAX = 4;                       // per manager and direction (MAS §8.3)

  string side = $sformatf("%s[%0d]", IS_MGR ? "M" : "S", PORT);
  bit waive1, waive3, waive5, signoff;
  initial begin
    waive1 = $test$plusargs("waive_FAB_BUG_001"); waive3 = $test$plusargs("waive_FAB_BUG_003");
    waive5 = $test$plusargs("waive_FAB_BUG_005"); signoff = $test$plusargs("fab_signoff");
    fab_sva_count::n++;
  end
  int unsigned n_err, n_waived1, n_waived3, n_waived5;
  // Reports. By default a failure is a plain $error (a waived symptom a
  // $warning), so the checker needs no UVM. The UVM testbench compiles with
  // +define+FAB_SVA_UVM (Makefile), which routes the same text to the UVM
  // report server as a UVM_ERROR (id FAB_SVA) / UVM_WARNING, so the test's
  // error count includes it. n_err counts either way.
  // +fab_sva_silent (checker-efficacy runs only, scripts/mutate.py): failures
  // are counted (FAB_SVA_SILENCED at the end of a run that completes) but not
  // reported, so a mutant run shows what the scoreboard catches on its own.
  bit          sva_silent = $test$plusargs("fab_sva_silent");
  int unsigned n_sva_silenced;
  function automatic void sva_fail(string msg);
    n_err++;
    if (sva_silent) begin
      n_sva_silenced++;
      return;
    end
`ifdef FAB_SVA_UVM
    uvm_pkg::uvm_report_error("FAB_SVA", $sformatf("%s %s", side, msg), uvm_pkg::UVM_NONE);
`else
    $error("FAB_SVA %s %s", side, msg);
`endif
  endfunction
  function automatic void sva_known(int bug, string msg);
    if (!signoff && ((bug == 1 && waive1) || (bug == 3 && waive3) || (bug == 5 && waive5))) begin
      if (bug == 1) n_waived1++; else if (bug == 3) n_waived3++; else n_waived5++;
`ifdef FAB_SVA_UVM
      uvm_pkg::uvm_report_warning($sformatf("FAB_WAIVED_BUG_%03d", bug), $sformatf("%s %s", side, msg), uvm_pkg::UVM_NONE);
`else
      $warning("FAB_WAIVED_BUG_%03d %s %s", bug, side, msg);
`endif
    end else sva_fail($sformatf("%s (FAB-BUG-%03d)", msg, bug));
  endfunction

  // A3.4.1 burst legality for one request: burst type 3 is reserved; WRAP
  // has 2, 4, 8 or 16 beats and starts at an address aligned to the beat
  // size; FIXED has at most 16 beats; an INCR burst does not cross a 4 KB
  // boundary (the page of its first byte, aligned down to the beat size,
  // holds its last byte); the beat size is at most the port's data width.
  function automatic bit burst_ok(longint unsigned a, int unsigned len, int unsigned size, logic [1:0] burst);
    longint unsigned nb = longint'(1) << size;
    longint unsigned s = a & ~(nb - 1);
    if (nb > BYTES || burst == 2'b11) return 0;
    if (burst == 2'b10) return (len inside {1, 3, 7, 15}) && (a % nb == 0);
    if (burst == 2'b01) return (s >> 12) == ((s + (longint'(len) + 1) * nb - 1) >> 12);
    return len <= 15;                                   // FIXED: 1-16 beats
  endfunction

  // A7.2.4 exclusive-access restrictions: the bytes transferred (beat size
  // x beats) are a power of 2 and at most 128, the address is aligned to
  // that total, and the burst has at most 16 beats.
  function automatic bit excl_ok(longint unsigned a, int unsigned len, int unsigned size);
    longint unsigned total = (longint'(1) << size) * (longint'(len) + 1);
    return len <= 15 && total <= 128 && (total & (total - 1)) == 0 && a % total == 0;
  endfunction

  // A3.4.1, A3.4.3: the byte lanes of beat n (from 0) of a burst. FIXED
  // repeats the start address; INCR and WRAP step by the beat size from the
  // start address aligned down to it (only the first beat of an unaligned
  // INCR starts mid-beat); WRAP wraps at its total-size boundary. The lanes
  // run from the beat address to the end of its size-aligned block, modulo
  // the port's bus width.
  function automatic logic [MAX_SB-1:0] lane_mask(longint unsigned a, int unsigned len, int unsigned size,
                                                  logic [1:0] burst, int unsigned beat);
    longint unsigned nb = longint'(1) << size;
    longint unsigned al = a & ~(nb - 1);
    longint unsigned ba, total, lo_w;
    logic [MAX_SB-1:0] mask = '0;
    if (burst == 2'b00 || beat == 0) ba = a;
    else begin
      ba = al + longint'(beat) * nb;
      if (burst == 2'b10) begin
        total = nb * (longint'(len) + 1);
        lo_w  = (a / total) * total;
        if (ba >= lo_w + total) ba -= total;
      end
    end
    for (longint unsigned i = ba; i <= (ba & ~(nb - 1)) + nb - 1; i++) mask[int'(i % longint'(BYTES))] = 1'b1;
    return mask;
  endfunction

  wire aw_hs = p.awvalid && p.awready, w_hs = p.wvalid && p.wready, b_hs = p.bvalid && p.bready;
  wire ar_hs = p.arvalid && p.arready, r_hs = p.rvalid && p.rready;
  wire fab_req_side = IS_MGR;                           // fabric drives AW/W/AR here

  // ------------------------------------------------------------ handshakes
  // a_aw_hold / a_w_hold / a_ar_hold / a_b_hold / a_r_hold. Intent (A3.2.1):
  // once VALID is high it stays high, with every payload field stable, until
  // the handshake. The fabric drives B/R (and the READYs) on a subordinate
  // port and AW/W/AR on a manager port; the other channels check the agents.
  // Failure: VALID drops, or a payload field changes, before READY; the
  // message prints the previous and current values. Cover: c_*_stall_p.
  a_aw_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.awvalid && !p.awready) |=> (p.awvalid && $stable(p.awaddr) && $stable(p.awid) && $stable(p.awlen) &&
                                     $stable(p.awsize) && $stable(p.awburst) && $stable(p.awlock) &&
                                     $stable(p.awcache) && $stable(p.awprot) && $stable(p.awqos)))
    else sva_fail($sformatf("a_aw_hold: AW changed or dropped before AWREADY: AWVALID=%0b AWADDR %010h->%010h AWID %0h->%0h AWLEN %0d->%0d",
                            $sampled(p.awvalid), $past(p.awaddr), $sampled(p.awaddr), $past(p.awid), $sampled(p.awid),
                            $past(p.awlen), $sampled(p.awlen)));
  a_w_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.wvalid && !p.wready) |=> (p.wvalid && $stable(p.wdata) && $stable(p.wstrb) && $stable(p.wlast)))
    else sva_fail($sformatf("a_w_hold: W changed or dropped before WREADY: WVALID=%0b WSTRB %h->%h WLAST %0b->%0b",
                            $sampled(p.wvalid), $past(p.wstrb), $sampled(p.wstrb), $past(p.wlast), $sampled(p.wlast)));
  a_ar_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.arvalid && !p.arready) |=> (p.arvalid && $stable(p.araddr) && $stable(p.arid) && $stable(p.arlen) &&
                                     $stable(p.arsize) && $stable(p.arburst) && $stable(p.arlock) &&
                                     $stable(p.arcache) && $stable(p.arprot) && $stable(p.arqos)))
    else sva_fail($sformatf("a_ar_hold: AR changed or dropped before ARREADY: ARVALID=%0b ARADDR %010h->%010h ARID %0h->%0h ARLEN %0d->%0d",
                            $sampled(p.arvalid), $past(p.araddr), $sampled(p.araddr), $past(p.arid), $sampled(p.arid),
                            $past(p.arlen), $sampled(p.arlen)));
  a_b_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.bvalid && !p.bready) |=> (p.bvalid && $stable(p.bid) && $stable(p.bresp)))
    else sva_fail($sformatf("a_b_hold: B changed or dropped before BREADY: BVALID=%0b BID %0h->%0h BRESP %0d->%0d",
                            $sampled(p.bvalid), $past(p.bid), $sampled(p.bid), $past(p.bresp), $sampled(p.bresp)));
  a_r_hold: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.rvalid && !p.rready) |=> (p.rvalid && $stable(p.rid) && $stable(p.rdata) && $stable(p.rresp) && $stable(p.rlast)))
    else sva_fail($sformatf("a_r_hold: R changed or dropped before RREADY: RVALID=%0b RID %0h->%0h RRESP %0d->%0d RLAST %0b->%0b",
                            $sampled(p.rvalid), $past(p.rid), $sampled(p.rid), $past(p.rresp), $sampled(p.rresp),
                            $past(p.rlast), $sampled(p.rlast)));

  // ------------------------------------------------------------------ reset
  // a_reset_quiet. Intent (§5.4, A3.1.2): after the first reset edge, every
  // VALID the fabric drives is low for as long as reset is held (not disabled
  // by reset). Failure: a fabric-driven VALID high in the second or later
  // reset cycle. Cover: c_reset_p, reset_cycles and reset_busy counters.
  a_reset_quiet: assert property (@(posedge p.clk)
      (p.rst && $past(p.rst)) |-> (IS_MGR ? !(p.awvalid || p.wvalid || p.arvalid) : !(p.bvalid || p.rvalid)))
    else sva_fail($sformatf("a_reset_quiet: VALID asserted during reset (aw=%0b w=%0b ar=%0b b=%0b r=%0b)",
                            $sampled(p.awvalid), $sampled(p.wvalid), $sampled(p.arvalid), $sampled(p.bvalid), $sampled(p.rvalid)));

  // ------------------------------------------------------------ burst shape
  // a_aw_legal / a_ar_legal (A3.4.1, §8.2; burst_ok above). Intent: every
  // request on the port is a legal AXI4 burst for this port's width: no
  // reserved type, WRAP length and start alignment, no 4 KB crossing for
  // INCR. On a manager port this judges the fabric's (possibly width-
  // converted) requests; on a subordinate port the testbench's. Failure: a
  // request violating any term. Cover: cg_burst (types, lengths).
  a_aw_legal: assert property (@(posedge p.clk) disable iff (p.rst)
      p.awvalid |-> burst_ok(longint'(p.awaddr), int'(p.awlen), int'(p.awsize), p.awburst))
    else sva_fail($sformatf("a_aw_legal: AW addr=%010h burst=%0d len=%0d size=%0d is not a legal AXI4 burst on this port",
                            $sampled(p.awaddr), $sampled(p.awburst), $sampled(p.awlen), $sampled(p.awsize)));
  a_ar_legal: assert property (@(posedge p.clk) disable iff (p.rst)
      p.arvalid |-> burst_ok(longint'(p.araddr), int'(p.arlen), int'(p.arsize), p.arburst))
    else sva_fail($sformatf("a_ar_legal: AR addr=%010h burst=%0d len=%0d size=%0d is not a legal AXI4 burst on this port",
                            $sampled(p.araddr), $sampled(p.arburst), $sampled(p.arlen), $sampled(p.arsize)));
  // a_aw_excl / a_ar_excl (A7.2.4; excl_ok above). Intent: an exclusive
  // request (AxLOCK) transfers a power-of-2 number of bytes, at most 128,
  // from an address aligned to that total, in at most 16 beats. On a manager
  // port this judges the fabric's (possibly width-converted) exclusive
  // request. Failure: an exclusive request breaking any term.
  // Cover: c_aw_excl_p / c_ar_excl_p.
  a_aw_excl: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.awvalid && p.awlock) |-> excl_ok(longint'(p.awaddr), int'(p.awlen), int'(p.awsize)))
    else sva_fail($sformatf("a_aw_excl: exclusive AW addr=%010h len=%0d size=%0d breaks A7.2.4 (power-of-2 total <= 128 B, aligned, <= 16 beats)",
                            $sampled(p.awaddr), $sampled(p.awlen), $sampled(p.awsize)));
  a_ar_excl: assert property (@(posedge p.clk) disable iff (p.rst)
      (p.arvalid && p.arlock) |-> excl_ok(longint'(p.araddr), int'(p.arlen), int'(p.arsize)))
    else sva_fail($sformatf("a_ar_excl: exclusive AR addr=%010h len=%0d size=%0d breaks A7.2.4 (power-of-2 total <= 128 B, aligned, <= 16 beats)",
                            $sampled(p.araddr), $sampled(p.arlen), $sampled(p.arsize)));

  // ----------------------------------------------------- manager-side rules
  if (IS_MGR) begin : g_mgr
    // a_aw_window / a_ar_window. Intent (§6): a manager only sees addresses
    // of its own window. Failure: a request outside it. Cover: aw/ar counts.
    a_aw_window: assert property (@(posedge p.clk) disable iff (p.rst) p.awvalid |-> win_of(p.awaddr) == PORT)
      else sva_fail($sformatf("a_aw_window: AWADDR %010h outside this manager's window", $sampled(p.awaddr)));
    a_ar_window: assert property (@(posedge p.clk) disable iff (p.rst) p.arvalid |-> win_of(p.araddr) == PORT)
      else sva_fail($sformatf("a_ar_window: ARADDR %010h outside this manager's window", $sampled(p.araddr)));
    // a_id_extend. Intent (§10): the 7-bit {port, ID} is zero-extended to the
    // manager's ID width. Failure: a nonzero upper ID bit. Cover: aw/ar counts.
    a_id_extend: assert property (@(posedge p.clk) disable iff (p.rst)
        (p.awvalid |-> p.awid[M_ID_W-1:7] == '0) and (p.arvalid |-> p.arid[M_ID_W-1:7] == '0))
      else sva_fail($sformatf("a_id_extend: manager ID not zero-extended from 7 bits (AWVALID=%0b AWID=%0h ARVALID=%0b ARID=%0h)",
                              $sampled(p.awvalid), $sampled(p.awid), $sampled(p.arvalid), $sampled(p.arid)));
  end

  // ------------------------------------------------------------ bookkeeping
  int unsigned n_aw, n_w_bursts, n_b, n_ar, n_rlast;   // handshakes since reset
  int unsigned w_cnt;                                  // beats of the W burst in progress
  int unsigned awl[$], wbl[$];                         // AW lengths (beats), completed W burst lengths, in order
  int unsigned rq_id[$], rq_len[$], rq_cnt[$];        // outstanding reads in AR order: ID, beats, beats seen
  bit          rq_lock[$];                             // ... and whether the read was exclusive (ARLOCK)
  int unsigned excl_w[NID], wr_w[NID];                 // per ID: outstanding exclusive writes, all writes
  int unsigned aw_stall_run, w_stall_run, ar_stall_run, b_stall_run, r_stall_run;
  int unsigned b_idle_run, r_idle_run, w_idle_run;
  bit          had_decerr_w, had_decerr_r;              // last completion on this channel was a DECERR
  int          r_open_id = -1;                         // ID whose read burst is in progress
  // Cover counters.
  int unsigned c_aw, c_w, c_b, c_ar, c_r, c_aw_stall, c_w_stall, c_ar_stall, c_b_stall, c_r_stall;
  int unsigned c_w_first, c_r_interleave, c_exokay, c_decerr, c_rd_out4, c_wr_out4, c_reset_cycles, c_reset_busy;
  int unsigned max_rd_out, max_wr_out;
  int unsigned c_wstrb_checked, c_wstrb_early, c_b_matched;

  // Per-transaction write tracking (blocking, own sequence numbers). AW
  // number j (from 0 since reset) owns W burst number j (A3.3.1: W follows
  // AW order). wi_*: the shape of AW j, kept until its B; wo_*: writes
  // awaiting B, in AW order, with ID and whether the address is unmapped.
  // wp_*: W beats that arrived before their AW (checked when it arrives).
  int unsigned        aw_seq, wb_seq, wbeat;
  longint unsigned    wi_addr[int];
  int unsigned        wi_len[int], wi_size[int];
  logic [1:0]         wi_burst[int];
  int unsigned        wo_seq[$], wo_id[$];
  bit                 wo_unmapped[$];
  logic [MAX_SB-1:0]  wp_strb[$];
  int unsigned        wp_seq[$], wp_beat[$];
  bit                 answered[int];   // B already given, W burst still open (FAB-BUG-001 symptom)

  function automatic void drop_aw(int unsigned seq);
    wi_addr.delete(seq); wi_len.delete(seq); wi_size.delete(seq); wi_burst.delete(seq);
  endfunction

  function automatic int unsigned idx(logic [M_ID_W-1:0] id);
    return int'(id) % NID;
  endfunction

  // a_wstrb_lanes. Intent (A3.4.3, §7): on every W beat, WSTRB is zero on
  // every byte lane outside the lanes of that beat's address and size
  // (lane_mask above); sparse strobes inside the lanes are legal. On a
  // manager port this judges the fabric's width converter; on a
  // subordinate port the testbench. Failure: a strobe outside the lanes;
  // the message gives the beat, its AW and both masks. Cover:
  // wstrb_checked= (and wstrb_early= for beats that led their AW),
  // c_wstrb_narrow_p.
  function automatic void check_strb(int unsigned seq, int unsigned beat, logic [MAX_SB-1:0] strb);
    logic [MAX_SB-1:0] lanes = lane_mask(wi_addr[seq], wi_len[seq], wi_size[seq], wi_burst[seq], beat);
    logic [MAX_SB-1:0] used  = '0;
    for (int i = 0; i < BYTES; i++) used[i] = strb[i];
    c_wstrb_checked++;
    if ((used & ~lanes) != '0)
      sva_fail($sformatf("a_wstrb_lanes: W beat %0d of AW addr=%010h len=%0d size=%0d burst=%0d has WSTRB %h outside its lanes %h",
                         beat, wi_addr[seq], wi_len[seq], wi_size[seq], wi_burst[seq], used, lanes));
  endfunction

  // Locals of the always block are static: declared here, assigned before use.
  string m;
  int k, q, bq;
  int unsigned wdone0;
  bit exp_last;
  int unsigned new_aw;   // 1 if this cycle's AW handshake added the last wo_* entry
  always @(posedge p.clk) begin
    if (p.rst) begin
      aw_seq = 0; wb_seq = 0; wbeat = 0;
      wi_addr.delete(); wi_len.delete(); wi_size.delete(); wi_burst.delete();
      wo_seq.delete(); wo_id.delete(); wo_unmapped.delete();
      wp_strb.delete(); wp_seq.delete(); wp_beat.delete(); answered.delete();
      c_reset_cycles++;
      if (!$past(p.rst) && (n_aw != n_b || n_ar != n_rlast)) c_reset_busy++;
      n_aw <= 0; n_w_bursts <= 0; n_b <= 0; n_ar <= 0; n_rlast <= 0; w_cnt <= 0;
      awl.delete(); wbl.delete();
      rq_id.delete(); rq_len.delete(); rq_cnt.delete(); rq_lock.delete();
      for (int i = 0; i < NID; i++) begin excl_w[i] = 0; wr_w[i] = 0; end
      aw_stall_run <= 0; w_stall_run <= 0; ar_stall_run <= 0; b_stall_run <= 0; r_stall_run <= 0;
      b_idle_run <= 0; r_idle_run <= 0; w_idle_run <= 0;
      had_decerr_w <= 0; had_decerr_r <= 0; r_open_id <= -1;
    end else begin
      // ---- per-transaction write tracking (a_wstrb_lanes, a_b_after_w).
      wdone0 = wb_seq;                       // W bursts complete before this cycle
      if (aw_hs) begin
        wi_addr[aw_seq] = longint'(p.awaddr); wi_len[aw_seq] = int'(p.awlen);
        wi_size[aw_seq] = int'(p.awsize);     wi_burst[aw_seq] = p.awburst;
        wo_seq.push_back(aw_seq); wo_id.push_back(idx(p.awid)); wo_unmapped.push_back(win_of(p.awaddr) < 0);
        aw_seq++;
        // W beats that led this AW are checked now.
        while (wp_seq.size() != 0 && wi_addr.exists(wp_seq[0])) begin
          check_strb(wp_seq[0], wp_beat[0], wp_strb[0]);
          void'(wp_seq.pop_front()); void'(wp_beat.pop_front()); void'(wp_strb.pop_front());
        end
      end
      if (w_hs) begin
        if (wi_addr.exists(wb_seq)) check_strb(wb_seq, wbeat, p.wstrb);
        else begin c_wstrb_early++; wp_seq.push_back(wb_seq); wp_beat.push_back(wbeat); wp_strb.push_back(p.wstrb); end
        if (p.wlast) begin
          if (answered.exists(wb_seq)) begin drop_aw(wb_seq); answered.delete(wb_seq); end
          wb_seq++; wbeat = 0;
        end else wbeat++;
      end
      // ---- a_w_beats. Intent (A3.4.1, A3.3.1): each W burst (ended by WLAST)
      // has AWLEN + 1 beats, matched in AW order (AXI4 W follows AW order and
      // may lead its AW). Failure: a WLAST burst of a different length.
      // Cover: w, w_first counters, c_wlast_p.
      if (aw_hs) begin
        awl.push_back(int'(p.awlen) + 1);
        if (p.awlock) excl_w[idx(p.awid)]++;
        wr_w[idx(p.awid)]++;
        c_aw++;
      end
      if (w_hs) begin
        c_w++;
        if (int'(n_aw) + (aw_hs ? 1 : 0) <= int'(n_w_bursts) && w_cnt == 0) c_w_first++;
        if (p.wlast) begin wbl.push_back(w_cnt + 1); w_cnt <= 0; n_w_bursts <= n_w_bursts + 1; end
        else w_cnt <= w_cnt + 1;
      end
      while (awl.size() && wbl.size()) begin
        if (awl[0] != wbl[0])
          sva_fail($sformatf("a_w_beats: W burst of %0d beats (WLAST), AWLEN+1 = %0d", wbl[0], awl[0]));
        void'(awl.pop_front()); void'(wbl.pop_front());
      end
      // a_issue_limit. Intent (§8.3, §11): at most M_ISSUE (4) transactions
      // per direction are outstanding at a manager. Checked when a request is
      // accepted: the others still outstanding (a completion in the same
      // cycle counts). Failure: a fifth (FAB-BUG-005, waivable). Cover:
      // rd_out_ge4 / wr_out_ge4 and max_rd_out / max_wr_out.
      if (IS_MGR && aw_hs && int'(n_aw) - int'(n_b) - (b_hs ? 1 : 0) >= M_ISSUE_MAX)
        sva_known(5, $sformatf("a_issue_limit: AW accepted with %0d writes already outstanding (limit %0d, MAS §8.3)",
                               int'(n_aw) - int'(n_b) - (b_hs ? 1 : 0), M_ISSUE_MAX));
      if (IS_MGR && ar_hs && int'(n_ar) - int'(n_rlast) - ((r_hs && p.rlast) ? 1 : 0) >= M_ISSUE_MAX)
        sva_known(5, $sformatf("a_issue_limit: AR accepted with %0d reads already outstanding (limit %0d, MAS §8.3)",
                               int'(n_ar) - int'(n_rlast) - ((r_hs && p.rlast) ? 1 : 0), M_ISSUE_MAX));
      if (aw_hs) n_aw <= n_aw + 1;
      // a_b_id. Intent (A3.3.1, A5.3): a B response carries the ID of a
      // write that is outstanding on this port. Checked once per response
      // (first BVALID cycle), before this cycle's B handshake retires the
      // write, against the writes accepted in EARLIER cycles: an AW taken in
      // this same cycle does not count (A3.3.1: the B may only follow the AW
      // handshake). Failure: BVALID whose ID has no accepted, unanswered AW;
      // the message gives the ID and response. Cover: c_b_p (b= counter).
      new_aw = aw_hs ? 1 : 0;
      if (p.bvalid && b_stall_run == 0 &&
          int'(wr_w[idx(p.bid)]) - ((aw_hs && idx(p.awid) == idx(p.bid)) ? 1 : 0) <= 0)
        sva_fail($sformatf("a_b_id: BVALID id=%0h resp=%0d with no write of that ID outstanding", p.bid, p.bresp));
      // a_b_after_w. Intent (A3.3.1): a write response follows the AW and
      // the last W beat of its own transaction. The B is attributed to the
      // oldest unanswered AW of its ID (same-ID responses return in order,
      // A5.3), and that AW's W burst (number = its AW number, W follows AW
      // order) must have completed with WLAST in an earlier cycle. Checked
      // once per response (first BVALID cycle), against AWs accepted before
      // this cycle (same-cycle AW excluded). Failure: BVALID before the
      // WLAST of its burst; waivable as FAB-BUG-001 only for a DECERR to an
      // unmapped address on a subordinate port. Cover: b_matched=, c_b_p.
      bq = -1;
      foreach (wo_id[i]) if (bq < 0 && i < int'(wo_id.size()) - int'(new_aw) && wo_id[i] == idx(p.bid)) bq = i;
      if (p.bvalid && b_stall_run == 0 && bq >= 0) begin
        c_b_matched++;
        if (wo_seq[bq] >= wdone0) begin
          m = $sformatf("a_b_after_w: BVALID (id=%0h resp=%0d) for AW #%0d addr=%010h before its W burst completed (%0d W bursts done)",
                        p.bid, p.bresp, wo_seq[bq], wi_addr[wo_seq[bq]], wdone0);
          if (!IS_MGR && p.bresp == 2'b11 && wo_unmapped[bq]) sva_known(1, m); else sva_fail(m);
        end
      end
      if (b_hs && bq >= 0) begin
        // The AW's shape is dropped once both its B and its W burst are done.
        if (wo_seq[bq] < wb_seq) drop_aw(wo_seq[bq]); else answered[wo_seq[bq]] = 1;
        wo_seq.delete(bq); wo_id.delete(bq); wo_unmapped.delete(bq);
      end
      // ---- a_exokay (A7.2): EXOKAY on B only for an exclusive write.
      // Failure: EXOKAY with no exclusive write of that ID. Cover: exokay.
      if (b_hs) begin
        c_b++;
        // FAB-BUG-003 waiver window: from a DECERR B until the channel
        // completes a later write with any other response (the port then
        // works again, so the symptom has ended). An AW handshake alone does
        // not end it: on ports 2-4 the width converter accepts the AW before
        // the crossbar's address stage, which is the part that hangs.
        if (p.bresp == 2'b11) begin c_decerr++; if (!IS_MGR) had_decerr_w <= 1; end
        else had_decerr_w <= 0;
        if (p.bresp == 2'b01) begin
          c_exokay++;
          // A7.2: EXOKAY only for an exclusive write.
          if (excl_w[idx(p.bid)] == 0) sva_fail($sformatf("a_exokay: EXOKAY on B id=%0h with no exclusive write outstanding", p.bid));
        end
        // An EXOKAY B ends an exclusive write; another B ends one only if
        // every outstanding write of this ID is exclusive (same-ID B order
        // across managers is not fixed, so no other attribution is sound).
        if (excl_w[idx(p.bid)] != 0 && (p.bresp == 2'b01 || excl_w[idx(p.bid)] == wr_w[idx(p.bid)])) excl_w[idx(p.bid)]--;
        if (wr_w[idx(p.bid)] != 0) wr_w[idx(p.bid)]--;
        n_b <= n_b + 1;
      end
      // ---- a_r_id / a_rlast. Intent (A3.4.1, A5.3.5): every R beat belongs
      // to an outstanding read of its ID; a read has ARLEN + 1 beats with
      // RLAST on the last only, counted per ID (different IDs may interleave).
      // Failure: an R beat with no read of that ID, or RLAST on the wrong
      // beat. An R beat is matched only against reads accepted in an
      // earlier cycle (A3.3.1: R follows the AR handshake), so this cycle's
      // AR is recorded after the R check. Cover: r, r_interleave counters,
      // c_rlast_p.
      if (r_hs) begin
        k = idx(p.rid);
        c_r++;
        if (p.rresp == 2'b01) c_exokay++;
        if (r_open_id >= 0 && r_open_id != k) c_r_interleave++;
        q = -1;
        foreach (rq_id[i]) if (q < 0 && rq_id[i] == k) q = i;     // oldest read of this ID
        if (q < 0) sva_fail($sformatf("a_r_id: R beat id=%0h with no outstanding read of that ID", p.rid));
        else begin
          // a_r_exokay. Intent (A7.2, A7.2.3): EXOKAY only answers an
          // exclusive read. Failure: an R beat with RRESP = EXOKAY whose read
          // (the oldest outstanding of that ID) had ARLOCK = 0; the message
          // gives the ID. Cover: c_r_exokay_p (and the exokay= counter).
          if (p.rresp == 2'b01 && !rq_lock[q])
            sva_fail($sformatf("a_r_exokay: EXOKAY on R id=%0h for a read that was not exclusive", p.rid));
          exp_last = (rq_cnt[q] + 1 == rq_len[q]);
          if (p.rlast != exp_last)
            sva_fail($sformatf("a_rlast: R id=%0h beat %0d of %0d with RLAST=%0b", p.rid, rq_cnt[q] + 1, rq_len[q], p.rlast));
          if (p.rlast || exp_last) begin
            rq_id.delete(q); rq_len.delete(q); rq_cnt.delete(q); rq_lock.delete(q); n_rlast <= n_rlast + 1; r_open_id <= -1;
            if (p.rresp == 2'b11) begin c_decerr++; if (!IS_MGR) had_decerr_r <= 1; end
            else had_decerr_r <= 0;   // a later non-DECERR read completed: waiver window ends
          end else begin rq_cnt[q] = rq_cnt[q] + 1; r_open_id <= k; end
        end
      end
      if (ar_hs) begin rq_id.push_back(idx(p.arid)); rq_len.push_back(int'(p.arlen) + 1); rq_cnt.push_back(0); rq_lock.push_back(p.arlock); n_ar <= n_ar + 1; c_ar++; end
      // ---- stalls (cover) and liveness on the fabric-driven side.
      aw_stall_run <= (p.awvalid && !p.awready) ? aw_stall_run + 1 : 0;
      w_stall_run  <= (p.wvalid && !p.wready)   ? w_stall_run + 1 : 0;
      ar_stall_run <= (p.arvalid && !p.arready) ? ar_stall_run + 1 : 0;
      b_stall_run  <= (p.bvalid && !p.bready)   ? b_stall_run + 1 : 0;
      r_stall_run  <= (p.rvalid && !p.rready)   ? r_stall_run + 1 : 0;
      if (p.awvalid && !p.awready) c_aw_stall++;
      if (p.wvalid && !p.wready) c_w_stall++;
      if (p.arvalid && !p.arready) c_ar_stall++;
      if (p.bvalid && !p.bready) c_b_stall++;
      if (p.rvalid && !p.rready) c_r_stall++;
      if (n_ar - n_rlast > max_rd_out) max_rd_out = n_ar - n_rlast;
      if (n_aw - n_b > max_wr_out) max_wr_out = n_aw - n_b;
      if (n_ar - n_rlast >= 4) c_rd_out4++;
      if (n_aw - n_b >= 4) c_wr_out4++;
      b_idle_run <= (n_aw > n_b && n_w_bursts > n_b && !p.bvalid) ? b_idle_run + 1 : 0;
      r_idle_run <= (n_ar > n_rlast && !p.rvalid) ? r_idle_run + 1 : 0;
      w_idle_run <= (n_aw > n_w_bursts && !p.wvalid) ? w_idle_run + 1 : 0;
      if (!IS_MGR) begin
        // a_aw_accept / a_ar_accept / a_w_accept / a_b_live / a_r_live.
        // Intent (§6 "an errant access never hangs", §8.1): the fabric accepts
        // requests and data, and answers, within ACCEPT_MAX / RESP_MAX cycles.
        // Failure: a VALID waiting, or an owed response missing, that long.
        // Waivable (FAB-BUG-003) only while the channel's last completion
        // was a DECERR. Cover: aw/ar/w/b/r stall counters.
        if (aw_stall_run == ACCEPT_MAX) begin
          m = $sformatf("a_aw_accept: AWVALID not accepted for %0d cycles", ACCEPT_MAX);
          if (had_decerr_w) sva_known(3, {m, " after a DECERR write on this port"}); else sva_fail(m);
        end
        if (ar_stall_run == ACCEPT_MAX) begin
          m = $sformatf("a_ar_accept: ARVALID not accepted for %0d cycles", ACCEPT_MAX);
          if (had_decerr_r) sva_known(3, {m, " after a DECERR read on this port"}); else sva_fail(m);
        end
        if (w_stall_run == ACCEPT_MAX) begin
          // The W data of an AW the port never accepts (FAB-BUG-003) waits too.
          m = $sformatf("a_w_accept: WVALID not accepted for %0d cycles", ACCEPT_MAX);
          if (had_decerr_w) sva_known(3, {m, " after a DECERR write on this port"}); else sva_fail(m);
        end
        if (b_idle_run == RESP_MAX) begin
          m = $sformatf("a_b_live: a complete write has had no B for %0d cycles", RESP_MAX);
          if (had_decerr_w) sva_known(3, {m, " after a DECERR write on this port"}); else sva_fail(m);
        end
        if (r_idle_run == RESP_MAX) begin
          m = $sformatf("a_r_live: an accepted read has had no R beat for %0d cycles", RESP_MAX);
          if (had_decerr_r) sva_known(3, {m, " after a DECERR read on this port"}); else sva_fail(m);
        end
      end else begin
        // a_bready_live / a_rready_live / a_w_live. Intent (§8.1): on a
        // manager port the fabric takes the target's responses and delivers
        // the W data it owes. Failure: BVALID/RVALID not taken, or owed W data
        // not sent, for the bound. Cover: b_stall / r_stall counters.
        if (b_stall_run == ACCEPT_MAX) sva_fail($sformatf("a_bready_live: BVALID not accepted for %0d cycles", ACCEPT_MAX));
        if (r_stall_run == ACCEPT_MAX) sva_fail($sformatf("a_rready_live: RVALID not accepted for %0d cycles", ACCEPT_MAX));
        if (w_idle_run == RESP_MAX) sva_fail($sformatf("a_w_live: W data owed for an accepted AW not sent for %0d cycles", RESP_MAX));
      end
    end
  end

  // Debug trace of read handshakes (+fab_trace).
  bit trace;
  initial trace = $test$plusargs("fab_trace");
  always @(posedge p.clk) if (trace && !p.rst) begin
    if (ar_hs) $display("TRACE %0t %s AR id=%0h addr=%010h len=%0d size=%0d burst=%0d", $time, side, p.arid, p.araddr, p.arlen, p.arsize, p.arburst);
    if (r_hs) $display("TRACE %0t %s R  id=%0h last=%0b resp=%0d", $time, side, p.rid, p.rlast, p.rresp);
    if (aw_hs) $display("TRACE %0t %s AW id=%0h addr=%010h len=%0d size=%0d burst=%0d out=%0d", $time, side, p.awid, p.awaddr, p.awlen, p.awsize, p.awburst, n_aw - n_b);
    if (b_hs) $display("TRACE %0t %s B  id=%0h resp=%0d out=%0d", $time, side, p.bid, p.bresp, n_aw - n_b);
  end

  // ------------------------------------------------------------------ covers
  c_aw_stall_p: cover property (@(posedge p.clk) disable iff (p.rst) p.awvalid && !p.awready);
  c_w_stall_p:  cover property (@(posedge p.clk) disable iff (p.rst) p.wvalid && !p.wready);
  c_ar_stall_p: cover property (@(posedge p.clk) disable iff (p.rst) p.arvalid && !p.arready);
  c_b_stall_p:  cover property (@(posedge p.clk) disable iff (p.rst) p.bvalid && !p.bready);
  c_r_stall_p:  cover property (@(posedge p.clk) disable iff (p.rst) p.rvalid && !p.rready);
  c_wlast_p:    cover property (@(posedge p.clk) disable iff (p.rst) w_hs && p.wlast);
  c_rlast_p:    cover property (@(posedge p.clk) disable iff (p.rst) r_hs && p.rlast);
  c_b_p:        cover property (@(posedge p.clk) disable iff (p.rst) b_hs);
  c_reset_p:    cover property (@(posedge p.clk) p.rst && !$past(p.rst));
  // a_reset_quiet's antecedent: reset held for a second cycle or more.
  c_reset_held_p: cover property (@(posedge p.clk) p.rst && $past(p.rst));
  // Handshake witnesses per channel (antecedents of the hold, legality,
  // a_w_beats and a_wstrb_lanes checks), EXOKAY split by channel (a_exokay,
  // a_r_exokay), exclusive requests (a_aw_excl / a_ar_excl), and a W beat
  // with some lanes of the bus strobed off (a_wstrb_lanes judging a narrow
  // or sparse beat).
  c_aw_hs_p:        cover property (@(posedge p.clk) disable iff (p.rst) aw_hs);
  c_w_hs_p:         cover property (@(posedge p.clk) disable iff (p.rst) w_hs);
  c_ar_hs_p:        cover property (@(posedge p.clk) disable iff (p.rst) ar_hs);
  c_r_hs_p:         cover property (@(posedge p.clk) disable iff (p.rst) r_hs);
  c_b_exokay_p:     cover property (@(posedge p.clk) disable iff (p.rst) b_hs && p.bresp == 2'b01);
  c_r_exokay_p:     cover property (@(posedge p.clk) disable iff (p.rst) r_hs && p.rresp == 2'b01);
  c_aw_excl_p:      cover property (@(posedge p.clk) disable iff (p.rst) aw_hs && p.awlock);
  c_ar_excl_p:      cover property (@(posedge p.clk) disable iff (p.rst) ar_hs && p.arlock);
  c_wstrb_narrow_p: cover property (@(posedge p.clk) disable iff (p.rst) w_hs && !(&p.wstrb[BYTES-1:0]));

  final if (sva_silent) $display("FAB_SVA_SILENCED %s failures=%0d (+fab_sva_silent: assertion failures counted, not reported)", side, n_sva_silenced);
  final $display("FAB_SVA_COVER %s aw=%0d w=%0d b=%0d ar=%0d r=%0d aw_stall=%0d w_stall=%0d ar_stall=%0d b_stall=%0d r_stall=%0d w_first=%0d r_interleave=%0d exokay=%0d decerr=%0d rd_out_ge4=%0d wr_out_ge4=%0d max_rd_out=%0d max_wr_out=%0d reset_cycles=%0d reset_busy=%0d wstrb_checked=%0d wstrb_early=%0d b_matched=%0d waived001=%0d waived003=%0d waived005=%0d errors=%0d",
                 side, c_aw, c_w, c_b, c_ar, c_r, c_aw_stall, c_w_stall, c_ar_stall, c_b_stall, c_r_stall, c_w_first,
                 c_r_interleave, c_exokay, c_decerr, c_rd_out4, c_wr_out4, max_rd_out, max_wr_out, c_reset_cycles,
                 c_reset_busy, c_wstrb_checked, c_wstrb_early, c_b_matched, n_waived1, n_waived3, n_waived5, n_err);
endmodule
