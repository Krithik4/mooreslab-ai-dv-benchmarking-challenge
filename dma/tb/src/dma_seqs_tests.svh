// Sequences (APB register programming) and tests.

typedef class dma_env;

class dma_base_seq extends uvm_sequence #(dma_apb_item);
  `uvm_object_utils(dma_base_seq)
  virtual dma_tap_if tap;
  dma_monitor     mon;
  dma_sync_driver sdrv;
  int unsigned    armed[N_CH];      // completion count when the channel was started
  bit             use_irq[N_CH];    // completion awaited through ch_irq (else polled)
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
  task cycles(int unsigned n);
    repeat (n) @(tap.mon_cb);
  endtask
  // §11.4 programming sequence: SRC, DST, LEN, then CTRL (enable, mode,
  // interrupt, sync) with START.
  task program_ch(int ch, logic [31:0] src, logic [31:0] dst, logic [31:0] len,
                  bit block = 1, bit irq = 1, bit sync_en = 0, bit go = 1);
    wr(ch_reg(ch, R_SRC), src);
    wr(ch_reg(ch, R_DST), dst);
    wr(ch_reg(ch, R_LEN), len);
    use_irq[ch] = irq;
    if (go) arm(ch);
    wr(ch_reg(ch, R_CTRL), (32'(go) << C_START) | (32'(sync_en) << C_SYNC_EN) |
                           (32'(block) << C_MODE_BLOCK) | (32'(irq) << C_IRQ_EN) | 32'h1);
  endtask
  // Start an already-programmed channel through SYNC_LATCH bit 0 (XML).
  task start_sync_reg(int ch);
    arm(ch);
    wr(ch_reg(ch, R_SYNC), 32'h1);
  endtask
  function void arm(int ch);
    armed[ch] = mon.irq_cnt[ch];
  endfunction
  // Wait for the channel's completion: through ch_irq when it was started
  // with IRQ_ENABLE, otherwise by polling CHANNEL_STATUS (or IRQ_STATUS).
  task wait_done(int ch, bit via_irq_status = 0, int unsigned budget = 200000);
    if (use_irq[ch]) wait_irq(ch, budget);
    else poll_done(ch, via_irq_status, budget);
  endtask
  task wait_irq(int ch, int unsigned budget = 200000);
    int unsigned n = 0;
    while (mon.irq_cnt[ch] <= armed[ch] && n < budget) begin @(tap.mon_cb); n++; end
    if (n >= budget) `uvm_error("DMA_SEQ", $sformatf("ch %0d: no completion within %0d cycles", ch, budget))
  endtask
  task poll_done(int ch, bit via_irq_status, int unsigned budget);
    longint unsigned t0 = mon.cycle;
    forever begin
      logic [31:0] d;
      if (via_irq_status) begin rd(R_IRQ_STATUS, d); if (d[ch]) break; end
      else begin rd(ch_reg(ch, R_STATUS), d); if (d[2:1] != 2'b00) break; end
      if (mon.cycle - t0 > budget) begin
        `uvm_error("DMA_SEQ", $sformatf("ch %0d: STATUS never showed completion within %0d cycles", ch, budget))
        break;
      end
      cycles($urandom_range(0, 8));
    end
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
  bit          irq = 1;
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
      program_ch(ch, area(ch, 0) + off, area(ch, 1) + off, len, block, irq);
      wait_done(ch);
      rd_(ch_reg(ch, R_STATUS));
      rd_(ch_reg(ch, R_STATUS));      // read-to-clear: second read shows cleared bits
      rd_(R_IRQ_STATUS);
    end
  endtask
endclass

// Several channels started per round; completions in any order. Even rounds
// start them back to back through CTRL.START; odd rounds (sync_rounds) arm
// SYNC_ENABLE on each and start them all in one cycle with a ch_sync_i pulse,
// so they contend for the arbiter (DMA-REQ-004). Per channel: IRQ_ENABLE with
// irq_pct, else completion by polling.
class dma_multi_seq extends dma_base_seq;
  `uvm_object_utils(dma_multi_seq)
  int unsigned rounds = 4;
  int unsigned max_len = 600;
  int unsigned irq_pct = 100;
  bit          any_len = 0;          // lengths not a multiple of the bus width
  bit          sync_rounds = 1;      // odd rounds start every channel in one cycle
  function new(string name = "dma_multi_seq");
    super.new(name);
  endfunction
  task body();
    for (int r = 0; r < rounds; r++) begin
      bit [N_CH-1:0] used = '0;
      bit ext = sync_rounds && (r % 2 == 1);
      int unsigned k = $urandom_range(2, N_CH);
      for (int i = 0; i < k; i++) begin
        int ch = $urandom_range(0, N_CH - 1);
        logic [31:0] len = 32'($urandom_range(1, max_len));
        if (!any_len) len = (len / BYTES) * BYTES + BYTES;
        if (used[ch]) continue;
        used[ch] = 1;
        program_ch(ch, area(ch, 0) + 32'($urandom_range(0, 255)) * BYTES,
                   area(ch, 1) + 32'($urandom_range(0, 255)) * BYTES, len, 1, dma_chance(irq_pct), ext, !ext);
      end
      if (ext) begin
        for (int c = 0; c < N_CH; c++) if (used[c]) arm(c);
        sdrv.pulse_mask(used);
      end
      // Spawn the waits directly from this process so `wait fork` covers them.
      for (int c = 0; c < N_CH; c++) if (used[c]) begin
        automatic int cc = c;
        fork wait_done(cc); join_none
      end
      wait fork;
      for (int c = 0; c < N_CH; c++) if (used[c]) rd_(ch_reg(c, R_STATUS));
      rd_(R_IRQ_STATUS);
      if (ext) for (int c = 0; c < N_CH; c++) if (used[c]) wr(ch_reg(c, R_CTRL), 32'h0);   // sync off again
    end
  endtask
endclass

// Register map: reset values, read-back, LENGTH saturation, reserved RAZ, IRQ
// mask, and illegal accesses: writes to read-only and reserved locations and
// beyond the channel windows, reserved CTRL bits, START with ENABLE=0. Each
// must leave every register unchanged (checked by read-back) and start no
// transfer (any AXI activity would have no granted transfer to belong to).
class dma_reg_seq extends dma_base_seq;
  `uvm_object_utils(dma_reg_seq)
  function new(string name = "dma_reg_seq");
    super.new(name);
  endfunction
  task read_all(int c);
    rd_(ch_reg(c, R_CTRL)); rd_(ch_reg(c, R_LEN)); rd_(ch_reg(c, R_SRC)); rd_(ch_reg(c, R_DST));
    rd_(ch_reg(c, R_STATUS)); rd_(ch_reg(c, R_SYNC));
  endtask
  task body();
    for (int c = 0; c < N_CH; c++) read_all(c);
    rd_(R_IRQ_STATUS); rd_(R_IRQ_MASK);
    for (int c = 0; c < N_CH; c++) begin
      wr(ch_reg(c, R_SRC), $urandom); wr(ch_reg(c, R_DST), $urandom);
      wr(ch_reg(c, R_LEN), (c % 2) ? 32'hFFFF_FFFF : 32'(MAX_BLOCK_BYTES));   // saturation
      wr(ch_reg(c, R_CTRL), 32'h0000_000E);                                   // fields without ENABLE/START
      read_all(c);
      wr(ch_reg(c, R_LEN), 32'd1048577); rd_(ch_reg(c, R_LEN));
      wr(ch_reg(c, R_LEN), 32'd1048575); rd_(ch_reg(c, R_LEN));
      wr(ch_reg(c, R_CTRL), 32'h0);
      rd_(ch_reg(c, 12'h018)); rd_(ch_reg(c, 12'h0FC));                       // reserved: 0
    end
    wr(R_IRQ_MASK, 32'h0000_00A5); rd_(R_IRQ_MASK);
    wr(R_IRQ_MASK, 32'hFFFF_FFFF); rd_(R_IRQ_MASK);
    rd_(12'hF08); rd_(12'hFFC);
    if (N_CH < 15) rd_(12'hE00);                                                // beyond the channels
    // --- illegal accesses
    for (int c = 0; c < N_CH; c++) begin
      wr(ch_reg(c, R_STATUS), 32'hFFFF_FFFF);        // read-only
      wr(ch_reg(c, R_SYNC), 32'hFFFF_FFFE);          // bit 0 clear: no start; other bits reserved
      wr(ch_reg(c, 12'h018), 32'hFFFF_FFFF);         // reserved offsets
      wr(ch_reg(c, 12'h0FC), 32'hFFFF_FFFF);
      wr(ch_reg(c, R_CTRL), 32'hFFFF_FFEE);          // reserved bits set, ENABLE=0, START=0
      read_all(c);
      // START with ENABLE=0, through CTRL and through SYNC_LATCH.
      wr(ch_reg(c, R_SRC), area(c, 0)); wr(ch_reg(c, R_DST), area(c, 1)); wr(ch_reg(c, R_LEN), 32'd64);
      wr(ch_reg(c, R_CTRL), 32'h0000_0016);          // START + IRQ_EN + MODE_BLOCK, ENABLE=0
      wr(ch_reg(c, R_SYNC), 32'h1);
      cycles(20);
      read_all(c);
      wr(ch_reg(c, R_CTRL), 32'h0);
    end
    wr(R_IRQ_STATUS, 32'hFFFF_FFFF);                 // read-only
    wr(12'hF08, 32'hFFFF_FFFF);                      // global reserved
    for (int w = N_CH; w < 15; w++) wr(12'(w * 32'h100), 32'h0000_001F);   // beyond the channels
    cycles(30);
    for (int c = 0; c < N_CH; c++) read_all(c);
    rd_(R_IRQ_STATUS); rd_(R_IRQ_MASK); rd_(12'hF08);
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
    s.sdrv = env.sync;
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
    cfg.min_transfers = 3;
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
    cfg.min_transfers = 24;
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

// Packet mode: one data-bus word per start whatever LENGTH_BYTES holds (§6.1).
class dma_packet_test extends dma_base_test;
  `uvm_component_utils(dma_packet_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    cfg.min_transfers = 8;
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
    cfg.min_transfers = 6;
    s.rounds = 6;
    s.start(env.apb.sqr);
  endtask
endclass

// External sync start (§5.3) and the SYNC_LATCH write-one start (XML).
class dma_sync_body extends dma_base_seq;
  `uvm_object_utils(dma_sync_body)
  int ch;
  function new(string name = "dma_sync_body");
    super.new(name);
  endfunction
  task body();
    // Sync disabled: an external pulse must not start the channel.
    program_ch(ch, area(ch, 0), area(ch, 1), 8 * BYTES, 1, 1, 0, 0);
    sdrv.pulse(ch);
    cycles(30);
    rd_(ch_reg(ch, R_SYNC));
    // Sync enabled: the pulse starts it.
    program_ch(ch, area(ch, 0), area(ch, 1), 8 * BYTES, 1, 1, 1, 0);
    arm(ch);
    sdrv.pulse(ch);
    wait_done(ch);
    rd_(ch_reg(ch, R_SYNC));
    // SYNC_LATCH bit 0 write-one also starts it.
    start_sync_reg(ch);
    wait_done(ch);
    rd_(ch_reg(ch, R_STATUS));
    rd_(ch_reg(ch, R_SYNC));
  endtask
endclass

class dma_sync_test extends dma_base_test;
  `uvm_component_utils(dma_sync_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    cfg.min_transfers = 2 * N_CH;
    for (int c = 0; c < N_CH; c++) begin
      dma_sync_body b = dma_sync_body::type_id::create("b");
      void'(seq(b));
      b.ch = c;
      b.start(env.apb.sqr);
    end
  endtask
endclass

// AXI error responses (§8.3; addendum §24): on the first burst and on a later
// burst, on reads and on writes, SLVERR and DECERR. After each error the same
// channel is restarted on a good area and must complete with DONE.
class dma_error_seq extends dma_base_seq;
  `uvm_object_utils(dma_error_seq)
  dma_axi_mem mem;
  function new(string name = "dma_error_seq");
    super.new(name);
  endfunction
  task body();
    for (int i = 0; i < 16; i++) begin
      int ch = i % N_CH;
      bit on_read = (i % 2) == 0;
      logic [1:0] resp = (i % 4 < 2) ? 2'b10 : 2'b11;
      int unsigned len_w = $urandom_range(20, 60);                 // words
      int unsigned err_w = (i % 8 < 4) ? 0 : $urandom_range(17, len_w - 1);   // first or later burst
      logic [31:0] src = area(ch, 0) + 32'($urandom_range(0, 63)) * BYTES;
      logic [31:0] dst = area(ch, 1) + 32'($urandom_range(0, 63)) * BYTES;
      logic [31:0] bad = (on_read ? src : dst) + 32'(err_w * BYTES);
      mem.clear_regions();
      if (on_read) mem.add_region(bad, bad + 32'(BYTES), resp, 2'b00);
      else         mem.add_region(bad, bad + 32'(BYTES), 2'b00, resp);
      program_ch(ch, src, dst, 32'(len_w * BYTES), 1, dma_chance(70));
      wait_done(ch, dma_chance(50));
      rd_(ch_reg(ch, R_STATUS));
      // Recovery: the same channel, a good area, must complete with DONE.
      mem.clear_regions();
      program_ch(ch, src + 32'h8000, dst + 32'h8000, 32'(len_w * BYTES), 1, 1);
      wait_done(ch);
      rd_(ch_reg(ch, R_STATUS));
      rd_(R_IRQ_STATUS);
    end
    // DONE and ERROR are each read-to-clear and nothing else clears them
    // (XML CHANNEL_STATUS; D6). A good transfer, then a failing one on the
    // same channel, both waited for by interrupt (no STATUS read between),
    // must leave both bits set for the next STATUS read.
    for (int ch = 1; ch < N_CH; ch += 5) begin
      logic [31:0] src = area(ch, 0), dst = area(ch, 1);
      mem.clear_regions();
      program_ch(ch, src, dst, 32'(8 * BYTES), 1, 1);
      wait_done(ch);
      mem.add_region(src + 32'h4000, src + 32'h4000 + 32'(BYTES), 2'b10, 2'b00);
      program_ch(ch, src + 32'h4000, dst + 32'h4000, 32'(8 * BYTES), 1, 1);
      wait_done(ch);
      rd_(ch_reg(ch, R_STATUS));                       // DONE and ERROR both set
      mem.clear_regions();
    end
    // A one-word transfer whose only read beat fails: an error with a single
    // burst outstanding in each direction (cg_xfer x_res_outst error x one).
    for (int ch = 2; ch < N_CH; ch += 3) begin
      logic [31:0] src = area(ch, 0) + 32'h5000;
      mem.clear_regions();
      mem.add_region(src, src + 32'(BYTES), 2'b10, 2'b00);
      program_ch(ch, src, area(ch, 1) + 32'h5000, 32'(BYTES), 1, 1);
      wait_done(ch);
      rd_(ch_reg(ch, R_STATUS));
    end
    mem.clear_regions();
    // An error completion revealed only by the next descriptor (as in
    // dma_irq_seq part 2): A fails with IRQ_ENABLE=0 and its mask bit clear,
    // B starts right after it.
    wr(R_IRQ_MASK, 32'h0);
    for (int a = 0; a < N_CH; a += 3) begin
      int b = (a + 1) % N_CH;
      logic [31:0] src = area(a, 0) + 32'h6000;
      mem.clear_regions();
      mem.add_region(src, src + 32'(BYTES), 2'b11, 2'b00);
      program_ch(a, src, area(a, 1) + 32'h6000, 32'(8 * BYTES), 1, 0);
      program_ch(b, area(b, 0) + 32'h6800, area(b, 1) + 32'h6800, 32'(8 * BYTES), 1, 1);
      wait_done(b);
      rd_(ch_reg(a, R_STATUS));                        // ERROR of A is already set
      rd_(R_IRQ_STATUS);
    end
    mem.clear_regions();
  endtask
endclass

class dma_error_test extends dma_base_test;
  `uvm_component_utils(dma_error_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_error_seq s = dma_error_seq::type_id::create("s");
    void'(seq(s));
    s.mem = env.mem;
    cfg.min_transfers = 44;   // every transfer the stimulus starts (testplan row): 16 + 16 + 4 + 2 + 6
    s.start(env.apb.sqr);
  endtask
endclass

// Interrupt paths (§8.1, §11.2, §11.3): per channel IRQ_ENABLE on or off and
// IRQ_ENABLE_MASK bit on or off. Completions are awaited through ch_irq, or
// by polling STATUS / IRQ_STATUS, or are revealed by the next descriptor. The
// scoreboard checks ch_irq against IRQ_ENABLE and dma_irq against the mask.
class dma_irq_seq extends dma_base_seq;
  `uvm_object_utils(dma_irq_seq)
  int unsigned rounds = 6;
  function new(string name = "dma_irq_seq");
    super.new(name);
  endfunction
  task body();
    // 1. Every IRQ_ENABLE x mask combination on single transfers, polled
    //    through STATUS or IRQ_STATUS when IRQ_ENABLE=0.
    for (int i = 0; i < 4 * N_CH; i++) begin
      int ch = i % N_CH;
      bit irq = (i / N_CH) % 2, msk = (i / (2 * N_CH)) % 2;
      wr(R_IRQ_MASK, 32'(msk) << ch);
      program_ch(ch, area(ch, 0) + 32'(i * 64), area(ch, 1) + 32'(i * 64), 32'($urandom_range(1, 32) * BYTES), 1, irq);
      wait_done(ch, dma_chance(50));
      rd_(ch_reg(ch, R_STATUS));
      rd_(R_IRQ_STATUS);
    end
    // 2. Completion revealed only by the next descriptor: A has IRQ_ENABLE=0
    //    and is masked out; B starts right after it.
    for (int i = 0; i < N_CH; i++) begin
      int a = i, b = (i + 3) % N_CH;
      wr(R_IRQ_MASK, 32'h0);
      program_ch(a, area(a, 0) + 32'h400, area(a, 1) + 32'h400, 32'(8 * BYTES), 1, 0);
      program_ch(b, area(b, 0) + 32'h800, area(b, 1) + 32'h800, 32'(8 * BYTES), 1, 1);
      wait_done(b);
      rd_(ch_reg(a, R_STATUS));     // DONE of A is already set
      rd_(R_IRQ_STATUS);
    end
    // 3. Random masks and IRQ_ENABLE across concurrent channels.
    repeat (rounds) begin
      bit [N_CH-1:0] used = '0;
      logic [N_CH-1:0] m = N_CH'($urandom);
      wr(R_IRQ_MASK, 32'(m));
      for (int c = 0; c < N_CH; c++) if (dma_chance(60)) begin
        used[c] = 1;
        program_ch(c, area(c, 0) + 32'h1000, area(c, 1) + 32'h1000, 32'($urandom_range(1, 48) * BYTES), 1, dma_chance(50));
      end
      for (int c = 0; c < N_CH; c++) if (used[c]) begin
        automatic int cc = c;
        fork wait_done(cc); join_none
      end
      wait fork;
      rd_(R_IRQ_STATUS);
    end
    wr(R_IRQ_MASK, 32'h0);
  endtask
endclass

// Two completions in one cycle (cg_irq coincident_two_channels; D10, §8.1):
// channel A (IRQ_ENABLE=0, masked in) runs a 4-beat transfer, so its
// completion shows only on dma_irq. Channel B (IRQ_ENABLE=1, masked out,
// SYNC_ENABLE) is programmed with LENGTH_BYTES=0; a zero-length start is
// reported as a configuration error when it is accepted (§6.1), which the
// descriptor queue does while the engine is still busy with A. B's ch_sync_i
// pulse is swept over offsets from A's last W beat, so in some rounds B's
// ch_irq and A's dma_irq fall in the same cycle. The scoreboard checks both
// completions as usual. (The RTL then also completes B's zero-length
// descriptor: DMA-BUG-003, counted under its waiver.)
class dma_irq_coincide_seq extends dma_base_seq;
  `uvm_object_utils(dma_irq_coincide_seq)
  int unsigned rounds = 24;
  int unsigned hits;
  dma_axi_mem  mem;                 // responder, for fixed timing during this phase
  function new(string name = "dma_irq_coincide_seq");
    super.new(name);
  endfunction
  task body();
    int a = 1, b = 2;
    int unsigned s_ready = mem.ready_pct, s_gap = mem.r_gap_pct, s_bd = mem.b_delay_max;
    hits = 0;
    // Fixed responder timing for this phase, so A's completion lands a known
    // number of cycles after its last W beat and the offset sweep covers it.
    mem.ready_pct = 100; mem.r_gap_pct = 0; mem.b_delay_max = 0;
    wr(R_IRQ_MASK, 32'(1) << a);
    for (int r = 0; r < rounds; r++) begin
      int unsigned n = 0;
      bit stop = 0;
      longint t_dma = -1;
      int t_ch[$];
      // Read-to-clear (XML): drop DONE/ERROR left by earlier phases, so the
      // STATUS poll for A waits for this round's completion.
      rd_(ch_reg(a, R_STATUS)); rd_(ch_reg(b, R_STATUS)); rd_(R_IRQ_STATUS);
      program_ch(b, area(b, 0) + 32'h6000, area(b, 1) + 32'h6000, 32'h0, 1, 1, 1, 0);
      program_ch(a, area(a, 0) + 32'h6000, area(a, 1) + 32'h6000, 32'(4 * BYTES), 1, 0);
      fork
        // Watch for the coincident cycle until this round is over.
        begin
          while (!stop) begin
            @(tap.mon_cb);
            if (tap.mon_cb.dma_irq && tap.mon_cb.ch_irq[b] && !tap.mon_cb.ch_irq[a]) hits++;
            if (tap.mon_cb.dma_irq && t_dma < 0) t_dma = mon.cycle;
            if (tap.mon_cb.ch_irq[b]) t_ch.push_back(int'(mon.cycle));
          end
        end
        begin
          while (!(tap.mon_cb.wvalid && tap.mon_cb.wready && tap.mon_cb.wlast) && n < 2000) begin
            @(tap.mon_cb); n++;
          end
          cycles(4 + r % 12);
          arm(b);
          sdrv.pulse_mask(N_CH'(1) << b);
          wait_done(a);
          wait_done(b);
          cycles(40);                           // let B's extra (DMA-BUG-003) pulse drain
          wr(ch_reg(b, R_CTRL), 32'h0);
          stop = 1;
        end
      join
      `uvm_info("DMA_COINCIDE", $sformatf("round %0d offset %0d: dma_irq at cycle %0d, ch_irq[%0d] at %p", r, 4 + r % 12, t_dma, b, t_ch), UVM_MEDIUM)
    end
    mem.ready_pct = s_ready; mem.r_gap_pct = s_gap; mem.b_delay_max = s_bd;
    `uvm_info("DMA_COINCIDE", $sformatf("coincident dma_irq (ch %0d) + ch_irq (ch %0d) cycles=%0d over %0d rounds",
              a, b, hits, rounds), UVM_NONE)
    if (hits == 0)
      `uvm_error("DMA_SB_NOCHECK", "two completions never fell in the same cycle (offset sweep missed)")
  endtask
endclass

class dma_irq_test extends dma_base_test;
  `uvm_component_utils(dma_irq_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_irq_seq s = dma_irq_seq::type_id::create("s");
    dma_irq_coincide_seq c = dma_irq_coincide_seq::type_id::create("c");
    void'(seq(s));
    void'(seq(c));
    c.mem = env.mem;
    cfg.min_transfers = 4 * N_CH + 2 * N_CH + 2 * c.rounds;
    s.start(env.apb.sqr);
    c.start(env.apb.sqr);
  endtask
endclass

// Arbitration (§6.3, §12.2, §14): a reference channel runs alone (so the last
// grant is known), then several channels start in the same cycle through
// ch_sync_i. The scoreboard checks that they are served in round-robin order
// after the last granted channel. Fails on the RTL: DMA-BUG-006.
class dma_arb_seq extends dma_base_seq;
  `uvm_object_utils(dma_arb_seq)
  int unsigned rounds = 12;
  function new(string name = "dma_arb_seq");
    super.new(name);
  endfunction
  task body();
    for (int r = 0; r < rounds; r++) begin
      int p = $urandom_range(0, N_CH - 1);
      logic [N_CH-1:0] m;
      program_ch(p, area(p, 0), area(p, 1), 32'(4 * BYTES), 1, 1);
      wait_done(p);
      m = (r == 0) ? '1 : N_CH'($urandom);
      if ($countones(m) < 2) m = m | N_CH'(32'h81 << (r % 4));
      for (int c = 0; c < N_CH; c++) if (m[c])
        program_ch(c, area(c, 0) + 32'h2000, area(c, 1) + 32'h2000, 32'($urandom_range(2, 24) * BYTES), 1, 1, 1, 0);
      for (int c = 0; c < N_CH; c++) if (m[c]) arm(c);
      sdrv.pulse_mask(m);
      // SYNC_LATCH of a channel still waiting for its grant.
      rd_(ch_reg((p + N_CH - 1) % N_CH, R_SYNC));
      for (int c = 0; c < N_CH; c++) if (m[c]) begin
        automatic int cc = c;
        fork wait_done(cc); join_none
      end
      wait fork;
      for (int c = 0; c < N_CH; c++) if (m[c]) wr(ch_reg(c, R_CTRL), 32'h0);   // sync off again
    end
  endtask
endclass

// Long-run fairness (DMA-REQ-004; MAS §6.3, §12.2, §14): every channel
// re-requests through ch_sync_i as soon as its previous transfer completes,
// for `rounds` transfers each, so all channels contend for the whole run.
// For each request the sequence counts the completions of other channels
// between the request (sync pulse) and the channel's own completion. Round
// robin with rotation on accept bounds this by N_CH - 1 (the transfer in
// progress plus the channels after it in rotation order). Over 2 x (N_CH - 1)
// is starvation, an error in every case. Between the two bounds the order is
// not round robin: an error, or a counted warning under +waive_DMA_BUG_006
// (rotate-by-one pointer, docs/bugs.md).
class dma_fair_seq extends dma_base_seq;
  `uvm_object_utils(dma_fair_seq)
  int unsigned rounds = 12;
  int unsigned max_others, n_requests, n_over_rr;
  function new(string name = "dma_fair_seq");
    super.new(name);
  endfunction
  function int unsigned others_done(int ch);
    int unsigned s = 0;
    for (int o = 0; o < N_CH; o++) if (o != ch) s += mon.irq_cnt[o];
    return s;
  endfunction
  task one_channel(int c);
    for (int r = 0; r < rounds; r++) begin
      int unsigned n_at_req, waited;
      program_ch(c, area(c, 0) + 32'h4000 + 32'(r) * 32'h100, area(c, 1) + 32'h4000 + 32'(r) * 32'h100,
                 32'($urandom_range(4, 8) * BYTES), 1, 1, 1, 0);
      n_at_req = others_done(c);
      arm(c);
      sdrv.pulse_mask(N_CH'(1) << c);
      wait_done(c);
      waited = others_done(c) - n_at_req;
      n_requests++;
      if (waited > max_others) max_others = waited;
      if (waited > 2 * (N_CH - 1))
        `uvm_error("DMA_SB_MISMATCH", $sformatf("ch %0d starved: %0d other transfers completed between its request and its completion (bound %0d)",
                   c, waited, 2 * (N_CH - 1)))
      else if (waited > N_CH - 1) begin
        n_over_rr++;
        if (dma_waived(6))
          `uvm_warning("DMA_WAIVED_BUG_006", $sformatf("ch %0d: %0d other transfers completed first (round robin allows %0d)", c, waited, N_CH - 1))
        else
          `uvm_error("DMA_SB_MISMATCH", $sformatf("ch %0d: %0d other transfers completed first; round robin allows %0d (DMA-BUG-006)", c, waited, N_CH - 1))
      end
    end
    wr(ch_reg(c, R_CTRL), 32'h0);   // sync off again
  endtask
  task body();
    max_others = 0; n_requests = 0; n_over_rr = 0;
    for (int c = 0; c < N_CH; c++) begin
      automatic int cc = c;
      fork one_channel(cc); join_none
    end
    wait fork;
    `uvm_info("DMA_FAIR", $sformatf("requests=%0d max_others=%0d (round-robin bound %0d, starvation bound %0d) over_rr=%0d",
              n_requests, max_others, N_CH - 1, 2 * (N_CH - 1), n_over_rr), UVM_NONE)
    if (n_requests != rounds * N_CH)
      `uvm_error("DMA_SB_NOCHECK", $sformatf("only %0d of %0d requests completed", n_requests, rounds * N_CH))
  endtask
endclass

class dma_fairness_test extends dma_base_test;
  `uvm_component_utils(dma_fairness_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_fair_seq s = dma_fair_seq::type_id::create("s");
    void'(seq(s));
    cfg.min_transfers = s.rounds * N_CH;
    s.start(env.apb.sqr);
  endtask
endclass

class dma_arb_test extends dma_base_test;
  `uvm_component_utils(dma_arb_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_arb_seq s = dma_arb_seq::type_id::create("s");
    void'(seq(s));
    cfg.min_transfers = 12 * 3;
    s.start(env.apb.sqr);
  endtask
endclass

// Reset during activity (§10): channels are started, then reset arrives
// while descriptors are queued, reading or writing (or while the APB is busy
// with reads). Afterwards every register must be back at its reset value and
// new transfers on every channel must complete correctly.
class dma_reset_start_seq extends dma_base_seq;
  `uvm_object_utils(dma_reset_start_seq)
  bit [N_CH-1:0] used;
  bit one_ch;                           // start a single channel (reset while it is still queued)
  function new(string name = "dma_reset_start_seq");
    super.new(name);
  endfunction
  task body();
    used = '0;
    wr(R_IRQ_MASK, $urandom);
    if (one_ch) begin
      int c = $urandom_range(0, N_CH - 1);
      used[c] = 1;
      program_ch(c, area(c, 0) + 32'h3000, area(c, 1) + 32'h3000, 32'($urandom_range(8, 64) * BYTES), 1, dma_chance(50));
      return;
    end
    for (int c = 0; c < N_CH; c++) if (dma_chance(70)) begin
      used[c] = 1;
      program_ch(c, area(c, 0) + 32'h3000, area(c, 1) + 32'h3000, 32'($urandom_range(8, 64) * BYTES), 1, dma_chance(50));
    end
  endtask
endclass

class dma_reset_reads_seq extends dma_base_seq;
  `uvm_object_utils(dma_reset_reads_seq)
  int unsigned n = 40;
  function new(string name = "dma_reset_reads_seq");
    super.new(name);
  endfunction
  task body();
    repeat (n) rd_(ch_reg($urandom_range(0, N_CH - 1), 12'(4 * $urandom_range(0, 5))));
  endtask
endclass

class dma_reset_test extends dma_base_test;
  `uvm_component_utils(dma_reset_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    cfg.min_transfers = N_CH;
    for (int r = 0; r < 10; r++) begin
      int unsigned dly;
      case (r % 4)
        0: dly = $urandom_range(0, 3);       // descriptors still queued
        1: dly = $urandom_range(5, 40);
        2: dly = $urandom_range(40, 400);
        default: dly = 0;
      endcase
      if (r % 4 == 3) begin
        // Reset while the APB requester is in the middle of reads.
        dma_reset_reads_seq rs = dma_reset_reads_seq::type_id::create("rs");
        void'(seq(rs));
        fork
          rs.start(env.apb.sqr);
          begin repeat ($urandom_range(5, 60)) @(cfg.tap.mon_cb); cfg.sync_vif.reset($urandom_range(1, 4)); end
        join
      end else begin
        dma_reset_start_seq ss = dma_reset_start_seq::type_id::create("ss");
        void'(seq(ss));
        ss.one_ch = (r == 0 || r == 4);   // reset 0-3 cycles after a single start
        ss.start(env.apb.sqr);
        repeat (dly) @(cfg.tap.mon_cb);
        cfg.sync_vif.reset($urandom_range(1, 4));
      end
      // Registers are back at their reset values.
      begin
        dma_reg_seq chk = dma_reg_seq::type_id::create("chk");
        void'(seq(chk));
        chk.start(env.apb.sqr);
      end
    end
    // Recovery: every channel completes a transfer.
    begin
      dma_single_seq s = dma_single_seq::type_id::create("s");
      void'(seq(s));
      s.lens = '{16 * BYTES, 40, 64, 8 * BYTES, 4 * BYTES, 100, 32 * BYTES, 12};
      s.start(env.apb.sqr);
    end
  endtask
endclass

// Back-pressure stress: slow READY, R gaps, late B, early WREADY.
class dma_stress_test extends dma_base_test;
  `uvm_component_utils(dma_stress_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_multi_seq s = dma_multi_seq::type_id::create("s");
    void'(seq(s));
    cfg.min_transfers = 5;
    env.mem.ready_pct = 40; env.mem.r_gap_pct = 50; env.mem.b_delay_max = 12; env.mem.early_w = 1;
    s.rounds = 5; s.max_len = 64 * BYTES - BYTES;      // within the FIFO (DMA-BUG-005)
    s.start(env.apb.sqr);
  endtask
endclass

// Constrained random: mode, length (any byte count within the data FIFO),
// start method (CTRL, SYNC_LATCH, ch_sync_i), IRQ_ENABLE and mask, error
// injection on a random beat, and memory timing.
class dma_rand_seq extends dma_base_seq;
  `uvm_object_utils(dma_rand_seq)
  dma_axi_mem  mem;
  int unsigned rounds = 4;
  function new(string name = "dma_rand_seq");
    super.new(name);
  endfunction
  task body();
    repeat (rounds) begin
      bit [N_CH-1:0] used = '0, ext = '0;
      mem.ready_pct = $urandom_range(30, 100); mem.r_gap_pct = $urandom_range(0, 50);
      mem.b_delay_max = $urandom_range(0, 10); mem.early_w = dma_chance(50);
      mem.clear_regions();
      wr(R_IRQ_MASK, $urandom);
      for (int c = 0; c < N_CH; c++) if (dma_chance(65)) begin
        bit block = dma_chance(80), irq = dma_chance(60);
        int unsigned how = $urandom_range(0, 2);
        logic [31:0] len = 32'($urandom_range(1, 64 * BYTES));         // within the FIFO (DMA-BUG-005)
        logic [31:0] src = area(c, 0) + 32'($urandom_range(0, 1023)) * BYTES;
        logic [31:0] dst = area(c, 1) + 32'($urandom_range(0, 1023)) * BYTES;
        if (dma_chance(15)) begin
          logic [31:0] w = 32'($urandom_range(0, (len - 1) / BYTES)) * BYTES;
          if (dma_chance(50)) mem.add_region(src + w, src + w + BYTES, dma_chance(50) ? 2'b10 : 2'b11, 2'b00);
          else                mem.add_region(dst + w, dst + w + BYTES, 2'b00, dma_chance(50) ? 2'b10 : 2'b11);
        end
        used[c] = 1;
        program_ch(c, src, dst, len, block, irq, how == 2, how == 0);
        if (how == 1) start_sync_reg(c);
        if (how == 2) begin ext[c] = 1; arm(c); end
      end
      if (ext != '0) sdrv.pulse_mask(ext);
      for (int c = 0; c < N_CH; c++) if (used[c]) begin
        automatic int cc = c;
        fork wait_done(cc); join_none
      end
      wait fork;
      for (int c = 0; c < N_CH; c++) if (used[c]) begin
        rd_(ch_reg(c, R_STATUS));
        if (ext[c]) wr(ch_reg(c, R_CTRL), 32'h0);
      end
      rd_(R_IRQ_STATUS);
    end
  endtask
endclass

class dma_random_test extends dma_base_test;
  `uvm_component_utils(dma_random_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_rand_seq s = dma_rand_seq::type_id::create("s");
    void'(seq(s));
    s.mem = env.mem;
    s.rounds = 8;
    s.start(env.apb.sqr);
  endtask
endclass

// Known-defect reproductions.
class dma_zero_len_test extends dma_base_test;   // DMA-BUG-003
  `uvm_component_utils(dma_zero_len_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    cfg.min_transfers = 2;                    // the zero-length start and the normal one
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
    cfg.min_transfers = 3;                    // one per length
    s.lens = '{6, 13, 66};
    s.start(env.apb.sqr);
  endtask
endclass

// DMA-BUG-004: MAS §5.3/§10 specify a synchronous active-low reset. A reset
// pulse that never overlaps a rising edge must leave the registers alone.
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

class dma_reset_glitch_test extends dma_base_test;
  `uvm_component_utils(dma_reset_glitch_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_glitch_check_seq g = dma_glitch_check_seq::type_id::create("g");
    void'(seq(g));
    cfg.min_transfers = 0;
    g.sync = cfg.sync_vif;
    g.start(env.apb.sqr);
  endtask
endclass

// DMA-BUG-005: transfers longer than the 64-beat data FIFO lose read beats
// under write back-pressure; the channel still reports DONE.
// DMA-REQ-002 (§6.1, §7.1: a start latches source, destination and length):
// while a transfer runs, its SRC, DST, LEN and CTRL (without START) are
// rewritten. The running transfer must still move the latched bytes to the
// latched destination (the scoreboard compares the write stream and the
// destination against the start snapshot); a second START then uses the new
// values. Channels 0, 3, 6; 48-beat transfers, so the rewrites land while
// the first transfer is still executing.
class dma_busy_latch_seq extends dma_base_seq;
  `uvm_object_utils(dma_busy_latch_seq)
  function new(string name = "dma_busy_latch_seq");
    super.new(name);
  endfunction
  task body();
    logic [31:0] ctrl_no_start = (32'h1 << C_MODE_BLOCK) | (32'h1 << C_IRQ_EN) | 32'h1;
    for (int ch = 0; ch < N_CH; ch += 3) begin
      program_ch(ch, area(ch, 0), area(ch, 1), 32'(48 * BYTES), 1, 1);
      wr(ch_reg(ch, R_SRC), area(ch, 0) + 32'h4000);
      wr(ch_reg(ch, R_DST), area(ch, 1) + 32'h4000);
      wr(ch_reg(ch, R_LEN), 32'(20 * BYTES));
      wr(ch_reg(ch, R_CTRL), ctrl_no_start);
      rd_(ch_reg(ch, R_STATUS));                       // BUSY while the first transfer executes
      wait_done(ch);
      rd_(ch_reg(ch, R_STATUS));
      arm(ch);
      wr(ch_reg(ch, R_CTRL), ctrl_no_start | (32'h1 << C_START));
      wait_done(ch);
    end
  endtask
endclass

class dma_busy_latch_test extends dma_base_test;
  `uvm_component_utils(dma_busy_latch_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_busy_latch_seq s = dma_busy_latch_seq::type_id::create("s");
    void'(seq(s));
    cfg.min_transfers = 6;
    s.start(env.apb.sqr);
  endtask
endclass

// DMA-REQ-002/008/010: the largest transfer. LENGTH_BYTES is written as all
// ones and saturates to 1 MB (XML); the 1 MB block transfer must complete
// with every byte in place. The memory answers without back-pressure, so the
// write side never stalls the data FIFO (DMA-BUG-005 needs a stalled write
// side). Source and destination are 1 MB areas of their own.
class dma_max_len_seq extends dma_base_seq;
  `uvm_object_utils(dma_max_len_seq)
  function new(string name = "dma_max_len_seq");
    super.new(name);
  endfunction
  task body();
    program_ch(2, 32'h4000_0000, 32'h6000_0000, 32'hFFFF_FFFF, 1, 1);
    rd_(ch_reg(2, R_LEN));                             // saturated: 1 MB
    wait_done(2, 0, 4_000_000);
    rd_(ch_reg(2, R_STATUS));
  endtask
endclass

class dma_max_len_test extends dma_base_test;
  `uvm_component_utils(dma_max_len_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_max_len_seq s = dma_max_len_seq::type_id::create("s");
    void'(seq(s));
    cfg.min_transfers = 1;
    env.mem.ready_pct = 100; env.mem.r_gap_pct = 0; env.mem.b_delay_max = 0; env.mem.early_w = 0;
    s.start(env.apb.sqr);
  endtask
endclass

// DMA-BUG-007 candidate (AXI A3.3.1): the memory holds AWREADY until it sees
// WVALID, which a subordinate may do. A manager that waits for AWREADY before
// asserting WVALID never completes the write. One 4-beat block transfer.
class dma_aw_w_dep_test extends dma_base_test;
  `uvm_component_utils(dma_aw_w_dep_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    cfg.min_transfers = 1;
    env.mem.early_w = 1; env.mem.aw_waits_for_w = 1; env.mem.ready_pct = 100;
    void'(seq(s));
    s.lens = '{4 * BYTES};
    s.start(env.apb.sqr);
  endtask
endclass

// DMA-REQ-008 FIFO at its depth (§9.3, §7.3): one 64-beat transfer (the
// FIFO depth) with reads at full speed and AWREADY rarely granted, so the
// read side fills the FIFO before the write side drains it. The transfer must
// complete with every byte in place; dma_fifo_sva must see the FIFO full and
// never a write into it while full (64 beats is within the depth, unlike
// DMA-BUG-005's longer transfers).
class dma_fifo_fill_test extends dma_base_test;
  `uvm_component_utils(dma_fifo_fill_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    cfg.min_transfers = 2;
    env.mem.ready_pct = 100; env.mem.r_gap_pct = 0; env.mem.aw_ready_pct = 1; env.mem.early_w = 0;
    void'(seq(s));
    s.lens = '{64 * BYTES, 64 * BYTES};
    s.start(env.apb.sqr);
  endtask
endclass

class dma_large_test extends dma_base_test;
  `uvm_component_utils(dma_large_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  task body();
    dma_single_seq s = dma_single_seq::type_id::create("s");
    void'(seq(s));
    cfg.min_transfers = 4;                    // one per length
    s.lens = '{1000, 4096, 5000, 8192 + 64};
    s.start(env.apb.sqr);
  endtask
endclass
