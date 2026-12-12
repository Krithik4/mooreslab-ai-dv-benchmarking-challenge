// Sequence library. Each item is one AXI4-Lite transaction; APB responses come
// from the responder's knobs/plans (brg_apb_resp_cfg), set by the tests.

class brg_base_seq extends uvm_sequence #(brg_axi_item);
  `uvm_object_utils(brg_base_seq)
  brg_apb_resp_cfg rcfg;     // set by tests that plan APB responses
  int unsigned     n_sent;   // transactions issued (tests derive min_axi_txns from it)
  function new(string name = "brg_base_seq");
    super.new(name);
  endfunction

  task write(logic [ADDR_W-1:0] a, logic [DATA_W-1:0] d, logic [STRB_W-1:0] s = '1,
             int unsigned aw_dly = 0, int unsigned w_dly = 0, int unsigned resp_dly = 0,
             bit with_read = 0, logic [ADDR_W-1:0] race_addr = '0, int unsigned ar_dly = 0,
             bit ready_first = 0);
    brg_axi_item t = brg_axi_item::type_id::create("wr");
    start_item(t);
    t.kind = AXI_WRITE; t.addr = a; t.data = d; t.strb = s;
    t.aw_delay = aw_dly; t.w_delay = w_dly; t.resp_delay = resp_dly; t.ready_first = ready_first;
    t.with_read = with_read; t.race_addr = race_addr; t.ar_delay = ar_dly;
    finish_item(t);
    n_sent += 1 + with_read;
  endtask

  task read(logic [ADDR_W-1:0] a, int unsigned resp_dly = 0, int unsigned ar_dly = 0, bit ready_first = 0);
    brg_axi_item t = brg_axi_item::type_id::create("rd");
    start_item(t);
    t.kind = AXI_READ; t.addr = a; t.resp_delay = resp_dly; t.strb = '0;
    t.ar_delay = ar_dly; t.ready_first = ready_first;
    finish_item(t);
    n_sent++;
  endtask

  // Control-block helpers. A register at offset `off` is accessed as the spec
  // places it (§5, §5.2, §9.2; FD-2): the address with the bits that select a
  // 32-bit word inside the beat cleared, the data and strobes in that word's
  // lanes. At DATA_W = 32 this is the plain offset; at DATA_W = 64, CTRL is
  // lanes 4-7 of the beat at 0x000. Any low bits [1:0] of `off` are kept, so
  // tests can still issue unaligned offsets.
  function logic [ADDR_W-1:0] csr_addr(logic [11:0] off);
    return ADDR_W'(off & ~12'(STRB_W - 4));
  endfunction
  function int unsigned csr_lane(logic [11:0] off);
    return (DATA_W == 32) ? 0 : int'(off[2]);
  endfunction
  task csr_write(logic [11:0] off, logic [31:0] d, logic [3:0] s = 4'hF);
    write(csr_addr(off), DATA_W'(d) << (32 * csr_lane(off)), STRB_W'(s) << (4 * csr_lane(off)));
  endtask
  task csr_read(logic [11:0] off);
    read(csr_addr(off));
  endtask
  // Program CTRL or TIMEOUT so that the setting takes effect on this RTL at
  // either data width, for tests whose subject is not the register map. At
  // DATA_W = 32 it is csr_write. At DATA_W = 64 it writes the register's own
  // offset (0x004 / 0x008) with the value in every 32-bit word and every
  // strobe set: by the spec rule (FD-2) the beat's other word is ID or STATUS,
  // both read-only, so the access writes exactly that register; the RTL, which
  // decodes the exact offset and uses lanes 0-3 (BRG-BUG-001/004), writes the
  // same value. Both readings agree, so no waiver is involved.
  task csr_program(logic [11:0] off, logic [31:0] d);
    if (DATA_W == 32) csr_write(off, d);
    else write(ADDR_W'(off), {(DATA_W / 32){d}}, '1);
  endtask
  task read_error_record();
    csr_read(OFF_STATUS); csr_read(OFF_ERR_ADDR); csr_read(OFF_ERR_INFO);
  endtask
  task read_all_csrs();
    csr_read(OFF_ID); csr_read(OFF_CTRL); csr_read(OFF_TIMEOUT); read_error_record();
  endtask

  // Random address in the APB window (§9.1), aligned unless asked otherwise.
  function logic [ADDR_W-1:0] apb_addr(bit unaligned = 0);
    logic [ADDR_W-1:0] a;
    case ($urandom_range(3))
      0: a = APB_BASE + ADDR_W'($urandom_range(0, 255) * STRB_W);   // low end of the window
      1: a = 32'hFFFF_FFFF - ADDR_W'($urandom_range(0, 63) * STRB_W); // top of the window
      default: a = $urandom_range(APB_BASE, 32'hFFFF_FFFF);
    endcase
    a = brg_model::aligned(a);
    if (unaligned && STRB_W > 1) a[LSB_W-1:0] = LSB_W'($urandom_range(1, STRB_W - 1));
    return a;
  endfunction

  function logic [STRB_W-1:0] rand_strb();
    logic [STRB_W-1:0] lo = '0;
    lo[STRB_W/2-1:0] = '1;
    case ($urandom_range(5))
      0, 1: return '1;
      2:    return '0;
      3:    return STRB_W'(1) << $urandom_range(0, STRB_W - 1);
      4:    return ($urandom_range(1)) ? lo : ~lo;           // half bus
      default: return STRB_W'($urandom);
    endcase
  endfunction

  function logic [DATA_W-1:0] rand_data();
    return {(DATA_W / 32){$urandom}};
  endfunction
endclass

// Control/status registers (§9.2-§9.6), both data widths, every access in the
// spec's lane placement (FD-2): reset values; CTRL and TIMEOUT with every
// strobe class; RO and reserved locations ignore writes; unaligned offsets
// (0x005, 0x006, 0x00A, 0x00F) read and write the aligned register (§5; the
// RTL decodes them as reserved: BRG-BUG-001). At DATA_W = 64 the registers in
// lanes 4-7 (CTRL, STATUS, ERR_INFO) are not reached by the RTL (BRG-BUG-004).
class brg_csr_seq extends brg_base_seq;
  `uvm_object_utils(brg_csr_seq)
  bit with_unaligned = 1;
  function new(string name = "brg_csr_seq");
    super.new(name);
  endfunction
  task body();
    logic [11:0] all_regs[] = '{OFF_ID, OFF_CTRL, OFF_TIMEOUT, OFF_STATUS, OFF_ERR_ADDR, OFF_ERR_INFO};
    foreach (all_regs[i]) csr_read(all_regs[i]);                  // reset values
    csr_read(12'h018); csr_read(12'h7F0); csr_read(12'hFFC);      // reserved: RAZ
    csr_write(OFF_TIMEOUT, 32'h0000_00A5);                        // full
    csr_write(OFF_TIMEOUT, 32'h0000_3C00, 4'b0010);               // one byte
    csr_write(OFF_TIMEOUT, 32'h0000_5A00, 4'b0011);               // half
    csr_write(OFF_TIMEOUT, 32'hFFFF_FFFF, 4'b1100);               // reserved bytes: ignored
    csr_write(OFF_TIMEOUT, 32'h0000_0000, 4'b0000);               // no strobes: no change
    csr_write(OFF_TIMEOUT, 32'h1234_0077, 4'b0101);               // other pattern
    csr_read(OFF_TIMEOUT);
    csr_write(OFF_CTRL, 32'h0000_0003);                           // enable + TO_EN
    csr_read(OFF_CTRL);
    csr_write(OFF_CTRL, 32'hFFFF_FFFC, 4'b0001);                  // byte 0 = 0xFC: both bits 0
    csr_read(OFF_CTRL);
    csr_write(OFF_CTRL, 32'h0000_0001, 4'b0000);                  // no strobes: no change
    csr_read(OFF_CTRL);
    csr_write(OFF_CTRL, 32'h0000_0003, 4'b0011);                  // half
    csr_write(OFF_CTRL, 32'h0000_0001, 4'b1001);                  // other pattern
    csr_read(OFF_CTRL);
    foreach (all_regs[i]) if (all_regs[i] != OFF_CTRL && all_regs[i] != OFF_TIMEOUT)
      csr_write(all_regs[i], 32'hDEAD_BEEF);                      // RO: ignored
    csr_write(12'h018, 32'h1234_5678); csr_write(12'hFFC, 32'h1234_5678);  // reserved: WI
    foreach (all_regs[i]) csr_read(all_regs[i]);
    csr_read(12'h018); csr_read(12'hFFC);
    if (with_unaligned) begin
      // §5: low address bits are ignored, so these reach CTRL/TIMEOUT/ID/STATUS.
      csr_read(12'h005); csr_read(12'h00A); csr_read(12'h001); csr_read(12'h00F);
      csr_write(12'h006, 32'h0000_0002);                          // CTRL: TO_EN=1, ENABLE=0
      csr_read(OFF_CTRL);
      csr_write(12'h009, 32'h0000_0042);                          // TIMEOUT = 0x42
      csr_read(OFF_TIMEOUT);
      csr_write(OFF_CTRL, 32'h0000_0001);                         // restore
      csr_write(OFF_TIMEOUT, 32'h0000_1000);
    end
  endtask
endclass

// Constrained-random traffic in the APB window.
class brg_traffic_seq extends brg_base_seq;
  `uvm_object_utils(brg_traffic_seq)
  int unsigned n          = 100;
  int unsigned write_pct  = 50;
  int unsigned partial_pct = 30;   // writes with a non-full strobe (RMW)
  int unsigned unaligned_pct = 0;  // unaligned addresses (BRG-BUG-001 territory)
  int unsigned race_pct   = 0;     // ARVALID together with a write (BRG-BUG-002)
  int unsigned csr_pct    = 0;     // interleaved control-block reads (error record)
  int unsigned max_delay  = 3;     // AW/W/AR start delays and response READY delays
  int unsigned ready_first_pct = 30;  // READY raised before VALID
  logic [ADDR_W-1:0] recent[$];    // re-use addresses so reads see earlier writes
  function new(string name = "brg_traffic_seq");
    super.new(name);
  endfunction
  function logic [ADDR_W-1:0] pick_addr();
    logic [ADDR_W-1:0] a;
    if (recent.size() && brg_chance(40)) a = recent[$urandom_range(0, recent.size() - 1)];
    else a = apb_addr();
    if (brg_chance(unaligned_pct)) a[LSB_W-1:0] = LSB_W'($urandom_range(1, STRB_W - 1));
    else a = brg_model::aligned(a);
    recent.push_back(a);
    if (recent.size() > 8) void'(recent.pop_front());
    return a;
  endfunction
  // One transaction drawn by randomize() with {...}: the solver picks the data
  // and the delays within max_delay; the address, the strobe and the
  // percentage choices are passed in, since `dist` weights are ignored by
  // this tool and the pickers above weight the window edges and the strobe
  // corners on purpose.
  task rand_txn(bit wr, logic [ADDR_W-1:0] a_pick, logic [STRB_W-1:0] s_pick,
                bit race_pick, logic [ADDR_W-1:0] ra_pick, bit rf_pick);
    brg_axi_item t = brg_axi_item::type_id::create(wr ? "wr" : "rd");
    int unsigned dmax = max_delay;
    start_item(t);
    t.kind = wr ? AXI_WRITE : AXI_READ;
    if (t.randomize() with {
          addr == a_pick; race_addr == ra_pick; ready_first == rf_pick;
          strb == (wr ? s_pick : '0); with_read == (wr && race_pick);
          aw_delay <= dmax; w_delay <= dmax; ar_delay <= dmax; resp_delay <= dmax;
        } == 0) `uvm_fatal("BRG_RAND", "brg_axi_item randomize failed")
    finish_item(t);
    n_sent += 1 + t.with_read;
  endtask
  task body();
    repeat (n) begin
      if (brg_chance(csr_pct)) begin
        logic [11:0] off = brg_chance(50) ? OFF_STATUS : OFF_ERR_INFO;
        if (brg_chance(unaligned_pct)) off[1:0] = 2'($urandom_range(1, 3));
        csr_read(off);
      end else if (brg_chance(write_pct)) begin
        logic [STRB_W-1:0] s = brg_chance(partial_pct) ? rand_strb() : '1;
        rand_txn(1, pick_addr(), s, brg_chance(race_pct), pick_addr(), brg_chance(ready_first_pct));
      end else begin
        rand_txn(0, pick_addr(), '0, 0, '0, brg_chance(ready_first_pct));
      end
    end
  endtask
endclass

// Read-modify-write: every strobe pattern on one word, then read back (§5.1).
class brg_partial_seq extends brg_base_seq;
  `uvm_object_utils(brg_partial_seq)
  function new(string name = "brg_partial_seq");
    super.new(name);
  endfunction
  task body();
    logic [ADDR_W-1:0] a = APB_BASE + 32'h40;
    for (int s = 0; s < (1 << STRB_W) && s < 256; s++) begin
      write(a, rand_data(), STRB_W'(s));
      read(a);
    end
  endtask
endclass

// Error responses: PSLVERR on read, full write, RMW read leg and RMW write
// leg; PSLVERR driven during wait states (must be ignored, IHI0024 §3.4);
// DECERR while disabled (control block stays reachable); error record.
class brg_error_seq extends brg_base_seq;
  `uvm_object_utils(brg_error_seq)
  function new(string name = "brg_error_seq");
    super.new(name);
  endfunction
  task body();
    logic [ADDR_W-1:0] a = APB_BASE + 32'h100;
    rcfg.add_plan(1, 1);          read(a);                read_error_record();
    rcfg.add_plan(0, 1);          write(a, rand_data());  read_error_record();
    rcfg.add_plan(2, 1);          write(a + 4, rand_data(), STRB_W'(1)); read_error_record();  // RMW read leg fails
    rcfg.add_plan(0, 0); rcfg.add_plan(1, 1);
                                  write(a + 8, rand_data(), STRB_W'(2)); read_error_record();  // RMW write leg fails
    read(a + 12);                                         // a clean access keeps the record
    read_error_record();
    // PSLVERR high during wait states, low with PREADY: the result is OKAY.
    rcfg.add_plan(3, 0, 0, 1);    read(a + 16);
    rcfg.add_plan(2, 0, 0, 1);    write(a + 20, rand_data());
    rcfg.add_plan(4, 0, 0, 1); rcfg.add_plan(2, 0, 0, 1);
                                  write(a + 24, rand_data(), STRB_W'(4));
    read_error_record();
    csr_program(OFF_CTRL, 32'h0);                         // disable
    read(a); write(a, rand_data()); write(a, rand_data(), STRB_W'(1));
    // Every other strobe class while disabled: zero, lower half, upper half,
    // other (0101). Each must answer DECERR with no RMW read leg.
    write(a + 4, rand_data(), '0);
    write(a + 8, rand_data(), STRB_W'((1 << (STRB_W / 2)) - 1));
    write(a + 12, rand_data(), ~STRB_W'((1 << (STRB_W / 2)) - 1));
    write(a + 16, rand_data(), STRB_W'(5));
    read_error_record();
    csr_read(OFF_ID);                                     // control block still reachable
    // Decode boundary (§9.1) while disabled: the lowest APB-window address
    // answers DECERR, the highest control-block word answers OKAY (reserved).
    read(APB_BASE); write(APB_BASE, rand_data());
    csr_read(12'hFFC); csr_write(12'hFFC, 32'h1234_5678);
    read(brg_model::aligned('1)); write(brg_model::aligned('1), rand_data());   // top word
    read_error_record();
    csr_program(OFF_CTRL, 32'h1);                         // re-enable
    read(a); write(a + 16, rand_data());
    read_error_record();
    // The same boundary enabled: 0x1000 goes to APB, 0x0FFC stays inside.
    write(APB_BASE, rand_data()); read(APB_BASE);
    csr_read(12'hFFC); csr_write(12'hFFC, 32'h8765_4321);
    write(brg_model::aligned('1), rand_data()); read(brg_model::aligned('1));
  endtask
endclass

// PREADY timeout (§8.1, §9.3/§9.4, D3): with TIMEOUT = N, N/2 and N wait
// cycles complete and N+1 abort, for N = 3, 8, 100, the reset default 0x1000 (and
// 0xFFFF in brg_timeout_max_seq); hang; each RMW leg; TO_CYCLES = 0; TO_EN = 0.
class brg_timeout_seq extends brg_base_seq;
  `uvm_object_utils(brg_timeout_seq)
  function new(string name = "brg_timeout_seq");
    super.new(name);
  endfunction
  // Strobes of the lower half of the bus (the upper half is its complement).
  function logic [STRB_W-1:0] half_lo();
    return STRB_W'((1 << (STRB_W / 2)) - 1);
  endfunction
  task limits(int unsigned lim, logic [ADDR_W-1:0] a);
    csr_program(OFF_TIMEOUT, lim);
    csr_program(OFF_CTRL, 32'h3);
    if (lim > 0) begin
      rcfg.add_plan(lim / 2);    read(a);                 // well below the limit: completes
    end
    rcfg.add_plan(lim);          read(a);                 // exactly TO_CYCLES waits: completes
    rcfg.add_plan(lim + 1);      read(a);                 // one more: times out
    read_error_record();
  endtask
  task body();
    logic [ADDR_W-1:0] a = APB_BASE + 32'h200;
    int unsigned lims[] = '{3, 8, 100};       // two small values and one "other" (cg_timeout)
    foreach (lims[k]) begin
      int unsigned lim = lims[k];
      limits(lim, a);
      rcfg.add_plan(0, 0, 1);      write(a, rand_data());   // hang
      read_error_record();
      rcfg.add_plan(lim + 5);      write(a, rand_data(), STRB_W'(1));  // RMW read leg times out
      rcfg.add_plan(0); rcfg.add_plan(lim + 2);
                                   write(a, rand_data(), STRB_W'(4));  // RMW write leg times out
      rcfg.add_plan(lim); rcfg.add_plan(lim);
                                   write(a, rand_data(), STRB_W'(8));  // each leg at the limit: OK
      rcfg.add_plan(lim);          write(a, rand_data());              // full write at the limit
      rcfg.add_plan(lim + 1);      write(a, rand_data());              // full write times out
      rcfg.add_plan(lim + 1);      write(a, rand_data(), '0);          // zero strobe: RMW read leg times out
      rcfg.add_plan(lim + 1);      write(a, rand_data(), STRB_W'(5));  // other pattern: read leg times out
      rcfg.add_plan(lim + 1);      write(a, rand_data(), half_lo());   // low half: read leg times out
      rcfg.add_plan(0); rcfg.add_plan(lim + 1);
                                   write(a, rand_data(), ~half_lo());  // high half: write leg times out
      rcfg.add_plan(lim + 1, 0, 0, 1); read(a);                        // PSLVERR/PRDATA noise, then abort
      read_error_record();
      if (k == 0) begin
        // Timeouts in the middle and at the top of the APB window (cg_txn cp_region_out).
        rcfg.add_plan(lim + 1);    read(32'h8000_0100);
        rcfg.add_plan(lim + 1);    write(32'hFFFF_FF00, rand_data());
        read_error_record();
      end
    end
    // The reset default 0x1000 (§9.4), reached by TO_EN alone.
    csr_program(OFF_TIMEOUT, 32'h1000);
    limits(16'h1000, a);
    csr_program(OFF_TIMEOUT, 0);
    rcfg.add_plan(0);              read(a);                 // no wait: OK even with TO_CYCLES = 0
    rcfg.add_plan(1);              read(a);                 // any wait times out
    csr_program(OFF_CTRL, 32'h1);                           // TO_EN = 0
    rcfg.add_plan(60);             read(a);                 // long wait, no timeout
    csr_program(OFF_TIMEOUT, 32'h1000);
  endtask
endclass

// TIMEOUT = 0xFFFF (§9.4 maximum): 65535 wait cycles complete, 65536 abort.
class brg_timeout_max_seq extends brg_timeout_seq;
  `uvm_object_utils(brg_timeout_max_seq)
  function new(string name = "brg_timeout_max_seq");
    super.new(name);
  endfunction
  task body();
    limits(16'hFFFF, APB_BASE + 32'h280);
    csr_program(OFF_TIMEOUT, 32'h1000);
    csr_program(OFF_CTRL, 32'h1);
  endtask
endclass

// AW/W ordering, READY policies and response back-pressure (§4.2, §8.2, §10).
class brg_order_seq extends brg_base_seq;
  `uvm_object_utils(brg_order_seq)
  function new(string name = "brg_order_seq");
    super.new(name);
  endfunction
  task body();
    logic [ADDR_W-1:0] a = APB_BASE + 32'h300;
    write(a, rand_data(), '1, 0, 4);       // AW first
    write(a, rand_data(), '1, 4, 0);       // W first
    write(a, rand_data(), '1, 2, 2);       // same cycle
    write(a, rand_data(), STRB_W'(1), 0, 6, 5);   // RMW with W late and B back-pressure
    read(a, 7);                            // R back-pressure
    write(a, rand_data(), '1, 0, 0, 0, 0, '0, 0, 1);   // BREADY before BVALID
    read(a, 0, 0, 1);                                  // RREADY before RVALID
    write(a, rand_data(), '1, 0, 0, 3, 0, '0, 0, 1);   // BREADY raised 3 cycles after issue
    repeat (30) write(apb_addr(), rand_data(), rand_strb(), $urandom_range(0, 6), $urandom_range(0, 6),
                      $urandom_range(0, 6), 0, '0, 0, $urandom_range(1));
  endtask
endclass

// BRG-BUG-002 reproduction: AWVALID, WVALID and ARVALID raised together from
// an idle bridge, AWVALID with ARVALID while W is late, and AR one cycle
// after AW.
class brg_race_seq extends brg_base_seq;
  `uvm_object_utils(brg_race_seq)
  function new(string name = "brg_race_seq");
    super.new(name);
  endfunction
  task body();
    logic [ADDR_W-1:0] a = APB_BASE + 32'h400;
    write(a, 32'h1111_1111, '1, 0, 0, 0, 1, a, 0);    // all three together, same address
    write(a, 32'h2222_2222, '1, 0, 5, 0, 1, a, 0);    // W late: the read must still wait
    write(a, 32'h3333_3333, '1, 0, 0, 0, 1, a, 1);    // AR one cycle after AW and W
  endtask
endclass

// BRG-BUG-001 reproduction: unaligned AXI addresses in the APB window.
class brg_unaligned_seq extends brg_base_seq;
  `uvm_object_utils(brg_unaligned_seq)
  function new(string name = "brg_unaligned_seq");
    super.new(name);
  endfunction
  task body();
    logic [ADDR_W-1:0] a = APB_BASE + 32'h500;
    write(a + 1, 32'hA5A5_A5A5);
    read(a + 2);
    write(a + 3, 32'h0000_0077, STRB_W'(8));
  endtask
endclass

// BRG-BUG-001 in the control block: unaligned register accesses (§5).
class brg_unaligned_csr_seq extends brg_base_seq;
  `uvm_object_utils(brg_unaligned_csr_seq)
  function new(string name = "brg_unaligned_csr_seq");
    super.new(name);
  endfunction
  task body();
    csr_read(12'h001);                     // ID via an unaligned offset
    csr_write(12'h00A, 32'h0000_0055);     // TIMEOUT = 0x55
    csr_read(OFF_TIMEOUT);
  endtask
endclass

// BRG-BUG-004 reproduction (DATA_W = 64): the register map as the spec places
// it (FD-2). Read the beat at 0x000 (ID and CTRL), disable the bridge by
// writing CTRL in lanes 4-7, read it back, then access the APB window, which
// must now return DECERR without an APB transfer.
class brg_csr_lanes_seq extends brg_base_seq;
  `uvm_object_utils(brg_csr_lanes_seq)
  function new(string name = "brg_csr_lanes_seq");
    super.new(name);
  endfunction
  task body();
    csr_read(OFF_ID);                      // beat 0x000: {CTRL = 1, ID}
    csr_write(OFF_CTRL, 32'h0);            // ENABLE = 0 through lanes 4-7
    csr_read(OFF_CTRL);
    read(APB_BASE + 32'h80);               // disabled: DECERR, no APB transfer
    csr_read(OFF_STATUS);                  // beat 0x008: {STATUS (DECERR recorded), TIMEOUT}
  endtask
endclass

// One read (used where a test races a single transaction against reset).
class brg_one_read_seq extends brg_base_seq;
  `uvm_object_utils(brg_one_read_seq)
  logic [ADDR_W-1:0] addr;
  function new(string name = "brg_one_read_seq");
    super.new(name);
  endfunction
  task body();
    read(addr);
  endtask
endclass

// One write with chosen timing (reset-phase tests).
class brg_one_write_seq extends brg_base_seq;
  `uvm_object_utils(brg_one_write_seq)
  logic [ADDR_W-1:0] addr;
  logic [STRB_W-1:0] strb = '1;
  int unsigned w_dly, resp_dly;
  function new(string name = "brg_one_write_seq");
    super.new(name);
  endfunction
  task body();
    write(addr, rand_data(), strb, 0, w_dly, resp_dly);
  endtask
endclass
