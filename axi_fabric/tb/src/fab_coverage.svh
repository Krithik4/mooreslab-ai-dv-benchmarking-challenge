// Functional coverage (MAS §12.2 list): routing matrix, bursts per port width,
// width conversion cases, IDs, responses, manager arrivals by source.
class fab_coverage extends uvm_component;
  `uvm_component_utils(fab_coverage)

  covergroup cg_route with function sample(int s_src, int s_win, bit s_wr);
    cp_src : coverpoint s_src { bins port[] = {[0:S_COUNT-1]}; }
    cp_dst : coverpoint s_win { bins mgr[] = {[0:M_COUNT-1]}; bins unmapped = {-1}; }
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    x_matrix : cross cp_src, cp_dst, cp_dir;            // 6 x (3 + unmapped) x R/W
  endgroup

  covergroup cg_burst with function sample(logic [1:0] s_burst, int s_beats, bit s_full_size, bit s_narrow_port);
    cp_type : coverpoint s_burst { bins fixed = {0}; bins incr = {1}; bins wrap = {2}; }
    cp_beats : coverpoint s_beats {
      bins one = {1}; bins two = {2}; bins four = {4}; bins eight = {8}; bins sixteen = {16};
      bins other_short = {[3:15]}; bins long_ = {[17:255]}; bins max = {256};
    }
    cp_size : coverpoint s_full_size { bins narrow_size = {0}; bins full_size = {1}; }
    cp_port : coverpoint s_narrow_port { bins wide_port = {0}; bins adapted_port = {1}; }
    x_type_size : cross cp_type, cp_size;
    x_type_port : cross cp_type, cp_port;
  endgroup

  // Width conversion (§9): adapted ports with modifiable/non-modifiable,
  // aligned/unaligned starts, full/partial strobes.
  covergroup cg_convert with function sample(int s_port, bit s_modifiable, bit s_unaligned, bit s_partial_strb);
    cp_port : coverpoint s_port { bins p2 = {2}; bins p3 = {3}; bins p4 = {4}; }
    cp_mod : coverpoint s_modifiable;
    cp_unal : coverpoint s_unaligned;
    cp_strb : coverpoint s_partial_strb;
    x_port_mod : cross cp_port, cp_mod;
  endgroup

  covergroup cg_resp with function sample(logic [1:0] s_resp, bit s_wr);
    cp_resp : coverpoint s_resp { bins okay = {0}; bins slverr = {2}; bins decerr = {3}; }
    cp_dir : coverpoint s_wr;
    x_resp_dir : cross cp_resp, cp_dir;
  endgroup

  covergroup cg_id with function sample(int s_id, int s_src);
    cp_id : coverpoint s_id { bins ids[] = {[0:15]}; }
    cp_src : coverpoint s_src { bins port[] = {[0:S_COUNT-1]}; }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_route = new(); cg_burst = new(); cg_convert = new(); cg_resp = new(); cg_id = new();
  endfunction

  function void sample_init(fab_txn t, int win, logic [1:0] resp);
    int dwb = S_DW[t.port] / 8;
    bit partial = 0;
    if (t.is_write) foreach (t.strb[i]) if (t.strb[i] != fab_burst::lanes(
        fab_burst::beat_addr(t.addr, t.size, t.len, t.burst, i), t.size, dwb)) partial = 1;
    cg_route.sample(t.port, win, t.is_write);
    cg_burst.sample(t.burst, int'(t.len) + 1, (1 << t.size) == dwb, dwb < 64);
    if (dwb < 64) cg_convert.sample(t.port, t.cache[1], (t.addr % (1 << t.size)) != 0, partial);
    cg_resp.sample(resp, t.is_write);
  endfunction
  function void sample_mgr(fab_txn t, int src);
    cg_id.sample(int'(t.id[3:0]), src);
  endfunction

  function void report_phase(uvm_phase phase);
    real a, b, c, d, e;
    a = cg_route.get_inst_coverage(); b = cg_burst.get_inst_coverage(); c = cg_convert.get_inst_coverage();
    d = cg_resp.get_inst_coverage(); e = cg_id.get_inst_coverage();
    `uvm_info("FAB_COV", $sformatf("cg_route=%0.1f%% cg_burst=%0.1f%% cg_convert=%0.1f%% cg_resp=%0.1f%% cg_id=%0.1f%%",
              a, b, c, d, e), UVM_NONE)
  endfunction
endclass
