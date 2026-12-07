// Reference model and scoreboard (MAS §6-§11, addendum §22-§26, register XML).
//
// The model is built from the specification and the observed boundary only:
//  - Registers: every APB write updates the model; every APB read is compared
//    (BUSY, SYNC_LATCH bit 0 and ERR_CODE under the rules of D3, D4, D5).
//  - Starts: CTRL.START, SYNC_LATCH write-one and ch_sync_i (with SYNC_ENABLE)
//    capture LENGTH/SOURCE/DESTINATION (§11.4) and make the channel pending.
//  - Arbitration (§6.3, §14): one pending channel is granted per cycle, round
//    robin starting after the last granted channel. Granted transfers execute
//    one at a time in grant order (addendum §23.3, §26), so the order in which
//    descriptors begin on AXI (first AR of a new ID) is checked against it.
//  - Bursts: attributed to the executing transfer by ID and checked against
//    it: INCR, full width, <= MAX_BURST_BEATS, no 4 KB crossing (§17.2),
//    consecutive addresses from the expected address, inside the windows,
//    strobes only on the transfer's bytes, WLAST, B only after its W beats.
//  - Completion (§6.4, §8.1): a completion may be revealed by ch_irq (only with
//    IRQ_ENABLE), by dma_irq (only for a masked-in channel), by a STATUS or
//    IRQ_STATUS read, or by the next descriptor beginning. Whatever reveals it,
//    the transfer must have no bursts outstanding and, unless an AXI error was
//    returned, all its bytes must have been written and acknowledged. Then the
//    write stream and the destination memory are compared with the source,
//    DONE or ERROR is predicted, and the IRQ outputs are checked:
//    ch_irq[c] == IRQ_ENABLE[c] at the completion, dma_irq == OR over channels
//    completing in that cycle of IRQ_ENABLE_MASK (D10).
//
// Known defects (docs/bugs.md): only each defect's exact symptom goes through
// known(); with +waive_DMA_BUG_00n it becomes a counted warning, otherwise an
// error. Any other failure of the same check stays an error.

