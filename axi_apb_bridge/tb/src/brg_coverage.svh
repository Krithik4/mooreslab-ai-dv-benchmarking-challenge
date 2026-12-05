// Functional coverage.
//   cg_txn, cg_lane, cg_order, cg_csr, cg_timeout: per completed AXI
//     transaction, from the observed AXI item and APB transfers (sample_txn,
//     called by the scoreboard with the outcome it classified).
//   cg_errrec: from the DUT's error record as read back over AXI (STATUS and
//     ERR_INFO read data), not from the model.
//   cg_apb: per APB transfer, from the APB monitor.
//   cg_reset: what was in flight when reset asserted, from the bus tap.
// Each covergroup prints "FCOV <cg> samples=<n> pct=<p>" in report_phase.
`uvm_analysis_imp_decl(_cov_apb)

class brg_coverage extends uvm_component;
  `uvm_component_utils(brg_coverage)

  typedef enum {OUT_CSR, OUT_OKAY, OUT_SLVERR, OUT_DECERR, OUT_TIMEOUT} brg_out_e;
  typedef enum {STRB_FULL, STRB_ZERO, STRB_BYTE, STRB_HALF, STRB_OTHER} brg_strb_e;
  typedef enum {REG_LOW, REG_RESERVED, APB_BOTTOM, APB_MID, APB_TOP} brg_region_e;
  // Partial-write legs (§5.1): which leg ended the transaction.
  typedef enum {LEG_BOTH_OK, LEG_READ_SLVERR, LEG_READ_TIMEOUT, LEG_WRITE_SLVERR, LEG_WRITE_TIMEOUT} brg_leg_e;
  // APB wait cycles relative to TIMEOUT when TO_EN=1 (D3).
  typedef enum {TO_BELOW, TO_AT_LIMIT, TO_ABORT} brg_to_rel_e;
  typedef enum {TOV_ZERO, TOV_SMALL, TOV_DEFAULT, TOV_MAX, TOV_OTHER} brg_to_val_e;
  // In flight when reset asserted (§4.1, §8.2).
  typedef enum {RP_IDLE, RP_WRITE_PARTIAL, RP_CAPTURED, RP_APB_SETUP, RP_APB_WAIT, RP_APB_ACCESS,
                RP_RESPONSE} brg_rst_phase_e;

  uvm_analysis_imp_cov_apb #(brg_apb_item, brg_coverage) apb_imp;
  brg_cfg cfg;
  int unsigned n_txn, n_lane, n_order, n_csr, n_timeout, n_errrec, n_apb, n_reset;

  // BRG-REQ-005..010: kind × outcome, strobes, waits, alignment, address region.
  covergroup cg_txn with function sample(bit s_wr, brg_out_e s_out, brg_strb_e s_strb, int unsigned s_waits,
                                         bit s_unaligned, bit s_to_en, brg_region_e s_region, logic [1:0] s_resp);
    cp_kind : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_out : coverpoint s_out {
      bins csr = {OUT_CSR}; bins okay = {OUT_OKAY}; bins slverr = {OUT_SLVERR};
      bins decerr = {OUT_DECERR}; bins timeout = {OUT_TIMEOUT};
    }
    // Raw BRESP/RRESP: AXI4-Lite never returns EXOKAY (also asserted).
    cp_resp : coverpoint s_resp {
      bins okay = {2'b00}; bins slverr = {2'b10}; bins decerr = {2'b11};
      illegal_bins exokay = {2'b01};
    }
    cp_strb : coverpoint s_strb iff (s_wr) {
      bins full = {STRB_FULL}; bins zero = {STRB_ZERO}; bins one_byte = {STRB_BYTE};
      bins half = {STRB_HALF}; bins other = {STRB_OTHER};
    }
    cp_waits : coverpoint s_waits iff (s_out == OUT_OKAY || s_out == OUT_SLVERR) {
      bins none = {0}; bins one = {1}; bins few = {[2:4]}; bins many = {[5:$]};
    }
    cp_unaligned : coverpoint s_unaligned { bins aligned = {0}; bins unaligned = {1}; }
    cp_to_en : coverpoint s_to_en { bins off = {0}; bins on = {1}; }
    // §9: register offsets, reserved control space, APB window bottom/middle/top.
    cp_region : coverpoint s_region {
      bins regs = {REG_LOW}; bins reserved = {REG_RESERVED};
      bins apb_bottom = {APB_BOTTOM}; bins apb_mid = {APB_MID}; bins apb_top = {APB_TOP};
    }
    x_kind_out : cross cp_kind, cp_out;           // every outcome for reads and writes
    // Strobe patterns crossed with the APB-path outcomes only (cross ignore_bins
    // are not supported by this tool, so the coverpoint excludes CSR/DECERR).
    cp_apb_out : coverpoint s_out iff (s_wr) {
      bins okay = {OUT_OKAY}; bins slverr = {OUT_SLVERR}; bins timeout = {OUT_TIMEOUT};
    }
    x_strb_out : cross cp_strb, cp_apb_out;
    x_waits_kind : cross cp_waits, cp_kind;       // wait states on reads and writes
    // OKAY and SLVERR with the timeout enabled and disabled. A timeout needs
    // TO_EN = 1: timeout with TO_EN = 0 is an illegal bin (cross illegal_bins
    // are not supported by this tool, so it is a coverpoint on the pair).
    cp_out_apb : coverpoint s_out { bins okay = {OUT_OKAY}; bins slverr = {OUT_SLVERR}; }
    x_to_en_out : cross cp_to_en, cp_out_apb;
    cp_timeout_en : coverpoint {s_to_en, s_out == OUT_TIMEOUT} {
      bins timeout_enabled = {2'b11};
      illegal_bins timeout_disabled = {2'b01};
    }
    x_kind_unaligned : cross cp_kind, cp_unaligned;
    x_region_kind : cross cp_region, cp_kind;
  endgroup

  // BRG-REQ-005: which lane each single-byte partial write targets.
  covergroup cg_lane with function sample(int unsigned s_lane);
    cp_lane : coverpoint s_lane { bins lanes[] = {[0:STRB_W-1]}; }
  endgroup

  // BRG-REQ-001/003/012: AW/W arrival order and a racing read (writes only),
  // response back-pressure and READY-before-VALID, per kind.
  covergroup cg_order with function sample(bit s_wr, int s_aw_minus_w, bit s_race, int unsigned s_bp, bit s_ready_early);
    cp_kind : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_aw_w : coverpoint s_aw_minus_w iff (s_wr) {
      bins aw_first = {[$:-1]}; bins same_cycle = {0}; bins w_first = {[1:$]};
    }
    cp_race : coverpoint s_race iff (s_wr) { bins write_only = {0}; bins with_read = {1}; }
    cp_backpressure : coverpoint s_bp { bins none = {0}; bins one = {1}; bins many = {[2:$]}; }
    cp_ready_early : coverpoint s_ready_early { bins after_valid = {0}; bins before_valid = {1}; }
    x_race_aw_w : cross cp_race, cp_aw_w;
    x_bp_kind : cross cp_backpressure, cp_kind;
    x_ready_kind : cross cp_ready_early, cp_kind;
  endgroup

  // BRG-REQ-011: control block registers read and written, with write strobes.
  covergroup cg_csr with function sample(logic [11:0] s_off, bit s_wr, brg_strb_e s_strb, bit s_unaligned);
    cp_reg : coverpoint s_off {
      bins id = {OFF_ID}; bins ctrl = {OFF_CTRL}; bins timeout = {OFF_TIMEOUT};
      bins status = {OFF_STATUS}; bins err_addr = {OFF_ERR_ADDR}; bins err_info = {OFF_ERR_INFO};
      bins reserved = {[12'h018:12'hFFC]};
    }
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    cp_wstrb : coverpoint s_strb iff (s_wr) {
      bins full = {STRB_FULL}; bins none = {STRB_ZERO}; bins one_byte = {STRB_BYTE};
      bins partial = {STRB_HALF, STRB_OTHER};
    }
    cp_unaligned : coverpoint s_unaligned { bins aligned = {0}; bins unaligned = {1}; }
    x_reg_dir : cross cp_reg, cp_dir;
    // The RW registers with every strobe class (§9.3, §9.4 byte strobes).
    cp_rw_reg : coverpoint s_off iff (s_wr) { bins ctrl = {OFF_CTRL}; bins timeout = {OFF_TIMEOUT}; }
    x_rw_strb : cross cp_rw_reg, cp_wstrb;
    x_dir_unaligned : cross cp_dir, cp_unaligned;  // BRG-BUG-001 decode territory
  endgroup

  // BRG-REQ-009 (D3): APB wait cycles against TIMEOUT, per TIMEOUT value
  // class, and the leg of a partial write that ended it.
  covergroup cg_timeout with function sample(brg_to_rel_e s_rel, brg_to_val_e s_val, bit s_wr);
    cp_rel : coverpoint s_rel { bins below = {TO_BELOW}; bins at_limit = {TO_AT_LIMIT}; bins abort = {TO_ABORT}; }
    // TIMEOUT = 0 has no "below the limit" case (zero waits is at the limit),
    // so it is covered on its own, with "below" illegal.
    cp_val : coverpoint s_val {
      bins below_16 = {TOV_SMALL}; bins dflt = {TOV_DEFAULT}; bins max = {TOV_MAX}; bins other = {TOV_OTHER};
    }
    cp_zero : coverpoint s_rel iff (s_val == TOV_ZERO) {
      bins at_limit = {TO_AT_LIMIT}; bins abort = {TO_ABORT};
      illegal_bins below = {TO_BELOW};
    }
    cp_kind : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    x_rel_val : cross cp_rel, cp_val;
    x_rel_kind : cross cp_rel, cp_kind;
  endgroup
  covergroup cg_leg with function sample(brg_leg_e s_leg);
    cp_leg : coverpoint s_leg {
      bins both_ok = {LEG_BOTH_OK}; bins read_slverr = {LEG_READ_SLVERR}; bins read_timeout = {LEG_READ_TIMEOUT};
      bins write_slverr = {LEG_WRITE_SLVERR}; bins write_timeout = {LEG_WRITE_TIMEOUT};
    }
  endgroup

  // BRG-REQ-014: the error record as the DUT reports it. STATUS.LAST_ERR_CODE
  // when LAST_ERR_VALID=1 (00 is illegal then), and the ERR_INFO cause flags
  // (exactly one cause; none or several is illegal).
  covergroup cg_errrec with function sample(bit s_is_status, logic [1:0] s_code, logic [3:0] s_info);
    cp_code : coverpoint s_code iff (s_is_status) {
      bins pslverr = {2'b01}; bins decerr = {2'b10}; bins timeout = {2'b11};
      illegal_bins none = {2'b00};
    }
    cp_cause : coverpoint s_info[3:1] iff (!s_is_status) {
      bins pslverr = {3'b001}; bins decode = {3'b010}; bins timeout = {3'b100};
      illegal_bins no_cause = {3'b000};
      illegal_bins several = {3'b011, 3'b101, 3'b110, 3'b111};
    }
    cp_is_write : coverpoint s_info[0] iff (!s_is_status) { bins read = {0}; bins write = {1}; }
    x_cause_dir : cross cp_cause, cp_is_write;
  endgroup

  // BRG-REQ-004/007/009: every APB transfer as seen on the bus.
  covergroup cg_apb with function sample(bit s_write, int unsigned s_waits, bit s_slverr, bit s_aborted);
    cp_dir : coverpoint s_write { bins read = {0}; bins write = {1}; }
    cp_waits : coverpoint s_waits { bins none = {0}; bins one = {1}; bins few = {[2:4]}; bins many = {[5:$]}; }
    cp_end : coverpoint {s_aborted, s_slverr} {
      bins ready = {2'b00}; bins slverr = {2'b01}; bins aborted = {2'b10};
      illegal_bins aborted_with_slverr = {2'b11};
    }
    x_dir_waits : cross cp_dir, cp_waits;
    x_dir_end : cross cp_dir, cp_end;
  endgroup

  // BRG-REQ-013/015: what was in flight when ARESETn fell.
  covergroup cg_reset with function sample(brg_rst_phase_e s_phase);
    cp_phase : coverpoint s_phase {
      bins idle = {RP_IDLE}; bins write_partial = {RP_WRITE_PARTIAL}; bins captured = {RP_CAPTURED};
      bins apb_setup = {RP_APB_SETUP}; bins apb_wait = {RP_APB_WAIT}; bins apb_access = {RP_APB_ACCESS};
      bins response = {RP_RESPONSE};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    apb_imp = new("apb_imp", this);
    cg_txn = new(); cg_lane = new(); cg_order = new(); cg_csr = new(); cg_timeout = new();
    cg_leg = new(); cg_errrec = new(); cg_apb = new(); cg_reset = new();
  endfunction

  function void build_phase(uvm_phase phase);
    if (!uvm_config_db#(brg_cfg)::get(this, "", "cfg", cfg)) `uvm_fatal("BRG_CFG", "no brg_cfg")
  endfunction

  static function brg_strb_e classify(logic [STRB_W-1:0] s);
    logic [STRB_W-1:0] lo = '0;
    lo[STRB_W/2-1:0] = '1;                         // lower half of the bus
    if (s == '1) return STRB_FULL;
    if (s == '0) return STRB_ZERO;
    if ($countones(s) == 1) return STRB_BYTE;
    if (s == lo || s == ~lo) return STRB_HALF;
    return STRB_OTHER;
  endfunction

  static function brg_region_e region(logic [ADDR_W-1:0] a);
    if (a < 32'h18) return REG_LOW;
    if (a < APB_BASE) return REG_RESERVED;
    if (a < APB_BASE + 32'h1000) return APB_BOTTOM;
    if (a >= 32'hFFFF_F000) return APB_TOP;
    return APB_MID;
  endfunction

  static function brg_to_val_e to_val(logic [15:0] v);
    if (v == 0) return TOV_ZERO;
    if (v < 16) return TOV_SMALL;
    if (v == 16'h1000) return TOV_DEFAULT;
    if (v == 16'hFFFF) return TOV_MAX;
    return TOV_OTHER;
  endfunction

  function void sample_timeout(brg_apb_item p, brg_model m, bit wr);
    brg_to_rel_e r;
    if (!m.ctrl_to_en) return;
    if (p.aborted) r = TO_ABORT;
    else if (p.waits == 32'(m.to_cycles)) r = TO_AT_LIMIT;
    else r = TO_BELOW;
    cg_timeout.sample(r, to_val(m.to_cycles), wr);
    n_timeout++;
  endfunction

  function void sample_txn(brg_axi_item t, brg_apb_item ops[$], string outcome, brg_model m);
    brg_out_e o;
    int unsigned waits = 0;
    bit wr = (t.kind == AXI_WRITE);
    bit unaligned = (t.addr[LSB_W-1:0] != 0);
    foreach (ops[i]) waits += ops[i].waits;
    case (outcome)
      "csr":     o = OUT_CSR;
      "decerr":  o = OUT_DECERR;
      "timeout": o = OUT_TIMEOUT;
      "slverr":  o = OUT_SLVERR;
      default:   o = OUT_OKAY;
    endcase
    cg_txn.sample(wr, o, classify(t.strb), waits, unaligned, m.ctrl_to_en, region(t.addr), t.resp);
    n_txn++;
    if (wr && $countones(t.strb) == 1)
      for (int i = 0; i < STRB_W; i++) if (t.strb[i]) begin cg_lane.sample(i); n_lane++; end
    cg_order.sample(wr, t.aw_minus_w, t.race, t.backpressure, t.ready_early);
    n_order++;
    if (o == OUT_CSR) begin
      logic [11:0] off = 12'(brg_model::aligned(t.addr));
      cg_csr.sample(off, wr, classify(t.strb), unaligned);
      n_csr++;
      // Error record as reported by the DUT (OKAY reads of STATUS / ERR_INFO).
      if (!wr && t.resp == RESP_OKAY && !unaligned) begin
        if (off == OFF_STATUS && t.data[1]) begin
          cg_errrec.sample(1, t.data[3:2], '0); n_errrec++;
        end
        if (off == OFF_ERR_INFO && t.data[3:0] != 0) begin
          cg_errrec.sample(0, '0, t.data[3:0]); n_errrec++;
        end
      end
    end
    foreach (ops[i]) sample_timeout(ops[i], m, wr);
    // Partial writes: which leg ended the transaction.
    if (wr && t.strb != '1 && ops.size() != 0 && o != OUT_CSR && o != OUT_DECERR) begin
      brg_leg_e l = LEG_BOTH_OK;
      if (ops[0].aborted) l = LEG_READ_TIMEOUT;
      else if (ops[0].slverr) l = LEG_READ_SLVERR;
      else if (ops.size() > 1 && ops[1].aborted) l = LEG_WRITE_TIMEOUT;
      else if (ops.size() > 1 && ops[1].slverr) l = LEG_WRITE_SLVERR;
      cg_leg.sample(l);
    end
  endfunction

  function void write_cov_apb(brg_apb_item p);
    cg_apb.sample(p.write, p.waits, p.slverr, p.aborted);
    n_apb++;
  endfunction

  // Reset phase, from the tap: what the bus showed at the last edge before
  // ARESETn was sampled low.
  task run_phase(uvm_phase phase);
    virtual brg_tap_if tap = cfg.tap;
    bit aw_done, w_done, rd_busy, was_reset = 1;
    brg_rst_phase_e ph = RP_IDLE;
    forever begin
      @(tap.mon_cb);
      if (!tap.mon_cb.aresetn) begin
        if (!was_reset) begin cg_reset.sample(ph); n_reset++; end
        was_reset = 1; aw_done = 0; w_done = 0; rd_busy = 0; ph = RP_IDLE;
        continue;
      end
      was_reset = 0;
      if (tap.mon_cb.awvalid && tap.mon_cb.awready) aw_done = 1;
      if (tap.mon_cb.wvalid && tap.mon_cb.wready) w_done = 1;
      if (tap.mon_cb.arvalid && tap.mon_cb.arready) rd_busy = 1;
      if (tap.mon_cb.bvalid && tap.mon_cb.bready) begin aw_done = 0; w_done = 0; end
      if (tap.mon_cb.rvalid && tap.mon_cb.rready) rd_busy = 0;
      if (tap.mon_cb.bvalid || tap.mon_cb.rvalid) ph = RP_RESPONSE;
      else if (tap.mon_cb.psel && tap.mon_cb.penable) ph = tap.mon_cb.pready ? RP_APB_ACCESS : RP_APB_WAIT;
      else if (tap.mon_cb.psel) ph = RP_APB_SETUP;
      else if ((aw_done && w_done) || rd_busy) ph = RP_CAPTURED;
      else if (aw_done || w_done) ph = RP_WRITE_PARTIAL;
      else ph = RP_IDLE;
    end
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("BRG_COV", $sformatf("FCOV cg_txn samples=%0d pct=%0.1f", n_txn, cg_txn.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_lane samples=%0d pct=%0.1f", n_lane, cg_lane.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_order samples=%0d pct=%0.1f", n_order, cg_order.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_csr samples=%0d pct=%0.1f", n_csr, cg_csr.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_timeout samples=%0d pct=%0.1f", n_timeout, cg_timeout.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_leg pct=%0.1f", cg_leg.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_errrec samples=%0d pct=%0.1f", n_errrec, cg_errrec.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_apb samples=%0d pct=%0.1f", n_apb, cg_apb.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_reset samples=%0d pct=%0.1f", n_reset, cg_reset.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("cg_txn=%0.1f%% cg_order=%0.1f%% cg_csr=%0.1f%% cg_timeout=%0.1f%% cg_errrec=%0.1f%% cg_apb=%0.1f%% cg_reset=%0.1f%%",
              cg_txn.get_inst_coverage(), cg_order.get_inst_coverage(), cg_csr.get_inst_coverage(),
              cg_timeout.get_inst_coverage(), cg_errrec.get_inst_coverage(), cg_apb.get_inst_coverage(),
              cg_reset.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
