typedef class dma_xfer;   // defined in dma_scoreboard.svh

// Functional coverage. Every sample point is an observed event: a completion
// the DUT revealed, an AXI handshake, an APB access, a grant implied by the
// observed service order, an IRQ pulse, or a reset. Bins are written out
// explicitly (toolchain.md rule 9). Illegal bins are also checkers: a hit
// stops the run with a nonzero exit (toolchain.md rule 3).
class dma_coverage extends uvm_component;
  `uvm_component_utils(dma_coverage)

  // Outcome codes for cg_xfer.
  localparam int O_DONE = 0, O_R_SLVERR = 1, O_R_DECERR = 2, O_B_SLVERR = 3, O_B_DECERR = 4, O_ZERO = 5;
  // Completion path codes: how the completion was revealed, given IRQ_ENABLE
  // and IRQ_ENABLE_MASK. 7 = a path the specification rules out.
  localparam int P_CH_IRQ = 0, P_DMA_IRQ = 1, P_STATUS = 2, P_IRQ_STATUS = 3, P_NEXT = 4, P_BAD = 7;

  // DMA-REQ-001..004, 008, 009, 012, 013, 015: one sample per completed transfer.
  covergroup cg_xfer with function sample(int s_ch, dma_how_e s_how, bit s_block, int unsigned s_len,
                                          bit s_cross4k, bit s_tail, int s_outcome, int s_errpos,
                                          int s_path, bit s_irq_en, bit s_mask, longint unsigned s_lat);
    cp_ch      : coverpoint s_ch { bins ch[] = {[0:N_CH-1]}; }
    cp_how     : coverpoint s_how { bins ctrl = {HOW_CTRL}; bins sync_reg = {HOW_SYNC_REG}; bins ext = {HOW_EXT}; }
    cp_mode    : coverpoint s_block { bins packet = {0}; bins block = {1}; }
    cp_len     : coverpoint s_len iff (s_block) {
      bins zero = {0}; bins one_beat = {[1:BYTES]}; bins one_burst = {[BYTES+1:BYTES*16]};
      bins multi_burst = {[BYTES*16+1:32'hFFFF_FFFF]};
    }
    cp_cross4k : coverpoint s_cross4k iff (s_block) { bins within_page = {0}; bins crosses_page = {1}; }
    cp_tail    : coverpoint s_tail iff (s_block) { bins whole_words = {0}; bins partial_word = {1}; }
    cp_res     : coverpoint (s_outcome != O_DONE) { bins done = {0}; bins error = {1}; }
    cp_outcome : coverpoint s_outcome {
      bins done = {O_DONE}; bins r_slverr = {O_R_SLVERR}; bins r_decerr = {O_R_DECERR};
      bins b_slverr = {O_B_SLVERR}; bins b_decerr = {O_B_DECERR}; bins zero_len = {O_ZERO};
    }
    // Position of the first AXI error: 0/1 read first/later burst, 2/3 write.
    cp_errpos  : coverpoint s_errpos iff (s_errpos >= 0) {
      bins read_first = {0}; bins read_later = {1}; bins write_first = {2}; bins write_later = {3};
    }
    cp_path    : coverpoint s_path {
      bins ch_irq = {P_CH_IRQ}; bins dma_irq = {P_DMA_IRQ}; bins status_poll = {P_STATUS};
      bins irq_status_poll = {P_IRQ_STATUS}; bins next_descriptor = {P_NEXT};
      illegal_bins wrong_path = {P_BAD};
    }
    cp_irq_cfg : coverpoint {s_irq_en, s_mask} {
      bins none = {2'b00}; bins mask_only = {2'b01}; bins irq_en_only = {2'b10}; bins both = {2'b11};
    }
    cp_latency : coverpoint s_lat { bins under_60 = {[0:60]}; bins to_250 = {[61:250]}; bins over_250 = {[251:$]}; }
    x_ch_res    : cross cp_ch, cp_res;
    x_how_mode  : cross cp_how, cp_mode;
    x_res_path  : cross cp_res, cp_path;
    x_cfg_res   : cross cp_irq_cfg, cp_res;
  endgroup

  // DMA-REQ-006/007: burst shape, timing and concurrency at each AR/AW handshake.
  covergroup cg_burst with function sample(bit s_read, int unsigned s_beats, bit s_at4k, bit s_cross4k,
                                           int unsigned s_wait, int unsigned s_outst);
    cp_dir     : coverpoint s_read { bins write = {0}; bins read = {1}; }
    cp_beats   : coverpoint s_beats {
      bins one = {1}; bins mid = {[2:MAX_BURST_BEATS-1]}; bins max = {MAX_BURST_BEATS};
      illegal_bins over_max = {[MAX_BURST_BEATS+1:256]};
    }
    cp_at4k    : coverpoint s_at4k { bins before_page_end = {0}; bins ends_at_page = {1}; }
    cp_cross4k : coverpoint s_cross4k { bins within_page = {0}; illegal_bins crosses_page = {1}; }
    cp_wait    : coverpoint s_wait { bins immediate = {0}; bins one_to_3 = {[1:3]}; bins four_plus = {[4:$]}; }
    cp_outst   : coverpoint s_outst { bins one = {1}; bins two = {2}; bins three_plus = {[3:$]}; }
    x_dir_beats : cross cp_dir, cp_beats;
    x_dir_4k    : cross cp_dir, cp_at4k;
    x_dir_wait  : cross cp_dir, cp_wait;
    x_dir_outst : cross cp_dir, cp_outst;
  endgroup

  // DMA-REQ-010/011/014: every register, read and written, per channel.
  localparam int R_C_CTRL = 0, R_C_LEN = 1, R_C_SRC = 2, R_C_DST = 3, R_C_STATUS = 4, R_C_SYNC = 5,
                 R_C_RSVD = 6, R_G_IRQ_STATUS = 7, R_G_IRQ_MASK = 8, R_G_RSVD = 9, R_BEYOND = 10;
  covergroup cg_reg with function sample(int s_reg, int s_ch, bit s_wr);
    cp_reg : coverpoint s_reg {
      bins ctrl = {R_C_CTRL}; bins len = {R_C_LEN}; bins src = {R_C_SRC}; bins dst = {R_C_DST};
      bins status = {R_C_STATUS}; bins sync = {R_C_SYNC}; bins ch_reserved = {R_C_RSVD};
      bins irq_status = {R_G_IRQ_STATUS}; bins irq_mask = {R_G_IRQ_MASK}; bins global_reserved = {R_G_RSVD};
      bins beyond_channels = {R_BEYOND};
    }
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_ch  : coverpoint s_ch { bins ch[] = {[0:N_CH-1]}; }
    x_reg_dir : cross cp_reg, cp_dir;      // includes writes to read-only and reserved locations
    x_ch_dir  : cross cp_ch, cp_dir;
  endgroup

  // DMA-REQ-001/003/016: start requests, including START with ENABLE=0.
  covergroup cg_start_req with function sample(bit s_en, dma_how_e s_how);
    cp_en  : coverpoint s_en { bins disabled = {0}; bins enabled = {1}; }
    cp_how : coverpoint s_how { bins ctrl = {HOW_CTRL}; bins sync_reg = {HOW_SYNC_REG}; }
    x_en_how : cross cp_en, cp_how;
  endgroup

  // DMA-REQ-004: grants as implied by the service order.
  covergroup cg_arb with function sample(int s_n, bit s_wrap, int s_ch);
    cp_contenders : coverpoint s_n { bins alone = {1}; bins two = {2}; bins three_four = {[3:4]}; bins five_plus = {[5:N_CH]}; }
    cp_wrap       : coverpoint s_wrap { bins forward = {0}; bins wraps = {1}; }
    cp_ch         : coverpoint s_ch { bins ch[] = {[0:N_CH-1]}; }
    x_cont_wrap   : cross cp_contenders, cp_wrap;
  endgroup

  // DMA-REQ-012/015: IRQ pulses. {dma_irq, masked ch_irq, any ch_irq}.
  covergroup cg_irq with function sample(bit s_dma, bit s_masked, bit s_any);
    cp_kind : coverpoint {s_dma, s_masked, s_any} {
      bins local_and_global = {3'b111}; bins local_only = {3'b001}; bins global_only = {3'b100};
      illegal_bins masked_without_global = {3'b011};
    }
  endgroup

  // DMA-REQ-014: what the DMA was doing when a reset arrived.
  covergroup cg_reset with function sample(int s_phase);
    cp_phase : coverpoint s_phase {
      bins idle = {0}; bins queued = {1}; bins between_bursts = {2}; bins reading = {3}; bins writing = {4};
    }
  endgroup

  longint unsigned n_xfer, n_burst, n_reg, n_start_req, n_arb, n_irq, n_reset;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_xfer = new(); cg_burst = new(); cg_reg = new(); cg_start_req = new();
    cg_arb = new(); cg_irq = new(); cg_reset = new();
  endfunction

  function void sample_end(dma_xfer x, bit is_err, dma_seen_e seen, bit irq_en, bit mask, longint unsigned lat);
    int o, p, pos = -1;
    bit c4 = ((x.src % 4096) + x.len > 4096) || ((x.dst % 4096) + x.len > 4096);
    if (x.len == 0) o = O_ZERO;
    else if (!x.axi_error) o = O_DONE;
    else if (x.err_on_read) o = (x.err_resp == 2'b11) ? O_R_DECERR : O_R_SLVERR;
    else o = (x.err_resp == 2'b11) ? O_B_DECERR : O_B_SLVERR;
    if (x.axi_error) pos = (x.err_on_read ? 0 : 2) + (x.err_burst != 0);
    case (seen)
      SEEN_CH_IRQ:     p = P_CH_IRQ;
      SEEN_DMA_IRQ:    p = P_DMA_IRQ;
      SEEN_STATUS:     p = P_STATUS;
      SEEN_IRQ_STATUS: p = P_IRQ_STATUS;
      default:         p = P_NEXT;
    endcase
    if ((irq_en && p != P_CH_IRQ) || (!irq_en && p == P_CH_IRQ) || (mask && !irq_en && p != P_DMA_IRQ)) p = P_BAD;
    n_xfer++;
    cg_xfer.sample(x.ch, x.how, x.block, x.len, c4, (x.len % BYTES) != 0, o, pos, p, irq_en, mask, lat);
  endfunction
  function void sample_burst(bit is_read, int unsigned beats, bit at4k, bit cross4k, int unsigned waitc, int unsigned outst);
    n_burst++;
    cg_burst.sample(is_read, beats, at4k, cross4k, waitc, outst);
  endfunction
  function void sample_reg(logic [11:0] a, bit wr, logic [31:0] d);
    int r, c = int'(a[11:8]);
    logic [7:0] off = a[7:0];
    if (a[11:8] == 4'hF) r = (off == 8'h00) ? R_G_IRQ_STATUS : (off == 8'h04) ? R_G_IRQ_MASK : R_G_RSVD;
    else if (c >= N_CH) r = R_BEYOND;
    else case (off)
      8'h00: r = R_C_CTRL;   8'h04: r = R_C_LEN;    8'h08: r = R_C_SRC;
      8'h0C: r = R_C_DST;    8'h10: r = R_C_STATUS; 8'h14: r = R_C_SYNC;
      default: r = R_C_RSVD;
    endcase
    n_reg++;
    cg_reg.sample(r, (c < N_CH) ? c : -1, wr);
  endfunction
  function void sample_start_req(bit en, dma_how_e how);
    n_start_req++;
    cg_start_req.sample(en, how);
  endfunction
  function void sample_grant(int n, bit wrap, int c);
    n_arb++;
    cg_arb.sample(n, wrap, c);
  endfunction
  function void sample_irq(bit dma, bit masked, bit any);
    n_irq++;
    cg_irq.sample(dma, masked, any);
  endfunction
  function void sample_reset(int phase);
    n_reset++;
    cg_reset.sample(phase);
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("DMA_COV", $sformatf({"cg_xfer=%0.1f%% (%0d) cg_burst=%0.1f%% (%0d) cg_reg=%0.1f%% (%0d) cg_start_req=%0.1f%% (%0d) ",
                                    "cg_arb=%0.1f%% (%0d) cg_irq=%0.1f%% (%0d) cg_reset=%0.1f%% (%0d)"},
              cg_xfer.get_inst_coverage(), n_xfer, cg_burst.get_inst_coverage(), n_burst,
              cg_reg.get_inst_coverage(), n_reg, cg_start_req.get_inst_coverage(), n_start_req,
              cg_arb.get_inst_coverage(), n_arb, cg_irq.get_inst_coverage(), n_irq,
              cg_reset.get_inst_coverage(), n_reset), UVM_NONE)
  endfunction
endclass
