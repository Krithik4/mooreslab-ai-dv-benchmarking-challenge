// Shared types: AXI4 burst arithmetic (IHI0022G A3.4), transaction item,
// configuration, fatal-exit guard.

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
endclass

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
  logic [3:0]        cache;
  logic [MAX_DW-1:0] data[$];       // W beats, or R beats observed
  logic [MAX_SB-1:0] strb[$];
  logic [1:0]        resp[$];       // one per R beat, or the single BRESP
  bit                last_ok = 1;   // RLAST/WLAST on exactly the last beat
  int                b_early = -1;  // W beats seen when B arrived, if before the last W
  // Stimulus knobs.
  int unsigned       aw_delay, w_gap_pct;
  function new(string name = "fab_txn");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("%s[%0d] %s id=%0h addr=%010h len=%0d size=%0d burst=%0d cache=%0h beats=%0d",
                     port_is_mgr ? "M" : "S", port, is_write ? "WR" : "RD", id, addr, len, size, burst,
                     cache, is_write ? strb.size() : data.size());
  endfunction
endclass

class fab_cfg extends uvm_object;
  `uvm_object_utils(fab_cfg)
  virtual fab_axi_if s_vif[S_COUNT];
  virtual fab_axi_if m_vif[M_COUNT];
  int unsigned min_txns = 1;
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

// Known-defect waiver: +waive_FAB_BUG_00n turns only that defect's check into
// a counted warning (see docs/bugs.md); reproductions run without it.
function automatic bit fab_waived(int bug);
  return $test$plusargs($sformatf("waive_FAB_BUG_%03d", bug));
endfunction

// Traffic layout: each (port, ID) owns separate 4 KB pages in every window, so
// the issuer of any request can be recovered from its address (used to check
// the manager-side ID, MAS §10). Slots 0..6 sit low in the window; slot 7 is
// a page at the top of the window (window boundary, §12.2). Window -1 is the
// unmapped region; its slot 7 pages are at the top of the 40-bit space.
function automatic logic [ADDR_W-1:0] fab_region(int port, int win, int id, int slot);
  logic [ADDR_W-1:0] base = (win < 0) ? 40'hC0_0000_0000 : ADDR_W'(win) * WIN_SIZE;
  if (slot == 7) return base + WIN_SIZE - ((ADDR_W'(port) * 16 + ADDR_W'(id) + 1) << 12);
  return base + (ADDR_W'(port) << 34) + (ADDR_W'(id) << 28) + (ADDR_W'(slot) << 12);
endfunction
function automatic void fab_region_owner(logic [ADDR_W-1:0] a, output int port, output int id);
  logic [ADDR_W-1:0] off = a % WIN_SIZE;
  if (off >= WIN_SIZE - 40'h10_0000) begin
    int k = int'((WIN_SIZE - (off & ~40'hFFF)) >> 12) - 1;
    port = k / 16; id = k % 16;
  end else begin
    port = int'(off >> 34); id = int'((off >> 28) & 40'hF);
  end
endfunction
