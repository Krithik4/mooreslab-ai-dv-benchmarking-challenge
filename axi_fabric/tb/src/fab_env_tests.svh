class fab_env extends uvm_env;
  `uvm_component_utils(fab_env)
  uvm_sequencer #(fab_txn) sqr[S_COUNT];
  fab_init_driver   drv[S_COUNT];
  fab_monitor       s_mon[S_COUNT], m_mon[M_COUNT];
  fab_mem_responder rsp[M_COUNT];
  fab_mem           mem;
  fab_scoreboard    sb;
  fab_coverage      cov;
  fab_cfg           cfg;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(fab_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("FAB_CFG", "no fab_cfg")
    mem = fab_mem::type_id::create("mem");
    for (int p = 0; p < S_COUNT; p++) begin
      sqr[p] = uvm_sequencer#(fab_txn)::type_id::create($sformatf("sqr%0d", p), this);
      drv[p] = fab_init_driver::type_id::create($sformatf("drv%0d", p), this);
      drv[p].port = p;
      s_mon[p] = fab_monitor::type_id::create($sformatf("s_mon%0d", p), this);
      s_mon[p].port = p; s_mon[p].is_mgr = 0;
    end
    for (int m = 0; m < M_COUNT; m++) begin
      rsp[m] = fab_mem_responder::type_id::create($sformatf("rsp%0d", m), this);
      rsp[m].port = m; rsp[m].mem = mem;
      m_mon[m] = fab_monitor::type_id::create($sformatf("m_mon%0d", m), this);
      m_mon[m].port = m; m_mon[m].is_mgr = 1;
    end
    sb  = fab_scoreboard::type_id::create("sb", this);
    // Scoreboard-alone efficacy runs (+fab_sva_silent, scripts/mutate.py)
    // leave out the coverage collector as well: its illegal bins are checks
    // too, and a hit stops the simulation (Verilator $stop) before the
    // scoreboard has compared that transaction.
    if (!$test$plusargs("fab_sva_silent"))
      cov = fab_coverage::type_id::create("cov", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    for (int p = 0; p < S_COUNT; p++) begin
      drv[p].seq_item_port.connect(sqr[p].seq_item_export);
      s_mon[p].req_ap.connect(sb.sreq_imp);
      s_mon[p].ap.connect(sb.scpl_imp);
      s_mon[p].drop_ap.connect(sb.drop_imp);
    end
    for (int m = 0; m < M_COUNT; m++) begin
      m_mon[m].req_ap.connect(sb.mreq_imp);
      m_mon[m].ap.connect(sb.mcpl_imp);
      m_mon[m].drop_ap.connect(sb.drop_imp);
    end
    sb.cov = cov;
  endfunction
  // End of test: nothing left in flight anywhere (checker-owned, not
  // dependent on the sequences' own waits).
  function void check_phase(uvm_phase phase);
    // A channel stuck by the waived FAB-BUG-003 is exempt on that channel
    // only (the other direction of the port is still checked).
    for (int p = 0; p < S_COUNT; p++) begin
      int unsigned held = (cfg.stuck[p][1] ? 0 : drv[p].awq.size()) + (cfg.stuck[p][0] ? 0 : drv[p].arq.size());
      int unsigned open = (cfg.stuck[p][1] ? 0 : s_mon[p].out_wr()) + (cfg.stuck[p][0] ? 0 : s_mon[p].out_rd());
      if (open != 0)
        `uvm_error("FAB_SB_MISMATCH", $sformatf("S[%0d]: %0d transactions accepted but never completed", p, open))
      if (held != 0)
        `uvm_error("FAB_SB_MISMATCH", $sformatf("S[%0d]: %0d requests never accepted by the fabric", p, held))
    end
    for (int m = 0; m < M_COUNT; m++)
      if (m_mon[m].outstanding() != 0)
        `uvm_error("FAB_SB_MISMATCH", $sformatf("M[%0d]: %0d transactions issued to the target but never completed", m, m_mon[m].outstanding()))
  endfunction
endclass

