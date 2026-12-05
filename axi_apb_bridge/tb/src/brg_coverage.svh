// Functional coverage, sampled per completed AXI transaction from observed
// bus activity (AXI handshakes, APB transfers) and the outcome the scoreboard
// classified. Channel-ordering and reset bins are sampled from the tap.
class brg_coverage extends uvm_component;
  `uvm_component_utils(brg_coverage)

  typedef enum {OUT_CSR, OUT_OKAY, OUT_SLVERR, OUT_DECERR, OUT_TIMEOUT} brg_out_e;
  typedef enum {STRB_FULL, STRB_ZERO, STRB_BYTE, STRB_HALF, STRB_OTHER} brg_strb_e;

  // BRG-REQ-001..010: kind x region/outcome, strobes, waits, errors.
  covergroup cg_txn with function sample(bit s_wr, brg_out_e s_out, brg_strb_e s_strb,
                                         int unsigned s_waits, bit s_unaligned, bit s_to_en);
    cp_kind : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_out : coverpoint s_out {
      bins csr = {OUT_CSR}; bins okay = {OUT_OKAY}; bins slverr = {OUT_SLVERR};
      bins decerr = {OUT_DECERR}; bins timeout = {OUT_TIMEOUT};
    }
    cp_strb : coverpoint s_strb iff (s_wr) {
      bins full = {STRB_FULL}; bins zero = {STRB_ZERO}; bins one_byte = {STRB_BYTE};
      bins half = {STRB_HALF}; bins other = {STRB_OTHER};
    }
    cp_waits : coverpoint s_waits iff (s_out == OUT_OKAY || s_out == OUT_SLVERR) {
      bins none = {0}; bins one = {1}; bins few = {[2:4]}; bins many = {[5:$]};
    }
    cp_unaligned : coverpoint s_unaligned { bins aligned = {0}; bins unaligned = {1}; }
    cp_to_en : coverpoint s_to_en;
    x_kind_out : cross cp_kind, cp_out;           // every outcome for reads and writes
    // Strobe patterns crossed with the APB-path outcomes only (cross ignore_bins
    // are not supported by this tool, so the coverpoint excludes CSR/DECERR).
    cp_apb_out : coverpoint s_out iff (s_wr) {
      bins okay = {OUT_OKAY}; bins slverr = {OUT_SLVERR}; bins timeout = {OUT_TIMEOUT};
    }
    x_strb_out : cross cp_strb, cp_apb_out;
  endgroup

  // BRG-REQ-005: which lane each single-byte partial write targets.
  covergroup cg_lane with function sample(int unsigned s_lane);
    cp_lane : coverpoint s_lane { bins lanes[] = {[0:STRB_W-1]}; }
  endgroup

  // BRG-REQ-011/012: control block registers read and written.
  covergroup cg_csr with function sample(logic [11:0] s_off, bit s_wr);
    cp_reg : coverpoint s_off {
      bins id = {OFF_ID}; bins ctrl = {OFF_CTRL}; bins timeout = {OFF_TIMEOUT};
      bins status = {OFF_STATUS}; bins err_addr = {OFF_ERR_ADDR}; bins err_info = {OFF_ERR_INFO};
      bins reserved = {[12'h018:12'hFFC]};
    }
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    x_reg_dir : cross cp_reg, cp_dir;
  endgroup

  // BRG-REQ-014: error record contents after an error.
  covergroup cg_err with function sample(logic [1:0] s_code, bit s_wr);
    cp_code : coverpoint s_code { bins pslverr = {2'b01}; bins decerr = {2'b10}; bins timeout = {2'b11}; }
    cp_dir : coverpoint s_wr;
    x_code_dir : cross cp_code, cp_dir;
  endgroup

  // BRG-REQ-003/009: AW/W arrival order, read racing a write, response back-pressure.
  covergroup cg_order with function sample(int s_aw_minus_w, bit s_race, int unsigned s_bp);
    cp_aw_w : coverpoint s_aw_minus_w {
      bins aw_first = {[$:-1]}; bins same_cycle = {0}; bins w_first = {[1:$]};
    }
    cp_race : coverpoint s_race { bins write_only = {0}; bins with_read = {1}; }
    cp_backpressure : coverpoint s_bp { bins none = {0}; bins one = {1}; bins many = {[2:$]}; }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_txn = new(); cg_lane = new(); cg_csr = new(); cg_err = new(); cg_order = new();
  endfunction

  static function brg_strb_e classify(logic [STRB_W-1:0] s);
    if (s == '1) return STRB_FULL;
    if (s == '0) return STRB_ZERO;
    if ($countones(s) == 1) return STRB_BYTE;
    if (s == STRB_W'('h3) || s == STRB_W'('hC)) return STRB_HALF;
    return STRB_OTHER;
  endfunction

  function void sample_txn(brg_axi_item t, brg_apb_item ops[$], string outcome, brg_model m);
    brg_out_e o;
    int unsigned waits = 0;
    bit wr = (t.kind == AXI_WRITE);
    foreach (ops[i]) waits += ops[i].waits;
    case (outcome)
      "csr":     o = OUT_CSR;
      "decerr":  o = OUT_DECERR;
      "timeout": o = OUT_TIMEOUT;
      "slverr":  o = OUT_SLVERR;
      default:   o = OUT_OKAY;
    endcase
    cg_txn.sample(wr, o, classify(t.strb), waits, t.addr[LSB_W-1:0] != 0, m.ctrl_to_en);
    if (wr && $countones(t.strb) == 1)
      for (int i = 0; i < STRB_W; i++) if (t.strb[i]) cg_lane.sample(i);
    if (o == OUT_CSR) cg_csr.sample(12'(brg_model::aligned(t.addr)), wr);
    if (o != OUT_CSR && o != OUT_OKAY) cg_err.sample(m.last_err_code, wr);
    if (wr) cg_order.sample(t.aw_minus_w, t.race, t.backpressure);
    else    cg_order.sample(0, 0, t.backpressure);
  endfunction

  function void report_phase(uvm_phase phase);
    real a, b, c, d, e;
    a = cg_txn.get_inst_coverage(); b = cg_lane.get_inst_coverage(); c = cg_csr.get_inst_coverage();
    d = cg_err.get_inst_coverage(); e = cg_order.get_inst_coverage();
    `uvm_info("BRG_COV", $sformatf("cg_txn=%0.1f%% cg_lane=%0.1f%% cg_csr=%0.1f%% cg_err=%0.1f%% cg_order=%0.1f%%",
              a, b, c, d, e), UVM_NONE)
  endfunction
endclass
