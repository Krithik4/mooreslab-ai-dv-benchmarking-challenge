// Sequences (APB register programming) and tests.

typedef class dma_sync_body;
typedef class dma_env;

class dma_base_seq extends uvm_sequence #(dma_apb_item);
  `uvm_object_utils(dma_base_seq)
  virtual dma_tap_if tap;
  dma_monitor  mon;
  int unsigned armed[N_CH];   // completion count when the channel was started
  function new(string name = "dma_base_seq");
    super.new(name);
  endfunction
  task wr(logic [11:0] a, logic [31:0] d);
    dma_apb_item t = dma_apb_item::type_id::create("t");
    start_item(t); t.write = 1; t.addr = a; t.wdata = d; finish_item(t);
  endtask
  task rd(logic [11:0] a, output logic [31:0] d);
    dma_apb_item t = dma_apb_item::type_id::create("t");
    start_item(t); t.write = 0; t.addr = a; finish_item(t);
    d = t.rdata;
  endtask
  task rd_(logic [11:0] a);
    logic [31:0] d;
    rd(a, d);
  endtask
  // §11.4 programming sequence: SRC, DST, LEN, then CTRL with START.
  task program_ch(int ch, logic [31:0] src, logic [31:0] dst, logic [31:0] len,
               bit block = 1, bit irq = 1, bit sync_en = 0, bit go = 1);
    wr(ch_reg(ch, R_SRC), src);
    wr(ch_reg(ch, R_DST), dst);
    wr(ch_reg(ch, R_LEN), len);
    if (go) arm(ch);
    wr(ch_reg(ch, R_CTRL), (32'(go) << C_START) | (32'(sync_en) << C_SYNC_EN) |
                           (32'(block) << C_MODE_BLOCK) | (32'(irq) << C_IRQ_EN) | 32'h1);
  endtask
  // Remember the completion count before starting a channel.
  function void arm(int ch);
    armed[ch] = mon.irq_cnt[ch];
  endfunction
  // Wait until the channel's completion count passes the armed value.
  task wait_irq(int ch, int unsigned budget = 200000);
    int unsigned n = 0;
    while (mon.irq_cnt[ch] <= armed[ch] && n < budget) begin @(tap.mon_cb); n++; end
    if (n >= budget) `uvm_error("DMA_SEQ", $sformatf("ch %0d: no completion within %0d cycles", ch, budget))
  endtask
  // Disjoint 64 KB areas per channel and role so transfers never overlap.
  function logic [31:0] area(int ch, bit is_dst);
    return 32'h1000_0000 + 32'(ch) * 32'h0002_0000 + (is_dst ? 32'h0001_0000 : 32'h0);
  endfunction
endclass

