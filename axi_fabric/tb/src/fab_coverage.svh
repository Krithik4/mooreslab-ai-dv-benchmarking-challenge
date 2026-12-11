// Functional coverage (MAS §12.2, §12.3; testplan "Coverage plan"). All
// samples come from observed traffic (monitors, scoreboard links). Bins are
// written out explicitly (Verilator drops cross ignore/illegal bins);
// illegal_bins mark shapes AXI4 or the MAS forbid, so a hit stops the run.
// Correctness checks live in the scoreboard and the SVA; this component only
// counts. Each covergroup header states its Vacuity (which samples count).

// Burst shapes per subordinate port width (§8.2, §12.2 "legal AxSIZE per port
// width"): one covergroup per width class, MAXSZ = log2(bytes per beat).
// Coverpoints: burst type (3 is reserved, A3.4.1); every legal size of this
// width (wider is illegal, §8.2); INCR lengths 1..256 with the §12.2 corners;
// WRAP 2/4/8/16 only, and always size-aligned (A3.4.1; unaligned is illegal);
// FIXED 1..16; start aligned to the size or not (A3.4.3);
// INCR end relative to its 4 KB page (last byte of the page, last 64 bytes,
// elsewhere; crossing is illegal).
// Vacuity: every completed subordinate transaction of a port of this width.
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
    cp_wrap_align : coverpoint s_unal iff (s_burst == 2) { bins aligned = {0}; illegal_bins unaligned = {1}; } \
    cp_4k : coverpoint s_4k iff (s_burst == 1) { bins page_end = {0}; bins near_end = {1}; bins mid_page = {2}; \
      illegal_bins crosses = {3}; } \
  endgroup

