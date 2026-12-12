// Functional coverage of observed bus activity. The samples are the monitors'
// items; the scoreboard only gates them (it relays each AXI item after
// checking it) and classifies nothing for coverage.
//   cg_txn, cg_lane, cg_order, cg_timing, cg_csr, cg_timeout, cg_leg: per
//     completed AXI transaction (AXI monitor item), with the APB transfers observed
//     since the previous response (APB monitor). The outcome (CSR, OKAY,
//     SLVERR, DECERR, TIMEOUT) is classified from what was observed: the
//     address region, BRESP/RRESP and whether an APB transfer was abandoned.
//   cg_errrec: from the DUT's error record as read back over AXI (STATUS and
//     ERR_INFO read data), not from the model.
//   cg_ctrl: CTRL.ENABLE and CTRL.TO_EN before and after each CTRL write.
// Each coverpoint has an Intent (what it shows) and, where a sample can be
// skipped, a Vacuity note (which samples count).
//   cg_apb: per APB transfer (APB monitor).
//   cg_apb_fsm: every clock, the APB bus phase and the phase before it (tap).
//   cg_reset: what was in flight when reset asserted (tap).
//
// A transaction is sampled only if the scoreboard found it as expected
// (sb.last_ok; and the error record not from a control-block read whose data
// the scoreboard waived as a known defect, sb.last_csr_waived). AXI
// transactions arrive through the scoreboard's checked_ap, which publishes
// each one after checking it, so these flags describe that transaction. The
// transaction itself is the AXI monitor's item, unchanged; the outcome is
// classified here from it and from the APB monitor's transfers.
// CTRL.ENABLE, CTRL.TO_EN and TIMEOUT (cg_txn, cg_timeout, cg_ctrl) are
// rebuilt here from the observed control-block traffic, not taken from the
// scoreboard model: each OKAY control-block write is applied in the spec lane
// placement (FD-2), or as the RTL decoded it when the scoreboard waived that
// write as a known defect (sb.last_csr_waived); each checked read of CTRL or
// TIMEOUT then overwrites the shadow with the value the DUT returned.
// Each covergroup prints "FCOV <cg> samples=<n> pct=<p>" in report_phase.
`uvm_analysis_imp_decl(_cov_apb)
`uvm_analysis_imp_decl(_cov_axi)
`uvm_analysis_imp_decl(_cov_rst)

class brg_coverage extends uvm_component;
  `uvm_component_utils(brg_coverage)

  typedef enum {OUT_CSR, OUT_OKAY, OUT_SLVERR, OUT_DECERR, OUT_TIMEOUT} brg_out_e;
  typedef enum {STRB_FULL, STRB_ZERO, STRB_BYTE, STRB_HALF_LO, STRB_HALF_HI, STRB_OTHER} brg_strb_e;
  typedef enum {REG_LOW, REG_RESERVED, APB_BOTTOM, APB_MID, APB_TOP} brg_region_e;
  // Partial-write legs (§5.1): which leg ended the transaction.
  typedef enum {LEG_BOTH_OK, LEG_READ_SLVERR, LEG_READ_TIMEOUT, LEG_WRITE_SLVERR, LEG_WRITE_TIMEOUT} brg_leg_e;
  // APB wait cycles relative to TIMEOUT when TO_EN=1 (D3).
  // TO_OVER: completed with more wait cycles than TIMEOUT (illegal, §8.1).
  typedef enum {TO_BELOW, TO_AT_LIMIT, TO_ABORT, TO_OVER} brg_to_rel_e;
  // Decode boundary words (§9.1): the last control-block word (holds
  // 0x0FFF), the first APB-window word (0x1000) and the top word of the
  // address space.
  typedef enum {EDGE_NONE, EDGE_CTRL_LAST, EDGE_APB_FIRST, EDGE_APB_LAST} brg_edge_e;
  typedef enum {TOV_ZERO, TOV_SMALL, TOV_DEFAULT, TOV_MAX, TOV_OTHER} brg_to_val_e;
  // In flight when reset asserted (§4.1, §8.2).
  // RP_RMW_READ: the read leg of a partial write (§5.1) is on the APB bus.
  typedef enum {RP_IDLE, RP_WRITE_PARTIAL, RP_CAPTURED_WRITE, RP_CAPTURED_READ, RP_APB_SETUP, RP_APB_WAIT,
                RP_APB_ACCESS, RP_RESPONSE, RP_RMW_READ} brg_rst_phase_e;
  // APB bus phase at a clock edge (IHI0024 §3, MAS §6): IDLE (PSEL=0), SETUP,
  // ACCESS with PREADY low (WAIT), ACCESS with PREADY high (LAST).
  typedef enum logic [1:0] {PH_IDLE = 2'd0, PH_SETUP = 2'd1, PH_WAIT = 2'd2, PH_LAST = 2'd3} brg_apb_ph_e;

  uvm_analysis_imp_cov_apb #(brg_apb_item, brg_coverage) apb_imp;
  uvm_analysis_imp_cov_axi #(brg_axi_item, brg_coverage) axi_imp;
  uvm_analysis_imp_cov_rst #(bit, brg_coverage)          rst_imp;
  brg_cfg        cfg;
  brg_scoreboard sb;               // set by the env: last_ok and the checked model state
  brg_apb_item   ops_q[$];         // APB transfers since the previous AXI response
  int unsigned n_decode;
  int unsigned n_txn, n_lane, n_order, n_timing, n_csr, n_timeout, n_leg, n_errrec, n_apb, n_fsm, n_reset,
               n_unchecked, n_ctrl;
  bit          err_seen, err_before_reset;   // error record seen set; then a reset followed
  bit          code_seen;                    // a STATUS read showed a recorded error since reset
  logic [1:0]  prev_code;                    // ... with this LAST_ERR_CODE
  bit          prev_en = 1, prev_to_en = 0;  // CTRL as of the previous CTRL write (reset values, §9.3)
  // CTRL/TIMEOUT as observed on the bus (see header); reset values §9.2.
  bit          obs_en = 1, obs_to_en = 0;
  logic [15:0] obs_to = 16'h1000;

  // BRG-REQ-005..010: kind × outcome, strobes, waits, alignment, address region.
  covergroup cg_txn with function sample(bit s_wr, brg_out_e s_out, brg_strb_e s_strb, int unsigned s_waits,
                                         bit s_unaligned, bit s_to_en, brg_region_e s_region, logic [1:0] s_resp,
                                         bit s_en);
    // Bins: read and write.
    cp_kind : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    // Bins: every outcome of §8.1 plus a control-block access.
    cp_out : coverpoint s_out {
      bins csr = {OUT_CSR}; bins okay = {OUT_OKAY}; bins slverr = {OUT_SLVERR};
      bins decerr = {OUT_DECERR}; bins timeout = {OUT_TIMEOUT};
    }
    // Raw BRESP/RRESP. AXI4-Lite never returns EXOKAY (illegal; also asserted).
    cp_resp : coverpoint s_resp {
      bins okay = {2'b00}; bins slverr = {2'b10}; bins decerr = {2'b11};
      illegal_bins exokay = {2'b01};
    }
    // Strobe classes of writes (§5.1): full, none, one byte, the lower or the
    // upper half of the bus, anything else.
    cp_strb : coverpoint s_strb iff (s_wr) {
      bins full = {STRB_FULL}; bins zero = {STRB_ZERO}; bins one_byte = {STRB_BYTE};
      bins half_lo = {STRB_HALF_LO}; bins half_hi = {STRB_HALF_HI}; bins other = {STRB_OTHER};
    }
    // Wait states of the completed APB transfers. Vacuity: only OKAY/SLVERR
    // transactions reached PREADY.
    cp_waits : coverpoint s_waits iff (s_out == OUT_OKAY || s_out == OUT_SLVERR) {
      bins none = {0}; bins one = {1}; bins few = {[2:4]}; bins many = {[5:$]};
    }
    // Intent: AxADDR low bits set (BRG-REQ-006, §5 word alignment).
    cp_unaligned : coverpoint s_unaligned { bins aligned = {0}; bins unaligned = {1}; }
    // Intent: CTRL.TO_EN in force for the transaction (§9.3), as observed
    // (obs_to_en, rebuilt from the control-block traffic).
    cp_to_en : coverpoint s_to_en { bins off = {0}; bins on = {1}; }
    // Intent: CTRL.ENABLE × outcome (BRG-REQ-008, §8.1, §9.3), as en*8+outcome.
    // Disabled, the control block still answers and the APB window returns
    // DECERR; an APB-path outcome (OKAY, SLVERR, timeout) while disabled is an
    // illegal bin (a check next to a_apb_enabled). The outcome is observed
    // (observed_outcome); ENABLE is obs_en, rebuilt from the CTRL writes and
    // read-backs seen on the bus, so the illegal bin compares two observations.
    cp_en_out : coverpoint int'(s_en) * 8 + int'(s_out) {
      bins dis_csr = {0*8+OUT_CSR}; bins dis_decerr = {0*8+OUT_DECERR};
      bins en_csr = {8+OUT_CSR}; bins en_okay = {8+OUT_OKAY}; bins en_slverr = {8+OUT_SLVERR};
      bins en_timeout = {8+OUT_TIMEOUT};
      illegal_bins dis_apb_path = {0*8+OUT_OKAY, 0*8+OUT_SLVERR, 0*8+OUT_TIMEOUT};
      // DECERR only answers a disabled APB-window access (§8.1, §9.1): every
      // address is decoded, so DECERR with ENABLE = 1 is an error.
      illegal_bins en_decerr = {8+OUT_DECERR};
    }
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
    // Strobe class of APB-window writes refused with DECERR while disabled
    // (§8.1, §9.3): a partial or zero-strobe write is refused like a full one,
    // with no RMW read leg (a_apb_enabled checks that no SETUP occurs).
    cp_strb_decerr : coverpoint s_strb iff (s_wr && s_out == OUT_DECERR) {
      bins full = {STRB_FULL}; bins zero = {STRB_ZERO}; bins one_byte = {STRB_BYTE};
      bins half_lo = {STRB_HALF_LO}; bins half_hi = {STRB_HALF_HI}; bins other = {STRB_OTHER};
    }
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
    // Outcome × region (§8.1, §9.1): the control block always answers as a
    // CSR access (OKAY); every APB-window outcome in each part of the window.
    // Pairs that cannot occur are illegal bins (encoded as region*8+outcome,
    // because cross illegal_bins are not supported by this tool).
    cp_region_out : coverpoint int'(s_region) * 8 + int'(s_out) {
      bins regs_csr     = {REG_LOW*8+OUT_CSR};
      bins reserved_csr = {REG_RESERVED*8+OUT_CSR};
      bins bottom_okay  = {APB_BOTTOM*8+OUT_OKAY};
      bins bottom_slverr = {APB_BOTTOM*8+OUT_SLVERR};
      bins bottom_decerr = {APB_BOTTOM*8+OUT_DECERR};
      bins bottom_timeout = {APB_BOTTOM*8+OUT_TIMEOUT};
      bins mid_okay     = {APB_MID*8+OUT_OKAY};
      bins mid_slverr   = {APB_MID*8+OUT_SLVERR};
      bins mid_decerr   = {APB_MID*8+OUT_DECERR};
      bins top_okay     = {APB_TOP*8+OUT_OKAY};
      bins top_slverr   = {APB_TOP*8+OUT_SLVERR};
      bins top_decerr   = {APB_TOP*8+OUT_DECERR};
      bins mid_timeout  = {APB_MID*8+OUT_TIMEOUT};
      bins top_timeout  = {APB_TOP*8+OUT_TIMEOUT};
      illegal_bins ctrl_not_csr = {REG_LOW*8+OUT_OKAY, REG_LOW*8+OUT_SLVERR,
                                   REG_LOW*8+OUT_DECERR, REG_LOW*8+OUT_TIMEOUT,
                                   REG_RESERVED*8+OUT_OKAY, REG_RESERVED*8+OUT_SLVERR,
                                   REG_RESERVED*8+OUT_DECERR, REG_RESERVED*8+OUT_TIMEOUT};
      illegal_bins apb_as_csr   = {APB_BOTTOM*8+OUT_CSR, APB_MID*8+OUT_CSR, APB_TOP*8+OUT_CSR};
    }
  endgroup

  // BRG-REQ-008 (§8.1, §9.1): the decode boundary. Each boundary word with
  // ENABLE off and on, as edge*16 + en*8 + outcome (cross illegal_bins are
  // not supported by this tool). The last control-block word is a CSR
  // access either way; the first and the top APB-window words answer DECERR
  // while disabled and go to APB while enabled. Every other pairing is an
  // illegal bin. Outcome and ENABLE are observed (observed_outcome, obs_en).
  // Vacuity: only accesses to a boundary word are sampled.
  covergroup cg_decode with function sample(brg_edge_e s_edge, bit s_en, brg_out_e s_out, bit s_wr);
    cp_edge_out : coverpoint int'(s_edge) * 16 + int'(s_en) * 8 + int'(s_out) iff (s_edge != EDGE_NONE) {
      bins ctrl_last_dis       = {EDGE_CTRL_LAST*16 + OUT_CSR};
      bins ctrl_last_en        = {EDGE_CTRL_LAST*16 + 8 + OUT_CSR};
      bins apb_first_dis_decerr = {EDGE_APB_FIRST*16 + OUT_DECERR};
      bins apb_first_en_okay   = {EDGE_APB_FIRST*16 + 8 + OUT_OKAY};
      bins apb_last_dis_decerr = {EDGE_APB_LAST*16 + OUT_DECERR};
      bins apb_last_en_okay    = {EDGE_APB_LAST*16 + 8 + OUT_OKAY};
      illegal_bins ctrl_last_not_csr = {EDGE_CTRL_LAST*16 + OUT_OKAY, EDGE_CTRL_LAST*16 + OUT_SLVERR,
                                        EDGE_CTRL_LAST*16 + OUT_DECERR, EDGE_CTRL_LAST*16 + OUT_TIMEOUT,
                                        EDGE_CTRL_LAST*16 + 8 + OUT_OKAY, EDGE_CTRL_LAST*16 + 8 + OUT_SLVERR,
                                        EDGE_CTRL_LAST*16 + 8 + OUT_DECERR, EDGE_CTRL_LAST*16 + 8 + OUT_TIMEOUT};
      illegal_bins apb_edge_as_csr = {EDGE_APB_FIRST*16 + OUT_CSR, EDGE_APB_FIRST*16 + 8 + OUT_CSR,
                                      EDGE_APB_LAST*16 + OUT_CSR, EDGE_APB_LAST*16 + 8 + OUT_CSR};
      illegal_bins apb_edge_dis_apb = {EDGE_APB_FIRST*16 + OUT_OKAY, EDGE_APB_FIRST*16 + OUT_SLVERR,
                                       EDGE_APB_FIRST*16 + OUT_TIMEOUT, EDGE_APB_LAST*16 + OUT_OKAY,
                                       EDGE_APB_LAST*16 + OUT_SLVERR, EDGE_APB_LAST*16 + OUT_TIMEOUT};
      illegal_bins apb_edge_en_decerr = {EDGE_APB_FIRST*16 + 8 + OUT_DECERR, EDGE_APB_LAST*16 + 8 + OUT_DECERR};
    }
    cp_kind : coverpoint s_wr iff (s_edge != EDGE_NONE) { bins read = {0}; bins write = {1}; }
    // Every legal boundary case as a read and as a write.
    x_edge_kind : cross cp_edge_out, cp_kind;
  endgroup

  // BRG-REQ-005: byte lanes. Bins: each lane as the only lane of a single-byte
  // write, and each lane enabled in any partial write (per lane, so every
  // 4-lane chunk at DATA_W = 64 is seen in a read-modify-write).
  covergroup cg_lane with function sample(int unsigned s_lane, bit s_single);
    // Intent: each lane as the only lane of a write. Vacuity: single-byte writes.
    cp_single : coverpoint s_lane iff (s_single) { bins lanes[] = {[0:STRB_W-1]}; }
    // Intent: each lane enabled in some partial write.
    cp_partial : coverpoint s_lane { bins lanes[] = {[0:STRB_W-1]}; }
  endgroup

  // BRG-REQ-001/003/012: AW/W arrival order and how far a write had got when a
  // read raced it, response back-pressure and READY-before-VALID, per kind.
  covergroup cg_order with function sample(bit s_wr, int s_aw_minus_w, brg_race_e s_race, int unsigned s_bp,
                                           bit s_ready_early, bit s_during_read);
    // Intent: every ordering bin is reached by reads and by writes.
    cp_kind : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    // Intent: a write presented (AW or W accepted) while a read was still
    // unanswered (§8.2 concurrency, BRG-REQ-012). Vacuity: writes only.
    cp_write_during_read : coverpoint s_during_read iff (s_wr) { bins alone = {0}; bins during_read = {1}; }
    // Intent: AW before W, together, W before AW (§4.2 independent
    // channels). Bins: sign of the AW minus W handshake cycle. Vacuity: writes.
    cp_aw_w : coverpoint s_aw_minus_w iff (s_wr) {
      bins aw_first = {[$:-1]}; bins same_cycle = {0}; bins w_first = {[1:$]};
    }
    // Bins: no read raced the write; a read presented with AW/W before either
    // was accepted; after one of them; after both (write captured).
    cp_race : coverpoint s_race iff (s_wr) {
      bins write_only = {RACE_NONE}; bins same_cycle = {RACE_SAME_CYCLE};
      bins half = {RACE_HALF}; bins captured = {RACE_CAPTURED};
    }
    // Intent: response back-pressure (§10): BREADY/RREADY low for 0, 1, 2+
    // cycles while VALID waited.
    cp_backpressure : coverpoint s_bp { bins none = {0}; bins one = {1}; bins many = {[2:$]}; }
    // Intent: READY raised after VALID and before it (AXI allows both).
    cp_ready_early : coverpoint s_ready_early { bins after_valid = {0}; bins before_valid = {1}; }
    // Race kind × AW/W order, as race*4 + order (0 AW first, 1 same cycle,
    // 2 W first). "Half" means one of AW/W was already accepted when AR came,
    // so AW and W in the same cycle cannot occur with it: illegal (cross
    // illegal_bins are not supported by this tool).
    cp_race_aw_w : coverpoint int'(s_race) * 4 + (s_aw_minus_w < 0 ? 0 : s_aw_minus_w == 0 ? 1 : 2) iff (s_wr) {
      bins none_aw_first = {RACE_NONE*4+0};       bins none_same = {RACE_NONE*4+1};       bins none_w_first = {RACE_NONE*4+2};
      bins same_aw_first = {RACE_SAME_CYCLE*4+0}; bins same_same = {RACE_SAME_CYCLE*4+1}; bins same_w_first = {RACE_SAME_CYCLE*4+2};
      bins half_aw_first = {RACE_HALF*4+0};                                                bins half_w_first = {RACE_HALF*4+2};
      bins capt_aw_first = {RACE_CAPTURED*4+0};   bins capt_same = {RACE_CAPTURED*4+1};   bins capt_w_first = {RACE_CAPTURED*4+2};
      illegal_bins half_same_cycle = {RACE_HALF*4+1};
    }
    x_bp_kind : cross cp_backpressure, cp_kind;
    x_ready_kind : cross cp_ready_early, cp_kind;
  endgroup

  // BRG-REQ-002 (§10 throughput, §11 back-to-back): request stall (cycles
  // AWVALID/ARVALID waited for READY, i.e. single-outstanding gating) and
  // latency from acceptance to the response handshake, per kind.
  covergroup cg_timing with function sample(bit s_wr, int unsigned s_stall, int unsigned s_latency);
    // Intent: stall and latency bins reached by reads and by writes.
    cp_kind : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    // Bins: accepted at once, after 1, 2-4, or 5 or more cycles.
    cp_req_stall : coverpoint s_stall { bins none = {0}; bins one = {1}; bins few = {[2:4]}; bins many = {[5:$]}; }
    // Bins: the §10 best case (4 cycles; up to 6 with the RMW read leg) and
    // longer, from wait states and back-pressure.
    cp_latency : coverpoint s_latency { bins best = {[0:4]}; bins short_ = {[5:6]}; bins mid = {[7:12]}; bins long_ = {[13:$]}; }
    x_stall_kind : cross cp_req_stall, cp_kind;
    x_latency_kind : cross cp_latency, cp_kind;
  endgroup

  // BRG-REQ-011: control block registers read and written, with write strobes.
  // At DATA_W = 64 a read samples both registers of the beat, a write each
  // register whose lanes carry a strobe (or the addressed one with none).
  covergroup cg_csr with function sample(logic [11:0] s_off, bit s_wr, brg_strb_e s_strb, bit s_unaligned);
    // Intent: every register of §9.2 and the reserved space (0x018-0xFFF).
    // Bins: one per register offset, one for all reserved offsets.
    cp_reg : coverpoint s_off {
      bins id = {OFF_ID}; bins ctrl = {OFF_CTRL}; bins timeout = {OFF_TIMEOUT};
      bins status = {OFF_STATUS}; bins err_addr = {OFF_ERR_ADDR}; bins err_info = {OFF_ERR_INFO};
      bins reserved = {[12'h018:12'hFFF]};
    }
    // Intent: every register read and written (x_reg_dir).
    cp_dir : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    // Intent: byte strobes on control-block writes (§9.3, §9.4). Bins: the
    // strobe class within the register's own 4 lanes. Vacuity: writes.
    cp_wstrb : coverpoint s_strb iff (s_wr) {
      bins full = {STRB_FULL}; bins none = {STRB_ZERO}; bins one_byte = {STRB_BYTE};
      bins partial = {STRB_HALF_LO, STRB_HALF_HI, STRB_OTHER};
    }
    // Intent: aligned and unaligned register offsets (§5, BRG-BUG-001).
    cp_unaligned : coverpoint s_unaligned { bins aligned = {0}; bins unaligned = {1}; }
    x_reg_dir : cross cp_reg, cp_dir;
    // Intent: the RW registers with every strobe class (§9.3, §9.4 byte
    // strobes). Vacuity: writes.
    cp_rw_reg : coverpoint s_off iff (s_wr) { bins ctrl = {OFF_CTRL}; bins timeout = {OFF_TIMEOUT}; }
    x_rw_strb : cross cp_rw_reg, cp_wstrb;
    x_dir_unaligned : cross cp_dir, cp_unaligned;  // BRG-BUG-001 decode territory
  endgroup

  // BRG-REQ-009 (D3): APB wait cycles against TIMEOUT, per TIMEOUT value class.
  covergroup cg_timeout with function sample(brg_to_rel_e s_rel, brg_to_val_e s_val, bit s_wr);
    // Intent: a transfer below, exactly at and over the limit (D3). Bins:
    // waits < TIMEOUT, waits == TIMEOUT (completes), abandoned. A transfer
    // that completes after more than TIMEOUT wait cycles is illegal: the
    // bridge must have abandoned it (§8.1, D3).
    cp_rel : coverpoint s_rel {
      bins below = {TO_BELOW}; bins at_limit = {TO_AT_LIMIT}; bins abort = {TO_ABORT};
      illegal_bins over = {TO_OVER};
    }
    // Intent: the TIMEOUT value classes of §9.4: small (1-15), the reset
    // default 0x1000, the maximum 0xFFFF, any other. TIMEOUT = 0 has no
    // "below the limit" case (zero waits is at the limit), so it is covered
    // on its own (cp_zero), with "below" illegal.
    cp_val : coverpoint s_val {
      bins below_16 = {TOV_SMALL}; bins dflt = {TOV_DEFAULT}; bins max = {TOV_MAX}; bins other = {TOV_OTHER};
    }
    cp_zero : coverpoint s_rel iff (s_val == TOV_ZERO) {
      bins at_limit = {TO_AT_LIMIT}; bins abort = {TO_ABORT};
      illegal_bins below = {TO_BELOW, TO_OVER};
    }
    // Intent: abort and at-limit cases on reads and on writes (the write may
    // be either RMW leg). Vacuity: only transfers with TO_EN = 1 are sampled.
    cp_kind : coverpoint s_wr { bins read = {0}; bins write = {1}; }
    x_rel_val : cross cp_rel, cp_val;
    x_rel_kind : cross cp_rel, cp_kind;
  endgroup
  // BRG-REQ-005/007/009: which leg of a partial write ended it.
  covergroup cg_leg with function sample(brg_leg_e s_leg);
    // Intent: each way a read-modify-write ends (§5.1 error mapping). Bins:
    // both legs OK; read leg PSLVERR or timeout (no write leg); write leg
    // PSLVERR or timeout.
    cp_leg : coverpoint s_leg {
      bins both_ok = {LEG_BOTH_OK}; bins read_slverr = {LEG_READ_SLVERR}; bins read_timeout = {LEG_READ_TIMEOUT};
      bins write_slverr = {LEG_WRITE_SLVERR}; bins write_timeout = {LEG_WRITE_TIMEOUT};
    }
  endgroup

  // BRG-REQ-014: the error record as the DUT reports it.
  covergroup cg_errrec with function sample(bit s_is_status, bit s_valid, logic [1:0] s_code, logic [3:0] s_info,
                                            bit s_after_reset, int unsigned s_change);
    // STATUS.LAST_ERR_VALID: clear and set.
    cp_valid : coverpoint s_valid iff (s_is_status) { bins clear = {0}; bins set = {1}; }
    // Bins: a record seen set, then a reset, then read clear (§4.1, §9.5).
    cp_cleared_by_reset : coverpoint s_after_reset iff (s_is_status && !s_valid) { bins cleared = {1}; }
    // LAST_ERR_CODE when VALID = 1 (00 is illegal then).
    cp_code : coverpoint s_code iff (s_is_status && s_valid) {
      bins pslverr = {2'b01}; bins decerr = {2'b10}; bins timeout = {2'b11};
      illegal_bins none = {2'b00};
    }
    // ERR_INFO cause flags of a recorded error: exactly one cause; none or
    // several is illegal.
    cp_cause : coverpoint s_info[3:1] iff (!s_is_status && s_info != 0) {
      bins pslverr = {3'b001}; bins decode = {3'b010}; bins timeout = {3'b100};
      illegal_bins no_cause = {3'b000};
      illegal_bins several = {3'b011, 3'b101, 3'b110, 3'b111};
    }
    cp_is_write : coverpoint s_info[0] iff (!s_is_status && s_info != 0) { bins read = {0}; bins write = {1}; }
    x_cause_dir : cross cp_cause, cp_is_write;
    // Intent: a later error overwrites the record (§9.5 "last error"):
    // LAST_ERR_CODE read again since the previous STATUS read that showed a
    // record, unchanged or a different code. Vacuity: STATUS reads with
    // VALID = 1 that follow another such read since reset.
    cp_code_change : coverpoint s_change iff (s_is_status && s_valid && s_change != 0) {
      bins same = {1}; bins overwritten = {2};
    }
  endgroup

  // BRG-REQ-008/009/011: CTRL writes, the value before and after (§9.3), as
  // observed on the bus (obs_en / obs_to_en, see header).
  covergroup cg_ctrl with function sample(bit s_en_before, bit s_en_after, bit s_to_before, bit s_to_after);
    // Intent: the bridge disabled, re-enabled, and ENABLE rewritten unchanged.
    cp_en_trans : coverpoint {s_en_before, s_en_after} {
      bins disable_ = {2'b10}; bins enable_ = {2'b01}; bins unchanged = {2'b00, 2'b11};
    }
    // Intent: the timeout armed, disarmed, and TO_EN rewritten unchanged.
    cp_to_trans : coverpoint {s_to_before, s_to_after} {
      bins arm = {2'b01}; bins disarm = {2'b10}; bins unchanged = {2'b00, 2'b11};
    }
  endgroup

  // BRG-REQ-004/007/009/016: every APB transfer as seen on the bus.
  covergroup cg_apb with function sample(bit s_write, int unsigned s_waits, bit s_slverr, bit s_aborted,
                                         bit s_noisy, int unsigned s_gap, bit s_gap_valid);
    // Intent: reads and writes on APB (a partial write gives one of each).
    cp_dir : coverpoint s_write { bins read = {0}; bins write = {1}; }
    // Intent: PREADY low for 0, 1, a few, many ACCESS cycles (§6.3 waits).
    cp_waits : coverpoint s_waits { bins none = {0}; bins one = {1}; bins few = {[2:4]}; bins many = {[5:$]}; }
    // Intent: how the transfer ended; an abort never carries PSLVERR.
    cp_end : coverpoint {s_aborted, s_slverr} {
      bins ready = {2'b00}; bins slverr = {2'b01}; bins aborted = {2'b10};
      illegal_bins aborted_with_slverr = {2'b11};
    }
    // BRG-REQ-016: PSLVERR driven high during wait states (to be ignored),
    // per way the transfer ended. Vacuity: only transfers with wait states.
    cp_noise : coverpoint s_noisy iff (s_waits > 0) { bins quiet = {0}; bins noisy = {1}; }
    // Idle cycles since the previous APB transfer (the first transfer after
    // reset is not sampled). Between transactions the bridge must return the
    // AXI response and pass through IDLE before the next SETUP (§7.3), so the
    // nearest bin is 1-4 cycles. Gap 0 is the RMW write leg directly after its
    // read leg (§5.1); a read can never start with gap 0 (illegal).
    cp_gap_wr : coverpoint s_gap iff (s_gap_valid && s_write) {
      bins rmw_write_leg = {0}; bins near = {[1:4]}; bins far = {[5:$]};
    }
    cp_gap_rd : coverpoint s_gap iff (s_gap_valid && !s_write) {
      bins near = {[1:4]}; bins far = {[5:$]};
      illegal_bins back_to_back = {0};
    }
    x_dir_waits : cross cp_dir, cp_waits;
    x_dir_end : cross cp_dir, cp_end;
    x_noise_end : cross cp_noise, cp_end;
  endgroup

  // BRG-REQ-004 (IHI0024 §3, MAS §6, §7.4): APB phase transitions, sampled at
  // every clock edge out of reset as previous*4+current phase. Legal: stay
  // idle, start SETUP, SETUP->ACCESS (with or without wait), wait->wait,
  // wait->done, wait->idle (timeout abort), done->idle, done->SETUP (the RMW
  // write leg follows its read leg directly). Illegal: IDLE->ACCESS,
  // SETUP->IDLE, SETUP->SETUP, a second ACCESS without SETUP, ACCESS->SETUP
  // without PREADY.
  covergroup cg_apb_fsm with function sample(brg_apb_ph_e s_prev, brg_apb_ph_e s_cur);
    // Intent: every legal APB phase transition; the illegal ones are checks.
    cp_trans : coverpoint int'(s_prev) * 4 + int'(s_cur) {
      bins idle_idle   = {PH_IDLE*4+PH_IDLE};
      bins idle_setup  = {PH_IDLE*4+PH_SETUP};
      bins setup_wait  = {PH_SETUP*4+PH_WAIT};
      bins setup_last  = {PH_SETUP*4+PH_LAST};
      bins wait_wait   = {PH_WAIT*4+PH_WAIT};
      bins wait_last   = {PH_WAIT*4+PH_LAST};
      bins wait_abort  = {PH_WAIT*4+PH_IDLE};
      bins last_idle   = {PH_LAST*4+PH_IDLE};
      bins last_setup  = {PH_LAST*4+PH_SETUP};
      illegal_bins idle_to_access  = {PH_IDLE*4+PH_WAIT, PH_IDLE*4+PH_LAST};
      illegal_bins setup_to_idle   = {PH_SETUP*4+PH_IDLE};
      illegal_bins setup_to_setup  = {PH_SETUP*4+PH_SETUP};
      illegal_bins access_again    = {PH_LAST*4+PH_WAIT, PH_LAST*4+PH_LAST};
      illegal_bins wait_to_setup   = {PH_WAIT*4+PH_SETUP};
    }
  endgroup

  // BRG-REQ-013/015: what was in flight when ARESETn fell.
  covergroup cg_reset with function sample(brg_rst_phase_e s_phase);
    // Intent: a reset in every phase of a transaction (§4.1, §8.2). Bins: the
    // bus state at the last edge before ARESETn fell.
    cp_phase : coverpoint s_phase {
      bins idle = {RP_IDLE}; bins write_partial = {RP_WRITE_PARTIAL};
      bins captured_write = {RP_CAPTURED_WRITE}; bins captured_read = {RP_CAPTURED_READ};
      bins apb_setup = {RP_APB_SETUP}; bins apb_wait = {RP_APB_WAIT}; bins apb_access = {RP_APB_ACCESS};
      bins response = {RP_RESPONSE}; bins rmw_read_leg = {RP_RMW_READ};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    apb_imp = new("apb_imp", this);
    axi_imp = new("axi_imp", this);
    rst_imp = new("rst_imp", this);
    cg_txn = new(); cg_lane = new(); cg_order = new(); cg_timing = new(); cg_csr = new(); cg_timeout = new();
    cg_leg = new(); cg_errrec = new(); cg_apb = new(); cg_apb_fsm = new(); cg_reset = new(); cg_ctrl = new();
    cg_decode = new();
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
    if (s == lo) return STRB_HALF_LO;
    if (s == ~lo) return STRB_HALF_HI;
    return STRB_OTHER;
  endfunction
  static function brg_strb_e classify4(logic [3:0] s);
    if (s == 4'hF) return STRB_FULL;
    if (s == 4'h0) return STRB_ZERO;
    if ($countones(s) == 1) return STRB_BYTE;
    if (s == 4'h3) return STRB_HALF_LO;
    if (s == 4'hC) return STRB_HALF_HI;
    return STRB_OTHER;
  endfunction

  static function brg_region_e region(logic [ADDR_W-1:0] a);
    if (a < 32'h18) return REG_LOW;
    if (a < APB_BASE) return REG_RESERVED;
    if (a < APB_BASE + 32'h1000) return APB_BOTTOM;
    if (a >= 32'hFFFF_F000) return APB_TOP;
    return APB_MID;
  endfunction

  static function brg_edge_e edge_of(logic [ADDR_W-1:0] a);
    logic [ADDR_W-1:0] al = brg_model::aligned(a);
    if (al == ADDR_W'(APB_BASE) - ADDR_W'(STRB_W)) return EDGE_CTRL_LAST;
    if (al == ADDR_W'(APB_BASE)) return EDGE_APB_FIRST;
    if (al == brg_model::aligned('1)) return EDGE_APB_LAST;
    return EDGE_NONE;
  endfunction

  static function brg_to_val_e to_val(logic [15:0] v);
    if (v == 0) return TOV_ZERO;
    if (v < 16) return TOV_SMALL;
    if (v == 16'h1000) return TOV_DEFAULT;
    if (v == 16'hFFFF) return TOV_MAX;
    return TOV_OTHER;
  endfunction

  // Outcome from what was observed only, never from the address (§8.1,
  // §9.1): answered OKAY with no APB transfer = a control-block (CSR)
  // access; an abandoned APB transfer; DECERR; SLVERR; OKAY. cp_region_out
  // then crosses this with the address region, so its illegal cells are
  // real checks: a control-block address that produced an APB transfer or
  // a non-OKAY response (ctrl_not_csr), or an APB-window address answered
  // without an APB transfer (apb_as_csr).
  static function brg_out_e observed_outcome(brg_axi_item t, brg_apb_item ops[$]);
    if (ops.size() == 0 && t.resp == RESP_OKAY) return OUT_CSR;
    foreach (ops[i]) if (ops[i].aborted) return OUT_TIMEOUT;
    if (t.resp == RESP_DECERR) return OUT_DECERR;
    if (t.resp == RESP_SLVERR) return OUT_SLVERR;
    return OUT_OKAY;
  endfunction

  function void sample_timeout(brg_apb_item p, bit wr);
    brg_to_rel_e r;
    if (!obs_to_en) return;
    if (p.aborted) r = TO_ABORT;
    else if (p.waits == 32'(obs_to)) r = TO_AT_LIMIT;
    else if (p.waits > 32'(obs_to)) r = TO_OVER;
    else r = TO_BELOW;
    cg_timeout.sample(r, to_val(obs_to), wr);
    n_timeout++;
  endfunction

  // CTRL/TIMEOUT shadow (header): one 32-bit register word written at `off`.
  function void obs_apply(logic [11:0] off, logic [31:0] d, logic [3:0] s);
    if (off == OFF_CTRL && s[0]) begin obs_en = d[0]; obs_to_en = d[1]; end
    if (off == OFF_TIMEOUT) begin
      if (s[0]) obs_to[7:0]  = d[7:0];
      if (s[1]) obs_to[15:8] = d[15:8];
    end
  endfunction
  // An OKAY control-block write as it took effect: the spec beat (FD-2), or
  // the RTL decode (exact offset, lanes 0-3) when the scoreboard waived it.
  function void obs_csr_write(brg_axi_item t);
    logic [11:0] base = 12'(brg_model::aligned(t.addr));
    if (sb.last_csr_waived) obs_apply(12'(t.addr), t.data[31:0], t.strb[3:0]);
    else for (int i = 0; i < DATA_W / 32; i++)
      obs_apply(base + 12'(4 * i), t.data[32*i +: 32], t.strb[4*i +: 4]);
  endfunction
  // A checked, aligned read of CTRL or TIMEOUT: the DUT's value replaces the shadow.
  function void obs_csr_read(brg_axi_item t);
    logic [11:0] base = 12'(brg_model::aligned(t.addr));
    if (sb.last_csr_waived || t.resp != RESP_OKAY || t.addr[LSB_W-1:0] != 0) return;
    for (int i = 0; i < DATA_W / 32; i++) begin
      logic [31:0] d = t.data[32*i +: 32];
      if (base + 12'(4 * i) == OFF_CTRL) begin obs_en = d[0]; obs_to_en = d[1]; end
      if (base + 12'(4 * i) == OFF_TIMEOUT) obs_to = d[15:0];
    end
  endfunction

  // Control-block access: each register the beat touches (FD-2), and the
  // error record from the DUT's read data.
  function void sample_csr(brg_axi_item t, bit wr, bit unaligned);
    logic [11:0] base = 12'(brg_model::aligned(t.addr));
    for (int i = 0; i < DATA_W / 32; i++) begin
      logic [11:0] off = base + 12'(4 * i);
      logic [3:0]  s4 = t.strb[4*i +: 4];
      logic [31:0] d  = t.data[32*i +: 32];
      // A read returns both registers of the beat; a write touches those whose
      // lanes carry a strobe. A write with no strobe at all is a no-op write
      // of the whole beat, so it is sampled for each register in it.
      if (!wr || s4 != 0 || t.strb == 0) begin
        cg_csr.sample(off, wr, classify4(s4), unaligned);
        n_csr++;
      end
      if (wr && off == OFF_CTRL && s4[0]) begin
        cg_ctrl.sample(prev_en, obs_en, prev_to_en, obs_to_en);
        n_ctrl++;
      end
      if (!wr && t.resp == RESP_OKAY && !unaligned && !sb.last_csr_waived) begin
        if (off == OFF_STATUS) begin
          int unsigned chg = (!d[1] || !code_seen) ? 0 : (d[3:2] == prev_code) ? 1 : 2;
          cg_errrec.sample(1, d[1], d[3:2], '0, err_before_reset, chg); n_errrec++;
          if (d[1]) begin err_seen = 1; err_before_reset = 0; code_seen = 1; prev_code = d[3:2]; end
          else err_before_reset = 0;
        end
        if (off == OFF_ERR_INFO && d[3:0] != 0) begin
          cg_errrec.sample(0, 0, '0, d[3:0], 0, 0); n_errrec++;
        end
      end
    end
  endfunction

  function void write_cov_axi(brg_axi_item t);
    brg_apb_item ops[$] = ops_q;
    brg_out_e o;
    int unsigned waits = 0;
    bit wr = (t.kind == AXI_WRITE);
    bit unaligned = (t.addr[LSB_W-1:0] != 0);
    ops_q.delete();
    if (sb != null && !sb.last_ok) begin n_unchecked++; return; end   // a mismatch: not counted as covered
    o = observed_outcome(t, ops);
    if (o == OUT_CSR && brg_model::is_ctrl(t.addr)) begin
      if (wr) obs_csr_write(t); else obs_csr_read(t);
    end
    foreach (ops[i]) if (!ops[i].aborted) waits += ops[i].waits;
    cg_txn.sample(wr, o, classify(t.strb), waits, unaligned, obs_to_en, region(t.addr), t.resp, obs_en);
    n_txn++;
    if (edge_of(t.addr) != EDGE_NONE) begin cg_decode.sample(edge_of(t.addr), obs_en, o, wr); n_decode++; end
    if (wr && t.strb != '1 && t.strb != '0)
      for (int i = 0; i < STRB_W; i++) if (t.strb[i]) begin cg_lane.sample(i, $countones(t.strb) == 1); n_lane++; end
    cg_order.sample(wr, t.aw_minus_w, t.race_kind, t.backpressure, t.ready_early, t.during_read);
    n_order++;
    cg_timing.sample(wr, t.req_stall, int'(t.t_resp - t.t_accept));
    n_timing++;
    if (o == OUT_CSR && brg_model::is_ctrl(t.addr)) sample_csr(t, wr, unaligned);
    prev_en = obs_en; prev_to_en = obs_to_en;
    foreach (ops[i]) sample_timeout(ops[i], wr);
    // Partial writes: which leg ended the transaction.
    if (wr && t.strb != '1 && ops.size() != 0) begin
      brg_leg_e l = LEG_BOTH_OK;
      if (ops[0].aborted) l = LEG_READ_TIMEOUT;
      else if (ops[0].slverr) l = LEG_READ_SLVERR;
      else if (ops.size() > 1 && ops[1].aborted) l = LEG_WRITE_TIMEOUT;
      else if (ops.size() > 1 && ops[1].slverr) l = LEG_WRITE_SLVERR;
      cg_leg.sample(l);
      n_leg++;
    end
  endfunction

  function void write_cov_apb(brg_apb_item p);
    ops_q.push_back(p);
    cg_apb.sample(p.write, p.waits, p.slverr, p.aborted, p.noisy, p.gap, p.gap_valid);
    n_apb++;
  endfunction

  function void write_cov_rst(bit b);
    ops_q.delete();
    if (err_seen) err_before_reset = 1;
    err_seen = 0; code_seen = 0;
    prev_en = 1; prev_to_en = 0;
    obs_en = 1; obs_to_en = 0; obs_to = 16'h1000;
  endfunction

  // Reset phase and APB phase transitions, from the tap.
  task run_phase(uvm_phase phase);
    virtual brg_tap_if tap = cfg.tap;
    bit aw_done, w_done, rd_busy, was_reset = 1;
    brg_rst_phase_e ph = RP_IDLE;
    brg_apb_ph_e apb_prev = PH_IDLE, apb_cur;
    forever begin
      @(tap.mon_cb);
      if (!tap.mon_cb.aresetn) begin
        if (!was_reset) begin cg_reset.sample(ph); n_reset++; end
        was_reset = 1; aw_done = 0; w_done = 0; rd_busy = 0; ph = RP_IDLE; apb_prev = PH_IDLE;
        continue;
      end
      was_reset = 0;
      apb_cur = !tap.mon_cb.psel ? PH_IDLE : !tap.mon_cb.penable ? PH_SETUP :
                tap.mon_cb.pready ? PH_LAST : PH_WAIT;
      cg_apb_fsm.sample(apb_prev, apb_cur);
      n_fsm++;
      apb_prev = apb_cur;
      if (tap.mon_cb.awvalid && tap.mon_cb.awready) aw_done = 1;
      if (tap.mon_cb.wvalid && tap.mon_cb.wready) w_done = 1;
      if (tap.mon_cb.arvalid && tap.mon_cb.arready) rd_busy = 1;
      if (tap.mon_cb.bvalid && tap.mon_cb.bready) begin aw_done = 0; w_done = 0; end
      if (tap.mon_cb.rvalid && tap.mon_cb.rready) rd_busy = 0;
      if (tap.mon_cb.bvalid || tap.mon_cb.rvalid) ph = RP_RESPONSE;
      else if (tap.mon_cb.psel && !tap.mon_cb.pwrite && aw_done && w_done) ph = RP_RMW_READ;
      else if (tap.mon_cb.psel && tap.mon_cb.penable) ph = tap.mon_cb.pready ? RP_APB_ACCESS : RP_APB_WAIT;
      else if (tap.mon_cb.psel) ph = RP_APB_SETUP;
      else if (aw_done && w_done) ph = RP_CAPTURED_WRITE;
      else if (rd_busy) ph = RP_CAPTURED_READ;
      else if (aw_done || w_done) ph = RP_WRITE_PARTIAL;
      else ph = RP_IDLE;
    end
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("BRG_COV", $sformatf("FCOV cg_txn samples=%0d pct=%0.1f", n_txn, cg_txn.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_lane samples=%0d pct=%0.1f", n_lane, cg_lane.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_order samples=%0d pct=%0.1f", n_order, cg_order.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_timing samples=%0d pct=%0.1f", n_timing, cg_timing.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_csr samples=%0d pct=%0.1f", n_csr, cg_csr.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_timeout samples=%0d pct=%0.1f", n_timeout, cg_timeout.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_leg samples=%0d pct=%0.1f", n_leg, cg_leg.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_errrec samples=%0d pct=%0.1f", n_errrec, cg_errrec.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_apb samples=%0d pct=%0.1f", n_apb, cg_apb.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_apb_fsm samples=%0d pct=%0.1f", n_fsm, cg_apb_fsm.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_reset samples=%0d pct=%0.1f", n_reset, cg_reset.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_ctrl samples=%0d pct=%0.1f", n_ctrl, cg_ctrl.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV cg_decode samples=%0d pct=%0.1f", n_decode, cg_decode.get_inst_coverage()), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("FCOV not sampled (scoreboard mismatch): %0d transactions", n_unchecked), UVM_NONE)
    `uvm_info("BRG_COV", $sformatf("cg_txn=%0.1f%% cg_order=%0.1f%% cg_timing=%0.1f%% cg_csr=%0.1f%% cg_timeout=%0.1f%% cg_errrec=%0.1f%% cg_apb=%0.1f%% cg_apb_fsm=%0.1f%% cg_reset=%0.1f%% cg_lane=%0.1f%% cg_leg=%0.1f%% cg_ctrl=%0.1f%% cg_decode=%0.1f%%",
              cg_txn.get_inst_coverage(), cg_order.get_inst_coverage(), cg_timing.get_inst_coverage(),
              cg_csr.get_inst_coverage(), cg_timeout.get_inst_coverage(), cg_errrec.get_inst_coverage(),
              cg_apb.get_inst_coverage(), cg_apb_fsm.get_inst_coverage(), cg_reset.get_inst_coverage(),
              cg_lane.get_inst_coverage(), cg_leg.get_inst_coverage(), cg_ctrl.get_inst_coverage(),
              cg_decode.get_inst_coverage()), UVM_NONE)
  endfunction
endclass
