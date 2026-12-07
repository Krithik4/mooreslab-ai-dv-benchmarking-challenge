// Functional coverage (MAS §12.2, §12.3; testplan "Coverage plan"). All
// samples come from observed traffic (monitors, scoreboard links). Bins are
// written out explicitly (Verilator drops cross ignore/illegal bins);
// illegal_bins mark shapes AXI4 or the MAS forbid, so a hit stops the run.

// Burst shapes per subordinate port width (§8.2, §12.2 "legal AxSIZE per port
// width"): one covergroup per width class, MAXSZ = log2(bytes per beat).
// Coverpoints: burst type (3 is reserved, A3.4.1); every legal size of this
// width (wider is illegal, §8.2); INCR lengths 1..256 with the §12.2 corners;
// WRAP 2/4/8/16 only; FIXED 1..16; start aligned to the size or not (A3.4.3);
// INCR end relative to its 4 KB page (last byte of the page, last 64 bytes,
// elsewhere; crossing is illegal).
`define FAB_CG_SHAPE(NAME, MAXSZ) \
  covergroup NAME with function sample(logic [1:0] s_burst, int s_beats, int s_size, bit s_unal, int s_4k); \
    cp_type : coverpoint s_burst { bins fixed = {0}; bins incr = {1}; bins wrap = {2}; illegal_bins reserved = {3}; } \
    cp_size : coverpoint s_size { bins s[] = {[0:MAXSZ]}; illegal_bins over_width = {[MAXSZ+1:7]}; } \
    x_type_size : cross cp_type, cp_size; \
    cp_incr_len : coverpoint s_beats iff (s_burst == 1) { \
      bins one = {1}; bins two = {2}; bins short_ = {[3:15]}; bins sixteen = {16}; bins long_ = {[17:255]}; bins max = {256}; } \
    cp_wrap_len : coverpoint s_beats iff (s_burst == 2) { \
      bins two = {2}; bins four = {4}; bins eight = {8}; bins sixteen = {16}; \
      illegal_bins not_pow2 = {1, 3, [5:7], [9:15], [17:256]}; } \
    cp_fixed_len : coverpoint s_beats iff (s_burst == 0) { \
      bins one = {1}; bins mid = {[2:15]}; bins sixteen = {16}; illegal_bins over_16 = {[17:256]}; } \
    cp_align : coverpoint s_unal { bins aligned = {0}; bins unaligned = {1}; } \
    cp_4k : coverpoint s_4k iff (s_burst == 1) { bins page_end = {0}; bins near_end = {1}; bins mid_page = {2}; \
      illegal_bins crosses = {3}; } \
  endgroup

class fab_coverage extends uvm_component;
  `uvm_component_utils(fab_coverage)

  // Routing (§6, §12.2): every source to every manager and the unmapped
  // region, both directions; window edges (lowest / highest 1 MB).
  covergroup cg_route with function sample(int s_src, int s_win, bit s_wr, int s_edge);
    cp_src : coverpoint s_src { bins port[] = {[0:S_COUNT-1]}; }
    cp_dst : coverpoint s_win { bins mgr[] = {[0:M_COUNT-1]}; bins unmapped = {-1}; }
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_edge : coverpoint s_edge { bins low = {0}; bins interior = {1}; bins high = {2}; }
    x_matrix : cross cp_src, cp_dst, cp_dir;              // 6 x 4 x 2
    x_edge : cross cp_dst, cp_edge;                       // each window's edges
  endgroup

  `FAB_CG_SHAPE(cg_shape_128, 4)
  `FAB_CG_SHAPE(cg_shape_256, 5)
  `FAB_CG_SHAPE(cg_shape_512, 6)

  // Attributes forwarded to the target (§2, Appendix A).
  covergroup cg_attr with function sample(bit s_wr, bit s_lock, int s_prot, int s_qos, bit s_mod);
    cp_dir  : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_lock : coverpoint s_lock { bins normal = {0}; bins exclusive = {1}; }
    cp_prot : coverpoint s_prot { bins p[] = {[0:7]}; }
    cp_qos  : coverpoint s_qos { bins zero = {0}; bins mid = {[1:14]}; bins max = {15}; }
    cp_mod  : coverpoint s_mod { bins non_modifiable = {0}; bins modifiable = {1}; }
    x_lock_dir : cross cp_lock, cp_dir;
  endgroup

  // Width conversion (§9, §12.2) on the adapted ports 2/3/4: path taken at
  // the manager port, modifiable or not, full or narrow size, alignment,
  // partial strobes.
  covergroup cg_convert with function sample(int s_port, bit s_merged, bit s_mod, bit s_full, bit s_unal,
                                             bit s_wr, bit s_partial);
    cp_port : coverpoint s_port { bins p2 = {2}; bins p3 = {3}; bins p4 = {4}; }
    cp_path : coverpoint s_merged { bins passthrough = {0}; bins merged = {1}; }
    cp_mod  : coverpoint s_mod { bins non_modifiable = {0}; bins modifiable = {1}; }
    cp_full : coverpoint s_full { bins narrow_size = {0}; bins full_size = {1}; }
    cp_unal : coverpoint s_unal { bins aligned = {0}; bins unaligned = {1}; }
    cp_strb : coverpoint s_partial iff (s_wr) { bins full_strobes = {0}; bins partial_strobes = {1}; }
    x_port_path : cross cp_port, cp_path;
    x_port_mod  : cross cp_port, cp_mod;
    x_port_full : cross cp_port, cp_full;
    x_port_unal : cross cp_port, cp_unal;
    x_port_strb : cross cp_port, cp_strb;
  endgroup

  // Responses observed at the initiator (§8.4, §6): who produced them.
  covergroup cg_resp with function sample(int s_kind, bit s_wr, int s_win);
    cp_kind : coverpoint s_kind { bins okay = {0}; bins exokay = {1}; bins slverr = {2}; bins target_decerr = {3};
                                  bins fabric_decerr = {4}; }
    cp_dir  : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    x_kind_dir : cross cp_kind, cp_dir;
    // Target errors from every manager.
    cp_err_win : coverpoint s_win iff (s_kind == 2 || s_kind == 3) { bins mgr[] = {[0:M_COUNT-1]}; }
  endgroup

  // IDs (§10): every 4-bit ID from every source at the managers; the same ID
  // outstanding more than once on a port; the same ID from several ports
  // outstanding at one manager.
  covergroup cg_id with function sample(int s_id, int s_src, int s_same_port, int s_other_srcs, bit s_wr);
    cp_id  : coverpoint s_id { bins ids[] = {[0:15]}; }
    cp_src : coverpoint s_src { bins port[] = {[0:S_COUNT-1]}; }
    x_id_src : cross cp_id, cp_src;                        // 96
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_same_port : coverpoint s_same_port { bins none = {0}; bins one = {1}; bins two_plus = {[2:$]}; }
    cp_other_srcs : coverpoint s_other_srcs { bins alone = {0}; bins shared = {[1:$]}; }
    x_same_dir : cross cp_same_port, cp_dir;
    x_shared_dir : cross cp_other_srcs, cp_dir;
  endgroup

  // Concurrency and timing per transaction at the initiator (§8.3, §12.3).
  covergroup cg_conc with function sample(bit s_wide, int s_outst, bit s_wr, bit s_ooo, bit s_wfirst,
                                          bit s_ilv, int s_wait, int s_lat);
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    // Accepted while others of the same direction were outstanding.
    // Others outstanding when accepted. The crossbar configuration (2 ID
    // threads per port, 4 issued per manager) allows at most 8 per port, so
    // at most 7 others (testplan D9).
    cp_outst_wide : coverpoint s_outst iff (s_wide) { bins zero = {0}; bins one = {1}; bins two_3 = {[2:3]};
                                                     bins four_7 = {[4:7]}; }
    cp_outst_adapted : coverpoint s_outst iff (!s_wide) { bins zero = {0}; bins some = {[1:$]}; }
    x_outst_dir : cross cp_outst_wide, cp_dir;
    cp_ooo : coverpoint s_ooo { bins in_order = {0}; bins out_of_order = {1}; }
    x_ooo_dir : cross cp_ooo, cp_dir;
    cp_wfirst : coverpoint s_wfirst iff (s_wr) { bins aw_first = {0}; bins w_first = {1}; }
    cp_ilv : coverpoint s_ilv iff (!s_wr) { bins contiguous = {0}; bins interleaved = {1}; }
    cp_wait : coverpoint s_wait { bins immediate = {0}; bins short_ = {[1:3]}; bins mid_4_15 = {[4:15]}; bins long_ = {[16:$]}; }
    cp_lat  : coverpoint s_lat { bins fast = {[0:15]}; bins mid_16_63 = {[16:63]}; bins slow = {[64:255]}; bins very_slow = {[256:$]}; }
    x_wait_dir : cross cp_wait, cp_dir;
    x_lat_dir : cross cp_lat, cp_dir;
  endgroup

  // Manager side: burst type and path per manager and direction.
  covergroup cg_mgr with function sample(int s_mgr, bit s_wr, logic [1:0] s_burst, bit s_lock);
    cp_mgr  : coverpoint s_mgr { bins m[] = {[0:M_COUNT-1]}; }
    cp_dir  : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_type : coverpoint s_burst { bins fixed = {0}; bins incr = {1}; bins wrap = {2}; illegal_bins reserved = {3}; }
    cp_lock : coverpoint s_lock { bins normal = {0}; bins exclusive = {1}; }
    x_mgr_dir_type : cross cp_mgr, cp_dir, cp_type;
    x_mgr_lock : cross cp_mgr, cp_lock;
  endgroup

  // Arbitration (§11, §12.2): requests of other ports that reached the same
  // manager first, for requests from an otherwise idle port; flows 3-5
  // (ports 2, 3, 4) contending on M1.
  covergroup cg_arb with function sample(int s_mgr, bit s_wr, int s_others, int s_src);
    cp_mgr : coverpoint s_mgr { bins m[] = {[0:M_COUNT-1]}; }
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    // Requests of other ports that reached this manager first. One round-robin
    // round has at most 5 other ports; the scoreboard's starvation bound is two
    // rounds, 2 * (S_COUNT - 1) = 10 (§11). Beyond it is a failure.
    cp_others : coverpoint s_others {
      bins none = {0}; bins few = {[1:2]}; bins several = {[3:5]};
      bins near_bound = {[6:2*(S_COUNT-1)]};
      illegal_bins over_bound = {[2*(S_COUNT-1)+1:$]};
    }
    // Per manager: within one round (none, few, several). near_bound is a
    // fabric-wide goal: with round-robin a waiting request normally passes
    // within one round, and more only arises where several multi-ID flows
    // converge (manager 1 in the §7 flows), so it is not required per manager.
    cp_others_round : coverpoint s_others { bins none = {0}; bins few = {[1:2]}; bins several = {[3:5]}; }
    x_mgr_others : cross cp_mgr, cp_others_round;
    cp_flow345 : coverpoint s_src iff (s_mgr == 1 && s_others > 0) { bins p2 = {2}; bins p3 = {3}; bins p4 = {4}; }
  endgroup

  // Reset in mid-traffic (§12.3): what was outstanding at the initiators.
  covergroup cg_reset with function sample(int s_kind);
    cp_kind : coverpoint s_kind { bins idle = {0}; bins reads = {1}; bins writes = {2}; bins both = {3}; }
  endgroup

  int unsigned n_sub, n_link, n_arb, n_reset, n_s128, n_s256, n_s512, n_conv;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_route = new(); cg_shape_128 = new(); cg_shape_256 = new(); cg_shape_512 = new();
    cg_attr = new(); cg_convert = new(); cg_resp = new(); cg_id = new(); cg_conc = new();
    cg_mgr = new(); cg_arb = new(); cg_reset = new();
  endfunction

  // Per completed subordinate transaction.
  function void sample_sub(fab_txn t, int win, bit merged);
    int dwb = S_DW[t.port] / 8;
    int edge_ = 1, kind, k4 = 2;
    logic [ADDR_W-1:0] off = (win < 0) ? t.addr - 40'hC0_0000_0000 : t.addr % WIN_SIZE;
    bit partial = 0, unal = (t.addr % (1 << t.size)) != 0;
    n_sub++;
    if (off < FAB_EDGE) edge_ = 0; else if (off >= WIN_SIZE - FAB_EDGE) edge_ = 2;
    cg_route.sample(t.port, win, t.is_write, edge_);
    if (t.burst == 2'b01) begin
      longint unsigned end_off = ((t.addr & ~ADDR_W'((1 << t.size) - 1)) % 4096) + (longint'(t.beats()) << t.size);
      k4 = (end_off > 4096) ? 3 : (end_off == 4096) ? 0 : (end_off > 4096 - 64) ? 1 : 2;
    end
    case (dwb)
      16: begin n_s128++; cg_shape_128.sample(t.burst, t.beats(), t.size, unal, k4); end
      32: begin n_s256++; cg_shape_256.sample(t.burst, t.beats(), t.size, unal, k4); end
      default: begin n_s512++; cg_shape_512.sample(t.burst, t.beats(), t.size, unal, k4); end
    endcase
    cg_attr.sample(t.is_write, t.lock, t.prot, t.qos, t.cache[1]);
    if (t.is_write) foreach (t.strb[i]) if (t.strb[i] != fab_burst::lanes(
        fab_burst::beat_addr(t.addr, t.size, t.len, t.burst, i), t.size, dwb)) partial = 1;
    if (dwb < MAX_SB) begin
      n_conv++;
      cg_convert.sample(t.port, merged, t.cache[1], (1 << t.size) == dwb, unal, t.is_write, partial);
    end
    case (t.resp.size() ? t.resp[0] : 2'b00)
      2'b01: kind = 1;
      2'b10: kind = 2;
      2'b11: kind = (win < 0) ? 4 : 3;
      default: kind = 0;
    endcase
    cg_resp.sample(kind, t.is_write, win);
    cg_conc.sample(dwb == MAX_SB, int'(t.outst_at_req), t.is_write, t.ooo, t.w_before_aw, t.interleaved,
                   int'(t.req_wait), int'(t.t_done - t.t_req));
  endfunction
  // Per subordinate -> manager link.
  function void sample_link(fab_txn s, fab_txn m, bit merged, int other_srcs);
    n_link++;
    cg_id.sample(int'(s.id[3:0]), s.port, int'(s.same_id_at_req), other_srcs, s.is_write);
    cg_mgr.sample(m.port, m.is_write, m.burst, m.lock);
  endfunction
  function void sample_arb(int mgr, bit wr, int others, int src);
    n_arb++;
    cg_arb.sample(mgr, wr, others, src);
  endfunction
  function void sample_reset(int kind);
    n_reset++;
    cg_reset.sample(kind);
  endfunction

  // One line per covergroup: FCOV <name> samples=<n> pct=<p> (this run only;
  // the regression total comes from the merged database, `make cov-summary`).
  function void fcov_line(string name, int unsigned n, real pct);
    `uvm_info("FAB_COV", $sformatf("FCOV fab_cov.%s samples=%0d pct=%0.1f", name, n, pct), UVM_NONE)
  endfunction
  function void report_phase(uvm_phase phase);
    fcov_line("cg_route", n_sub, cg_route.get_inst_coverage());
    fcov_line("cg_shape_128", n_s128, cg_shape_128.get_inst_coverage());
    fcov_line("cg_shape_256", n_s256, cg_shape_256.get_inst_coverage());
    fcov_line("cg_shape_512", n_s512, cg_shape_512.get_inst_coverage());
    fcov_line("cg_attr", n_sub, cg_attr.get_inst_coverage());
    fcov_line("cg_convert", n_conv, cg_convert.get_inst_coverage());
    fcov_line("cg_resp", n_sub, cg_resp.get_inst_coverage());
    fcov_line("cg_conc", n_sub, cg_conc.get_inst_coverage());
    fcov_line("cg_id", n_link, cg_id.get_inst_coverage());
    fcov_line("cg_mgr", n_link, cg_mgr.get_inst_coverage());
    fcov_line("cg_arb", n_arb, cg_arb.get_inst_coverage());
    fcov_line("cg_reset", n_reset, cg_reset.get_inst_coverage());
  endfunction
endclass
