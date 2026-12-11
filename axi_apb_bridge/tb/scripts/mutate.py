#!/usr/bin/env python3
"""Checker efficacy: each mutant must be caught by the intended checker.

Every mutant is one exact text edit applied to a COPY of the supplied RTL in
build/mut/<name>/ref/rtl/ (the original in ../ref is never touched). The copy
is built (DATA_W = 32 unless the mutant names d64), the listed test is run
with the known-defect waivers on (as in the regression), and the run must exit
nonzero with the listed signature in its log. Each result line also names the
other checkers that fired in the same run (scoreboard BRG_SB_MISMATCH,
assertions BRG_SVA, an illegal coverage bin), so the scoreboard's own kill
rate is visible per mutant. Exit status: number of mutants not detected.
"""
import shutil
import subprocess
import sys
from pathlib import Path

TB = Path(__file__).resolve().parent.parent
RTL = TB.parent / "ref" / "rtl"
WAIVERS = ["+waive_BRG_BUG_001", "+waive_BRG_BUG_002", "+waive_BRG_BUG_003", "+waive_BRG_BUG_004"]

# name: (file, original text, mutated text, test, expected signature, what it breaks[, config])
# (original and mutated text may be tuples: several edits to the same file.)
MUTANTS = {
    "M1_rmw_merge_inverted": (
        "axi2apb_bridge.sv",
        "if (!w_strb[i]) w_data[i*8 +: 8] <= apb3.PRDATA[i*8 +: 8];",
        "if (w_strb[i]) w_data[i*8 +: 8] <= apb3.PRDATA[i*8 +: 8];",
        "brg_partial_write_test", "RMW PWDATA",
        "read-modify-write keeps the wrong byte lanes (BRG-REQ-005)"),
    "M2_read_pslverr_ignored": (
        "axi2apb_bridge.sv",
        "rdata_lat <= apb3.PRDATA;\n            if (apb3.PSLVERR) begin",
        "rdata_lat <= apb3.PRDATA;\n            if (1'b0) begin",
        "brg_error_test", "BRG_SB_MISMATCH",
        "PSLVERR on a read answered with OKAY (BRG-REQ-007)"),
    "M3_disabled_write_forwarded": (
        "axi2apb_bridge.sv",
        "end else if (!ctrl_enable) begin\n              resp_lat        <= RESP_DECERR;\n              err_set         <= 1'b1;\n              err_is_write    <= 1'b1;",
        "end else if (1'b0) begin\n              resp_lat        <= RESP_DECERR;\n              err_set         <= 1'b1;\n              err_is_write    <= 1'b1;",
        "brg_error_test", "BRG_SB_MISMATCH",
        "write forwarded to APB while CTRL.ENABLE = 0 (BRG-REQ-008)"),
    "M4_timeout_one_late": (
        "axi2apb_bridge.sv",
        "assign to_expired = ctrl_to_en && (to_cnt >= ctrl_to_cycles);",
        "assign to_expired = ctrl_to_en && (to_cnt > ctrl_to_cycles);",
        "brg_timeout_test", "BRG_SB_MISMATCH",
        "timeout fires one wait cycle late (BRG-REQ-009)"),
    "M5_pwdata_dropped_in_access": (
        "axi2apb_bridge.sv",
        "apb3.PWRITE  = 1'b1;\n        apb3.PWDATA  = w_data;\n      end\n\n      ST_AXI_BRESP: begin",
        "apb3.PWRITE  = 1'b1;\n        apb3.PWDATA  = '0;\n      end\n\n      ST_AXI_BRESP: begin",
        "brg_apb_rw_test", "a_setup_stable",
        "PWDATA not held from SETUP into ACCESS (BRG-REQ-004)"),
    "M6_csr_strobes_ignored": (
        "bridge_ctrl_blk.sv",
        "assign ctrl_next    = apply_wstrb(ctrl_word,    csr_wdata, csr_wstrb);",
        "assign ctrl_next    = csr_wdata;",
        "brg_csr_test", "BRG_SB_MISMATCH",
        "CTRL write ignores WSTRB (BRG-REQ-011)"),
    "M7_timeout_code_wrong": (
        "bridge_ctrl_blk.sv",
        "if (timeout)      encode_err_code = 2'b11;",
        "if (timeout)      encode_err_code = 2'b10;",
        "brg_timeout_test", "BRG_SB_MISMATCH",
        "STATUS.LAST_ERR_CODE reports DECERR for a timeout (BRG-REQ-014)"),
    "M8_wready_ignores_captured_w": (
        "axi2apb_bridge.sv",
        "if (!w_seen)                         axi4_lite.WREADY  = 1'b1;",
        "axi4_lite.WREADY  = 1'b1;",
        "brg_apb_rw_test", "a_one_w",
        "a second W beat accepted before the write response (BRG-REQ-002)"),
    "M9_penable_in_setup": (
        "axi2apb_bridge.sv",
        "apb3.PADDR   = ar_addr;\n        apb3.PSEL    = 1'b1;\n        apb3.PENABLE = 1'b0;",
        "apb3.PADDR   = ar_addr;\n        apb3.PSEL    = 1'b1;\n        apb3.PENABLE = 1'b1;",
        "brg_smoke_test", "a_access_after_setup",
        "read transfer enters ACCESS without a SETUP cycle (BRG-REQ-004)"),
    "M10_timeout_read_exokay": (
        "axi2apb_bridge.sv",
        "rdata_lat       <= '0;\n            resp_lat        <= RESP_SLVERR;",
        "rdata_lat       <= '0;\n            resp_lat        <= 2'b01;",
        "brg_timeout_test", "a_no_exokay_r",
        "read timeout answered with EXOKAY (BRG-REQ-001, BRG-REQ-009)"),
    "M11_bvalid_not_held": (
        "axi2apb_bridge.sv",
        "if (axi4_lite.BVALID && axi4_lite.BREADY) begin\n            aw_seen <= 1'b0;",
        "if (axi4_lite.BVALID) begin\n            aw_seen <= 1'b0;",
        "brg_order_test", "a_bvalid_hold",
        "BVALID dropped before BREADY (BRG-REQ-001)"),
    "M12_pslverr_read_rdata_zeroed": (
        "axi2apb_bridge.sv",
        "rdata_lat <= apb3.PRDATA;\n            if (apb3.PSLVERR) begin",
        "rdata_lat <= apb3.PSLVERR ? '0 : apb3.PRDATA;\n            if (apb3.PSLVERR) begin",
        "brg_error_test", "BRG_SB_MISMATCH] RDATA",
        "PSLVERR read returns 0 instead of the captured PRDATA (BRG-REQ-010, D1)"),
    "M13_status_busy_zero": (
        "bridge_ctrl_blk.sv",
        "{28'd0, last_err_code_r, last_err_valid_r, bridge_busy}",
        "{28'd0, last_err_code_r, last_err_valid_r, 1'b0}",
        "brg_csr_test", "BRG_SB_MISMATCH",
        "STATUS.BUSY reads 0 during the STATUS read (BRG-REQ-011, FD-1)"),
    "M14_abort_without_to_en": (
        "axi2apb_bridge.sv",
        "assign to_expired = ctrl_to_en && (to_cnt >= ctrl_to_cycles);",
        "assign to_expired = (to_cnt >= ctrl_to_cycles);",
        "brg_timeout_test", "a_abort_when_armed",
        "transfer abandoned with CTRL.TO_EN = 0 (BRG-REQ-009)"),
    "M15_rmw_for_full_strobe": (
        "axi2apb_bridge.sv",
        "end else if (&w_strb) begin",
        "end else if (&w_strb && 1'b0) begin",
        "brg_smoke_test", "a_paddr",
        "full-strobe write performs a read-modify-write (BRG-REQ-005)"),
    "M16_d64_upper_lanes_not_merged": (
        "axi2apb_bridge.sv",
        "for (int i = 0; i < STRB_WIDTH; i++) begin\n                if (!w_strb[i])",
        "for (int i = 0; i < STRB_WIDTH/2; i++) begin\n                if (!w_strb[i])",
        "brg_partial_write_test", "RMW PWDATA",
        "DATA_W = 64 read-modify-write merges only lanes 0-3 (BRG-REQ-005)", "d64"),
    "M17_rmw_write_leg_skips_setup": (
        "axi2apb_bridge.sv",
        "to_cnt <= 16'd0;            // restart timeout for the write leg\n              state  <= ST_APB_SETUP_W;",
        "to_cnt <= 16'd0;            // restart timeout for the write leg\n              state  <= ST_APB_ENABLE_W;",
        "brg_partial_write_test", "cg_apb_fsm",
        "RMW write leg enters ACCESS without SETUP (BRG-REQ-004; illegal APB transition bin)"),
    "M18_read_response_one_cycle_late": (
        "axi2apb_bridge.sv",
        ("  state_t state;\n",
         "      ST_AXI_RRESP: begin\n        axi4_lite.RVALID = 1'b1;",
         "  // Sequential FSM and state latches\n"),
        ("  state_t state;\n  logic rresp_dly;\n",
         "      ST_AXI_RRESP: begin\n        axi4_lite.RVALID = rresp_dly;",
         "  always_ff @(posedge axi4_lite.ACLK) rresp_dly <= (state == ST_AXI_RRESP) && !(axi4_lite.RVALID && axi4_lite.RREADY);\n"
         "  // Sequential FSM and state latches\n"),
        "brg_apb_rw_test", "a_latency_rd",
        "RVALID rises one cycle after the read data is ready (MAS §10 latency; data and protocol unchanged)"),
    "M19_arready_waits_for_arvalid": (
        "axi2apb_bridge.sv",
        "        if (!aw_seen && !w_seen && !ar_seen) axi4_lite.ARREADY = 1'b1;",
        "        if (!aw_seen && !w_seen && !ar_seen && axi4_lite.ARVALID) axi4_lite.ARREADY = 1'b1;",
        "brg_smoke_test", "a_ready_idle",
        "ARREADY raised only once ARVALID is seen, not pre-asserted in IDLE (BRG-REQ-018, Fig. 3a; legal AXI)"),
    "M20_disabled_read_slverr": (
        "axi2apb_bridge.sv",
        "              resp_lat        <= RESP_DECERR;\n              err_set         <= 1'b1;\n              err_is_write    <= 1'b0;",
        "              resp_lat        <= 2'b10;\n              err_set         <= 1'b1;\n              err_is_write    <= 1'b0;",
        "brg_error_test", "a_decerr_r",
        "read to the APB window while CTRL.ENABLE = 0 answered SLVERR instead of DECERR (BRG-REQ-008)"),
}


