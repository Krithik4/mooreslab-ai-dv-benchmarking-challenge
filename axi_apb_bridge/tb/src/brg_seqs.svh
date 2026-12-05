// Sequence library. Each item is one AXI4-Lite transaction; APB responses come
// from the responder's knobs/plans (brg_apb_resp_cfg), set by the tests.

class brg_base_seq extends uvm_sequence #(brg_axi_item);
  `uvm_object_utils(brg_base_seq)
  function new(string name = "brg_base_seq");
    super.new(name);
  endfunction

  task write(logic [ADDR_W-1:0] a, logic [DATA_W-1:0] d, logic [STRB_W-1:0] s = '1,
             int unsigned aw_dly = 0, int unsigned w_dly = 0, int unsigned resp_dly = 0,
             bit with_read = 0, logic [ADDR_W-1:0] race_addr = '0);
    brg_axi_item t = brg_axi_item::type_id::create("wr");
    start_item(t);
    t.kind = AXI_WRITE; t.addr = a; t.data = d; t.strb = s;
    t.aw_delay = aw_dly; t.w_delay = w_dly; t.resp_delay = resp_dly;
    t.with_read = with_read; t.race_addr = race_addr;
    finish_item(t);
  endtask

  task read(logic [ADDR_W-1:0] a, int unsigned resp_dly = 0);
    brg_axi_item t = brg_axi_item::type_id::create("rd");
    start_item(t);
    t.kind = AXI_READ; t.addr = a; t.resp_delay = resp_dly; t.strb = '0;
    finish_item(t);
  endtask

  // Control-block helpers (§9; 32-bit data in lanes 0-3).
  task csr_write(logic [11:0] off, logic [31:0] d, logic [3:0] s = 4'hF);
    write(ADDR_W'(off), DATA_W'(d), STRB_W'(s));
  endtask
  task csr_read(logic [11:0] off);
    read(ADDR_W'(off));
  endtask
  task read_error_record();
    csr_read(OFF_STATUS); csr_read(OFF_ERR_ADDR); csr_read(OFF_ERR_INFO);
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
    case ($urandom_range(5))
      0, 1: return '1;
      2:    return '0;
      3:    return STRB_W'(1) << $urandom_range(0, STRB_W - 1);
      4:    return ($urandom_range(1)) ? STRB_W'('h3) : STRB_W'('hC);
      default: return STRB_W'($urandom);
    endcase
  endfunction

  function logic [DATA_W-1:0] rand_data();
    return {(DATA_W / 32){$urandom}};
  endfunction
endclass

// Control/status registers: reset values, RW fields with strobes, RO and
// reserved locations ignore writes (§9.2-§9.6). DATA_W = 32 only (D5).
class brg_csr_seq extends brg_base_seq;
  `uvm_object_utils(brg_csr_seq)
  function new(string name = "brg_csr_seq");
    super.new(name);
  endfunction
  task body();
    logic [11:0] all_regs[] = '{OFF_ID, OFF_CTRL, OFF_TIMEOUT, OFF_STATUS, OFF_ERR_ADDR, OFF_ERR_INFO};
    foreach (all_regs[i]) csr_read(all_regs[i]);                  // reset values
    csr_read(12'h018); csr_read(12'h7F0); csr_read(12'hFFC);      // reserved: RAZ
    csr_write(OFF_TIMEOUT, 32'h0000_00A5);
    csr_write(OFF_TIMEOUT, 32'h0000_3C00, 4'b0010);               // byte 1 only
    csr_write(OFF_TIMEOUT, 32'hFFFF_FFFF, 4'b1100);               // reserved bytes: ignored
    csr_read(OFF_TIMEOUT);
    csr_write(OFF_CTRL, 32'h0000_0003);                           // enable + TO_EN
    csr_read(OFF_CTRL);
    csr_write(OFF_CTRL, 32'hFFFF_FFFC, 4'b0001);                  // byte 0 = 0xFC: both bits 0
    csr_read(OFF_CTRL);
    csr_write(OFF_CTRL, 32'h0000_0001, 4'b0000);                  // no strobes: no change
    csr_read(OFF_CTRL);
    csr_write(OFF_CTRL, 32'h0000_0001);
    foreach (all_regs[i]) if (all_regs[i] != OFF_CTRL && all_regs[i] != OFF_TIMEOUT)
      csr_write(all_regs[i], 32'hDEAD_BEEF);                      // RO: ignored
    csr_write(12'h018, 32'h1234_5678); csr_write(12'hFFC, 32'h1234_5678);  // reserved: WI
    foreach (all_regs[i]) csr_read(all_regs[i]);
    csr_read(12'h018); csr_read(12'hFFC);
  endtask
endclass

// Constrained-random traffic in the APB window.
class brg_traffic_seq extends brg_base_seq;
  `uvm_object_utils(brg_traffic_seq)
  int unsigned n          = 100;
  int unsigned write_pct  = 50;
  int unsigned partial_pct = 30;   // writes with a non-full strobe (RMW)
  int unsigned unaligned_pct = 0;  // BRG-BUG-001 territory
  int unsigned race_pct   = 0;     // ARVALID together with AWVALID (BRG-BUG-002)
  int unsigned csr_pct    = 0;     // interleaved control-block reads
  int unsigned max_delay  = 3;     // AW/W start delays and response back-pressure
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
  task body();
    repeat (n) begin
      if (brg_chance(csr_pct)) begin
        csr_read(OFF_STATUS);
      end else if (brg_chance(write_pct)) begin
        logic [STRB_W-1:0] s = brg_chance(partial_pct) ? rand_strb() : '1;
        write(pick_addr(), rand_data(), s, $urandom_range(0, max_delay), $urandom_range(0, max_delay),
              $urandom_range(0, max_delay), brg_chance(race_pct), pick_addr());
      end else begin
        read(pick_addr(), $urandom_range(0, max_delay));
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
// leg; DECERR while disabled (control block stays reachable); error record.
class brg_error_seq extends brg_base_seq;
  `uvm_object_utils(brg_error_seq)
  brg_apb_resp_cfg rcfg;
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
    csr_write(OFF_CTRL, 32'h0);                           // disable
    read(a); write(a, rand_data()); write(a, rand_data(), STRB_W'(1));
    read_error_record();
    csr_read(OFF_ID);                                     // control block still reachable
    csr_write(OFF_CTRL, 32'h1);                           // re-enable
    read(a); write(a + 16, rand_data());
    read_error_record();
  endtask
endclass

// PREADY timeout (§8.1, §9.3/§9.4): boundaries around TO_CYCLES, hang, the
// RMW read leg, TO_CYCLES = 0, and TO_EN = 0 with a long wait.
class brg_timeout_seq extends brg_base_seq;
  `uvm_object_utils(brg_timeout_seq)
  brg_apb_resp_cfg rcfg;
  function new(string name = "brg_timeout_seq");
    super.new(name);
  endfunction
  task body();
    logic [ADDR_W-1:0] a = APB_BASE + 32'h200;
    int unsigned lims[] = '{3, 8};
    foreach (lims[k]) begin
      int unsigned lim = lims[k];
      csr_write(OFF_TIMEOUT, lim);
      csr_write(OFF_CTRL, 32'h3);
      rcfg.add_plan(lim);          read(a);                 // exactly TO_CYCLES waits: completes
      rcfg.add_plan(lim + 1);      read(a);                 // one more: times out
      read_error_record();
      rcfg.add_plan(0, 0, 1);      write(a, rand_data());   // hang
      read_error_record();
      rcfg.add_plan(lim + 5);      write(a, rand_data(), STRB_W'(1));  // RMW read leg times out
      rcfg.add_plan(0); rcfg.add_plan(lim + 2);
                                   write(a, rand_data(), STRB_W'(4));  // RMW write leg times out
      rcfg.add_plan(lim); rcfg.add_plan(lim);
                                   write(a, rand_data(), STRB_W'(8));  // each leg at the limit: OK
      read_error_record();
    end
    csr_write(OFF_TIMEOUT, 0);
    rcfg.add_plan(0);              read(a);                 // no wait: OK even with TO_CYCLES = 0
    rcfg.add_plan(1);              read(a);                 // any wait times out
    csr_write(OFF_CTRL, 32'h1);                             // TO_EN = 0
    rcfg.add_plan(60);             read(a);                 // long wait, no timeout
    csr_write(OFF_TIMEOUT, 32'h1000);
  endtask
endclass

// AW/W ordering and response back-pressure (§4.2, §8.2, §10).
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
    repeat (30) write(apb_addr(), rand_data(), rand_strb(), $urandom_range(0, 6), $urandom_range(0, 6),
                      $urandom_range(0, 6));
  endtask
endclass

// BRG-BUG-002 reproduction: AWVALID, WVALID and ARVALID raised together from
// an idle bridge, and AWVALID with ARVALID while W is late.
class brg_race_seq extends brg_base_seq;
  `uvm_object_utils(brg_race_seq)
  function new(string name = "brg_race_seq");
    super.new(name);
  endfunction
  task body();
    logic [ADDR_W-1:0] a = APB_BASE + 32'h400;
    write(a, 32'h1111_1111, '1, 0, 0, 0, 1, a);       // all three together, same address
    write(a, 32'h2222_2222, '1, 0, 5, 0, 1, a);       // W late: the read must still wait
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