class dma_xfer;
  int                ch;
  dma_how_e          how;
  bit                block;
  logic [31:0]       len;              // effective bytes (block length or packet size)
  logic [ADDR_W-1:0] src, dst;
  logic [ADDR_W-1:0] next_ar, next_aw; // expected next burst addresses
  logic [7:0]        src_bytes[$];     // source snapshot at start
  logic [7:0]        wstream[$];       // bytes written (strobed lanes) in write order
  bit                axi_error, err_on_read;
  logic [1:0]        err_resp;
  int unsigned       err_burst;        // index of the burst that returned the first error
  int unsigned       ar_bursts, aw_bursts, b_got, w_bursts_done;
  int unsigned       max_outst;        // most bursts of one direction outstanding at once (coverage)
  int unsigned       r_beats_due, r_beats_got, w_beats_got;
  int unsigned       ar_beats[$];      // beats per AR burst
  int unsigned       r_idx, r_in_burst;
  longint unsigned   aw_cum[$];        // bytes covered by AW bursts 0..k
  longint unsigned   b_bytes;          // bytes of the bursts acknowledged by B
  bit                begun, aw_waived;
  longint            waive_lo[$], waive_hi[$]; // destination offsets [lo, hi) touched by DMA-BUG-001 bursts
  int unsigned       contenders;       // channels pending when this one was granted
  int                prev_grant;       // last granted channel before this grant
  longint unsigned   t_start, t_begin;

  function longint unsigned words_bytes();
    return ((longint'(len) + BYTES - 1) / BYTES) * BYTES;
  endfunction
  function bit outstanding();
    return r_beats_got != r_beats_due || b_got != aw_bursts;
  endfunction
  function bit bus_complete();
    if (len == 0) return 1;
    return begun && !outstanding() && (axi_error || b_bytes >= words_bytes());
  endfunction
endclass

class dma_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(dma_scoreboard)
  uvm_analysis_imp #(dma_evt, dma_scoreboard) imp;
  dma_cfg      cfg;
  dma_axi_mem  mem;
  dma_coverage cov;

  // Register model.
  bit              enable[N_CH], irq_en[N_CH], mode_block[N_CH], sync_en[N_CH];
  logic [31:0]     len_r[N_CH], src_r[N_CH], dst_r[N_CH];
  bit              done_sticky[N_CH], err_sticky[N_CH], pending_irq[N_CH];
  bit              err_ever[N_CH];   // an error completed on the channel since reset (ERR_CODE, D5)
  logic [N_CH-1:0] irq_mask;
  // Values in effect during the current cycle (writes take effect at the
  // edge that samples them).
  bit              irq_en_eff[N_CH];
  logic [N_CH-1:0] mask_eff;
  bit              start_next[N_CH];   // write-one start sampled last cycle
  dma_how_e        start_how[N_CH];

  // Transfer model.
  dma_xfer         pend[N_CH];         // started, waiting for a grant
  dma_xfer         granted[$];         // granted, length > 0, in grant order
  dma_xfer         zl[$];              // granted zero-length transfers (error pending)
  dma_xfer         active;             // the descriptor executing on AXI
  dma_xfer         last_done[N_CH];
  bit              extra_done_seen[N_CH];
  int              last_grant;         // round robin: last granted channel
  // DMA-BUG-006 signature model: pointer = accepts since reset, modulo N.
  bit              sig_pend[N_CH];
  longint unsigned sig_len[N_CH];
  int unsigned     sig_accepts;
  int              sig_order[$];
  longint unsigned cyc;
  longint unsigned last_start[N_CH];
  longint unsigned last_gcyc[N_CH];   // last cycle either arbitration model granted c

  typedef struct { dma_xfer x; logic [ADDR_W-1:0] start; int unsigned total; int unsigned done; } wburst_t;
  wburst_t         wq[$];              // AW bursts awaiting W beats, oldest first
  // W beats seen before their burst's AW (legal: AXI A3.3 lets a manager send
  // W first). Held in order and checked as soon as the AW arrives.
  dma_evt          early_w[$];
  longint unsigned n_early_w;

  bit              waive[1:7];
  longint unsigned n_waived[1:7];
  longint unsigned n_apb_reads, n_xfers, n_done, n_err, n_mismatch, n_reset_dropped, n_contended;
  int              last_served = N_CH - 1;   // channel whose first AR was seen last (cg_arb)
  longint unsigned n_dst_bytes, n_dst_waived_bytes;
  longint unsigned n_reanchor;                         // model state taken from the DUT after a reported event (D13, waiver 003)   // destination bytes compared / excluded (DMA-BUG-001)
  bit              excl[];                            // per destination byte: excluded by the DMA-BUG-001 waiver
  longint unsigned n_seen[5];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction
  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(dma_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("DMA_CFG", "no dma_cfg")
    for (int b = 1; b <= 7; b++) waive[b] = dma_waived(b);
    reset_model();
  endfunction

  function void reset_model();
    foreach (enable[c]) begin
      enable[c] = 0; irq_en[c] = 0; mode_block[c] = 0; sync_en[c] = 0;
      len_r[c] = 0; src_r[c] = 0; dst_r[c] = 0;
      done_sticky[c] = 0; err_sticky[c] = 0; pending_irq[c] = 0; err_ever[c] = 0;
      irq_en_eff[c] = 0; start_next[c] = 0; pend[c] = null; last_done[c] = null;
      extra_done_seen[c] = 0; sig_pend[c] = 0; last_start[c] = 0; last_gcyc[c] = 0;
    end
    irq_mask = '0; mask_eff = '0;
    granted.delete(); zl.delete(); active = null; wq.delete(); early_w.delete(); sig_order.delete();
    last_grant = N_CH - 1; sig_accepts = 0; last_served = N_CH - 1;
  endfunction

  function void fail(string msg);
    n_mismatch++;
    `uvm_error("DMA_SB_MISMATCH", msg)
  endfunction
  function void known(int bug, string msg);
    if (waive[bug]) begin
      n_waived[bug]++;
      `uvm_warning($sformatf("DMA_WAIVED_BUG_%03d", bug), msg)
    end else fail($sformatf("%s (DMA-BUG-%03d)", msg, bug));
  endfunction

  // ------------------------------------------------------------- arbitration
  function void start(int c, dma_how_e how);
    dma_xfer x = new();
    x.ch = c; x.how = how; x.block = mode_block[c];
    x.src = src_r[c]; x.dst = dst_r[c];
    // MAS §6.1: block mode uses LENGTH_BYTES (saturated, XML); packet mode
    // moves one data-bus word ("packet-aligned ... AXI data bus granularity").
    x.len = mode_block[c] ? len_r[c] : 32'(BYTES);
    x.next_ar = x.src; x.next_aw = x.dst;
    x.t_start = cyc;
    for (int i = 0; i < x.len; i++) x.src_bytes.push_back(mem.read_byte(x.src + i));
    if (pend[c] != null)
      `uvm_info("DMA_SB", $sformatf("ch %0d restarted while still pending: parameters replaced (D7)", c), UVM_LOW)
    pend[c] = x;
    sig_pend[c] = 1;
    sig_len[c] = x.len;
    last_start[c] = cyc;
    n_xfers++;
    `uvm_info("DMA_SB", $sformatf("start ch %0d (%s): src=%08h dst=%08h len=%0d", c, how.name(), x.src, x.dst, x.len), UVM_HIGH)
  endfunction

  // One grant per cycle among enabled pending channels.
  function void grant_step();
    int n = 0, c = -1, s = -1;
    // Signature model (DMA-BUG-006): first pending at or after accepts mod N.
    // It steps on its own, so it keeps counting accepts like the RTL does.
    for (int k = 0; k < N_CH; k++) begin
      int i = (int'(sig_accepts % N_CH) + k) % N_CH;
      if (sig_pend[i] && enable[i]) begin s = i; break; end
    end
    if (s >= 0) begin
      sig_pend[s] = 0;
      last_gcyc[s] = cyc;
      sig_accepts++;
      if (sig_len[s] != 0) sig_order.push_back(s);
    end
    // Specification model: round robin after the last granted channel.
    foreach (pend[i]) if (pend[i] != null && enable[i]) n++;
    if (n == 0) return;
    for (int k = 1; k <= N_CH; k++) begin
      int i = (last_grant + k) % N_CH;
      if (pend[i] != null && enable[i]) begin c = i; break; end
    end
    begin
      dma_xfer x = pend[c];
      pend[c] = null;
      last_gcyc[c] = cyc;
      x.contenders = n;
      x.prev_grant = last_grant;
      if (n > 1) n_contended++;
      last_grant = c;
      if (x.len == 0) zl.push_back(x); else granted.push_back(x);
    end
  endfunction
  function void tick();
    foreach (irq_en_eff[c]) irq_en_eff[c] = irq_en[c];
    mask_eff = irq_mask;
    grant_step();
    // A write-one start sampled last cycle reaches the channel at this edge.
    foreach (start_next[c]) if (start_next[c]) begin
      start_next[c] = 0;
      if (enable[c]) start(c, start_how[c]);
      if (cov != null) cov.sample_start_req(enable[c], start_how[c]);
    end
  endfunction

  function int find(ref dma_xfer l[$], input int c);
    foreach (l[i]) if (l[i].ch == c) return i;
    return -1;
  endfunction

  // Channels still waiting for a grant, in round-robin order (for messages).
  function string pend_list();
    string s = "";
    for (int k = 1; k <= N_CH; k++) begin
      int i = (last_grant + k) % N_CH;
      if (pend[i] != null) s = {s, $sformatf(" %0d", i)};
    end
    return s;
  endfunction

  // A new descriptor begins on AXI (first AR with a new ID).
  function dma_xfer begin_descriptor(int c);
    int idx;
    bit moved = 0, reported = 0;
    string order = "";
    dma_xfer x;
    if (active != null) begin
      // The previous descriptor completed without a visible pulse.
      dma_xfer p = active;
      if (!p.bus_complete())
        fail($sformatf("ch %0d began while ch %0d's transfer still has bursts outstanding (one descriptor at a time, addendum §23.3)",
                       c, p.ch));
      active = null;
      finish(p, SEEN_NEXT);
    end
    idx = find(granted, c);
    foreach (granted[i]) order = {order, $sformatf(" %0d", granted[i].ch)};
    order = {order, pend_list()};
    // The DUT may serve a channel the round-robin model has not granted yet
    // (it would have been granted first had it been next): out of order too.
    if (idx < 0 && pend[c] != null) begin
      dma_xfer y = pend[c];
      int unsigned cnt = granted.size() + 1;
      foreach (pend[i]) if (pend[i] != null && i != c && enable[i]) cnt++;
      pend[c] = null;
      last_gcyc[c] = cyc;
      y.contenders = cnt; y.prev_grant = last_grant;
      granted.push_back(y);
      idx = granted.size() - 1;
      moved = 1;
    end
    if (idx < 0) begin
      fail($sformatf("AR with ID %0d, but channel %0d has no granted transfer", c, c));
      return null;
    end
    reported = (idx != 0 || moved);
    if (reported) begin
      if (sig_order.size() != 0 && sig_order[0] == c)
        known(6, $sformatf("service order: ch %0d began before ch %0d; round robin after ch %0d serves in the order%s (rotate-by-one pointer order instead)",
                           c, granted[0].ch, granted[0].prev_grant, order));
      else
        fail($sformatf("service order: ch %0d began before ch %0d (round-robin order%s)", c, granted[0].ch, order));
    end
    x = granted[idx];
    granted.delete(idx);
    // Arbitration coverage from the observed service order (the first AR of
    // each descriptor), not from the model's grant: how many channels were
    // pending when this one was served, and whether the service wrapped
    // around past the highest channel relative to the one served before.
    if (cov != null) cov.sample_grant(x.contenders, c <= last_served, c);
    last_served = c;
    begin
      int si[$] = sig_order.find_first_index(v) with (v == c);
      if (si.size() != 0) sig_order.delete(si[0]);
    end
    // Judge later rounds relative to what the DUT actually served last (D13).
    // The model's last_grant also advances on zero-length and sync-path
    // grants that never reach `granted`, so it can legitimately differ from c
    // here; each move is logged and counted (reanchored=) so it is visible.
    if (granted.size() == 0 && last_grant != c) begin
      `uvm_info("DMA_SB_REANCHOR", $sformatf("round-robin reference moved from ch %0d to the served ch %0d%s",
                                             last_grant, c, reported ? " (after the service-order report above)" : ""), UVM_MEDIUM)
      n_reanchor++;
      last_grant = c;
    end
    x.begun = 1; x.t_begin = cyc;
    active = x;
    return x;
  endfunction

  // ------------------------------------------------------------- bursts
  // DMA-BUG-001 signature: the AW reuses an address the destination pointer
  // held after k acknowledged bursts (k <= B responses so far).
  function bit bug1_signature(dma_xfer x, logic [ADDR_W-1:0] a);
    if (a == x.dst) return 1;
    for (int k = 0; k < x.b_got && k < x.aw_cum.size(); k++)
      if (a == x.dst + ADDR_W'(x.aw_cum[k])) return 1;
    return 0;
  endfunction

  function void check_burst(dma_evt e, dma_xfer x, bit is_read);
    longint unsigned bytes = (longint'(e.len) + 1) * BYTES;
    logic [ADDR_W-1:0] exp_a = is_read ? x.next_ar : x.next_aw;
    string kind = is_read ? "AR" : "AW";
    if (e.burst != 2'b01) fail($sformatf("%s burst type %0d, expected INCR", kind, e.burst));
    if (e.size != 3'($clog2(BYTES))) fail($sformatf("%s size %0d, expected %0d", kind, e.size, $clog2(BYTES)));
    if (int'(e.len) + 1 > MAX_BURST_BEATS) fail($sformatf("%s %0d beats > %0d", kind, e.len + 1, MAX_BURST_BEATS));
    if ((e.addr % 4096) + bytes > 4096)
      fail($sformatf("%s %08h + %0d bytes crosses a 4 KB boundary (§17.2)", kind, e.addr, bytes));
    if (e.addr != exp_a) begin
      if (is_read) fail($sformatf("AR address %08h, expected %08h (ch %0d)", e.addr, exp_a, x.ch));
      else if (bug1_signature(x, e.addr)) begin
        x.aw_waived = 1;
        // The bytes this burst should have written, and those it overwrote.
        x.waive_lo.push_back(longint'(exp_a - x.dst));  x.waive_hi.push_back(longint'(exp_a - x.dst) + longint'(bytes));
        x.waive_lo.push_back(longint'(e.addr - x.dst)); x.waive_hi.push_back(longint'(e.addr - x.dst) + longint'(bytes));
        known(1, $sformatf("AW address %08h, expected %08h (ch %0d): destination pointer not advanced for bursts without a response yet",
                           e.addr, exp_a, x.ch));
      end else fail($sformatf("AW address %08h, expected %08h (ch %0d)", e.addr, exp_a, x.ch));
    end
    // Advance from the expected address, not the observed one.
    if (is_read) begin
      x.next_ar = exp_a + ADDR_W'(bytes);
      if (longint'(x.next_ar - x.src) > x.words_bytes())
        fail($sformatf("AR %08h (%0d beats) reads past the source window [%08h, +%0d)", e.addr, e.len + 1, x.src, x.len));
      x.r_beats_due += e.len + 1;
      x.ar_beats.push_back(e.len + 1);
      x.ar_bursts++;
    end else begin
      wburst_t wb;
      x.next_aw = exp_a + ADDR_W'(bytes);
      if (longint'(x.next_aw - x.dst) > x.words_bytes())
        fail($sformatf("AW %08h (%0d beats) writes past the destination window [%08h, +%0d)", e.addr, e.len + 1, x.dst, x.len));
      x.aw_cum.push_back((x.aw_cum.size() ? x.aw_cum[$] : 0) + bytes);
      x.aw_bursts++;
      wb.x = x; wb.start = exp_a; wb.total = e.len + 1; wb.done = 0;
      wq.push_back(wb);
      // W beats that arrived first belong to the oldest bursts, in order.
      while (early_w.size() != 0 && wq.size() != 0) on_w(early_w.pop_front());
    end
    // Bursts are sampled for coverage by dma_coverage from the monitor's own
    // events; here only the transfer's peak concurrency is recorded.
    begin
      int unsigned o = is_read ? x.ar_bursts - x.r_idx : x.aw_bursts - x.b_got;
      if (o > x.max_outst) x.max_outst = o;
    end
  endfunction

  function void on_w(dma_evt e);
    longint off;
    dma_xfer x;
    if (wq.size() == 0) begin
      // No AW yet: hold the beat until its AW arrives (end of test: any beat
      // still held is reported by check_phase).
      early_w.push_back(e);
      n_early_w++;
      return;
    end
    x = wq[0].x;
    // Logical offset of this beat in the transfer (from the expected address,
    // so a DMA-BUG-001 address does not shift the strobe check).
    off = longint'(wq[0].start - x.dst) + longint'(wq[0].done) * BYTES;
    for (int k = 0; k < BYTES; k++) if (e.strb[k] && (off + k < 0 || off + k >= x.len)) begin
      // DMA-BUG-002 signature: a full-strobe final beat of a transfer whose
      // length is not a multiple of the bus width (bytes inside the last word).
      if (off + k < x.words_bytes() && off + BYTES >= x.len && e.strb == '1)
        known(2, $sformatf("ch %0d: W strobe on byte %0d of a %0d-byte transfer (final partial beat written in full)",
                           x.ch, off + k, x.len));
      else
        fail($sformatf("ch %0d: W strobe on byte offset %0d outside the %0d-byte transfer", x.ch, off + k, x.len));
      break;
    end
    for (int k = 0; k < BYTES; k++) if (e.strb[k]) x.wstream.push_back(e.data[k*8 +: 8]);
    x.w_beats_got++;
    wq[0].done++;
    if (e.last != (wq[0].done == wq[0].total))
      fail($sformatf("ch %0d: WLAST=%0b on beat %0d of %0d", x.ch, e.last, wq[0].done, wq[0].total));
    if (wq[0].done == wq[0].total) begin
      x.w_bursts_done++;
      void'(wq.pop_front());
    end
  endfunction

  function dma_xfer for_id(logic [ID_W-1:0] id, string what);
    if (active == null || int'(id) != active.ch) begin
      fail($sformatf("%s with ID %0d, but the executing descriptor is %s", what, id,
                     active == null ? "none" : $sformatf("ch %0d", active.ch)));
      return null;
    end
    return active;
  endfunction

  function void on_r(dma_evt e);
    dma_xfer x = for_id(e.id, "R beat");
    if (x == null) return;
    if (x.r_beats_got == x.r_beats_due) begin
      fail($sformatf("ch %0d: R beat with no read beat outstanding", x.ch));
      return;
    end
    x.r_beats_got++;
    if (e.resp != 2'b00 && !x.axi_error) begin
      x.axi_error = 1; x.err_on_read = 1; x.err_resp = e.resp; x.err_burst = x.r_idx;
    end
    x.r_in_burst++;
    if (x.r_in_burst == x.ar_beats[x.r_idx]) begin x.r_idx++; x.r_in_burst = 0; end
  endfunction

  function void on_b(dma_evt e);
    dma_xfer x = for_id(e.id, "B response");
    if (x == null) return;
    if (x.b_got >= x.w_bursts_done) begin
      fail($sformatf("ch %0d: B response before the W beats of its burst completed (%0d bursts written, %0d responses)",
                     x.ch, x.w_bursts_done, x.b_got + 1));
      return;
    end
    x.b_bytes = x.aw_cum[x.b_got];
    x.b_got++;
    if (e.resp != 2'b00 && !x.axi_error) begin
      x.axi_error = 1; x.err_on_read = 0; x.err_resp = e.resp; x.err_burst = x.b_got - 1;
    end
  endfunction

  // ------------------------------------------------------------- completion
  function void finish(dma_xfer x, dma_seen_e seen);
    int c = x.ch;
    bit is_err = (x.len == 0) || x.axi_error;
    `uvm_info("DMA_SB", $sformatf("end   ch %0d: %s (seen via %s)", c, is_err ? "ERROR" : "DONE", seen.name()), UVM_HIGH)
    if (x.len != 0) begin
      if (!x.begun)
        fail($sformatf("ch %0d completed (%s) before any burst was issued", c, seen.name()));
      else if (x.outstanding())
        fail($sformatf("ch %0d completed (%s) with %0d read beats and %0d write responses outstanding (§6.4)",
                       c, seen.name(), x.r_beats_due - x.r_beats_got, x.aw_bursts - x.b_got));
      else if (!x.axi_error && x.b_bytes < x.words_bytes())
        fail($sformatf("ch %0d completed (%s) after %0d of %0d bytes were written and acknowledged (§6.4)",
                       c, seen.name(), x.b_bytes, x.words_bytes()));
      else if (!x.axi_error) begin
        // Datapath: the bytes written, in order, are the source bytes.
        if (x.wstream.size() < x.len)
          fail($sformatf("ch %0d wrote %0d bytes, expected %0d (read beats requested %0d, received %0d; write beats %0d)",
                         c, x.wstream.size(), x.len, x.r_beats_due, x.r_beats_got, x.w_beats_got));
        else for (int i = 0; i < x.len; i++) if (x.wstream[i] != x.src_bytes[i]) begin
          fail($sformatf("ch %0d write stream byte %0d = %02h, expected %02h", c, i, x.wstream[i], x.src_bytes[i]));
          break;
        end
        // Placement (§6.4, addendum §24.2): destination memory holds the
        // source. Under the DMA-BUG-001 waiver only the bytes of the
        // misaddressed bursts (where they should have gone and where they
        // went) are excluded; every other byte is still compared.
        // The excluded offsets are marked once (a 1 MB transfer has tens of
        // thousands of waived bursts; testing each byte against every range
        // would not finish).
        excl = new[x.len];
        foreach (x.waive_lo[r])
          for (longint i = (x.waive_lo[r] < 0 ? 0 : x.waive_lo[r]); i < x.waive_hi[r] && i < longint'(x.len); i++) excl[i] = 1;
        for (int i = 0; i < x.len; i++) begin
          logic [7:0] got;
          if (excl[i]) begin n_dst_waived_bytes++; continue; end
          got = mem.read_byte(x.dst + i);
          n_dst_bytes++;
          if (got != x.src_bytes[i]) begin
            fail($sformatf("ch %0d dst[%0d] @%08h = %02h, expected %02h (len %0d)",
                           c, i, x.dst + i, got, x.src_bytes[i], x.len));
            break;
          end
        end
      end
    end
    // Interrupt outputs (§8.1, §11.2-§11.3, D10).
    if (seen != SEEN_CH_IRQ && irq_en_eff[c])
      fail($sformatf("ch %0d completed (%s) without a ch_irq pulse although IRQ_ENABLE=1", c, seen.name()));
    if (seen != SEEN_CH_IRQ && seen != SEEN_DMA_IRQ && mask_eff[c])
      fail($sformatf("ch %0d completed (%s) without a dma_irq pulse although IRQ_ENABLE_MASK[%0d]=1", c, seen.name(), c));
    if (is_err) begin err_sticky[c] = 1; err_ever[c] = 1; n_err++; end
    else begin done_sticky[c] = 1; n_done++; end
    pending_irq[c] = 1;
    last_done[c] = x;
    extra_done_seen[c] = 0;       // a new transfer: its own DMA-BUG-003 extra DONE is still to come
    n_seen[seen]++;
    if (cov != null) cov.sample_end(x, is_err, seen, irq_en_eff[c], mask_eff[c], cyc - x.t_start);
  endfunction

  // A completion pulse (ch_irq, or dma_irq attributed) for channel c.
  function void complete_event(int c, dma_seen_e seen);
    int i = find(zl, c);
    if (i >= 0) begin
      dma_xfer x = zl[i];
      zl.delete(i);
      finish(x, seen);
      return;
    end
    if (active != null && active.ch == c) begin
      dma_xfer x = active;
      active = null;
      finish(x, seen);
      return;
    end
    if (last_done[c] != null && last_done[c].len == 0 && !extra_done_seen[c]) begin
      extra_done_seen[c] = 1;
      known(3, $sformatf("ch %0d: a second completion (%s) for one zero-length start: DONE after the configuration error",
                         c, seen.name()));
      if (waive[3]) begin done_sticky[c] = 1; pending_irq[c] = 1; n_reanchor++; end   // mirror the DUT under the waiver (counted)
      return;
    end
    fail($sformatf("completion (%s) of ch %0d, which has no transfer in progress", seen.name(), c));
  endfunction

  // A STATUS/IRQ_STATUS read shows channel c complete before the model saw it.
  function void resolve_by_read(int c, dma_seen_e seen);
    if (find(zl, c) >= 0 || (active != null && active.ch == c)) complete_event(c, seen);
  endfunction

  function void on_irq(dma_evt e);
    logic [N_CH-1:0] masked_pulse = e.bits & mask_eff;
    for (int c = 0; c < N_CH; c++) if (e.bits[c]) begin
      if (!irq_en_eff[c]) fail($sformatf("ch_irq[%0d] pulsed while IRQ_ENABLE=0", c));
      complete_event(c, SEEN_CH_IRQ);
    end
    if (e.dma_irq && masked_pulse == '0) begin
      // A completion of a masked-in channel with IRQ_ENABLE=0 (no ch_irq).
      int c = -1;
      foreach (zl[i]) if (c < 0 && !irq_en_eff[zl[i].ch] && mask_eff[zl[i].ch]) c = zl[i].ch;
      if (c < 0 && active != null && !irq_en_eff[active.ch] && mask_eff[active.ch] && active.bus_complete()) c = active.ch;
      if (c >= 0) complete_event(c, SEEN_DMA_IRQ);
      else begin
        int d = -1;
        foreach (last_done[i]) if (d < 0 && last_done[i] != null && last_done[i].len == 0 && !extra_done_seen[i] && mask_eff[i]) d = i;
        if (d >= 0) complete_event(d, SEEN_DMA_IRQ);
        else fail($sformatf("dma_irq pulsed with no masked-in channel completing (ch_irq=%b IRQ_ENABLE_MASK=%b)", e.bits, mask_eff));
      end
    end
    if (!e.dma_irq && masked_pulse != '0)
      fail($sformatf("ch_irq=%b with IRQ_ENABLE_MASK=%b, but dma_irq stayed low", e.bits, mask_eff));
    if (cov != null) cov.sample_irq(e.dma_irq, masked_pulse != '0, e.bits != '0);
  endfunction

  // ------------------------------------------------------------- registers
  function bit busy_expected(int c, output bit exp);
    if (active != null && active.ch == c && !active.bus_complete()) begin exp = 1; return 1; end
    if (pend[c] == null && find(granted, c) < 0 && find(zl, c) < 0 && !(active != null && active.ch == c)) begin
      exp = 0; return 1;
    end
    return 0;
  endfunction

  function void on_apb(dma_evt e);
    int c = int'(e.paddr[11:8]);
    logic [7:0] off = e.paddr[7:0];
    bit glob = (e.paddr[11:8] == 4'hF);
    if (e.write) begin
      if (glob) begin
        if (off == 8'h04) irq_mask = e.pdata[N_CH-1:0];
      end else if (c < N_CH) begin
        case (off)
          8'h00: begin
            enable[c] = e.pdata[C_ENABLE]; irq_en[c] = e.pdata[C_IRQ_EN];
            mode_block[c] = e.pdata[C_MODE_BLOCK]; sync_en[c] = e.pdata[C_SYNC_EN];
            if (e.pdata[C_START]) begin start_next[c] = 1; start_how[c] = HOW_CTRL; end
          end
          8'h04: len_r[c] = (e.pdata > MAX_BLOCK_BYTES) ? MAX_BLOCK_BYTES : e.pdata;
          8'h08: src_r[c] = e.pdata;
          8'h0C: dst_r[c] = e.pdata;
          8'h14: if (e.pdata[0]) begin start_next[c] = 1; start_how[c] = HOW_SYNC_REG; end
          default: ;   // CHANNEL_STATUS is read-only; reserved offsets ignore writes
        endcase
      end
      if (cov != null) cov.sample_reg(e.paddr, 1, e.pdata);
    end else begin
      logic [31:0] exp, got = e.pdata;
      bit bool_settled;
      n_apb_reads++;
      // A read can be the first sign of a completion nothing else revealed.
      if (!glob && c < N_CH && off == 8'h10 && (got[1] || got[2]) && !done_sticky[c] && !err_sticky[c])
        resolve_by_read(c, SEEN_STATUS);
      if (e.paddr == R_IRQ_STATUS)
        for (int i = 0; i < N_CH; i++) if (got[i] && !pending_irq[i]) resolve_by_read(i, SEEN_IRQ_STATUS);
      exp = 0;
      if (glob) begin
        if (off == 8'h00) foreach (pending_irq[i]) exp[i] = pending_irq[i];
        else if (off == 8'h04) exp = 32'(irq_mask);
      end else if (c < N_CH) begin
        case (off)
          8'h00: exp = {27'd0, sync_en[c], mode_block[c], irq_en[c], enable[c]};
          8'h04: exp = len_r[c];
          8'h08: exp = src_r[c];
          8'h0C: exp = dst_r[c];
          8'h10: begin
            bit b;
            exp = {20'd0, 8'h00, 1'b0, err_sticky[c], done_sticky[c], 1'b0};
            // D3: BUSY compared only where the model is certain.
            if (busy_expected(c, b)) begin
              exp[0] = b;
              if (got[0] != b) fail($sformatf("STATUS %03h BUSY=%0b, expected %0b (%s)", e.paddr, got[0], b,
                                              b ? "transfer executing" : "channel idle"));
            end
            got[0] = exp[0];
            // D5: ERR_CODE values are not enumerated. With ERROR set it must
            // be nonzero. Until the channel's first error since reset no code
            // has been captured (XML: "last error code captured"; §10 reset
            // returns the registers to their defaults), so it must read 0.
            // After an error it keeps the last code, whose value the spec does
            // not give, so it is then not compared.
            if (got[2] && got[11:4] == 8'h00) fail($sformatf("STATUS %03h: ERROR set with ERR_CODE 0", e.paddr));
            if (err_ever[c] || got[2]) got[11:4] = 8'h00;
          end
          8'h14: begin
            // D4: bit 0 is compared only where both arbitration models
            // (specification and DMA-BUG-006 signature) agree and no start
            // or grant of this channel happened in the last two cycles:
            //   - no start waiting for a grant: 0;
            //   - an external start still waiting for its grant: 1 (XML).
            // Reserved bits are always 0.
            bool_settled = cyc > last_start[c] + 2 && cyc > last_gcyc[c] + 1;
            if (pend[c] == null && !sig_pend[c] && bool_settled) exp[0] = 1'b0;
            else if (pend[c] != null && sig_pend[c] && pend[c].how == HOW_EXT && cyc > last_start[c]) exp[0] = 1'b1;
            else got[0] = exp[0];
          end
          default: ;
        endcase
      end
      if (got != exp) fail($sformatf("APB read %03h = %08h, expected %08h", e.paddr, e.pdata, exp));
      // Read-to-clear (XML): CHANNEL_STATUS DONE/ERROR, IRQ_STATUS pending bits.
      if (!glob && c < N_CH && off == 8'h10) begin done_sticky[c] = 0; err_sticky[c] = 0; end
      if (e.paddr == R_IRQ_STATUS) foreach (pending_irq[i]) pending_irq[i] = 0;
      if (cov != null) cov.sample_reg(e.paddr, 0, e.pdata);
    end
  endfunction

  // ------------------------------------------------------------- dispatch
  function void write(dma_evt e);
    dma_xfer x;
    cyc = e.cycle;
    case (e.kind)
      EV_RESET: begin
        if (e.first) begin
          int n = (active != null) + granted.size() + zl.size();
          foreach (pend[c]) n += (pend[c] != null);
          n_reset_dropped += n;
          if (cov != null) cov.sample_reset(reset_phase());
        end
        reset_model();
      end
      EV_TICK: tick();
      EV_SYNC: for (int c = 0; c < N_CH; c++) if (e.bits[c] && enable[c] && sync_en[c]) start(c, HOW_EXT);
      EV_APB:  on_apb(e);
      EV_AR: begin
        if (active != null && int'(e.id) == active.ch) x = active;
        else x = begin_descriptor(int'(e.id));
        if (x != null) check_burst(e, x, 1);
      end
      EV_AW: begin x = for_id(e.id, "AW"); if (x != null) check_burst(e, x, 0); end
      EV_W:  on_w(e);
      EV_R:  on_r(e);
      EV_B:  on_b(e);
      EV_IRQ: on_irq(e);
      default: ;
    endcase
  endfunction

  // What the DMA was doing when a reset arrived (coverage).
  function int reset_phase();
    if (active != null && active.r_beats_got != active.r_beats_due) return 3;   // reading
    if (active != null && active.b_got != active.aw_bursts) return 4;           // writing
    if (active != null) return 2;                                               // executing, between bursts
    if (granted.size() != 0 || zl.size() != 0) return 1;                         // queued
    foreach (pend[c]) if (pend[c] != null) return 1;
    return 0;                                                                    // idle
  endfunction

  function void check_phase(uvm_phase phase);
    int left = (active != null) + granted.size() + zl.size();
    foreach (pend[c]) left += (pend[c] != null);
    if (n_done + n_err < 64'(cfg.min_transfers))
      `uvm_error("DMA_SB_NOCHECK", $sformatf("only %0d transfers completed, need >= %0d", n_done + n_err, cfg.min_transfers))
    if (left != 0)
      `uvm_error("DMA_SB_NOCHECK", $sformatf("%0d started transfers never completed", left))
    if (wq.size() != 0)
      `uvm_error("DMA_SB_NOCHECK", $sformatf("%0d write bursts never received all their W beats", wq.size()))
    if (early_w.size() != 0)
      `uvm_error("DMA_SB_MISMATCH", $sformatf("%0d W beats never matched by an AW burst (W with no AW)", early_w.size()))
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("DMA_SB", $sformatf({"checked=%0d started=%0d done=%0d error=%0d apb_reads=%0d contended_grants=%0d reset_dropped=%0d ",
                                   "seen_ch_irq=%0d seen_dma_irq=%0d seen_status=%0d seen_irq_status=%0d seen_next=%0d ",
                                   "dst_bytes_compared=%0d dst_bytes_waived=%0d reanchored=%0d ",
                                   "waived001=%0d waived002=%0d waived003=%0d waived006=%0d mismatches=%0d"},
              n_done + n_err, n_xfers, n_done, n_err, n_apb_reads, n_contended, n_reset_dropped,
              n_seen[SEEN_CH_IRQ], n_seen[SEEN_DMA_IRQ], n_seen[SEEN_STATUS], n_seen[SEEN_IRQ_STATUS], n_seen[SEEN_NEXT],
              n_dst_bytes, n_dst_waived_bytes, n_reanchor,
              n_waived[1], n_waived[2], n_waived[3], n_waived[6], n_mismatch), UVM_NONE)
  endfunction
endclass
