class fab_env extends uvm_env;
  `uvm_component_utils(fab_env)
  uvm_sequencer #(fab_txn) sqr[S_COUNT];
  fab_init_driver   drv[S_COUNT];
  fab_monitor       s_mon[S_COUNT], m_mon[M_COUNT];
  fab_mem_responder rsp[M_COUNT];
  fab_mem           mem;
  fab_scoreboard    sb;
  fab_coverage      cov;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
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
    cov = fab_coverage::type_id::create("cov", this);
  endfunction
  function void connect_phase(uvm_phase phase);
    for (int p = 0; p < S_COUNT; p++) begin
      drv[p].seq_item_port.connect(sqr[p].seq_item_export);
      s_mon[p].ap.connect(sb.init_imp);
    end
    for (int m = 0; m < M_COUNT; m++) m_mon[m].req_ap.connect(sb.mreq_imp);
    sb.mem = mem; sb.cov = cov;
  endfunction
endclass

// ------------------------------------------------------------------ sequences
// Traffic for one subordinate port. Each (port, ID) owns its own address
// region in every window, so transactions from different initiators never
// overlap and the expected memory is well defined. A write is always
// completed (drained) before a read of the same region is issued (D2).
class fab_port_seq extends uvm_sequence #(fab_txn);
  `uvm_object_utils(fab_port_seq)
  int          port;
  fab_monitor  mon;
  int unsigned issued;
  int unsigned n          = 40;
  int unsigned unmapped_pct = 5;
  int unsigned max_beats  = 32;
  int unsigned w_gap_pct  = 10;
  int unsigned max_delay  = 2;
  bit [2:0]    burst_mask = 3'b111;   // {WRAP, INCR, FIXED} allowed
  bit          mgr_fixed  = 0;
  int          only_mgr   = 0;
  function new(string name = "fab_port_seq");
    super.new(name);
  endfunction

  function logic [ADDR_W-1:0] region(int win, int id, int slot);
    return fab_region(port, win, id, slot);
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
    end
    begin
      longint unsigned span = (longint'(t.len) + 1) << t.size;
      longint unsigned room = (t.burst == 2'b01) ? 4096 - span : 4096 - (longint'(16) << t.size);
      longint unsigned off = $urandom_range(0, int'(room)) & ~((longint'(1) << t.size) - 1);
      t.addr = page + ADDR_W'(off);
      // Occasionally an unaligned INCR start (narrow lanes, A3.4.3).
      if (t.burst == 2'b01 && t.size > 0 && fab_chance(15)) t.addr = t.addr + ADDR_W'($urandom_range(1, (1 << t.size) - 1));
    end
    t.cache = (dwb < 64 && t.burst != 2'b01) ? 4'b0000 : (fab_chance(50) ? 4'b0010 : 4'b0000);
    t.aw_delay = $urandom_range(0, max_delay);
    t.w_gap_pct = w_gap_pct;
    if (wr)
      for (int i = 0; i <= t.len; i++) begin
        logic [MAX_SB-1:0] ln = fab_burst::lanes(fab_burst::beat_addr(t.addr, t.size, t.len, t.burst, i), t.size, dwb);
        logic [MAX_DW-1:0] d;
        for (int k = 0; k < MAX_DW / 32; k++) d[k*32 +: 32] = $urandom;
        t.data.push_back(d);
        t.strb.push_back(fab_chance(70) ? ln : (ln & MAX_SB'({$urandom, $urandom})));
      end
    return t;
  endfunction

  task send(fab_txn t);
    start_item(t);
    finish_item(t);
    issued++;
  endtask
  task drain();
    int unsigned budget = 0;
    while (mon.n_done < issued && budget < 20000) begin #10ns; budget++; end   // 200 us
    if (mon.n_done < issued) `uvm_error("FAB_SEQ", $sformatf("port %0d: %0d of %0d transactions never completed", port, issued - mon.n_done, issued))
  endtask

  task body();
    // With the FAB-BUG-003 waiver, unmapped accesses move to the end of the
    // stream (after one, the port accepts no further request on that channel).
    int unsigned up = fab_waived(3) ? 0 : unmapped_pct;
    issued = mon.n_done;
    for (int k = 0; k < n; k++) begin
      int win = fab_chance(up) ? -1 : (mgr_fixed ? only_mgr : $urandom_range(0, M_COUNT - 1));
      int id = $urandom_range(0, 15);
      logic [ADDR_W-1:0] page = region(win, id, $urandom_range(0, 7));
      fab_txn w = make(1, page, id);
      fab_txn r;
      send(w);
      // Some writes overlap later traffic (other IDs/managers) before draining.
      if (fab_chance(30)) begin
        int id2 = (id + 1) % 16;
        send(make(0, region($urandom_range(0, M_COUNT - 1), id2, 0), id2));
      end
      drain();
      r = make(0, page, id);
      r.addr = w.addr; r.len = w.len; r.size = w.size; r.burst = w.burst; r.cache = w.cache;
      send(r);
      drain();   // the next write may target the same page
    end
    drain();
    if (unmapped_pct > 0 && fab_waived(3)) begin
      int id = $urandom_range(0, 15);
      fab_txn w = make(1, region(-1, id, 0), id);
      fab_txn r = make(0, region(-1, id, 0), id);
      send(w);
      drain();
      send(r);
      drain();
    end
  endtask
endclass

// FAB-BUG-003 reproduction: after one unmapped access, a mapped access on the
// same port and channel must still be accepted and completed (MAS §6, §12.3).
class fab_recovery_seq extends fab_port_seq;
  `uvm_object_utils(fab_recovery_seq)
  function new(string name = "fab_recovery_seq");
    super.new(name);
  endfunction
  task body();
    issued = mon.n_done;
    max_beats = 1; burst_mask = 3'b010;
    for (int wr = 1; wr >= 0; wr--) begin
      fab_txn u = make(wr, region(-1, 3, 0), 3);
      fab_txn m = make(wr, region(0, 3, 1), 3);
      int unsigned budget = 0;
      send(u);
      drain();
      send(m);
      while (mon.n_done < issued && budget < 2000) begin #10ns; budget++; end
      if (mon.n_done < issued) begin
        string msg = $sformatf("port %0d: mapped %s not completed within 2000 cycles after a DECERR %s",
                               port, wr ? "write" : "read", wr ? "write" : "read");
        if (fab_waived(3)) `uvm_warning("FAB_WAIVED_BUG_003", msg)
        else `uvm_error("FAB_SB_MISMATCH", {msg, " (FAB-BUG-003)"})
        issued = mon.n_done;   // the port is stuck on this channel; go on with the other
      end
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
    uvm_config_db#(fab_cfg)::set(this, "*", "cfg", cfg);
    env = fab_env::type_id::create("env", this);
    uvm_top.set_timeout(20ms, 0);
  endfunction
  task run_phase(uvm_phase phase);
    int unsigned seed;
    if ($value$plusargs("verilator+seed+%d", seed)) `uvm_info("FAB_TEST", $sformatf("seed=%0d", seed), UVM_NONE)
    phase.raise_objection(this);
    repeat (5) @(posedge cfg.s_vif[0].clk);
    body();
    repeat (20) @(posedge cfg.s_vif[0].clk);
    phase.drop_objection(this);
  endtask
  virtual task body();
  endtask
  // Run one port_seq per selected port concurrently.
  task run_ports(bit [S_COUNT-1:0] ports, int unsigned n, int unsigned max_beats = 32,
                 bit [2:0] bursts = 3'b111, int unsigned unmapped_pct = 5);
    for (int p = 0; p < S_COUNT; p++) if (ports[p]) begin
      automatic int pp = p;
      fork begin
        fab_port_seq s = fab_port_seq::type_id::create($sformatf("seq%0d", pp));
        s.port = pp; s.mon = env.s_mon[pp]; s.n = n; s.max_beats = max_beats;
        s.burst_mask = bursts; s.unmapped_pct = unmapped_pct;
        s.start(env.sqr[pp]);
      end join_none
    end
    wait fork;
  endtask
  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n != 0) $fatal(1, "TEST FAILED: %s (%0d errors)", get_type_name(), n);
    `uvm_info("FAB_TEST", $sformatf("TEST PASSED: %s", get_type_name()), UVM_NONE)
  endfunction
endclass

// Each port in turn, INCR only, short bursts.
class fab_smoke_test extends fab_base_test;
  `uvm_component_utils(fab_smoke_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    for (int p = 0; p < S_COUNT; p++) run_ports(6'(1) << p, 6, 4, 3'b010, 0);
  endtask
endclass

// Every port to every manager and the unmapped region, one port at a time.
class fab_routing_test extends fab_base_test;
  `uvm_component_utils(fab_routing_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    for (int p = 0; p < S_COUNT; p++) run_ports(6'(1) << p, 30, 8, 3'b111, 20);
  endtask
endclass

// All burst types and lengths up to 256 beats on every port, one at a time.
class fab_burst_test extends fab_base_test;
  `uvm_component_utils(fab_burst_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    for (int p = 0; p < S_COUNT; p++) run_ports(6'(1) << p, 30, 256, 3'b111, 0);
  endtask
endclass

// SLVERR pages in every window (passed through, §8.4) plus DECERR traffic.
class fab_error_test extends fab_base_test;
  `uvm_component_utils(fab_error_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    // Slot 7 (top-of-window page) of every (port, ID) answers SLVERR.
    for (int m = 0; m < M_COUNT; m++) for (int p = 0; p < S_COUNT; p++) for (int id = 0; id < 16; id++) begin
      logic [ADDR_W-1:0] a = fab_region(p, m, id, 7);
      env.mem.err_lo.push_back(a); env.mem.err_hi.push_back(a + 4096);
    end
    run_ports('1, 30, 16, 3'b111, 15);
  endtask
endclass

// All six initiators at once, same IDs on several ports, back-pressure.
class fab_concurrency_test extends fab_base_test;
  `uvm_component_utils(fab_concurrency_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    for (int m = 0; m < M_COUNT; m++) begin env.rsp[m].ready_pct = 50; env.rsp[m].r_gap_pct = 30; end
    for (int p = 0; p < S_COUNT; p++) env.drv[p].ready_pct = 60;
    run_ports('1, 40, 32, 3'b111, 5);
  endtask
endclass

class fab_random_test extends fab_base_test;
  `uvm_component_utils(fab_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    // Unmapped accesses only in the last round: with the FAB-BUG-003 waiver
    // they end a port's stream (the port's channel stops after one).
    for (int round = 0; round < 2; round++) begin
      for (int m = 0; m < M_COUNT; m++) begin
        env.rsp[m].ready_pct = $urandom_range(30, 100); env.rsp[m].r_gap_pct = $urandom_range(0, 40);
        env.rsp[m].b_delay_max = $urandom_range(0, 8);
      end
      for (int p = 0; p < S_COUNT; p++) env.drv[p].ready_pct = $urandom_range(30, 100);
      run_ports(6'($urandom_range(1, 63)), 25, $urandom_range(1, 64), 3'b111, round == 1 ? $urandom_range(0, 15) : 0);
    end
  endtask
endclass

// FAB-BUG-001 reproduction: multi-beat writes to the unmapped region; the
// DECERR B must not come before the last W beat.
class fab_decerr_test extends fab_base_test;
  `uvm_component_utils(fab_decerr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    run_ports(6'b100011, 10, 16, 3'b010, 100);
  endtask
endclass

// FAB-BUG-002 reproduction: narrow and full-size non-modifiable FIXED/WRAP
// bursts on the adapted ports 2/3/4 (MAS §9 says they are unaffected).
class fab_narrow_burst_test extends fab_base_test;
  `uvm_component_utils(fab_narrow_burst_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    run_ports(6'b011100, 20, 16, 3'b101, 0);
  endtask
endclass

class fab_recovery_test extends fab_base_test;
  `uvm_component_utils(fab_recovery_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    for (int p = 0; p < S_COUNT; p++) begin
      automatic int pp = p;
      fork begin
        fab_recovery_seq s = fab_recovery_seq::type_id::create($sformatf("rec%0d", pp));
        s.port = pp; s.mon = env.s_mon[pp];
        s.start(env.sqr[pp]);
      end join_none
    end
    wait fork;
  endtask
endclass
