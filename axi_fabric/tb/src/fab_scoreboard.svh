`uvm_analysis_imp_decl(_sreq)
`uvm_analysis_imp_decl(_scpl)
`uvm_analysis_imp_decl(_mreq)
`uvm_analysis_imp_decl(_mcpl)
`uvm_analysis_imp_decl(_drop)

// Scoreboard: an end-to-end model of the fabric written from the MAS and the
// AXI4 rules, independent of how the fabric converts bursts inside.
//
// Correlation. Every request accepted on a manager port is linked to the
// subordinate request that produced it: the manager ID names the source port
// and its 4-bit ID (§10), and the oldest unlinked request of that port, ID
// and direction in this manager's window is taken. The link is the basis of
// the request checks (address, burst, attributes, size and length or the
// merged form, §6, §8.2, §9, Appendix A), the response pass-through (§8.4)
// and the write-data check at the manager boundary.
//
// Per completed subordinate transaction:
//   - unmapped address: DECERR on B / on every R beat, and no manager request (§6);
//   - mapped: the response equals the target's response for the same bytes
//     (§8.4), and it comes after the target's;
//   - writes: the bytes written at the manager port equal the bytes the
//     initiator wrote (address -> value, WSTRB applied; §9 "byte-for-byte");
//   - reads: every beat's valid byte lanes (A3.4.3) equal the reference memory;
//   - framing: LAST on exactly the last beat; B after the last W (A3.3.1);
//     returned ID = issued 4-bit ID (§10).
// Reference memory: updated by writes the target performed (OKAY, or EXOKAY
// for an exclusive write; A7.2: a failed exclusive write writes nothing).
// Bytes of a write abandoned by a reset, or answered with an error, are
// undefined until written again and are not compared.
class fab_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(fab_scoreboard)
  uvm_analysis_imp_sreq #(fab_txn, fab_scoreboard) sreq_imp;
  uvm_analysis_imp_scpl #(fab_txn, fab_scoreboard) scpl_imp;
  uvm_analysis_imp_mreq #(fab_txn, fab_scoreboard) mreq_imp;
  uvm_analysis_imp_mcpl #(fab_txn, fab_scoreboard) mcpl_imp;
  uvm_analysis_imp_drop #(fab_txn, fab_scoreboard) drop_imp;
  fab_cfg      cfg;
  fab_coverage cov;

  // Starvation bound (§11: per-manager round-robin among 6 sources): a
  // request from a port with nothing else outstanding in that direction when
  // its VALID rose reaches its manager before more than this many requests
  // of other ports to the same manager and direction (counted from VALID).
  // The bound is cfg.starve_max: by default 2 x (S_COUNT - 1), which allows
  // requests that were already in the arbiter's pipeline when VALID rose
  // (e.g. right after a reset). fab_fairness_test, where the victim's VALID
  // always rises on an idle port behind saturated competitors, tightens it
  // to one round, S_COUNT - 1.
  // Grant order (§11 round-robin): in the same window no single other port
  // may reach the manager more than cfg.starve_port_max times. Default 4
  // (two rounds, as starve_max); fab_fairness_test tightens it to 2: once
  // for a request already in the pipeline when the victim's VALID rose, once
  // in the round. A priority arbiter that serves one port repeatedly fails
  // this even when the total stays under the bound.

  logic [7:0] ref_mem [logic [ADDR_W-1:0]];
  bit         undef   [logic [ADDR_W-1:0]];
  fab_txn     unlinked[S_COUNT][2][$];       // mapped subordinate requests not yet seen at a manager
  fab_txn     orphan[$];                     // manager requests not linked (yet)
  int unsigned mgr_out[S_COUNT][2];          // manager-side requests outstanding per source port
  int unsigned out_by[M_COUNT][2][16][S_COUNT];   // ... per manager, direction, 4-bit ID and source
  longint unsigned glog_cyc[M_COUNT][2][$];   // manager request acceptances: cycle, source port
  int              glog_src[M_COUNT][2][$];
  longint unsigned n_txn, n_beats, n_wbytes, n_mgr_req, n_linked, n_merged, n_decerr, n_slverr, n_tdecerr,
                   n_exokay, n_excl_fail, n_dropped, n_starve_checked, n_mismatch, n_undef_skipped, n_orphan_dropped;
  int unsigned     max_others;
  longint unsigned n_waived[1:4];
  bit waive[1:4];
  bit signoff;          // +fab_signoff: any waived symptom fails the run (for use once the RTL is fixed)
  bit chk_outst_bound;  // D9 bound check on (FAB-BUG-005 not waived, or sign-off)
  int unsigned n_bound_waived;  // D9 bound excesses counted under the FAB-BUG-005 waiver
  int unsigned max_port_passes;
  // Bytes a target has performed whose subordinate B has not been seen yet:
  // a read overlapping them may return the old or the new value (S5).
  logic [7:0] pend_mem [logic [ADDR_W-1:0]];
  longint unsigned n_pend_new;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sreq_imp = new("sreq_imp", this);
    scpl_imp = new("scpl_imp", this);
    mreq_imp = new("mreq_imp", this);
    mcpl_imp = new("mcpl_imp", this);
    drop_imp = new("drop_imp", this);
  endfunction
  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(fab_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("FAB_CFG", "no fab_cfg")
    for (int b = 1; b <= 4; b++) waive[b] = fab_waived(b);
    signoff = $test$plusargs("fab_signoff");
    chk_outst_bound = !fab_waived(5) || signoff;
  endfunction

  // Unwritten bytes: the memory's initial pattern (stimulus, not DUT behavior).
  function logic [7:0] ref_rd(logic [ADDR_W-1:0] a);
    if (ref_mem.exists(a)) return ref_mem[a];
    return fab_mem::init_val(a);
  endfunction
  function void fail(string msg, fab_txn t);
    n_mismatch++;
    `uvm_error("FAB_SB_MISMATCH", $sformatf("%s | %s", msg, t.convert2string()))
  endfunction
  function void known(int bug, string msg, fab_txn t);
    if (waive[bug]) begin
      n_waived[bug]++;
      `uvm_warning($sformatf("FAB_WAIVED_BUG_%03d", bug), $sformatf("%s | %s", msg, t.convert2string()))
    end else fail($sformatf("%s (FAB-BUG-%03d)", msg, bug), t);
  endfunction

  function bit adapted(int port);
    return S_DW[port] < MAX_DW;
  endfunction
  // §9: merging is allowed only for a modifiable INCR burst of full narrow size.
  function bit may_merge(fab_txn s);
    return adapted(s.port) && s.cache[1] && s.burst == 2'b01 && (1 << s.size) == S_DW[s.port] / 8;
  endfunction
  function logic [ADDR_W-1:0] line(logic [ADDR_W-1:0] a);
    return a & ~ADDR_W'(MAX_SB - 1);
  endfunction
  // 64-byte lines touched by an INCR burst, first to last byte.
  function int unsigned lines_of(fab_txn s);
    logic [ADDR_W-1:0] first = s.addr;
    logic [ADDR_W-1:0] last = (s.addr & ~ADDR_W'((1 << s.size) - 1)) + ADDR_W'(s.beats() << s.size) - 1;
    return int'((line(last) - line(first)) / MAX_SB) + 1;
  endfunction
  // FAB-BUG-002 applies to these shapes only: on an adapted port, FIXED of
  // more than one beat, or WRAP spanning less than one 64-byte fabric beat.
  function bit bug002_shape(fab_txn s);
    return adapted(s.port) && ((s.burst == 2'b00 && s.len > 0) ||
                               (s.burst == 2'b10 && (s.beats() << s.size) < MAX_SB));
  endfunction
  // FAB-BUG-002 signature: the narrow lanes of beat i are taken from (reads)
  // or placed at (writes) the segment of the 64-byte line that an INCR burst
  // would have reached, instead of the segment of the correct beat address.
  function logic [ADDR_W-1:0] bug002_base(fab_txn s, int i);
    int dwb = S_DW[s.port] / 8;
    logic [ADDR_W-1:0] a = fab_burst::beat_addr(s.addr, s.size, s.len, s.burst, i);
    logic [ADDR_W-1:0] inc = fab_burst::beat_addr(s.addr, s.size, s.len, 2'b01, i);
    return line(a) + ((inc % MAX_SB) & ~ADDR_W'(dwb - 1));
  endfunction

  function void mark_undef(fab_txn t);
    int dwb = t.port_is_mgr ? MAX_SB : S_DW[t.port] / 8;
    for (int i = 0; i < t.beats(); i++) begin
      logic [ADDR_W-1:0] a = fab_burst::beat_addr(t.addr, t.size, t.len, t.burst, i);
      logic [ADDR_W-1:0] base = a & ~ADDR_W'(dwb - 1);
      logic [MAX_SB-1:0] ln = fab_burst::lanes(a, t.size, dwb);
      for (int j = 0; j < dwb; j++) if (ln[j]) undef[base + j] = 1;
    end
  endfunction

  // ------------------------------------------------------- subordinate side
  function void write_sreq(fab_txn s);
    int win = win_of(s.addr);
    int d = s.is_write;
    if (win < 0) return;
    unlinked[s.port][d].push_back(s);
    // Idle port: only arbitration can delay this request (starvation check).
    // A manager request seen first in the same cycle (monitor order).
    foreach (orphan[i]) if (try_link(orphan[i])) begin orphan.delete(i); break; end
  endfunction

  // ----------------------------------------------------------- manager side
  function bit try_link(fab_txn m);
    int src = int'(m.id[S_ID_W +: 3]);
    int d = m.is_write;
    if (src >= S_COUNT) return 0;
    foreach (unlinked[src][d][i]) begin
      fab_txn s = unlinked[src][d][i];
      if (s.id[S_ID_W-1:0] == m.id[S_ID_W-1:0] && win_of(s.addr) == m.port) begin
        unlinked[src][d].delete(i);
        s.peer = m; m.peer = s;
        n_linked++;
        check_link(s, m);
        return 1;
      end
    end
    return 0;
  endfunction

  function void check_link(fab_txn s, fab_txn m);
    int src = s.port, d = s.is_write;
    bit merged = 0;
    string what = $sformatf("manager request for S[%0d] %s id=%0h addr=%010h", src, d ? "WR" : "RD", s.id, s.addr);
    // Attributes forwarded unchanged (§2, Appendix A).
    if (m.burst != s.burst) fail($sformatf("%s: AxBURST %0d, issued %0d", what, m.burst, s.burst), m);
    if (m.lock  != s.lock)  fail($sformatf("%s: AxLOCK %0d, issued %0d", what, m.lock, s.lock), m);
    if (m.prot  != s.prot)  fail($sformatf("%s: AxPROT %0d, issued %0d", what, m.prot, s.prot), m);
    if (m.qos   != s.qos)   fail($sformatf("%s: AxQOS %0h, issued %0h", what, m.qos, s.qos), m);
    if (m.cache != s.cache) fail($sformatf("%s: AxCACHE %0h, issued %0h", what, m.cache, s.cache), m);
    // Shape: unchanged, or (only where §9 allows) merged into 512-bit beats
    // covering exactly the same 64-byte lines.
    if (m.addr == s.addr && m.len == s.len && m.size == s.size) merged = 0;
    else if (may_merge(s) && m.size == 3'd6 && line(m.addr) == line(s.addr) && m.beats() == lines_of(s) &&
             (m.addr == s.addr || m.addr == line(s.addr))) begin
      merged = 1; n_merged++;
    end else
      fail($sformatf("%s: address/length/size %010h/%0d/%0d, issued %010h/%0d/%0d (%s)", what, m.addr, m.len, m.size,
                     s.addr, s.len, s.size, may_merge(s) ? "merge allowed, form wrong" : "must pass through unchanged"), m);
    // §8.3: an adapted port has at most one outstanding write and one read
    // (mgr_out already counts this request).
    if (adapted(src) && mgr_out[src][d] > 1)
      fail($sformatf("%s: S[%0d] already has %0d %s outstanding at the managers (limit 1, §8.3)", what, src,
                     mgr_out[src][d] - 1, d ? "write(s)" : "read(s)"), m);
    // Starvation bound.
    if (s.outst_at_valid == 0) begin
      longint unsigned t0 = s.t_req - s.req_wait;   // cycle its VALID rose
      longint unsigned others = 0;
      int unsigned per_port[S_COUNT];
      foreach (glog_cyc[m.port][d][i])
        if (glog_cyc[m.port][d][i] > t0 && glog_cyc[m.port][d][i] < m.t_req && glog_src[m.port][d][i] != src) begin
          others++; per_port[glog_src[m.port][d][i]]++;
        end
      n_starve_checked++;
      if (others > max_others) max_others = int'(others);
      if (others > cfg.starve_max)
        fail($sformatf("%s: %0d requests of other ports reached M[%0d] first (round-robin bound %0d, §11)", what,
                       others, m.port, cfg.starve_max), m);
      foreach (per_port[k]) begin
        if (per_port[k] > max_port_passes) max_port_passes = per_port[k];
        if (per_port[k] > cfg.starve_port_max)
          fail($sformatf("%s: S[%0d] reached M[%0d] %0d times while this request waited (round-robin grant order: at most %0d, §11)",
                         what, k, m.port, per_port[k], cfg.starve_port_max), m);
      end
      if (cov != null) cov.sample_arb(m.port, d, int'(others), src);
    end
    if (cov != null) begin
      int other_srcs = 0;
      for (int k = 0; k < S_COUNT; k++) if (k != src && out_by[m.port][d][s.id[3:0]][k] != 0) other_srcs++;
      cov.sample_link(s, m, merged, other_srcs);
    end
  endfunction

  function void write_mreq(fab_txn m);
    int src = int'(m.id[S_ID_W +: 3]);
    n_mgr_req++;
    `uvm_info("FAB_SB", $sformatf("request  %s", m.convert2string()), UVM_HIGH)
    if (win_of(m.addr) != m.port) fail($sformatf("request routed to manager %0d, address belongs to %0d", m.port, win_of(m.addr)), m);
    if (m.id[M_ID_W-1:S_ID_W + 3] != '0 || src >= S_COUNT)
      fail($sformatf("manager-side ID %0h is not a zero-extended {port, id} (§10)", m.id), m);
    // A3.4.1: the bytes touched run from the size-aligned start address.
    if (m.burst == 2'b01 && ((m.addr & ~ADDR_W'((1 << m.size) - 1)) % 4096) + (m.beats() << m.size) > 4096)
      fail("INCR burst crosses a 4 KB boundary", m);
    if (cov != null) begin
      int unsigned depth = 1;   // this request plus those already issued to the manager
      for (int i = 0; i < 16; i++) for (int j = 0; j < S_COUNT; j++) depth += out_by[m.port][m.is_write][i][j];
      cov.sample_issue(m.port, m.is_write, depth);
    end
    if (src < S_COUNT) begin mgr_out[src][m.is_write]++; out_by[m.port][m.is_write][m.id[3:0]][src]++; end
    if (!try_link(m)) orphan.push_back(m);
    if (src < S_COUNT) begin
      glog_cyc[m.port][m.is_write].push_back(m.t_req); glog_src[m.port][m.is_write].push_back(src);
      if (glog_cyc[m.port][m.is_write].size() > 4096) begin
        void'(glog_cyc[m.port][m.is_write].pop_front()); void'(glog_src[m.port][m.is_write].pop_front());
      end
    end
  endfunction

  function void write_mcpl(fab_txn m);
    int src = int'(m.id[S_ID_W +: 3]);
    // The target has now performed this write: until its subordinate B, a
    // read of the same bytes may see either value.
    if (m.is_write && (m.resp.size() != 0) && (m.lock ? m.resp[0] == 2'b01 : m.resp[0] == 2'b00)) begin
      logic [7:0] mmap [logic [ADDR_W-1:0]];
      fab_burst::write_map(m.addr, m.size, m.len, m.burst, MAX_SB, m.data, m.strb, mmap);
      foreach (mmap[a]) pend_mem[a] = mmap[a];
    end
    if (src < S_COUNT && mgr_out[src][m.is_write] != 0) mgr_out[src][m.is_write]--;
    if (src < S_COUNT && out_by[m.port][m.is_write][m.id[3:0]][src] != 0) out_by[m.port][m.is_write][m.id[3:0]][src]--;
    if (m.peer == null) begin
      foreach (orphan[i]) if (orphan[i] == m) begin
        orphan.delete(i);
        fail("manager request with no matching subordinate request (wrong source, ID or address)", m);
        break;
      end
    end
  endfunction

  function void write_drop(fab_txn t);
    n_dropped++;
    if (t.is_write) mark_undef(t);
    if (t.port_is_mgr) begin
      int src = int'(t.id[S_ID_W +: 3]);
      if (src < S_COUNT && mgr_out[src][t.is_write] != 0) mgr_out[src][t.is_write]--;
      if (src < S_COUNT && out_by[t.port][t.is_write][t.id[3:0]][src] != 0) out_by[t.port][t.is_write][t.id[3:0]][src]--;
      // The fabric forwards a request to its manager as soon as it decodes
      // it, and raises AWREADY/ARREADY to the initiator only after the
      // manager (and for writes the W path) has taken it
      // (axi_crossbar_addr.v STATE_IDLE / STATE_DECODE; AXI lets a
      // destination act on VALID before READY). A reset in between leaves a
      // manager request whose subordinate handshake never happened: counted
      // and logged here (orphan_dropped=), not silently deleted.
      foreach (orphan[i]) if (orphan[i] == t) begin
        n_orphan_dropped++;
        `uvm_info("FAB_SB_ORPHAN", $sformatf("reset dropped a manager request %0d cycles before its subordinate handshake | %s",
                                             t.t_done - t.t_req, t.convert2string()), UVM_LOW)
        orphan.delete(i);
        break;
      end
    end else begin
      foreach (unlinked[t.port][t.is_write][i]) if (unlinked[t.port][t.is_write][i] == t) begin
        unlinked[t.port][t.is_write].delete(i); break;
      end
    end
  endfunction

  // ------------------------------------------------- subordinate completion
  function void write_scpl(fab_txn t);
    int dwb = S_DW[t.port] / 8;
    int win = win_of(t.addr);
    fab_txn m = t.peer;
    bit merged = (m != null) && (m.size != t.size || m.len != t.len);
    logic [1:0] exp_b;
    n_txn++;
    `uvm_info("FAB_SB", $sformatf("complete %s resp0=%0d", t.convert2string(), t.resp[0]), UVM_HIGH)
    // The returned BID/RID is checked where it is observed: the monitor pairs
    // each response with the oldest outstanding request of that ID and flags
    // a response no request of that ID is waiting for; a_b_id / a_r_id do the
    // same per cycle. A response with another outstanding ID shows here as a
    // data/response mismatch.
    if (!t.last_ok) fail("LAST not on the final beat", t);
    if (t.b_early >= 0) begin
      string msg = $sformatf("B response after %0d of %0d W beats (must follow the last W, A3.3.1)", t.b_early, t.beats());
      if (win < 0 && t.resp[0] == 2'b11) known(1, {"DECERR ", msg}, t); else fail(msg, t);
    end
    if (win < 0) begin
      n_decerr++;
      if (m != null) fail("unmapped access reached a manager port", t);
    end else if (m == null) begin
      fail("completed, but the request never reached its manager", t);
      return;
    end else if (!m.done) begin
      fail("response returned before the target responded", t);
      return;
    end
    if (t.is_write) check_write(t, m, win, dwb);
    else check_read(t, m, win, dwb, merged);
    // D9: a 512-bit port never holds more than 7 others of a direction
    // (2 ID threads x 4 issued per manager). FAB-BUG-005 (a fifth transaction
    // issued to a manager) lets a port exceed it. The check always runs:
    // while that symptom is waived an excess is counted (bound_waived=) and
    // logged as a FAB-BUG-005 warning; with +fab_signoff or the waiver off
    // it is an error.
    if (!adapted(t.port) && t.outst_at_req >= 8) begin
      string msg = $sformatf("S[%0d] %s accepted with %0d others outstanding: above the D9 bound of 7 (FAB-BUG-005 shape)",
                             t.port, t.is_write ? "write" : "read", t.outst_at_req);
      if (chk_outst_bound) `uvm_error("FAB_SB_BOUND", msg)
      else begin
        n_bound_waived++;
        `uvm_warning("FAB_WAIVED_BUG_005", $sformatf("%s | %s", msg, t.convert2string()))
      end
    end
    if (cov != null) cov.sample_sub(t, win, merged);
  endfunction

  function void check_write(fab_txn t, fab_txn m, int win, int dwb);
    logic [7:0] smap [logic [ADDR_W-1:0]];
    logic [1:0] exp = (win < 0) ? 2'b11 : m.resp[0];
    bit performed;
    fab_burst::write_map(t.addr, t.size, t.len, t.burst, dwb, t.data, t.strb, smap);
    n_wbytes += smap.size();
    if (t.resp[0] != exp) fail($sformatf("BRESP %0d, expected %0d (%s)", t.resp[0], exp, win < 0 ? "unmapped, §6" : "target's BRESP, §8.4"), t);
    if (t.resp[0] == 2'b10) n_slverr++;
    if (win >= 0 && t.resp[0] == 2'b11) n_tdecerr++;
    if (t.resp[0] == 2'b01) n_exokay++;
    if (win < 0) return;
    // Framing of the fabric's own write at the manager port (A3.4.1, A3.3.1):
    // exactly AWLEN + 1 W beats, WLAST on the last only, B after the last W.
    if (m.strb.size() != m.beats())
      fail($sformatf("manager-side write has %0d W beats, AWLEN + 1 = %0d", m.strb.size(), m.beats()), m);
    if (!m.last_ok) fail("manager-side WLAST not on the final W beat", m);
    if (m.b_early >= 0) fail($sformatf("manager-side B after %0d of %0d W beats", m.b_early, m.beats()), m);
    // Bytes written at the manager port = bytes the initiator wrote (§9).
    begin
      logic [7:0] mmap [logic [ADDR_W-1:0]];
      string diff = "";
      fab_burst::write_map(m.addr, m.size, m.len, m.burst, MAX_SB, m.data, m.strb, mmap);
      foreach (smap[a]) if (!mmap.exists(a) || mmap[a] != smap[a]) begin
        diff = mmap.exists(a) ? $sformatf("byte %010h = %02h, expected %02h", a, mmap[a], smap[a])
                              : $sformatf("byte %010h not written (expected %02h)", a, smap[a]);
        break;
      end
      if (diff == "") foreach (mmap[a]) if (!smap.exists(a)) begin
        diff = $sformatf("byte %010h written (%02h) without a strobe at the source", a, mmap[a]);
        break;
      end
      if (diff != "") begin
        // The FAB-BUG-002 placement, exactly?
        logic [7:0] wmap [logic [ADDR_W-1:0]];
        bit sig = bug002_shape(t);
        if (sig) begin
          for (int i = 0; i < t.beats(); i++)
            for (int j = 0; j < dwb; j++) if (t.strb[i][j]) wmap[bug002_base(t, i) + j] = t.data[i][j*8 +: 8];
          if (wmap.size() != mmap.size()) sig = 0;
          else foreach (wmap[a]) if (!mmap.exists(a) || mmap[a] != wmap[a]) begin sig = 0; break; end
        end
        if (sig) begin
          known(2, {"adapted-port FIXED/WRAP write data on the wrong lanes: ", diff}, t);
          smap = wmap;   // the target received these bytes
        end else fail({"write data at the manager port: ", diff}, t);
      end
    end
    // Reference memory: what the target performed (A7.2 for exclusive).
    performed = t.lock ? (m.resp[0] == 2'b01) : (m.resp[0] == 2'b00);
    if (t.lock && m.resp[0] == 2'b00) n_excl_fail++;
    if (performed) foreach (smap[a]) begin ref_mem[a] = smap[a]; if (undef.exists(a)) undef.delete(a); end
    else if (m.resp[0][1]) foreach (smap[a]) undef[a] = 1;   // error: target may have written part
    // The write is complete at the initiator: no longer in flight.
    if (m != null) begin
      logic [7:0] mmap [logic [ADDR_W-1:0]];
      fab_burst::write_map(m.addr, m.size, m.len, m.burst, MAX_SB, m.data, m.strb, mmap);
      foreach (mmap[a]) if (pend_mem.exists(a)) pend_mem.delete(a);
    end
  endfunction

  function void check_read(fab_txn t, fab_txn m, int win, int dwb, bit merged);
    int beats = t.beats();
    if (t.data.size() != beats) fail($sformatf("%0d R beats, expected %0d", t.data.size(), beats), t);
    for (int i = 0; i < t.data.size() && i < beats; i++) begin
      logic [ADDR_W-1:0] a = fab_burst::beat_addr(t.addr, t.size, t.len, t.burst, i);
      logic [ADDR_W-1:0] base = a & ~ADDR_W'(dwb - 1);
      logic [MAX_SB-1:0] ln = fab_burst::lanes(a, t.size, dwb);
      logic [1:0] exp;
      n_beats++;
      if (win < 0) exp = 2'b11;
      else begin
        int k = merged ? int'((line(a) - line(m.addr)) / MAX_SB) : i;
        if (k >= m.resp.size()) begin
          fail($sformatf("beat %0d maps to target beat %0d, but the target returned only %0d beats", i, k, m.resp.size()), t);
          break;
        end
        exp = m.resp[k];
      end
      if (t.resp[i] != exp) begin
        fail($sformatf("RRESP %0d on beat %0d, expected %0d (%s)", t.resp[i], i, exp, win < 0 ? "unmapped, §6" : "target's RRESP, §8.4"), t);
        break;
      end
      if (i == 0 && t.resp[0] == 2'b10) n_slverr++;
      if (i == 0 && win >= 0 && t.resp[0] == 2'b11) n_tdecerr++;
      if (i == 0 && t.resp[0] == 2'b01) n_exokay++;
      if (t.resp[i][1]) continue;   // error beats carry no defined data
      for (int j = 0; j < dwb; j++) if (ln[j]) begin
        if (undef.exists(base + j)) begin n_undef_skipped++; continue; end
        // In flight (target performed, B not yet seen): old or new is correct.
        if (pend_mem.exists(base + j) && t.data[i][j*8 +: 8] == pend_mem[base + j]) begin n_pend_new++; continue; end
        if (t.data[i][j*8 +: 8] != ref_rd(base + j)) begin
          string msg = $sformatf("beat %0d lane %0d (addr %010h) = %02h, expected %02h", i, j, base + j,
                                 t.data[i][j*8 +: 8], ref_rd(base + j));
          bit sig = bug002_shape(t);
          if (sig) for (int k = 0; k < dwb; k++) if (ln[k] && t.data[i][k*8 +: 8] != ref_rd(bug002_base(t, i) + k)) sig = 0;
          if (sig) known(2, {"adapted-port FIXED/WRAP read data from the wrong lanes: ", msg}, t);
          else fail(msg, t);
          break;
        end
      end
    end
  endfunction

  function void check_phase(uvm_phase phase);
    int left = 0;
    foreach (orphan[i]) fail("manager request with no matching subordinate request", orphan[i]);
    // A channel stuck by the waived FAB-BUG-003 (recovery test) keeps the
    // requests issued from the stalled one on; every other request,
    // including earlier ones on that channel, must have reached its manager.
    for (int p = 0; p < S_COUNT; p++) for (int d = 0; d < 2; d++)
      foreach (unlinked[p][d][i])
        if (!(cfg.stuck[p][d] && unlinked[p][d][i].t_req >= cfg.stuck_from[p][d])) left++;
    if (left != 0) `uvm_error("FAB_SB_MISMATCH", $sformatf("%0d mapped requests never reached their manager", left))
    if (signoff) for (int b = 1; b <= 4; b++) if (n_waived[b] != 0)
      `uvm_error("FAB_SB_SIGNOFF", $sformatf("+fab_signoff: %0d FAB-BUG-%03d symptoms were waived", n_waived[b], b))
    if (n_txn < 64'(cfg.min_txns))
      `uvm_error("FAB_SB_NOCHECK", $sformatf("only %0d transactions checked, need >= %0d", n_txn, cfg.min_txns))
  endfunction
  function void report_phase(uvm_phase phase);
    `uvm_info("FAB_SB", $sformatf("checked=%0d read_beats=%0d write_bytes=%0d mgr_requests=%0d linked=%0d merged=%0d decerr=%0d target_decerr=%0d slverr=%0d exokay=%0d excl_fail=%0d dropped=%0d orphan_dropped=%0d undef_skipped=%0d starve_checked=%0d max_others=%0d max_port_passes=%0d inflight_new=%0d bound_waived=%0d waived001=%0d waived002=%0d waived003=%0d mismatches=%0d",
              n_txn, n_beats, n_wbytes, n_mgr_req, n_linked, n_merged, n_decerr, n_tdecerr, n_slverr, n_exokay,
              n_excl_fail, n_dropped, n_orphan_dropped, n_undef_skipped, n_starve_checked, max_others, max_port_passes, n_pend_new, n_bound_waived, n_waived[1], n_waived[2],
              n_waived[3], n_mismatch), UVM_NONE)
  endfunction
endclass
