// Shared types: AXI4 burst arithmetic (IHI0022G A3.4), transaction item,
// configuration, fatal-exit guard, address layout.

class fab_burst;
  // Address of beat i (A3.4.1): INCR increments from the size-aligned start
  // (first beat may be unaligned), WRAP wraps at len*size, FIXED repeats.
  static function logic [ADDR_W-1:0] beat_addr(logic [ADDR_W-1:0] start, int size, int len,
                                               logic [1:0] burst, int i);
    longint unsigned n = longint'(1) << size;
    logic [ADDR_W-1:0] al = start & ~ADDR_W'(n - 1);
    if (burst == 2'b00 || i == 0) return start;                    // FIXED, or first beat
    if (burst == 2'b10) begin                                       // WRAP
      longint unsigned total = n * (len + 1);
      logic [ADDR_W-1:0] lo = start & ~ADDR_W'(total - 1);
      return lo + ADDR_W'((al - lo + i * n) % total);
    end
    return al + ADDR_W'(i * n);                                     // INCR
  endfunction
  // Byte lanes (on a bus of dw_bytes) carrying beat data for an access of
  // 2^size bytes at address a (A3.4.3): from a's lane to the end of its
  // size-aligned container.
  static function logic [MAX_SB-1:0] lanes(logic [ADDR_W-1:0] a, int size, int dw_bytes);
    logic [MAX_SB-1:0] m = '0;
    longint unsigned n = longint'(1) << size;
    int lo = int'(a % dw_bytes);
    int hi = int'(((a & ~ADDR_W'(n - 1)) % dw_bytes) + n - 1);
    for (int j = lo; j <= hi; j++) m[j] = 1'b1;
    return m;
  endfunction
  // Bytes written by a write burst seen on a bus of dw_bytes lanes:
  // address -> value, later beats overwriting earlier ones (FIXED).
  static function void write_map(logic [ADDR_W-1:0] start, int size, int len, logic [1:0] burst,
                                 int dw_bytes, ref logic [MAX_DW-1:0] data[$], ref logic [MAX_SB-1:0] strb[$],
                                 ref logic [7:0] m [logic [ADDR_W-1:0]]);
    for (int i = 0; i < data.size() && i <= len; i++) begin
      logic [ADDR_W-1:0] base = beat_addr(start, size, len, burst, i) & ~ADDR_W'(dw_bytes - 1);
      for (int j = 0; j < dw_bytes; j++) if (strb[i][j]) m[base + j] = data[i][j*8 +: 8];
    end
  endfunction
endclass