// ------------------------------------------------------------------ sequences
// Traffic for one subordinate port, in batches. A batch issues up to
// max_outst writes without waiting (IDs from a pool of id_pool, so an ID can
// be outstanding several times), together with the reads of the previous
// batch's write regions, in random order; then it waits for all of them.
// All transactions of one ID in a batch go to the same destination (MAS §8.3
// orders same-ID transactions per manager only). A region is read only after
// its write completed (D2). Exclusive pairs (A7.2): an exclusive read in one
// batch, the exclusive write of the same bytes and ID in the next; some
// exclusive writes have no reservation (they must fail without writing).
class fab_port_seq extends uvm_sequence #(fab_txn);
  `uvm_object_utils(fab_port_seq)
  int          port;
  fab_monitor  mon;
  fab_cfg      cfg;
  int unsigned issued;
  int unsigned n            = 40;    // transactions (writes) to issue
  int unsigned unmapped_pct = 5;
  int unsigned max_beats    = 32;
  int unsigned w_gap_pct    = 10;
  int unsigned max_delay    = 2;
  int unsigned max_outst    = 4;     // batch size
  int unsigned id_pool      = 16;    // distinct IDs used per batch
  int unsigned w_first_pct  = 20;
  int unsigned excl_pct     = 0;
  int unsigned edge_pct     = 5;     // window-edge pages
  bit [2:0]    burst_mask   = 3'b111;   // {WRAP, INCR, FIXED} allowed
  int          only_mgr     = -1;    // >= 0: every mapped access goes there
  bit          spread_ids   = 0;     // ID i goes to manager i % 3 (both ID threads busy on different managers)
  bit          id_any_mgr   = 0;     // each request picks its manager afresh, so one ID can be outstanding at two
  int unsigned dir_mode     = 0;     // 0: write then read back, 1: writes only, 2: reads only
  int unsigned stream_bytes = 0;     // > 0: INCR full-size bursts of this many bytes, after one 64-byte transfer
  bit          unmapped_long = 0;    // the end-of-stream unmapped write/read are INCR of 65-256 narrow beats (fabric DECERR, §6)
  bit          force_long   = 0;     // make(): this request is such a long INCR
  longint unsigned bytes_w, bytes_r, cyc_w, cyc_r;   // throughput (stream mode)
  int unsigned my_epoch, page_ctr;
  fab_txn      excl_rd[$];           // exclusive reads waiting for their write
  function new(string name = "fab_port_seq");
    super.new(name);
  endfunction

  function bit stopped();
    return cfg.rst_epoch != my_epoch;
  endfunction
  function logic [ADDR_W-1:0] fresh_page(int win, int id);
    page_ctr++;
    if (fab_chance(edge_pct)) return fab_region(port, win, id, fab_chance(50) ? 6 : 7);
    return fab_region(port, win, id, 8 + int'(page_ctr % 60000));
  endfunction
  function logic [3:0] pick_cache(bit restricted);
    logic [3:0] legal[10] = '{4'h0, 4'h1, 4'h2, 4'h3, 4'h6, 4'h7, 4'hA, 4'hB, 4'hE, 4'hF};
    if (restricted) return fab_chance(50) ? 4'h0 : 4'h1;     // §9: non-modifiable
    return legal[$urandom_range(0, 9)];
  endfunction

  // A legal AXI4 burst for this port (A3.4.1): WRAP 2/4/8/16 beats with an
  // aligned start; FIXED 1..16; INCR 1..256 inside one 4 KB page. On the
  // adapted ports WRAP/FIXED are issued non-modifiable (MAS §9 constraint).
  function fab_txn make(bit wr, logic [ADDR_W-1:0] page, int id);
    fab_txn t = fab_txn::type_id::create("t");
    int dwb = S_DW[port] / 8;
    int maxsz = $clog2(dwb);
    int choice;
    t.port = port; t.is_write = wr; t.id = M_ID_W'(id);
    t.size = 3'($urandom_range(0, maxsz));
    if (fab_chance(50)) t.size = 3'(maxsz);
    do choice = $urandom_range(0, 2); while (!burst_mask[choice]);
    t.burst = (choice == 0) ? 2'b00 : (choice == 1) ? 2'b01 : 2'b10;
    case (t.burst)
      2'b10: t.len = 8'((2 << $urandom_range(0, 3)) - 1);
      2'b00: t.len = 8'($urandom_range(0, 15));
      default: t.len = 8'($urandom_range(0, max_beats - 1));
    endcase
    // A long INCR (65-256 beats, size at most 16 bytes so it fits one 4 KB
    // page): the fabric's own DECERR responder must count every beat of it.
    if (force_long) begin
      t.burst = 2'b01;
      if (t.size > 4) t.size = 3'($urandom_range(0, 4));
      t.len = 8'($urandom_range(64, 255));
    end
    // With the FAB-BUG-002 waiver, adapted ports only issue the FIXED/WRAP
    // shapes the defect does not affect: single-beat FIXED, and WRAP spanning
    // at least one 64-byte fabric beat. fab_narrow_burst_test covers the rest.
    if (dwb < 64 && fab_waived(2)) begin
      if (t.burst == 2'b00) t.len = 0;
      if (t.burst == 2'b10) begin
        int min_beats = 64 >> t.size;
        if (min_beats > 16) t.burst = 2'b01;
        else if (int'(t.len) + 1 < min_beats) t.len = 8'(min_beats - 1);
      end
    end
    // INCR must stay in the page: shrink len, then place the start.
    if (t.burst == 2'b01) begin
      int beats_fit = 4096 >> t.size;
      if (int'(t.len) + 1 > beats_fit) t.len = 8'(beats_fit - 1);
      // Maximum length (256 beats) where the size allows it in one page.
      if (max_beats >= 256 && t.size <= 4 && fab_chance(15)) t.len = 8'(255);
    end
    begin
      longint unsigned span = (longint'(t.len) + 1) << t.size;
      longint unsigned room = (t.burst == 2'b01) ? 4096 - span : 4096 - (longint'(16) << t.size);
      longint unsigned off = (room == 0) ? 0 : $urandom_range(0, int'(room)) & ~((longint'(1) << t.size) - 1);
      // Some INCR bursts end exactly at the page end (4 KB corner).
      if (t.burst == 2'b01 && fab_chance(10)) off = room & ~((longint'(1) << t.size) - 1);
      t.addr = page + ADDR_W'(off);
      // Occasionally an unaligned INCR start (narrow lanes, A3.4.3).
      if (t.burst == 2'b01 && t.size > 0 && fab_chance(15)) t.addr = t.addr + ADDR_W'($urandom_range(1, (1 << t.size) - 1));
    end
    t.cache = pick_cache(dwb < 64 && t.burst != 2'b01);
    t.lock = 0;
    t.prot = 3'($urandom_range(0, 7));
    t.qos = 4'($urandom_range(0, 15));
    t.aw_delay = $urandom_range(0, max_delay);
    t.w_gap_pct = w_gap_pct;
    t.w_first = fab_chance(w_first_pct);
    if (wr) fill(t);
    return t;
  endfunction
  function void fill(fab_txn t);
    int dwb = S_DW[port] / 8;
    t.data.delete(); t.strb.delete();
    for (int i = 0; i <= t.len; i++) begin
      logic [MAX_SB-1:0] ln = fab_burst::lanes(fab_burst::beat_addr(t.addr, t.size, t.len, t.burst, i), t.size, dwb);
      logic [MAX_DW-1:0] d;
      for (int k = 0; k < MAX_DW / 32; k++) d[k*32 +: 32] = $urandom;
      t.data.push_back(d);
      t.strb.push_back(strobe(ln));
    end
  endfunction
  // WSTRB for one beat whose valid lanes are ln (A3.4.3: only valid lanes may
  // be set): all lanes 55%, none 5%, one lane 10%, a contiguous run 15%, a
  // random (usually sparse) subset 15%.
  function logic [MAX_SB-1:0] strobe(logic [MAX_SB-1:0] ln);
    int lanes[$];
    int pick = $urandom_range(0, 99);
    for (int j = 0; j < MAX_SB; j++) if (ln[j]) lanes.push_back(j);
    if (pick < 55 || lanes.size() == 0) return ln;
    if (pick < 60) return '0;
    if (pick < 70) begin
      logic [MAX_SB-1:0] s = '0;
      s[lanes[$urandom_range(0, lanes.size() - 1)]] = 1'b1;
      return s;
    end
    if (pick < 85) begin
      int a = $urandom_range(0, lanes.size() - 1), b = $urandom_range(0, lanes.size() - 1);
      logic [MAX_SB-1:0] s = '0;
      if (a > b) begin int x = a; a = b; b = x; end
      for (int j = a; j <= b; j++) s[lanes[j]] = 1'b1;
      return s;
    end
    return ln & MAX_SB'({$urandom, $urandom});          // MAX_SB = 64 lanes
  endfunction
  // Exclusive access (A7.2.4): INCR, 1..16 beats, total a power of two up
  // to 128 bytes, aligned to the total; non-modifiable.
  function fab_txn make_excl(bit wr, logic [ADDR_W-1:0] page, int id);
    fab_txn t = make(wr, page, id);
    int dwb = S_DW[port] / 8;
    int total_log = $urandom_range(0, 7);
    t.burst = 2'b01;
    t.size = 3'($urandom_range(0, (total_log < $clog2(dwb)) ? total_log : $clog2(dwb)));
    t.len = 8'((1 << (total_log - t.size)) - 1);
    if (t.len > 15) begin t.len = 15; total_log = t.size + 4; end
    t.addr = page + ADDR_W'($urandom_range(0, 4096 / (1 << total_log) - 1) << total_log);
    // A7.2.4 allows any burst type within these limits: WRAP when the
    // length is 2/4/8/16 (the start is aligned to the total, so to the
    // wrap boundary) and the burst is at least 64 bytes (shorter WRAPs on
    // the adapted ports are the FAB-BUG-002 shapes). AxCACHE: device,
    // bufferable or not, never modifiable: §9 lets ports 2/3/4 upsize a
    // modifiable burst, and the MAS does not say how an upsized exclusive
    // keeps A7.2.4 at the manager (D17).
    if (t.len inside {1, 3, 7, 15} && total_log >= 6 && $urandom_range(0, 2) == 0) t.burst = 2'b10;
    t.lock = 1;
    t.cache = 4'($urandom_range(0, 1));
    if (wr) fill(t);
    return t;
  endfunction
  // A stream burst: INCR, full width, stream_bytes long (one 4 KB page at most).
  function fab_txn make_stream(bit wr, logic [ADDR_W-1:0] page, int id, int unsigned bytes);
    fab_txn t = make(wr, page, id);
    int dwb = S_DW[port] / 8;
    t.burst = 2'b01; t.size = 3'($clog2(dwb));
    t.len = 8'(((bytes + dwb - 1) / dwb) - 1);
    t.addr = page; t.cache = 4'h2; t.lock = 0; t.aw_delay = 0; t.w_gap_pct = 0; t.w_first = 0;
    if (wr) begin
      fill(t);
      foreach (t.strb[i]) t.strb[i] = fab_burst::lanes(t.addr + ADDR_W'(i * dwb), t.size, dwb);
    end
    return t;
  endfunction
  function fab_txn read_of(fab_txn w);
    fab_txn r = fab_txn::type_id::create("r");
    r.port = port; r.is_write = 0; r.id = w.id; r.addr = w.addr; r.len = w.len; r.size = w.size;
    r.burst = w.burst; r.cache = w.cache; r.lock = 0; r.prot = 3'($urandom_range(0, 7)); r.qos = 4'($urandom_range(0, 15));
    r.aw_delay = $urandom_range(0, max_delay);
    return r;
  endfunction

  task send(fab_txn t);
    start_item(t);
    finish_item(t);
    issued++;
  endtask
  task drain();
    longint unsigned t0 = mon.cyc;
    while (mon.n_done < issued && !stopped() && mon.cyc - t0 < 40000) @(mon.vif.mon_cb);
    if (!stopped() && mon.n_done < issued)
      `uvm_error("FAB_SEQ", $sformatf("port %0d: %0d of %0d transactions not completed within 40000 cycles", port,
                                      issued - mon.n_done, issued))
  endtask

  task body();
    // With the FAB-BUG-003 waiver, unmapped accesses move to the end of the
    // stream (after one, the port accepts no further request on that channel).
    int unsigned up = fab_waived(3) ? 0 : unmapped_pct;
    fab_txn prev[$];
    int unsigned k = 0;
    my_epoch = cfg.rst_epoch;
    issued = mon.n_done;
    if (stream_bytes > 0) begin body_stream(); return; end
    while (k < n && !stopped()) begin
      int unsigned batch = $urandom_range(1, max_outst);
      int win_of_id[16];
      fab_txn todo[$], cur[$];
      foreach (win_of_id[i]) win_of_id[i] = -2;
      // Exclusive writes completing last batch's exclusive reads.
      foreach (excl_rd[i]) begin
        fab_txn w = make_excl(1, excl_rd[i].addr & ~ADDR_W'(4095), int'(excl_rd[i].id));
        w.addr = excl_rd[i].addr; w.len = excl_rd[i].len; w.size = excl_rd[i].size; w.burst = excl_rd[i].burst; fill(w);
        win_of_id[int'(excl_rd[i].id)] = win_of(w.addr);
        if (dir_mode != 2) begin todo.push_back(w); cur.push_back(w); end
      end
      excl_rd.delete();
      for (int b = 0; b < batch; b++) begin
        int id = $urandom_range(0, id_pool - 1);
        logic [ADDR_W-1:0] page;
        if (win_of_id[id] == -2 || id_any_mgr) win_of_id[id] = fab_chance(up) ? -1 : spread_ids ? id % M_COUNT :
                                                 (only_mgr >= 0 ? only_mgr : $urandom_range(0, M_COUNT - 1));
        page = fresh_page(win_of_id[id], id);
        if (win_of_id[id] >= 0 && fab_chance(excl_pct)) begin
          // An exclusive read now (its write comes next batch), or an
          // exclusive write without a reservation.
          if (fab_chance(75)) begin
            fab_txn r = make_excl(0, page, id);
            todo.push_back(r); excl_rd.push_back(r);
          end else if (dir_mode != 2) begin
            fab_txn w = make_excl(1, page, id);
            todo.push_back(w); cur.push_back(w);
          end
          continue;
        end
        if (dir_mode == 2) todo.push_back(make(0, page, id));
        else begin
          fab_txn w = make(1, page, id);
          todo.push_back(w); cur.push_back(w);
        end
      end
      if (dir_mode == 0) foreach (prev[i]) todo.push_back(read_of(prev[i]));
      todo.shuffle();
      foreach (todo[i]) if (!stopped()) send(todo[i]);
      drain();
      prev = cur;
      k += batch;
    end
    if (dir_mode == 0 && !stopped()) begin
      foreach (prev[i]) send(read_of(prev[i]));
      drain();
    end
    if (unmapped_pct > 0 && fab_waived(3) && !stopped()) begin
      int id = $urandom_range(0, 15);
      int slot = $urandom_range(6, 8);   // unmapped region: lowest, highest or an inner page
      fab_txn w, r;
      force_long = unmapped_long;
      w = make(1, fab_region(port, -1, id, slot), id);
      r = make(0, fab_region(port, -1, id, slot), id);
      force_long = 0;
      send(w);
      drain();
      send(r);
      drain();
    end
  endtask

  // Stream mode (MAS §7 flows, §12.5): back-to-back INCR bursts of
  // stream_bytes after one 64-byte transfer, up to max_outst outstanding,
  // no idle cycles; throughput from first issue to last completion.
  task body_stream();
    int win = (only_mgr >= 0) ? only_mgr : 0;
    fab_txn ws[$];
    for (int phase = 0; phase < 2 && !stopped(); phase++) begin
      bit wr = (phase == 0);
      longint unsigned t0 = mon.cyc, bytes = 0;
      if (wr && dir_mode == 2) continue;
      if (!wr && dir_mode == 1) continue;
      for (int i = 0; i < n && !stopped(); i++) begin
        int unsigned nb = (i == 0) ? 64 : stream_bytes;
        int id = i % id_pool;
        fab_txn t = make_stream(wr, fab_region(port, win, id, 8 + i), id, nb);
        bytes += longint'(t.beats()) << t.size;
        send(t);
        while (issued - mon.n_done >= max_outst && !stopped()) @(mon.vif.mon_cb);
      end
      drain();
      if (wr) begin bytes_w = bytes; cyc_w = mon.cyc - t0; end
      else begin bytes_r = bytes; cyc_r = mon.cyc - t0; end
    end
  endtask
endclass

// FAB-BUG-003 reproduction: after one unmapped access, a mapped access on the
// same port and channel must still be accepted and completed (MAS §6, §12.3).
class fab_recovery_seq extends fab_port_seq;
  `uvm_object_utils(fab_recovery_seq)
  int unsigned n_recovered, n_stuck;   // mapped follow-ups completed / stalled (FAB-BUG-003)
  function new(string name = "fab_recovery_seq");
    super.new(name);
  endfunction
  task body();
    my_epoch = cfg.rst_epoch;
    issued = mon.n_done;
    max_beats = 1; burst_mask = 3'b010;
    for (int wr = 1; wr >= 0; wr--) begin
      fab_txn u = make(wr, fab_region(port, -1, 3, 8), 3);
      fab_txn m = make(wr, fab_region(port, 0, 3, 9), 3);
      longint unsigned t0, t_send;
      send(u);
      drain();
      t_send = mon.cyc;
      send(m);
      t0 = mon.cyc;
      while (mon.n_done < issued && mon.cyc - t0 < 4000) @(mon.vif.mon_cb);
      if (mon.n_done < issued) begin
        string msg = $sformatf("port %0d: mapped %s not completed within 4000 cycles after a DECERR %s",
                               port, wr ? "write" : "read", wr ? "write" : "read");
        if (fab_waived(3)) begin
          `uvm_warning("FAB_WAIVED_BUG_003", msg)
          cfg.stuck[port][wr] = 1; cfg.stuck_from[port][wr] = t_send;   // only this channel, from this request
        end
        else `uvm_error("FAB_SB_MISMATCH", {msg, " (FAB-BUG-003)"})
        issued = mon.n_done;   // the port is stuck on this channel; go on with the other
        n_stuck++;
      end else n_recovered++;
    end
  endtask
endclass

// Exact window boundaries (§12.2, FAB-REQ-001): one port writes and reads
// back the first and the last 64-byte line of every mapped window, one
// access at a time. The lines lie in the port's own edge pages (slot 6 / 7
// of port 0, ID 0), so no other port shares their bytes.
class fab_edge_line_seq extends fab_port_seq;
  `uvm_object_utils(fab_edge_line_seq)
  function new(string name = "fab_edge_line_seq");
    super.new(name);
  endfunction
  task body();
    my_epoch = cfg.rst_epoch;
    issued = mon.n_done;
    for (int w = 0; w < M_COUNT; w++) for (int hi = 0; hi < 2; hi++) begin
      logic [ADDR_W-1:0] a = ADDR_W'(w) * WIN_SIZE + (hi ? WIN_SIZE - 64 : 0);
      fab_txn t = make_stream(1, a, 0, 64);
      send(t);
      drain();
      send(read_of(t));
      drain();
    end
  endtask
endclass

// --------------------------------------------------------------------- tests
class fab_base_test extends uvm_test;
  `uvm_component_utils(fab_base_test)
  fab_env env;
  fab_cfg cfg;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    fab_fatal_exit_catcher fc = new();
    uvm_report_cb::add(null, fc);
    cfg = fab_cfg::type_id::create("cfg");
    for (int p = 0; p < S_COUNT; p++)
      if (!uvm_config_db#(virtual fab_axi_if)::get(this, "", $sformatf("s_vif%0d", p), cfg.s_vif[p]))
        `uvm_fatal("FAB_CFG", "missing subordinate vif")
    for (int m = 0; m < M_COUNT; m++)
      if (!uvm_config_db#(virtual fab_axi_if)::get(this, "", $sformatf("m_vif%0d", m), cfg.m_vif[m]))
        `uvm_fatal("FAB_CFG", "missing manager vif")
    if (!uvm_config_db#(virtual fab_ctl_if)::get(this, "", "ctl", cfg.ctl)) `uvm_fatal("FAB_CFG", "missing ctl")
    uvm_config_db#(fab_cfg)::set(this, "*", "cfg", cfg);
    env = fab_env::type_id::create("env", this);
    uvm_top.set_timeout(50ms, 0);
  endfunction
  task run_phase(uvm_phase phase);
    int unsigned seed;
    if ($value$plusargs("verilator+seed+%d", seed)) `uvm_info("FAB_TEST", $sformatf("seed=%0d", seed), UVM_NONE)
    phase.raise_objection(this);
    wait (!cfg.ctl.rst);
    repeat (5) @(posedge cfg.s_vif[0].clk);
    body();
    repeat (20) @(posedge cfg.s_vif[0].clk);
    phase.drop_objection(this);
  endtask
  virtual task body();
  endtask
  function fab_port_seq new_seq(int p);
    fab_port_seq s = fab_port_seq::type_id::create($sformatf("seq%0d", p));
    s.port = p; s.mon = env.s_mon[p]; s.cfg = cfg;
    return s;
  endfunction
  // Run one port_seq per selected port concurrently; configure() may adjust
  // each sequence before it starts.
  virtual function void configure(fab_port_seq s);
  endfunction
  task run_ports(bit [S_COUNT-1:0] ports, int unsigned n, int unsigned max_beats = 32,
                 bit [2:0] bursts = 3'b111, int unsigned unmapped_pct = 5);
    for (int p = 0; p < S_COUNT; p++) if (ports[p]) begin
      automatic int pp = p;
      fork begin
        fab_port_seq s = new_seq(pp);
        s.n = n; s.max_beats = max_beats; s.burst_mask = bursts; s.unmapped_pct = unmapped_pct;
        configure(s);
        s.start(env.sqr[pp]);
      end join_none
    end
    wait fork;
  endtask
  // Reset pulse in mid-traffic (MAS §12.3); samples what was outstanding.
  task pulse_reset(int unsigned cycles);
    int unsigned rd = 0, wr = 0;
    foreach (env.s_mon[p]) begin rd += env.s_mon[p].out_rd(); wr += env.s_mon[p].out_wr(); end
    if (env.cov != null) env.cov.sample_reset((rd != 0 ? 1 : 0) + (wr != 0 ? 2 : 0));
    `uvm_info("FAB_TEST", $sformatf("reset for %0d cycles with %0d reads and %0d writes outstanding", cycles, rd, wr), UVM_LOW)
    cfg.rst_epoch++;
    cfg.ctl.reset(cycles);
  endtask
  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n != 0) $fatal(1, "TEST FAILED: %s (%0d errors)", get_type_name(), n);
    `uvm_info("FAB_TEST", $sformatf("TEST PASSED: %s", get_type_name()), UVM_NONE)
  endfunction
endclass

// Each port in turn, INCR only, short bursts, one at a time.
class fab_smoke_test extends fab_base_test;
  `uvm_component_utils(fab_smoke_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s); s.max_outst = 1; s.w_first_pct = 0; endfunction
  task body();
    cfg.min_txns = 60;
    for (int p = 0; p < S_COUNT; p++) run_ports(6'(1) << p, 6, 4, 3'b010, 0);
  endtask
endclass

// Every port to every manager and the unmapped region, window edges.
class fab_routing_test extends fab_base_test;
  `uvm_component_utils(fab_routing_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s); s.edge_pct = 30; endfunction
  task body();
    fab_edge_line_seq e;
    cfg.min_txns = 300;
    // First the exact first and last line of every window (cg_route.x_line),
    // before any unmapped access: with the FAB-BUG-003 waiver a port accepts
    // nothing more on a channel after an unmapped access on it.
    e = fab_edge_line_seq::type_id::create("edge_line");
    e.port = 0; e.mon = env.s_mon[0]; e.cfg = cfg;
    e.start(env.sqr[0]);
    for (int p = 0; p < S_COUNT; p++) run_ports(6'(1) << p, 30, 8, 3'b111, 20);
  endtask
endclass

// All burst types and lengths up to 256 beats on every port, one at a time.
class fab_burst_test extends fab_base_test;
  `uvm_component_utils(fab_burst_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    cfg.min_txns = 300;
    for (int p = 0; p < S_COUNT; p++) run_ports(6'(1) << p, 30, 256, 3'b111, 0);
  endtask
endclass

// Target SLVERR and DECERR pages in every window (passed through, §8.4) plus
// unmapped traffic (fabric DECERR, §6). Every target also answers 8% of
// beats with a random SLVERR/DECERR, so bursts mix OKAY and error beats on
// the wide and the adapted ports (per-beat RRESP passed through; BRESP the
// target's).
class fab_error_test extends fab_base_test;
  `uvm_component_utils(fab_error_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  // The unmapped access at the end of each port's stream is a 65-256-beat
  // INCR, so the fabric DECERR path is exercised beyond 64 beats.
  function void configure(fab_port_seq s); s.edge_pct = 40; s.unmapped_long = 1; endfunction
  task body();
    cfg.min_txns = 300;
    // Window-edge pages: top (slot 7) answer SLVERR, bottom (slot 6) DECERR.
    for (int m = 0; m < M_COUNT; m++) for (int p = 0; p < S_COUNT; p++) for (int id = 0; id < 16; id++) begin
      logic [ADDR_W-1:0] a = fab_region(p, m, id, 7);
      logic [ADDR_W-1:0] b = fab_region(p, m, id, 6);
      env.mem.add_err(a, a + 4096, 2'b10);
      env.mem.add_err(b, b + 4096, 2'b11);
    end
    for (int m = 0; m < M_COUNT; m++) env.rsp[m].beat_err_pct = 8;
    run_ports('1, 30, 16, 3'b111, 15);
  endtask
endclass

// All six initiators at once, same IDs on several ports, back-pressure.
class fab_concurrency_test extends fab_base_test;
  `uvm_component_utils(fab_concurrency_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s); s.max_outst = 6; s.id_pool = 4; endfunction
  task body();
    cfg.min_txns = 400;
    for (int m = 0; m < M_COUNT; m++) begin env.rsp[m].ready_pct = 50; env.rsp[m].r_gap_pct = 30; end
    for (int p = 0; p < S_COUNT; p++) env.drv[p].ready_pct = 60;
    run_ports('1, 40, 32, 3'b111, 5);
  endtask
endclass

// Same-ID ordering (§8.3, §10): two IDs per port, up to 16 outstanding, every
// port to one manager, responder reordering and interleaving across IDs.
class fab_ordering_test extends fab_base_test;
  `uvm_component_utils(fab_ordering_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s);
    s.max_outst = 16; s.id_pool = 2; s.only_mgr = $urandom_range(0, M_COUNT - 1); s.max_delay = 0;
  endfunction
  task body();
    cfg.min_txns = 400;
    for (int m = 0; m < M_COUNT; m++) begin env.rsp[m].reorder_pct = 70; env.rsp[m].interleave_pct = 50; end
    run_ports('1, 40, 16, 3'b111, 0);
  endtask
endclass

// Same ID to two managers (§10, A5.3; testplan D7): each port uses two IDs
// and picks the manager afresh for every request, so one ID is outstanding at
// two managers at once; the targets reorder and delay their responses. The
// fabric must return each ID's responses in request order: the monitor
// matches every response to the oldest outstanding request of its ID, and the
// scoreboard compares it with that request's own target response and data.
class fab_same_id_test extends fab_base_test;
  `uvm_component_utils(fab_same_id_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s);
    s.max_outst = 8; s.id_pool = 2; s.id_any_mgr = 1; s.max_delay = 0; s.unmapped_pct = 0;
  endfunction
  task body();
    cfg.min_txns = 400;
    for (int m = 0; m < M_COUNT; m++) begin
      env.rsp[m].reorder_pct = 70; env.rsp[m].b_delay_max = 4 + 8 * m; env.rsp[m].r_gap_pct = 10 + 15 * m;
    end
    run_ports('1, 40, 8, 3'b111, 0);
  endtask
endclass

// Outstanding depth (§8.3, §12.2): up to 24 requests per port at once with a
// slow target, so the fabric's acceptance limits are reached: first all ports
// with 16 IDs (ID-thread and per-manager issue limits, back-pressure), then
// each port alone with its two ID threads on two different managers (the
// deepest the configuration allows: 2 threads x 4 issued per manager).
class fab_outstanding_test extends fab_base_test;
  `uvm_component_utils(fab_outstanding_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  bit alone, rd_only;
  function void configure(fab_port_seq s);
    s.max_outst = 24; s.max_delay = 0; s.dir_mode = rd_only ? 2 : 0;
    s.id_pool = alone ? 2 : 16; s.spread_ids = alone; s.w_first_pct = alone ? 0 : 20;
  endfunction
  task body();
    cfg.min_txns = 300;
    for (int m = 0; m < M_COUNT; m++) begin env.rsp[m].ready_pct = 30; env.rsp[m].b_delay_max = 20; end
    run_ports('1, 50, 4, 3'b010, 0);
    alone = 1;
    for (int m = 0; m < M_COUNT; m++) begin env.rsp[m].ready_pct = 100; env.rsp[m].b_delay_max = 60; env.rsp[m].r_gap_pct = 60; end
    for (int p = 0; p < S_COUNT; p++) run_ports(6'(1) << p, 48, 2, 3'b010, 0);
    rd_only = 1;
    for (int p = 0; p < S_COUNT; p++) run_ports(6'(1) << p, 48, 4, 3'b010, 0);
  endtask
endclass

// Exclusive access (§2, §8.4; A7.2): exclusive read/write pairs, and
// exclusive writes without a reservation; EXOKAY passed through.
class fab_exclusive_test extends fab_base_test;
  `uvm_component_utils(fab_exclusive_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s); s.excl_pct = 40; s.max_outst = 4; endfunction
  task body();
    cfg.min_txns = 300;
    run_ports('1, 40, 16, 3'b111, 0);
  endtask
endclass

// Reset in mid-traffic (§12.3): five resets at random points of full
// traffic; afterwards no response of an abandoned transaction may appear,
// and new traffic must run cleanly on every port.
class fab_reset_test extends fab_base_test;
  `uvm_component_utils(fab_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  bit rd_only;
  function void configure(fab_port_seq s); s.max_outst = 8; s.id_pool = 8; s.dir_mode = rd_only ? 2 : 0; endfunction
  task body();
    cfg.min_txns = 200;
    // A slow target keeps requests waiting at the manager ports when reset hits.
    for (int m = 0; m < M_COUNT; m++) env.rsp[m].ready_pct = 40;
    for (int r = 0; r < 5; r++) begin
      fork
        run_ports('1, 1000, 32, 3'b111, 0);
        begin
          repeat ($urandom_range(30, 600)) @(posedge cfg.s_vif[0].clk);
          pulse_reset(r == 0 ? 1 : $urandom_range(2, 6));
        end
      join
      repeat (10) @(posedge cfg.s_vif[0].clk);
    end
    // Requests held at the manager ports when reset hits: the targets stop
    // accepting AW/AR until every manager has one waiting, then reset.
    for (int m = 0; m < M_COUNT; m++) env.rsp[m].ready_pct = 0;
    fork
      run_ports('1, 1000, 8, 3'b010, 0);
      begin
        int waited = 0;
        while (waited < 2000) begin
          bit all_wait = 1;
          @(posedge cfg.s_vif[0].clk);
          waited++;
          for (int m = 0; m < M_COUNT; m++) if (!(cfg.m_vif[m].awvalid && cfg.m_vif[m].arvalid)) all_wait = 0;
          if (all_wait) break;
        end
        repeat (5) @(posedge cfg.s_vif[0].clk);
        pulse_reset(3);
      end
    join
    for (int m = 0; m < M_COUNT; m++) env.rsp[m].ready_pct = 40;
    repeat (10) @(posedge cfg.s_vif[0].clk);
    // Reads only outstanding.
    rd_only = 1;
    fork
      run_ports('1, 1000, 32, 3'b111, 0);
      begin
        repeat ($urandom_range(100, 400)) @(posedge cfg.s_vif[0].clk);
        pulse_reset($urandom_range(1, 6));
      end
    join
    rd_only = 0;
    repeat (10) @(posedge cfg.s_vif[0].clk);
    pulse_reset(2);        // with nothing outstanding
    repeat (10) @(posedge cfg.s_vif[0].clk);
    run_ports('1, 20, 32, 3'b111, 0);
  endtask
endclass

// Performance (§7 flows, §12.5): every port alone with back-to-back
// full-width bursts (throughput reported), then the six reference flows at
// once (flows 3-5 contend on M1). Arbitration is checked by the scoreboard's
// starvation bound throughout.
class fab_perf_test extends fab_base_test;
  `uvm_component_utils(fab_perf_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  // §7: source -> manager, direction (0 W+R, 1 W, 2 R), burst bytes.
  int flow_mgr[S_COUNT]   = '{0, 0, 1, 1, 1, 2};
  int flow_dir[S_COUNT]   = '{1, 1, 0, 1, 2, 2};
  int flow_bytes[S_COUNT] = '{512, 512, 64, 64, 64, 4096};
  // Sanity bounds (D11): an uncontended source streaming back-to-back
  // INCR bursts into an always-ready target reaches at least PERF_FLOOR % of
  // its port's data width per cycle, and never more than 100 %. The MAS
  // sets no efficiency; the floor is a testbench bound that flags a
  // pipeline stall per beat (50 %) or per burst on short bursts.
  real PERF_FLOOR = 85.0;
  function void perf_bound(string what, real pct);
    if (pct < PERF_FLOOR || pct > 100.0)
      `uvm_error("FAB_PERF_BOUND", $sformatf("%s: %0.1f%% of the port width, outside [%0.0f%%, 100%%]", what, pct, PERF_FLOOR))
  endfunction
  task body();
    fab_port_seq s[S_COUNT];
    cfg.min_txns = 200;
    for (int m = 0; m < M_COUNT; m++) begin env.rsp[m].ready_pct = 100; env.rsp[m].r_gap_pct = 0; env.rsp[m].b_delay_max = 0; end
    for (int p = 0; p < S_COUNT; p++) env.drv[p].ready_pct = 100;
    // Each port alone.
    for (int p = 0; p < S_COUNT; p++) begin
      fab_port_seq q = new_seq(p);
      int dwb = S_DW[p] / 8;
      q.n = $urandom_range(12, 20); q.stream_bytes = 4096; q.max_outst = 16; q.id_pool = $urandom_range(1, 2);
      q.only_mgr = flow_mgr[p];
      q.start(env.sqr[p]);
      `uvm_info("FAB_PERF", $sformatf("S[%0d] alone -> M[%0d]: writes %0d B in %0d cycles (%0.1f%% of %0d B/cycle), reads %0d B in %0d cycles (%0.1f%%)",
                p, flow_mgr[p], q.bytes_w, q.cyc_w, 100.0 * q.bytes_w / (q.cyc_w * dwb), dwb,
                q.bytes_r, q.cyc_r, 100.0 * q.bytes_r / (q.cyc_r * dwb)), UVM_NONE)
      perf_bound($sformatf("S[%0d] alone writes", p), 100.0 * q.bytes_w / (q.cyc_w * dwb));
      perf_bound($sformatf("S[%0d] alone reads", p), 100.0 * q.bytes_r / (q.cyc_r * dwb));
    end
    // The six reference flows at once.
    for (int p = 0; p < S_COUNT; p++) begin
      s[p] = new_seq(p);
      s[p].n = $urandom_range(20, 28); s[p].stream_bytes = flow_bytes[p]; s[p].max_outst = 8; s[p].id_pool = $urandom_range(1, 2);
      s[p].only_mgr = flow_mgr[p]; s[p].dir_mode = flow_dir[p];
    end
    for (int p = 0; p < S_COUNT; p++) begin
      automatic int pp = p;
      int unsigned skew = $urandom_range(0, 16);   // seed-dependent start offsets
      fork begin repeat (skew) @(posedge cfg.s_vif[0].clk); s[pp].start(env.sqr[pp]); end join_none
    end
    wait fork;
    for (int p = 0; p < S_COUNT; p++) begin
      int dwb = S_DW[p] / 8;
      if (s[p].cyc_w) `uvm_info("FAB_PERF", $sformatf("flow %0d S[%0d] -> M[%0d] writes: %0d B in %0d cycles (%0.1f%% of port)",
                                p + 1, p, flow_mgr[p], s[p].bytes_w, s[p].cyc_w, 100.0 * s[p].bytes_w / (s[p].cyc_w * dwb)), UVM_NONE)
      if (s[p].cyc_r) `uvm_info("FAB_PERF", $sformatf("flow %0d S[%0d] -> M[%0d] reads: %0d B in %0d cycles (%0.1f%% of port)",
                                p + 1, p, flow_mgr[p], s[p].bytes_r, s[p].cyc_r, 100.0 * s[p].bytes_r / (s[p].cyc_r * dwb)), UVM_NONE)
    end
    // Flow 6 is the only source at M2: uncontended, so the same floor.
    if (s[S_COUNT-1].cyc_r) perf_bound("flow 6 reads", 100.0 * s[S_COUNT-1].bytes_r / (s[S_COUNT-1].cyc_r * (S_DW[S_COUNT-1] / 8)));
  endtask
endclass

// Arbitration fairness (§11, §12.2, §12.5), once per manager: ports 0-4
// keep the manager saturated with back-to-back short bursts (writes, then
// reads) while one victim port issues single requests to it, one at a
// time. The victim rotates with the manager (ports 5, 1, 3: wide and
// adapted, low and high port numbers, so no fixed priority order can pass
// by accident). Round-robin must let each victim request through within one
// round (cfg.starve_max = S_COUNT - 1) and with no other port served more
// than twice meanwhile (cfg.starve_port_max = 2), at every manager.
class fab_fairness_test extends fab_base_test;
  `uvm_component_utils(fab_fairness_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    fab_port_seq s[S_COUNT];
    cfg.min_txns = 300 * M_COUNT;
    cfg.starve_max = S_COUNT - 1;   // one round-robin round (§11)
    cfg.starve_port_max = 2;        // per other port: one already in flight + one in the round
    for (int m = 0; m < M_COUNT; m++) begin env.rsp[m].ready_pct = 100; env.rsp[m].r_gap_pct = 0; env.rsp[m].b_delay_max = 2; end
    for (int mgr = 0; mgr < M_COUNT; mgr++) begin
      int victim = (S_COUNT - 1 + 2 * mgr) % S_COUNT;
      `uvm_info("FAB_TEST", $sformatf("fairness: M[%0d], victim S[%0d]", mgr, victim), UVM_LOW)
      for (int p = 0; p < S_COUNT; p++) begin
        s[p] = new_seq(p);
        s[p].only_mgr = mgr; s[p].max_delay = 0; s[p].w_first_pct = 0;
        if (p != victim) begin s[p].n = 60; s[p].stream_bytes = 64; s[p].max_outst = 8; s[p].id_pool = 2; end
        else begin s[p].n = 40; s[p].max_outst = 1; s[p].max_beats = 4; s[p].unmapped_pct = 0; s[p].edge_pct = 0; end
      end
      for (int p = 0; p < S_COUNT; p++) begin
        automatic int pp = p;
        fork s[pp].start(env.sqr[pp]); join_none
      end
      wait fork;
    end
  endtask
endclass

// Constrained random: random port subsets, traffic shape (batch size, ID
// reuse, W-before-AW, exclusive), burst limits and READY/gap/delay/reorder
// settings, over three rounds (unmapped accesses only in the last: with the
// FAB-BUG-003 waiver they end a port's stream).
class fab_random_test extends fab_base_test;
  `uvm_component_utils(fab_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s);
    s.max_outst = $urandom_range(1, 12); s.id_pool = $urandom_range(1, 16); s.w_first_pct = $urandom_range(0, 50);
    s.excl_pct = $urandom_range(0, 15); s.max_delay = $urandom_range(0, 4); s.w_gap_pct = $urandom_range(0, 30);
    s.unmapped_long = fab_chance(50);
  endfunction
  task body();
    cfg.min_txns = 100;
    for (int round = 0; round < 3; round++) begin
      for (int m = 0; m < M_COUNT; m++) begin
        env.rsp[m].ready_pct = $urandom_range(30, 100); env.rsp[m].r_gap_pct = $urandom_range(0, 40);
        env.rsp[m].b_delay_max = $urandom_range(0, 8); env.rsp[m].reorder_pct = $urandom_range(0, 80);
        env.rsp[m].interleave_pct = $urandom_range(0, 60); env.rsp[m].early_w = fab_chance(50);
        env.rsp[m].beat_err_pct = fab_chance(50) ? 0 : $urandom_range(1, 6);
      end
      for (int p = 0; p < S_COUNT; p++) env.drv[p].ready_pct = $urandom_range(30, 100);
      // Burst limit: up to 64 beats, or the AXI4 maximum of 256 in about a third of the rounds.
      run_ports(6'($urandom_range(1, 63)), 25, fab_chance(30) ? 256 : $urandom_range(1, 64), 3'b111,
                round == 2 ? $urandom_range(0, 15) : 0);
    end
  endtask
endclass

// READY only after VALID (MAS §8.1, AXI A3.2.1): every testbench agent
// raises AWREADY/WREADY/ARREADY (managers) and BREADY/RREADY (initiators)
// only in a cycle after the fabric's VALID was sampled high and not taken,
// so a fabric VALID that waited for READY would never appear. All ports,
// both directions, all burst types, several outstanding; the liveness
// assertions and the sequences' completion timeout catch a hang, the
// scoreboard checks every transaction.
class fab_ready_after_valid_test extends fab_base_test;
  `uvm_component_utils(fab_ready_after_valid_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s); s.max_outst = 4; s.w_first_pct = 20; endfunction
  task body();
    cfg.min_txns = 300;
    for (int m = 0; m < M_COUNT; m++) begin env.rsp[m].ready_after_valid = 1; env.rsp[m].ready_pct = 70; end
    for (int p = 0; p < S_COUNT; p++) begin env.drv[p].ready_after_valid = 1; env.drv[p].ready_pct = 70; end
    run_ports('1, 60, 16, 3'b111, 0);
  endtask
endclass

// FAB-BUG-001 reproduction: multi-beat writes to the unmapped region; the
// DECERR B must not come before the last W beat.
class fab_decerr_test extends fab_base_test;
  `uvm_component_utils(fab_decerr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s); s.max_outst = 1; s.dir_mode = 1; endfunction
  task body();
    cfg.min_txns = 30;
    run_ports(6'b100011, 10, 16, 3'b010, 100);
  endtask
endclass

// FAB-BUG-002 reproduction: narrow and full-size non-modifiable FIXED/WRAP
// bursts on the adapted ports 2/3/4 (MAS §9 says they are unaffected).
class fab_narrow_burst_test extends fab_base_test;
  `uvm_component_utils(fab_narrow_burst_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    cfg.min_txns = 60;
    run_ports(6'b011100, 20, 16, 3'b101, 0);
  endtask
endclass

// FAB-BUG-004 reproduction: two ports read from the same manager at once
// and the target interleaves the R beats of their IDs (AXI4 A5.3.5 allows
// it; MAS §8.3 "different IDs may complete out of order"). Each beat must
// reach only the port that issued the read.
class fab_r_interleave_test extends fab_base_test;
  `uvm_component_utils(fab_r_interleave_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  function void configure(fab_port_seq s);
    s.max_outst = 4; s.id_pool = 4; s.only_mgr = 0; s.dir_mode = 2; s.max_delay = 0;
  endfunction
  task body();
    cfg.min_txns = 16;
    env.rsp[0].interleave_pct = 100; env.rsp[0].reorder_pct = 100; env.rsp[0].r_gap_pct = 0;
    run_ports(6'b100001, 8, 8, 3'b010, 0);
  endtask
endclass

// Every port, both channels: an unmapped access (DECERR from the fabric),
// then a mapped one on the same channel, which must reach its manager and
// complete. Completion check: all 2 x S_COUNT cases are accounted for, as
// recovered or (only with +waive_FAB_BUG_003) as a counted FAB-BUG-003 stall;
// the result line states how many recovered, so a waived run cannot pass
// silently as a recovery. On this RTL every case stalls (docs/bugs.md).
class fab_recovery_test extends fab_base_test;
  `uvm_component_utils(fab_recovery_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    fab_recovery_seq rs[S_COUNT];
    int unsigned rec = 0, stuck = 0;
    string wv = "";
    for (int p = 0; p < S_COUNT; p++) begin
      automatic int pp = p;
      rs[pp] = fab_recovery_seq::type_id::create($sformatf("rec%0d", pp));
      rs[pp].port = pp; rs[pp].mon = env.s_mon[pp]; rs[pp].cfg = cfg;
      fork rs[pp].start(env.sqr[pp]); join_none
    end
    wait fork;
    foreach (rs[p]) begin rec += rs[p].n_recovered; stuck += rs[p].n_stuck; end
    if (fab_waived(3)) wv = ", waived";
    `uvm_info("FAB_RECOVERY", $sformatf("recovered=%0d stuck=%0d of %0d mapped accesses after a DECERR (stuck: FAB-BUG-003%s)",
              rec, stuck, 2 * S_COUNT, wv), UVM_NONE)
    if (rec + stuck != 2 * S_COUNT)
      `uvm_error("FAB_RECOVERY", $sformatf("only %0d of %0d cases resolved", rec + stuck, 2 * S_COUNT))
  endtask
endclass
