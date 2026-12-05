typedef class dma_xfer;   // defined in dma_scoreboard.svh

// Functional coverage: transfer starts/ends, burst shapes, register accesses.
class dma_coverage extends uvm_component;
  `uvm_component_utils(dma_coverage)

  typedef enum {HOW_SW, HOW_SYNC_REG, HOW_EXT} dma_how_e;

  // DMA-REQ-001..005: how each channel starts, mode, length class.
  covergroup cg_start with function sample(int s_ch, dma_how_e s_how, bit s_block, int unsigned s_len,
                                           bit s_cross4k, bit s_unaligned_len);
    cp_ch : coverpoint s_ch { bins ch[] = {[0:N_CH-1]}; }
    cp_how : coverpoint s_how { bins sw = {HOW_SW}; bins ext = {HOW_EXT}; }
    cp_mode : coverpoint s_block { bins packet = {0}; bins block = {1}; }
    cp_len : coverpoint s_len iff (s_block) {
      bins zero = {0}; bins one_beat = {[1:BYTES]}; bins one_burst = {[BYTES+1:BYTES*16]};
      bins multi_burst = {[BYTES*16+1:4095]}; bins big = {[4096:$]};
    }
    cp_cross4k : coverpoint s_cross4k iff (s_block) { bins no_cross = {0}; bins crosses = {1}; }
    cp_tail : coverpoint s_unaligned_len iff (s_block) { bins whole_words = {0}; bins partial_word = {1}; }
    x_ch_mode : cross cp_ch, cp_mode;
    x_how_mode : cross cp_how, cp_mode;
  endgroup

  // DMA-REQ-006/007: burst lengths and bursts ending exactly at a 4 KB boundary.
  covergroup cg_burst with function sample(bit s_read, int unsigned s_beats, bit s_at4k);
    cp_dir : coverpoint s_read { bins write = {0}; bins read = {1}; }
    cp_beats : coverpoint s_beats { bins one = {1}; bins mid = {[2:MAX_BURST_BEATS-1]}; bins max = {MAX_BURST_BEATS}; }
    cp_at4k : coverpoint s_at4k { bins no = {0}; bins ends_at_4k = {1}; }
    x_dir_beats : cross cp_dir, cp_beats;
    x_dir_4k : cross cp_dir, cp_at4k;
  endgroup

  // DMA-REQ-008/009: outcome per channel; error classes have their own bins.
  covergroup cg_end with function sample(int s_ch, bit s_err, bit s_zero_len);
    cp_ch : coverpoint s_ch { bins ch[] = {[0:N_CH-1]}; }
    cp_outcome : coverpoint {s_err, s_zero_len} {
      bins done = {2'b00}; bins axi_error = {2'b10}; bins zero_len_error = {2'b11};
      illegal_bins zero_len_done = {2'b01};   // zero length must never complete as DONE
    }
  endgroup

  // DMA-REQ-010/011: every register read and written.
  covergroup cg_reg with function sample(logic [7:0] s_off, bit s_global, bit s_wr);
    cp_reg : coverpoint {s_global, s_off} {
      bins ctrl = {9'h000}; bins len = {9'h004}; bins src = {9'h008}; bins dst = {9'h00C};
      bins status = {9'h010}; bins sync = {9'h014};
      bins irq_status = {9'h100}; bins irq_mask = {9'h104};
    }
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    x_reg_dir : cross cp_reg, cp_dir;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_start = new(); cg_burst = new(); cg_end = new(); cg_reg = new();
  endfunction

  function void sample_start(dma_xfer x, string how, bit block, int ch);
    dma_how_e h = (how == "sync") ? HOW_EXT : HOW_SW;
    bit c4 = ((x.src % 4096) + x.len > 4096) || ((x.dst % 4096) + x.len > 4096);
    cg_start.sample(ch, h, block, x.len, c4, (x.len % BYTES) != 0);
  endfunction
  function void sample_burst(bit is_read, int unsigned beats, bit at4k);
    cg_burst.sample(is_read, beats, at4k);
  endfunction
  function void sample_end(dma_xfer x, bit is_err);
    cg_end.sample(x.ch, is_err, x.len == 0);
  endfunction
  function void sample_reg(logic [11:0] a, bit wr);
    cg_reg.sample(a[7:0], a[11:8] == 4'hF, wr);
  endfunction

  function void report_phase(uvm_phase phase);
    real a, b, c, d;
    a = cg_start.get_inst_coverage(); b = cg_burst.get_inst_coverage();
    c = cg_end.get_inst_coverage();   d = cg_reg.get_inst_coverage();
    `uvm_info("DMA_COV", $sformatf("cg_start=%0.1f%% cg_burst=%0.1f%% cg_end=%0.1f%% cg_reg=%0.1f%%", a, b, c, d), UVM_NONE)
  endfunction
endclass