// One transfer per channel, sequentially, with read-back of STATUS/IRQ.
class dma_single_seq extends dma_base_seq;
  `uvm_object_utils(dma_single_seq)
  int unsigned lens[$];
  bit          block = 1;
  bit          word_aligned_len = 1;
  int          near_page_end = -1;   // >= 0: start this many words before a 4 KB boundary
  function new(string name = "dma_single_seq");
    super.new(name);
  endfunction
  task body();
    foreach (lens[i]) begin
      int ch = i % N_CH;
      logic [31:0] len = lens[i];
      logic [31:0] off = 32'($urandom_range(0, 1023)) * BYTES;
      if (near_page_end >= 0) off = 32'h1000 - 32'(near_page_end + i % 3) * BYTES;
      if (word_aligned_len) len = (len / BYTES) * BYTES;
      program_ch(ch, area(ch, 0) + off, area(ch, 1) + off, len, block);
      wait_irq(ch);
      rd_(ch_reg(ch, R_STATUS));
      rd_(ch_reg(ch, R_STATUS));      // read-to-clear: second read shows cleared bits
      rd_(R_IRQ_STATUS);
    end
  endtask
endclass

// Several channels started back to back; completions in any order.
class dma_multi_seq extends dma_base_seq;
  `uvm_object_utils(dma_multi_seq)
  int unsigned rounds = 4;
  int unsigned max_len = 600;
  function new(string name = "dma_multi_seq");
    super.new(name);
  endfunction
  task body();
    repeat (rounds) begin
      bit [N_CH-1:0] used = '0;
      int unsigned k = $urandom_range(2, N_CH);
      for (int i = 0; i < k; i++) begin
        int ch = $urandom_range(0, N_CH - 1);
        if (used[ch]) continue;
        used[ch] = 1;
        program_ch(ch, area(ch, 0) + 32'($urandom_range(0, 255)) * BYTES,
                area(ch, 1) + 32'($urandom_range(0, 255)) * BYTES,
                (32'($urandom_range(1, max_len)) / BYTES) * BYTES + BYTES);
      end
      // Spawn the waits directly from this process so `wait fork` covers them.
      for (int c = 0; c < N_CH; c++) if (used[c]) begin
        automatic int cc = c;
        fork wait_irq(cc); join_none
      end
      wait fork;
      for (int c = 0; c < N_CH; c++) if (used[c]) rd_(ch_reg(c, R_STATUS));
      rd_(R_IRQ_STATUS);
    end
  endtask
endclass

// Register map: reset values, read-back, LENGTH saturation, reserved RAZ, IRQ mask.
class dma_reg_seq extends dma_base_seq;
  `uvm_object_utils(dma_reg_seq)
  function new(string name = "dma_reg_seq");
    super.new(name);
  endfunction
  task body();
    for (int c = 0; c < N_CH; c++) begin
      rd_(ch_reg(c, R_CTRL)); rd_(ch_reg(c, R_LEN)); rd_(ch_reg(c, R_SRC)); rd_(ch_reg(c, R_DST));
      rd_(ch_reg(c, R_STATUS));
    end
    rd_(R_IRQ_STATUS); rd_(R_IRQ_MASK);
    for (int c = 0; c < N_CH; c++) begin
      wr(ch_reg(c, R_SRC), $urandom); wr(ch_reg(c, R_DST), $urandom);
      wr(ch_reg(c, R_LEN), (c % 2) ? 32'hFFFF_FFFF : 32'(MAX_BLOCK_BYTES));   // saturation
      wr(ch_reg(c, R_CTRL), 32'h0000_000E);                                   // fields without ENABLE/START
      rd_(ch_reg(c, R_CTRL)); rd_(ch_reg(c, R_LEN)); rd_(ch_reg(c, R_SRC)); rd_(ch_reg(c, R_DST));
      wr(ch_reg(c, R_LEN), 32'd1048577); rd_(ch_reg(c, R_LEN));
      wr(ch_reg(c, R_CTRL), 32'h0);
      rd_(ch_reg(c, 12'h018)); rd_(ch_reg(c, 12'h0FC));                       // reserved: 0
    end
    wr(R_IRQ_MASK, 32'h0000_00A5); rd_(R_IRQ_MASK);
    wr(R_IRQ_MASK, 32'hFFFF_FFFF); rd_(R_IRQ_MASK);
    rd_(12'hF08); rd_(12'hFFC);
    if (N_CH < 15) rd_(12'hE00);                                                // beyond the channels
  endtask
endclass

class dma_base_test extends uvm_test;
  `uvm_component_utils(dma_base_test)
  dma_env env;
  dma_cfg cfg;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
  function void build_phase(uvm_phase phase);
    dma_fatal_exit_catcher fc = new();
    uvm_report_cb::add(null, fc);
    cfg = dma_cfg::type_id::create("cfg");
    if (!uvm_config_db#(virtual AXI4_if #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W)))::get(this, "", "axi_vif", cfg.axi_vif) ||
        !uvm_config_db#(virtual APB_if)::get(this, "", "apb_vif", cfg.apb_vif) ||
        !uvm_config_db#(virtual dma_sync_if)::get(this, "", "sync_vif", cfg.sync_vif) ||
        !uvm_config_db#(virtual dma_tap_if)::get(this, "", "tap", cfg.tap))
      `uvm_fatal("DMA_CFG", "missing virtual interface")
    uvm_config_db#(dma_cfg)::set(this, "*", "cfg", cfg);
    env = dma_env::type_id::create("env", this);
    uvm_top.set_timeout(50ms, 0);
  endfunction
  task run_phase(uvm_phase phase);
    int unsigned seed;
    if ($value$plusargs("verilator+seed+%d", seed)) `uvm_info("DMA_TEST", $sformatf("seed=%0d", seed), UVM_NONE)
    `uvm_info("DMA_TEST", $sformatf("config N_CH=%0d DATA_W=%0d", N_CH, DATA_W), UVM_NONE)
    phase.raise_objection(this);
    cfg.sync_vif.reset(3);
    body();
    repeat (20) @(cfg.tap.mon_cb);
    phase.drop_objection(this);
  endtask
  virtual task body();
  endtask
  function dma_base_seq seq(dma_base_seq s);
    s.tap = cfg.tap;
    s.mon = env.mon;
    return s;
  endfunction
  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int n = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (n != 0) $fatal(1, "TEST FAILED: %s (%0d errors)", get_type_name(), n);
    `uvm_info("DMA_TEST", $sformatf("TEST PASSED: %s", get_type_name()), UVM_NONE)
  endfunction
endclass

class dma_smoke_test extends dma_base_test;
  `uvm_component_utils(dma_smoke_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    s.lens = '{4 * BYTES, 16 * BYTES, 64};
    s.start(env.apb.sqr);
  endtask
endclass

class dma_reg_test extends dma_base_test;
  `uvm_component_utils(dma_reg_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_reg_seq s = dma_reg_seq::type_id::create("s");
    void'(seq(s));
    cfg.min_transfers = 0;
    s.start(env.apb.sqr);
  endtask
endclass

// Block lengths from one beat to the FIFO depth (64 beats); random offsets up
// to the end of a 4 KB page make bursts split at the boundary. Longer
// transfers lose data (DMA-BUG-005) and are covered by dma_large_test.
class dma_block_test extends dma_base_test;
  `uvm_component_utils(dma_block_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    s.lens = '{BYTES, 2 * BYTES, 15 * BYTES, 16 * BYTES, 17 * BYTES, 64, 128, 200, 252, 64 * BYTES,
              32 * BYTES, 48 * BYTES, 33 * BYTES, 63 * BYTES, 160, 240};
    s.start(env.apb.sqr);
    // Directed: transfers starting 3..5 words before a 4 KB boundary, so
    // reads and writes must split there (§17.2).
    begin
      dma_single_seq b = dma_single_seq::type_id::create("b");
      void'(seq(b));
      b.near_page_end = 3;
      b.lens = '{16 * BYTES, 32 * BYTES, 20 * BYTES, 48 * BYTES, 8 * BYTES, 40 * BYTES, 64 * BYTES, 24 * BYTES};
      b.start(env.apb.sqr);
    end
  endtask
endclass

// Packet mode: one data-bus word per start (§6.1).
class dma_packet_test extends dma_base_test;
  `uvm_component_utils(dma_packet_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    s.block = 0;
    s.lens = '{100, 0, 7, 4096, 1, 3, 12, 64};
    s.start(env.apb.sqr);
  endtask
endclass

class dma_multi_channel_test extends dma_base_test;
  `uvm_component_utils(dma_multi_channel_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_multi_seq s = dma_multi_seq::type_id::create("s");
    void'(seq(s));
    s.rounds = 6;
    s.start(env.apb.sqr);
  endtask
endclass

// External sync start (§5.3) and the SYNC_LATCH write-one start (XML).
class dma_sync_test extends dma_base_test;
  `uvm_component_utils(dma_sync_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_base_seq s = dma_base_seq::type_id::create("s");
    void'(seq(s));
    s.start(env.apb.sqr);
    for (int c = 0; c < N_CH; c++) begin
      dma_sync_body b = dma_sync_body::type_id::create("b");
      void'(seq(b));
      b.ch = c; b.drv = env.sync;
      b.start(env.apb.sqr);
    end
  endtask
endclass

class dma_sync_body extends dma_base_seq;
  `uvm_object_utils(dma_sync_body)
  int ch;
  dma_sync_driver drv;
  function new(string name = "dma_sync_body");
    super.new(name);
  endfunction
  task body();
    // Sync disabled: an external pulse must not start the channel.
    program_ch(ch, area(ch, 0), area(ch, 1), 8 * BYTES, 1, 1, 0, 0);
    drv.pulse(ch);
    repeat (30) @(tap.mon_cb);
    // Sync enabled: the pulse starts it.
    program_ch(ch, area(ch, 0), area(ch, 1), 8 * BYTES, 1, 1, 1, 0);
    arm(ch);
    drv.pulse(ch);
    wait_irq(ch);
    // SYNC_LATCH bit 0 write-one also starts it.
    arm(ch);
    wr(ch_reg(ch, R_SYNC), 32'h1);
    wait_irq(ch);
    rd_(ch_reg(ch, R_STATUS));
  endtask
endclass

// AXI error responses on reads and on writes (§8.3; addendum §24).
class dma_error_test extends dma_base_test;
  `uvm_component_utils(dma_error_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    // Channels 1 and 2 read from bad areas, 3 and 4 write to bad areas.
    env.mem.add_region(s.area(1, 0), s.area(1, 0) + 32'h1_0000, 2'b10, 2'b00);
    env.mem.add_region(s.area(2, 0), s.area(2, 0) + 32'h1_0000, 2'b11, 2'b00);
    env.mem.add_region(s.area(3, 1), s.area(3, 1) + 32'h1_0000, 2'b00, 2'b10);
    env.mem.add_region(s.area(4, 1), s.area(4, 1) + 32'h1_0000, 2'b00, 2'b11);
    s.lens = '{64, 64, 200, 64, 200, 64, 128, 64};
    s.start(env.apb.sqr);
  endtask
endclass

// Back-pressure stress: slow READY, R gaps, late B.
class dma_stress_test extends dma_base_test;
  `uvm_component_utils(dma_stress_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_multi_seq s = dma_multi_seq::type_id::create("s");
    void'(seq(s));
    env.mem.ready_pct = 40; env.mem.r_gap_pct = 50; env.mem.b_delay_max = 12;
    s.rounds = 5; s.max_len = 64 * BYTES - BYTES;      // within the FIFO (DMA-BUG-005)
    s.start(env.apb.sqr);
  endtask
endclass

class dma_random_test extends dma_base_test;
  `uvm_component_utils(dma_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    repeat (4) begin
      dma_multi_seq s = dma_multi_seq::type_id::create("s");
      void'(seq(s));
      env.mem.ready_pct = $urandom_range(30, 100); env.mem.r_gap_pct = $urandom_range(0, 50);
      env.mem.b_delay_max = $urandom_range(0, 10);
      s.rounds = 2; s.max_len = $urandom_range(16, 64 * BYTES - BYTES);   // DMA-BUG-005
      s.start(env.apb.sqr);
    end
  endtask
endclass

// Known-defect reproductions.
class dma_zero_len_test extends dma_base_test;   // DMA-BUG-003
  `uvm_component_utils(dma_zero_len_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    s.lens = '{0, 64};
    s.start(env.apb.sqr);
  endtask
endclass

class dma_partial_tail_test extends dma_base_test;   // DMA-BUG-002
  `uvm_component_utils(dma_partial_tail_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    s.word_aligned_len = 0;
    s.lens = '{6, 13, 66};
    s.start(env.apb.sqr);
  endtask
endclass

// DMA-BUG-004: MAS §5.3/§10 specify a synchronous active-low reset. A reset
// pulse that never overlaps a rising edge must leave the registers alone.
typedef class dma_glitch_check_seq;
class dma_reset_glitch_test extends dma_base_test;
  `uvm_component_utils(dma_reset_glitch_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_reg_seq s = dma_reg_seq::type_id::create("s");
    dma_glitch_check_seq g = dma_glitch_check_seq::type_id::create("g");
    void'(seq(s)); void'(seq(g));
    cfg.min_transfers = 0;
    g.sync = cfg.sync_vif;
    g.start(env.apb.sqr);
  endtask
endclass

class dma_glitch_check_seq extends dma_base_seq;
  `uvm_object_utils(dma_glitch_check_seq)
  virtual dma_sync_if sync;
  function new(string name = "dma_glitch_check_seq");
    super.new(name);
  endfunction
  task body();
    wr(ch_reg(0, R_SRC), 32'h1234_5678);
    wr(R_IRQ_MASK, 32'h0000_00FF);
    sync.glitch();
    rd_(ch_reg(0, R_SRC));   // a synchronous reset keeps 12345678
    rd_(R_IRQ_MASK);
  endtask
endclass

// DMA-BUG-005: transfers longer than the 64-beat data FIFO lose read beats
// under write back-pressure; the channel still reports DONE.
class dma_large_test extends dma_base_test;
  `uvm_component_utils(dma_large_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    s.lens = '{1000, 4096, 5000, 8192 + 64};
    s.start(env.apb.sqr);
  endtask
endclass