def run(cmd):
    return subprocess.run(cmd, cwd=TB, text=True, capture_output=True)


def main():
    missed = 0
    only = set(sys.argv[1:])          # optional: mutant names to run
    todo = {k: v for k, v in MUTANTS.items() if not only or k in only}
    sb_hits = 0
    for name, spec in todo.items():
        fname, orig, mut, test, sig, what = spec[:6]
        cfg = spec[6] if len(spec) > 6 else "d32"
        rtl_copy = TB / "build" / "mut" / name / "ref" / "rtl"
        if rtl_copy.exists():
            shutil.rmtree(rtl_copy)
        rtl_copy.mkdir(parents=True)
        for f in RTL.iterdir():
            if f.suffix in (".sv", ".vf"):
                shutil.copy2(f, rtl_copy / f.name)
        src = rtl_copy / fname
        text = src.read_text()
        # One edit, or a tuple of edits applied in order (each must match once).
        edits = list(zip(orig, mut)) if isinstance(orig, tuple) else [(orig, mut)]
        bad = [o for o, _ in edits if text.count(o) != 1]
        if bad:
            print(f"BROKEN   {name}: an edit applies {text.count(bad[0])} times (need 1)")
            missed += 1
            continue
        for o, m in edits:
            text = text.replace(o, m)
        src.write_text(text)
        b = run(["make", "--no-print-directory", "build", f"CFG={cfg}", "JOBS=4",
                 f"BDIR=build/mut/{name}/obj", f"RTL_VF=build/mut/{name}/ref/rtl/rtl.vf"])
        if b.returncode != 0:
            print(f"BROKEN   {name}: mutant does not build\n{b.stdout[-800:]}{b.stderr[-800:]}")
            missed += 1
            continue
        r = run(["scripts/run_test.sh", f"build/mut/{name}/obj", test, "1", f"fail:{sig}", *WAIVERS])
        ok = r.returncode == 0
        log = (TB / "build" / "mut" / name / "obj" / f"{test}_s1.log").read_text(errors="replace")
        also = [lbl for lbl, key in (("scoreboard", "BRG_SB_MISMATCH"), ("assertions", "[BRG_SVA]"),
                                     ("illegal coverage bin", "Illegal bin")) if key in log]
        sb_hits += "BRG_SB_MISMATCH" in log
        print(f"{'DETECTED' if ok else 'MISSED  '} {name} [{cfg}]: {what}\n         {r.stdout.strip()}\n"
              f"         checkers that fired: {', '.join(also) or 'none'}")
        missed += not ok
    print(f"CHECKERS: {len(todo) - missed}/{len(todo)} mutants detected by the intended checker; "
          f"scoreboard also fired on {sb_hits}/{len(todo)}")
    # Scoreboard alone: every mutant again with all assertion failures
    # silenced (+brg_sva_silent, which also leaves out the coverage
    # collector), first on its own test, then on brg_random_test seed 1. A scoreboard
    # error (BRG_SB_MISMATCH, or BRG_SB_NOCHECK from its end-of-test completion
    # check) must be reported. Informational: a fault that only an assertion
    # can see in these tests is listed, not counted as a miss.
    sb_sig = r"UVM_ERROR.*\[BRG_SB_\(MISMATCH\|NOCHECK\)\]"
    sb_alone = 0
    for name in todo:
        bdir = TB / "build" / "mut" / name / "obj"
        if not (bdir / "Vtb_top").exists():
            print(f"SVA-ONLY {name}: not built (see above)")
            continue
        hit = None
        for t in dict.fromkeys((todo[name][3], "brg_random_test")):
            r = run(["scripts/run_test.sh", str(bdir), t, "1", f"fail:{sb_sig}", *WAIVERS, "+brg_sva_silent"])
            if r.returncode == 0:
                hit = t
                break
        sb_alone += hit is not None
        print(f"{'SB-ALONE' if hit else 'SVA-ONLY'} {name}: " +
              (f"scoreboard error with every assertion silenced ({hit} seed 1)" if hit else
               "no scoreboard error with assertions silenced (own test, brg_random_test seed 1)"))
    print(f"SCOREBOARD-ALONE: {sb_alone}/{len(todo)} mutants caught by the scoreboard with every assertion silenced")
    sys.exit(missed)


if __name__ == "__main__":
    main()