class fab_coverage extends uvm_component;
  `uvm_component_utils(fab_coverage)

  // Routing (§6, §12.2): every source to every manager and the unmapped
  // region, both directions; window edges (lowest / highest 1 MB).
  // Vacuity: every completed subordinate transaction.
  covergroup cg_route with function sample(int s_src, int s_win, bit s_wr, int s_edge, int s_line);
    cp_src : coverpoint s_src { bins port[] = {[0:S_COUNT-1]}; }
    cp_dst : coverpoint s_win { bins mgr[] = {[0:M_COUNT-1]}; bins unmapped = {-1}; }
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_edge : coverpoint s_edge { bins low = {0}; bins interior = {1}; bins high = {2}; }
    x_matrix : cross cp_src, cp_dst, cp_dir;              // 6 x 4 x 2
    x_edge : cross cp_dst, cp_edge;                       // each window's edges
    // Exact window boundaries (§12.2): the access touches the first or the
    // last 64-byte line of a mapped window (the window's lowest and highest
    // addresses). Vacuity: mapped accesses at either end only.
    cp_win_mapped : coverpoint s_win iff (s_line != 1) { bins mgr[] = {[0:M_COUNT-1]}; }
    cp_line : coverpoint s_line iff (s_win >= 0) { bins first_line = {0}; bins last_line = {2}; }
    x_line : cross cp_win_mapped, cp_line;                // each window's first and last line
  endgroup

  `FAB_CG_SHAPE(cg_shape_128, 4)
  `FAB_CG_SHAPE(cg_shape_256, 5)
  `FAB_CG_SHAPE(cg_shape_512, 6)

  // Attributes forwarded to the target (§2, Appendix A).
  // Vacuity: every completed subordinate transaction.
  covergroup cg_attr with function sample(bit s_wr, bit s_lock, int s_prot, int s_qos, bit s_mod, int s_cache, int s_src);
    cp_dir  : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_lock : coverpoint s_lock { bins normal = {0}; bins exclusive = {1}; }
    // Exclusive accesses (A7.2) from every source port, the width-adapted
    // ports 2/3/4 included, per direction (FAB-REQ-012).
    cp_src  : coverpoint s_src { bins port[] = {[0:S_COUNT-1]}; }
    x_lock_src_dir : cross cp_lock, cp_src, cp_dir;
    cp_prot : coverpoint s_prot { bins p[] = {[0:7]}; }
    cp_qos  : coverpoint s_qos { bins zero = {0}; bins mid = {[1:14]}; bins max = {15}; }
    cp_mod  : coverpoint s_mod { bins non_modifiable = {0}; bins modifiable = {1}; }
    x_lock_dir : cross cp_lock, cp_dir;
    // AxCACHE: each of the ten AXI4 memory-type encodings (Table A4-5); the
    // six reserved ones (allocate bits with Modifiable clear) are illegal.
    cp_cache : coverpoint s_cache { bins legal[] = {0, 1, 2, 3, 6, 7, 10, 11, 14, 15};
                                    illegal_bins reserved = {4, 5, 8, 9, 12, 13}; }
    x_cache_dir : cross cp_cache, cp_dir;
  endgroup

  // Write strobes, per W beat (A3.4.3, §9 byte-for-byte), at every
  // subordinate port (codes 0-5) and every manager port (6-8): the shape of
  // WSTRB relative to the beat's valid byte lanes. A strobe outside the valid
  // lanes is illegal (on a manager port that is the fabric's error).
  // Vacuity: every W beat of a completed write (subordinate side) and of its
  // manager-side write.
  localparam int SH_NONE = 0, SH_SINGLE = 1, SH_PARTIAL = 2, SH_SPARSE = 3, SH_FULL = 4, SH_OUTSIDE = 5;
  covergroup cg_wstrb with function sample(int s_pc, int s_shape);
    cp_port  : coverpoint s_pc { bins sub[] = {[0:S_COUNT-1]}; bins mgr[] = {[S_COUNT:S_COUNT+M_COUNT-1]}; }
    cp_shape : coverpoint s_shape { bins none = {SH_NONE}; bins single = {SH_SINGLE}; bins contiguous_partial = {SH_PARTIAL};
                                    bins sparse = {SH_SPARSE}; bins full = {SH_FULL}; illegal_bins outside_lanes = {SH_OUTSIDE}; }
    x_port_shape : cross cp_port, cp_shape;
  endgroup
  // Activity of each 4-byte lane group (32 bits of data) on every port:
  // code port*16 + group; a port has (data width / 32) groups. cp_group:
  // the group written (a strobe set in it) at least once. x_group_shape: the
  // group's WSTRB shape within its valid lanes, per group: none strobed,
  // some, all (§9 WSTRB steering per lane group).
  // Vacuity: every W beat (as cg_wstrb); per beat, only the groups that hold
  // a valid lane of that beat.
  covergroup cg_wlanes with function sample(int s_code, int s_shape);
    cp_shape : coverpoint s_shape { bins none = {0}; bins partial = {1}; bins full = {2}; }
    cp_group_all : coverpoint s_code {
      bins p0[] = {[0*16 : 0*16 + S_DW[0]/32 - 1]};  bins p1[] = {[1*16 : 1*16 + S_DW[1]/32 - 1]};
      bins p2[] = {[2*16 : 2*16 + S_DW[2]/32 - 1]};  bins p3[] = {[3*16 : 3*16 + S_DW[3]/32 - 1]};
      bins p4[] = {[4*16 : 4*16 + S_DW[4]/32 - 1]};  bins p5[] = {[5*16 : 5*16 + S_DW[5]/32 - 1]};
      bins m0[] = {[6*16 : 6*16 + 15]};  bins m1[] = {[7*16 : 7*16 + 15]};  bins m2[] = {[8*16 : 8*16 + 15]};
    }
    x_group_shape : cross cp_group_all, cp_shape;
    cp_group : coverpoint s_code iff (s_shape != 0) {
      bins p0[] = {[0*16 : 0*16 + S_DW[0]/32 - 1]};  bins p1[] = {[1*16 : 1*16 + S_DW[1]/32 - 1]};
      bins p2[] = {[2*16 : 2*16 + S_DW[2]/32 - 1]};  bins p3[] = {[3*16 : 3*16 + S_DW[3]/32 - 1]};
      bins p4[] = {[4*16 : 4*16 + S_DW[4]/32 - 1]};  bins p5[] = {[5*16 : 5*16 + S_DW[5]/32 - 1]};
      bins m0[] = {[6*16 : 6*16 + 15]};  bins m1[] = {[7*16 : 7*16 + 15]};  bins m2[] = {[8*16 : 8*16 + 15]};
    }
  endgroup

  // Read response mix per burst at the initiator, for mapped reads (§8.4: the
  // target's per-beat RRESP is passed through; A3.4.4 lets it differ per
  // beat): all beats OKAY/EXOKAY, mixed, all error; on wide and adapted
  // ports and from every manager; where the first error of a mixed burst is.
  // Vacuity: completed reads to a mapped window with at least one R beat.
  covergroup cg_resp_mix with function sample(bit s_wide, int s_win, int s_mix, int s_epos);
    cp_mix  : coverpoint s_mix { bins all_okay = {0}; bins mixed = {1}; bins all_error = {2}; }
    cp_cls  : coverpoint s_wide { bins adapted = {0}; bins wide = {1}; }
    cp_win  : coverpoint s_win { bins mgr[] = {[0:M_COUNT-1]}; }
    x_mix_cls : cross cp_mix, cp_cls;
    x_mix_win : cross cp_mix, cp_win;
    cp_epos : coverpoint s_epos iff (s_mix == 1) { bins first_beat = {0}; bins middle = {1}; bins last_beat = {2}; }
  endgroup

  // Timing per transaction at the initiator (§8.3, §12.3), from the monitor:
  // gap since the previous request of that direction; largest gap between
  // two data beats; cycles the data and the B waited for READY; requests of
  // the other direction outstanding; burst-type transition from the previous
  // request; burst length class against request wait and completion overhead.
  // Vacuity: every completed subordinate transaction; cp_gap only when a
  // previous request of that direction exists (gap > 0), cp_bgap only for
  // bursts of more than one beat.
  covergroup cg_time with function sample(bit s_wr, int s_gap, int s_bgap, int s_dstall, int s_rstall, int s_other,
                                          int s_trans, int s_cls, int s_wait, int s_ovh, logic [1:0] s_burst);
    cp_dir    : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    // Gap since the previous request of the same direction. AXI and the MAS
    // allow back-to-back requests; this RTL's address stage accepts at most
    // one per direction every 4 cycles (testplan D13), which is a property
    // of the implementation, not a requirement. Gaps of 1-3 cycles are
    // therefore ignore_bins (neither a goal nor an error), and the smallest
    // gap seen is reported (min_gap= on the FCOV cg_time line) so a change
    // in pacing is visible.
    cp_gap    : coverpoint s_gap iff (s_gap > 0) { ignore_bins back_to_back = {[1:3]}; bins min_gap = {4};
                                                   bins short_ = {[5:8]}; bins long_ = {[9:$]}; }
    x_gap_dir : cross cp_gap, cp_dir;
    cp_bgap   : coverpoint s_bgap iff (s_cls > 0) { bins streaming = {1}; bins short_ = {[2:3]}; bins long_ = {[4:$]}; }
    x_bgap_dir : cross cp_bgap, cp_dir;
    cp_dstall : coverpoint s_dstall { bins none = {0}; bins short_ = {[1:3]}; bins long_ = {[4:$]}; }
    x_dstall_dir : cross cp_dstall, cp_dir;
    cp_bstall : coverpoint s_rstall iff (s_wr) { bins none = {0}; bins short_ = {[1:3]}; bins long_ = {[4:$]}; }
    cp_other  : coverpoint s_other { bins alone = {0}; bins overlapped = {[1:$]}; }
    x_other_dir : cross cp_other, cp_dir;
    // prev*3 + cur with FIXED = 0, INCR = 1, WRAP = 2.
    cp_trans  : coverpoint s_trans iff (s_trans >= 0) { bins t[] = {[0:8]}; }
    x_trans_dir : cross cp_trans, cp_dir;
    cp_cls    : coverpoint s_cls { bins single = {0}; bins short_ = {1}; bins long_ = {2}; }
    cp_wait   : coverpoint s_wait { bins immediate = {0}; bins short_ = {[1:3]}; bins long_ = {[4:$]}; }
    cp_ovh    : coverpoint s_ovh { bins low = {[0:15]}; bins mid = {[16:63]}; bins high = {[64:$]}; }
    x_cls_wait : cross cp_cls, cp_wait;
    x_cls_ovh  : cross cp_cls, cp_ovh;
    // Burst type against data back-pressure and request wait (§8.2, §12.3):
    // FIXED, INCR and WRAP each seen stalled and waiting.
    cp_type   : coverpoint s_burst { bins fixed = {2'b00}; bins incr = {2'b01}; bins wrap = {2'b10}; }
    cp_dstall_any : coverpoint s_dstall { bins none = {0}; bins stalled = {[1:$]}; }
    cp_wait_any   : coverpoint s_wait { bins immediate = {0}; bins waited = {[1:$]}; }
    x_type_dstall : cross cp_type, cp_dstall_any;
    x_type_wait   : cross cp_type, cp_wait_any;
  endgroup

  // Width conversion (§9, §12.2) on the adapted ports 2/3/4: path taken at
  // the manager port, modifiable or not, full or narrow size, alignment,
  // partial strobes. Vacuity: completed transactions of ports 2/3/4.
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
  // Vacuity: every completed subordinate transaction (first response beat).
  covergroup cg_resp with function sample(int s_kind, bit s_wr, int s_win, int s_beats);
    cp_kind : coverpoint s_kind { bins okay = {0}; bins exokay = {1}; bins slverr = {2}; bins target_decerr = {3};
                                  bins fabric_decerr = {4}; }
    cp_dir  : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    x_kind_dir : cross cp_kind, cp_dir;
    // Target errors from every manager.
    cp_err_win : coverpoint s_win iff (s_kind == 2 || s_kind == 3) { bins mgr[] = {[0:M_COUNT-1]}; }
    // The fabric's own DECERR responder (§6) by burst length: it must answer
    // every beat (B after the last W; one R per beat with RLAST on the last).
    // Vacuity: fabric DECERR (unmapped) only.
    cp_decerr_len : coverpoint s_beats iff (s_kind == 4) {
      bins single = {1}; bins short_ = {[2:16]}; bins long_ = {[17:64]}; bins very_long = {[65:256]};
    }
    x_decerr_len_dir : cross cp_decerr_len, cp_dir;
  endgroup

  // IDs (§10): every 4-bit ID from every source at the managers; the same ID
  // outstanding more than once on a port; the same ID from several ports
  // outstanding at one manager. Vacuity: every subordinate -> manager link.
  covergroup cg_id with function sample(int s_id, int s_src, int s_same_port, int s_other_srcs, bit s_wr, int s_other_win);
    cp_id  : coverpoint s_id { bins ids[] = {[0:15]}; }
    cp_src : coverpoint s_src { bins port[] = {[0:S_COUNT-1]}; }
    x_id_src : cross cp_id, cp_src;                        // 96
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_same_port : coverpoint s_same_port { bins none = {0}; bins one = {1}; bins two_plus = {[2:$]}; }
    cp_other_srcs : coverpoint s_other_srcs { bins alone = {0}; bins shared = {[1:$]}; }
    x_same_dir : cross cp_same_port, cp_dir;
    x_shared_dir : cross cp_other_srcs, cp_dir;
    // §10, A5.3: the same ID from one port outstanding to two destinations at
    // once (the fabric must return that ID's responses in request order).
    cp_other_win : coverpoint s_other_win { bins one_destination = {0}; bins two_destinations = {[1:$]}; }
    x_other_win_dir : cross cp_other_win, cp_dir;
  endgroup

  // Concurrency and timing per transaction at the initiator (§8.3, §12.3).
  // Vacuity: every completed subordinate transaction; cp_outst_wide on the
  // 512-bit ports, cp_outst_adapted on ports 2/3/4.
  covergroup cg_conc with function sample(bit s_wide, int s_outst, bit s_wr, bit s_ooo, bit s_wfirst,
                                          bit s_ilv, int s_wait, int s_lat);
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    // Accepted while others of the same direction were outstanding.
    // Others outstanding when accepted. The crossbar configuration (2 ID
    // threads per port, 4 issued per manager) allows at most 8 per port, so
    // at most 7 others (testplan D9; the bound itself is checked in the
    // scoreboard, FAB_SB_BOUND).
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
  // Vacuity: every subordinate -> manager link (the manager-side request).
  covergroup cg_mgr with function sample(int s_mgr, bit s_wr, logic [1:0] s_burst, bit s_lock, int s_size, int s_beats);
    cp_mgr  : coverpoint s_mgr { bins m[] = {[0:M_COUNT-1]}; }
    cp_dir  : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_type : coverpoint s_burst { bins fixed = {0}; bins incr = {1}; bins wrap = {2}; illegal_bins reserved = {3}; }
    cp_lock : coverpoint s_lock { bins normal = {0}; bins exclusive = {1}; }
    x_mgr_dir_type : cross cp_mgr, cp_dir, cp_type;
    x_mgr_lock : cross cp_mgr, cp_lock;
    cp_size : coverpoint s_size { bins s[] = {[0:6]}; illegal_bins over_width = {7}; }
    cp_len  : coverpoint s_beats { bins single = {1}; bins short_ = {[2:16]}; bins long_ = {[17:256]}; }
    x_mgr_size : cross cp_mgr, cp_size;
    x_mgr_len  : cross cp_mgr, cp_len;
  endgroup

  // Arbitration (§11, §12.2): requests of other ports that reached the same
  // manager first, for requests from an otherwise idle port; flows 3-5
  // (ports 2, 3, 4) contending on M1. Vacuity: requests from a port with
  // nothing else outstanding in that direction (the starvation check's own
  // condition).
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

  // Manager-side issue depth (§8.3: at most 4 issued per manager and
  // direction): transactions outstanding at the manager when one more is
  // issued, counting the new one. Depth 5 or more is the FAB-BUG-005 symptom,
  // reported by a_issue_limit (and counted while waived), so it is ignored
  // here rather than illegal. Vacuity: every manager-side request.
  covergroup cg_issue with function sample(int s_mgr, bit s_wr, int s_depth);
    cp_mgr : coverpoint s_mgr { bins m[] = {[0:M_COUNT-1]}; }
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_depth : coverpoint s_depth {
      bins one = {1}; bins two = {2}; bins three = {3}; bins at_limit = {4};
      ignore_bins over_limit_bug005 = {[5:$]};
    }
    x_mgr_depth : cross cp_mgr, cp_depth;
    x_dir_depth : cross cp_dir, cp_depth;
  endgroup

  // Reset in mid-traffic (§12.3): what was outstanding at the initiators.
  // Vacuity: every reset pulse the tests issue.
  covergroup cg_reset with function sample(int s_kind);
    cp_kind : coverpoint s_kind { bins idle = {0}; bins reads = {1}; bins writes = {2}; bins both = {3}; }
  endgroup

  int unsigned n_sub, n_link, n_arb, n_reset, n_issue, n_s128, n_s256, n_s512, n_conv, n_wbeat, n_rmix, n_wlanes;
  int          min_gap = -1;                 // smallest request gap seen (D13), reported

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_route = new(); cg_shape_128 = new(); cg_shape_256 = new(); cg_shape_512 = new();
    cg_attr = new(); cg_convert = new(); cg_resp = new(); cg_id = new(); cg_conc = new();
    cg_mgr = new(); cg_arb = new(); cg_reset = new(); cg_issue = new();
    cg_wstrb = new(); cg_wlanes = new(); cg_resp_mix = new(); cg_time = new();
  endfunction

  // Shape of one beat's WSTRB s against its valid lanes ln.
  static function int strb_shape(logic [MAX_SB-1:0] s, logic [MAX_SB-1:0] ln);
    bit [MAX_SB-1:0] v = s, low;
    if ((s & ~ln) != '0) return SH_OUTSIDE;
    if (s == '0) return SH_NONE;
    if (s == ln) return SH_FULL;
    if ($countones(s) == 1) return SH_SINGLE;
    low = v & (~v + 1'b1);
    return (((v + low) & v) == '0) ? SH_PARTIAL : SH_SPARSE;   // one contiguous run, or several
  endfunction
  // Every W beat of a write seen at a port with dwb byte lanes (port code pc).
  function void sample_wbeats(fab_txn w, int pc, int dwb);
    for (int i = 0; i < w.strb.size() && i < w.beats(); i++) begin
      logic [MAX_SB-1:0] ln = fab_burst::lanes(fab_burst::beat_addr(w.addr, w.size, w.len, w.burst, i), w.size, dwb);
      n_wbeat++;
      cg_wstrb.sample(pc, strb_shape(w.strb[i], ln));
      for (int g = 0; g < dwb / 4; g++) begin
        logic [3:0] v = ln[g*4 +: 4], st = w.strb[i][g*4 +: 4] & v;
        if (v != 0) begin
          cg_wlanes.sample(pc * 16 + g, (st == 0) ? 0 : (st == v) ? 2 : 1);
          n_wlanes++;
        end
      end
    end
  endfunction

  // Per completed subordinate transaction.
  function void sample_sub(fab_txn t, int win, bit merged);
    int dwb = S_DW[t.port] / 8;
    int edge_ = 1, kind, k4 = 2;
    logic [ADDR_W-1:0] off = (win < 0) ? t.addr - 40'hC0_0000_0000 : t.addr % WIN_SIZE;
    bit partial = 0, unal = (t.addr % (1 << t.size)) != 0;
    n_sub++;
    if (off < FAB_EDGE) edge_ = 0; else if (off >= WIN_SIZE - FAB_EDGE) edge_ = 2;
    begin
      // 0: starts in the window's first 64-byte line; 2: reaches its last; 1: neither.
      longint unsigned last = longint'(off) + longint'(t.beats()) * (longint'(1) << t.size) - 1;
      int line = (off < 64) ? 0 : (last >= longint'(WIN_SIZE) - 64) ? 2 : 1;
      cg_route.sample(t.port, win, t.is_write, edge_, line);
    end
    if (t.burst == 2'b01) begin
      longint unsigned end_off = ((t.addr & ~ADDR_W'((1 << t.size) - 1)) % 4096) + (longint'(t.beats()) << t.size);
      k4 = (end_off > 4096) ? 3 : (end_off == 4096) ? 0 : (end_off > 4096 - 64) ? 1 : 2;
    end
    case (dwb)
      16: begin n_s128++; cg_shape_128.sample(t.burst, t.beats(), t.size, unal, k4); end
      32: begin n_s256++; cg_shape_256.sample(t.burst, t.beats(), t.size, unal, k4); end
      default: begin n_s512++; cg_shape_512.sample(t.burst, t.beats(), t.size, unal, k4); end
    endcase
    cg_attr.sample(t.is_write, t.lock, t.prot, t.qos, t.cache[1], int'(t.cache), t.port);
    if (t.is_write) begin
      sample_wbeats(t, t.port, dwb);
      if (t.peer != null && t.peer.done) sample_wbeats(t.peer, S_COUNT + t.peer.port, MAX_SB);
    end else if (win >= 0 && t.resp.size() != 0) begin
      int nerr = 0, first = -1;
      foreach (t.resp[i]) if (t.resp[i][1]) begin nerr++; if (first < 0) first = i; end
      n_rmix++;
      cg_resp_mix.sample(dwb == MAX_SB, win, (nerr == 0) ? 0 : (nerr == t.resp.size()) ? 2 : 1,
                         (first == 0) ? 0 : (first == t.resp.size() - 1) ? 2 : 1);
    end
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
    cg_resp.sample(kind, t.is_write, win, int'(t.beats()));
    cg_conc.sample(dwb == MAX_SB, int'(t.outst_at_req), t.is_write, t.ooo, t.w_before_aw, t.interleaved,
                   int'(t.req_wait), int'(t.t_done - t.t_req));
    if (t.req_gap > 0 && (min_gap < 0 || int'(t.req_gap) < min_gap)) min_gap = int'(t.req_gap);
    begin
      int cls = (t.beats() == 1) ? 0 : (t.beats() <= 16) ? 1 : 2;
      longint ovh = longint'(t.t_done - t.t_req) - longint'(t.beats());
      cg_time.sample(t.is_write, int'(t.req_gap), int'(t.beat_gap_max), int'(t.data_stall), int'(t.resp_stall),
                     int'(t.other_outst), t.has_prev ? int'(t.prev_burst) * 3 + int'(t.burst) : -1, cls,
                     int'(t.req_wait), (ovh < 0) ? 0 : int'(ovh), t.burst);
    end
  endfunction
  // Per subordinate -> manager link.
  function void sample_link(fab_txn s, fab_txn m, bit merged, int other_srcs);
    n_link++;
    cg_id.sample(int'(s.id[3:0]), s.port, int'(s.same_id_at_req), other_srcs, s.is_write, int'(s.same_id_other_win));
    cg_mgr.sample(m.port, m.is_write, m.burst, m.lock, int'(m.size), int'(m.beats()));
  endfunction
  function void sample_arb(int mgr, bit wr, int others, int src);
    n_arb++;
    cg_arb.sample(mgr, wr, others, src);
  endfunction
  function void sample_issue(int mgr, bit wr, int unsigned depth);
    n_issue++;
    cg_issue.sample(mgr, wr, int'(depth));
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
    fcov_line("cg_issue", n_issue, cg_issue.get_inst_coverage());
    fcov_line("cg_wstrb", n_wbeat, cg_wstrb.get_inst_coverage());
    fcov_line("cg_wlanes", n_wlanes, cg_wlanes.get_inst_coverage());
    fcov_line("cg_resp_mix", n_rmix, cg_resp_mix.get_inst_coverage());
    fcov_line("cg_time", n_sub, cg_time.get_inst_coverage());
    `uvm_info("FAB_COV", $sformatf("cg_time min_gap=%0d (smallest request gap seen, cycles; D13)", min_gap), UVM_NONE)
  endfunction
endclass