// One AXI4 transaction as seen at one port (built by the monitor; the
// initiator driver also uses it as the stimulus item).
class fab_txn extends uvm_sequence_item;
  `uvm_object_utils(fab_txn)
  bit                port_is_mgr;   // observed at a manager port (else a subordinate port)
  int                port;
  bit                is_write;
  logic [M_ID_W-1:0] id;
  logic [ADDR_W-1:0] addr;
  logic [7:0]        len;
  logic [2:0]        size;
  logic [1:0]        burst;
  logic              lock;
  logic [3:0]        cache;
  logic [2:0]        prot;
  logic [3:0]        qos;
  logic [MAX_DW-1:0] data[$];       // W beats, or R beats observed
  logic [MAX_SB-1:0] strb[$];
  logic [1:0]        resp[$];       // one per R beat, or the single BRESP
  bit                last_ok = 1;   // RLAST/WLAST on exactly the last beat
  int                b_early = -1;  // W beats seen when B arrived, if before the last W
  bit                done;          // response complete
  bit                dropped;       // abandoned by a reset
  // Monitor facts (coverage and checks).
  longint unsigned   t_req, t_done;       // cycle of AW/AR handshake, of completion
  int unsigned       outst_at_req;        // same-direction transactions outstanding at this port
  int unsigned       outst_at_valid;      // ... when its VALID first rose
  int unsigned       same_id_at_req;      // of those, with the same ID
  bit                w_before_aw;         // a W beat of this write arrived before its AW
  bit                ooo;                 // completed before an older same-direction transaction
  bit                interleaved;         // its R beats were interleaved with another ID's
  int unsigned       req_wait;            // AW/AR VALID-to-READY cycles
  int unsigned       req_gap;             // cycles since the previous same-direction request handshake (0: first since reset)
  int unsigned       other_outst;         // opposite-direction transactions outstanding at this port at the request
  bit                has_prev;            // an earlier same-direction request exists (since reset)
  logic [1:0]        prev_burst;          // ... and its burst type
  int unsigned       same_id_other_win;   // same-ID same-direction transactions outstanding to another window
  int unsigned       beat_gap_max;        // most cycles between two consecutive data beats (1 = back to back)
  int unsigned       data_stall;          // cycles its W (write) or R (read) beats waited for READY
  int unsigned       resp_stall;          // cycles its B waited for BREADY (writes)
  longint unsigned   last_beat_cyc;       // cycle of its latest data beat
  // Scoreboard links.
  fab_txn            peer;          // subordinate <-> manager counterpart
  int unsigned       epoch;         // reset epoch it belongs to
  // Stimulus knobs.
  int unsigned       aw_delay, w_gap_pct;
  bit                w_first;       // drive W without waiting for the AW handshake
  bit                drv_aw_done;   // driver: AW handshake done
  function new(string name = "fab_txn");
    super.new(name);
  endfunction
  function int unsigned beats();
    return int'(len) + 1;
  endfunction
  function string convert2string();
    return $sformatf("%s[%0d] %s id=%0h addr=%010h len=%0d size=%0d burst=%0d lock=%0d cache=%0h prot=%0d qos=%0h beats=%0d",
                     port_is_mgr ? "M" : "S", port, is_write ? "WR" : "RD", id, addr, len, size, burst,
                     lock, cache, prot, qos, is_write ? strb.size() : data.size());
  endfunction
endclass

class fab_cfg extends uvm_object;
  `uvm_object_utils(fab_cfg)
  virtual fab_axi_if s_vif[S_COUNT];
  virtual fab_axi_if m_vif[M_COUNT];
  virtual fab_ctl_if ctl;
  int unsigned min_txns = 1;
  int unsigned starve_max = 2 * (S_COUNT - 1);   // starvation bound (scoreboard; fairness test: S_COUNT - 1)
  int unsigned starve_port_max = 4;              // grant order: passes by any one other port in that window (fairness test: 2)
  int unsigned rst_epoch;          // incremented by every reset pulse (tests)
  // A port channel ([port][0 read, 1 write]) left with an unanswered request
  // by FAB-BUG-003 (waived; recovery test only), and the port-monitor cycle
  // from which its requests are exempt from the end-of-test drain checks.
  bit              stuck[S_COUNT][2];
  longint unsigned stuck_from[S_COUNT][2];
  function new(string name = "fab_cfg");
    super.new(name);
  endfunction
endclass

class fab_fatal_exit_catcher extends uvm_report_catcher;
  function new(string name = "fab_fatal_exit_catcher");
    super.new(name);
  endfunction
  function action_e catch();
    if (get_severity() == UVM_FATAL)
      $fatal(1, "UVM_FATAL [%s] %s", get_id(), get_message());
    return THROW;
  endfunction
endclass

function automatic bit fab_chance(int unsigned pct);
  return $urandom_range(99) < pct;
endfunction

// Known-defect waiver: +waive_FAB_BUG_00n turns only that defect's exact
// symptom into a counted warning (see docs/bugs.md); reproductions run
// without it.
function automatic bit fab_waived(int bug);
  return $test$plusargs($sformatf("waive_FAB_BUG_%03d", bug));
endfunction

// Traffic layout (stimulus only; the checks do not depend on it): each
// (port, ID) owns separate 4 KB pages in every window, so concurrent traffic
// never overlaps. Window boundaries (§12.2): slot 7 is a page in the top
// 1 MB of the window, slot 6 a page in the bottom 1 MB. Other slots are pages
// of the (port, ID) region. Window -1 is the unmapped region.
localparam logic [ADDR_W-1:0] FAB_EDGE = 40'h10_0000;   // 1 MB at each end of a window
function automatic logic [ADDR_W-1:0] fab_region(int port, int win, int id, int slot);
  logic [ADDR_W-1:0] base = (win < 0) ? 40'hC0_0000_0000 : ADDR_W'(win) * WIN_SIZE;
  if (slot == 7) return base + WIN_SIZE - ((ADDR_W'(port) * 16 + ADDR_W'(id) + 1) << 12);
  if (slot == 6) return base + ((ADDR_W'(port) * 16 + ADDR_W'(id)) << 12);
  // Other slots: a page private to (port, id), above the 6 x 16 bottom edge
  // pages (slot 6) of the window, so no two ports or IDs ever share bytes
  // (a shared page made a read's expected data depend on which port's
  // concurrent write landed last). 128 + 60008 slots < 2^16 pages per id.
  return base + (ADDR_W'(port) << 34) + (ADDR_W'(id) << 28) + (ADDR_W'(slot + 128) << 12);
endfunction
