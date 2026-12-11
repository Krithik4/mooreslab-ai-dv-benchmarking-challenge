#!/usr/bin/env python3
"""Checker efficacy: each mutant must be caught by the intended checker.

Every mutant is one exact text edit applied to a COPY of the supplied RTL in
build/mut/<name>/ref/rtl/ (the original in ../ref is never touched). The copy
is built, the listed test is run with the known-defect waivers on (as in the
regression), and the run must exit nonzero with the listed signature in its
log. Exit status: number of mutants not detected.
"""
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

TB = Path(__file__).resolve().parent.parent
RTL = TB.parent / "ref" / "rtl"
WAIVERS = ["+waive_FAB_BUG_001", "+waive_FAB_BUG_002", "+waive_FAB_BUG_003", "+waive_FAB_BUG_004",
           "+waive_FAB_BUG_005"]

# name: (file, original text, mutated text, test, expected signature, what it breaks)
MUTANTS = {
    "M1_window_shrunk": (
        "axi_nic_fabric_top.sv",
        ".M_ADDR_WIDTH({32'd38, 32'd38, 32'd38})",
        ".M_ADDR_WIDTH({32'd38, 32'd37, 32'd38})",
        "fab_routing_test", "never reached its manager",
        "manager 1 decodes only half its window (FAB-REQ-001)"),
    "M2_id_not_zero_extended": (
        "axi_nic_fabric_top.sv",
        "assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARID = {{7{1'b0}}, xm_arid[0*7 +: 7]};",
        "assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARID = {{7{1'b1}}, xm_arid[0*7 +: 7]};",
        "fab_smoke_test", "a_id_extend",
        "manager-side ARID upper bits not zero (FAB-REQ-005)"),
    "M3_bid_slice_wrong": (
        "axi_nic_fabric_top.sv",
        "assign xm_bid[0*7 +: 7] = AXI_MASTER_IFM_NIC_FEBM_AXI4_BID[6:0];",
        "assign xm_bid[0*7 +: 7] = {AXI_MASTER_IFM_NIC_FEBM_AXI4_BID[6:4], 4'd0};",
        "fab_smoke_test", "no outstanding write",
        "B returned with the wrong ID (FAB-REQ-005)"),
    "M4_narrow_wstrb_not_steered": (
        "axi_adapter_wr.v",
        "m_axi_wstrb_int = s_axi_wstrb << (addr_reg[M_ADDR_BIT_OFFSET-1:S_ADDR_BIT_OFFSET] * S_STRB_WIDTH);",
        "m_axi_wstrb_int = s_axi_wstrb;",
        "fab_burst_test", "FAB_SB_MISMATCH",
        "adapter does not steer WSTRB by the low address bits (FAB-REQ-004)"),
    "M5_slverr_dropped": (
        "axi_crossbar_wr.v",
        "wire [1:0]             m_axi_bresp_mux  = {2'b11, int_m_axi_bresp} >> b_grant_encoded*2;",
        "wire [1:0]             m_axi_bresp_mux  = {2'b11, {M_COUNT{2'b00}}} >> b_grant_encoded*2;",
        "fab_error_test", "BRESP 0, expected 2",
        "target SLVERR not passed through on B (FAB-REQ-006)"),
    "M6_read_data_bit_flip": (
        "axi_crossbar_rd.v",
        "wire [DATA_WIDTH-1:0]  m_axi_rdata_mux  = {{DATA_WIDTH{1'b0}}, int_m_axi_rdata} >> r_grant_encoded*DATA_WIDTH;",
        "wire [DATA_WIDTH-1:0]  m_axi_rdata_mux  = ({{DATA_WIDTH{1'b0}}, int_m_axi_rdata} >> r_grant_encoded*DATA_WIDTH) ^ 1;",
        "fab_smoke_test", "FAB_SB_MISMATCH",
        "read data corrupted in the crossbar (FAB-REQ-003)"),
    "M7_decerr_rlast_early": (
        "axi_crossbar_rd.v",
        "decerr_len_next = decerr_len_reg-1;\n                        decerr_m_axi_rlast_next = (decerr_len_next == 0);",
        "decerr_len_next = decerr_len_reg-1;\n                        decerr_m_axi_rlast_next = (decerr_len_next == 1);",
        "fab_error_test", "LAST not on the final beat",
        "DECERR read burst ends a beat early (FAB-REQ-002, FAB-REQ-007)"),
    "M8_awprot_not_forwarded": (
        "axi_nic_fabric_top.sv",
        "assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWPROT = xm_awprot[0*3 +: 3];",
        "assign AXI_MASTER_IFM_NIC_FEBM_AXI4_AWPROT = 3'b000;",
        "fab_smoke_test", "AxPROT",
        "AWPROT not forwarded to manager 0 (FAB-REQ-011)"),
    "M9_arqos_not_forwarded": (
        "axi_nic_fabric_top.sv",
        "assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARQOS = xm_arqos[0*4 +: 4];",
        "assign AXI_MASTER_IFM_NIC_FEBM_AXI4_ARQOS = 4'h0;",
        "fab_smoke_test", "AxQOS",
        "ARQOS not forwarded to manager 0 (FAB-REQ-011)"),
    "M10_awlock_dropped": (
        "axi_nic_fabric_top.sv",
        "assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWLOCK = xm_awlock[2];",
        "assign AXI_MASTER_IFM_NIC_DPS_ASLV1_AWLOCK = 1'b0;",
        "fab_exclusive_test", "AxLOCK",
        "AWLOCK not forwarded to manager 2: exclusive writes become normal (FAB-REQ-011, FAB-REQ-012)"),
    "M11_exokay_lost": (
        "axi_crossbar_wr.v",
        "wire [1:0]             m_axi_bresp_mux  = {2'b11, int_m_axi_bresp} >> b_grant_encoded*2;",
        "wire [1:0]             m_axi_bresp_mux  = ({2'b11, int_m_axi_bresp} >> b_grant_encoded*2) & 2'b10;",
        "fab_exclusive_test", "BRESP 0, expected 1",
        "EXOKAY on B returned as OKAY (FAB-REQ-006, FAB-REQ-012)"),
    "M12_write_arbiter_fixed_priority": (
        "axi_crossbar_wr.v",
        ".ARB_TYPE_ROUND_ROBIN(1),\n            .ARB_BLOCK(1),\n            .ARB_BLOCK_ACK(1),\n"
        "            .ARB_LSB_HIGH_PRIORITY(1)\n        )\n        a_arb_inst",
        ".ARB_TYPE_ROUND_ROBIN(0),\n            .ARB_BLOCK(1),\n            .ARB_BLOCK_ACK(1),\n"
        "            .ARB_LSB_HIGH_PRIORITY(1)\n        )\n        a_arb_inst",
        "fab_fairness_test", "round-robin bound",
        "write-address arbitration per manager is fixed priority, not round-robin (FAB-REQ-013)"),
    "M13_aw_register_not_reset": (
        "axi_register_wr.v",
        "        s_axi_awready_reg <= 1'b0;\n        m_axi_awvalid_reg <= 1'b0;\n    end else begin\n"
        "        s_axi_awready_reg <= s_axi_awready_eawly;",
        "        s_axi_awready_reg <= 1'b0;\n    end else begin\n"
        "        s_axi_awready_reg <= s_axi_awready_eawly;",
        "fab_reset_test", "a_reset_quiet",
        "manager-side AW register keeps AWVALID through reset (FAB-REQ-009)"),
    "M14_read_okay_as_exokay": (
        "axi_crossbar_rd.v",
        "wire [1:0]             m_axi_rresp_mux  = {2'b11, int_m_axi_rresp} >> r_grant_encoded*2;",
        "wire [1:0]             m_axi_rresp_mux  = ((({2'b11, int_m_axi_rresp} >> r_grant_encoded*2) & 2'b11) == 2'b00) ? 2'b01 : ({2'b11, int_m_axi_rresp} >> r_grant_encoded*2);",
        "fab_smoke_test", "a_r_exokay",
        "OKAY read responses returned as EXOKAY to non-exclusive reads (FAB-REQ-006, A7.2)"),
    "M15_wstrb_extra_lane": (
        "axi_adapter_wr.v",
        "m_axi_wstrb_int = s_axi_wstrb << (addr_reg[M_ADDR_BIT_OFFSET-1:S_ADDR_BIT_OFFSET] * S_STRB_WIDTH);",
        "m_axi_wstrb_int = (s_axi_wstrb << (addr_reg[M_ADDR_BIT_OFFSET-1:S_ADDR_BIT_OFFSET] * S_STRB_WIDTH)) | 1;",
        "fab_burst_test", "a_wstrb_lanes",
        "up-sizer also strobes byte lane 0 on every beat, outside the beat's lanes (FAB-REQ-004, A3.4.3)"),
    "M16_rvalid_waits_for_rready": (
        "axi_adapter_rd.v",
        "assign s_axi_rvalid = s_axi_rvalid_reg;",
        "assign s_axi_rvalid = s_axi_rvalid_reg && s_axi_rready;",
        "fab_ready_after_valid_test", "a_r_live",
        "adapted-port RVALID shown only while RREADY is high: VALID waits for READY (FAB-REQ-007, A3.2.1)"),
}


def run(cmd):
    return subprocess.run(cmd, cwd=TB, text=True, capture_output=True)


def one(name, jobs):
    """Build and run one mutant; return (detected, report text)."""
    fname, orig, mut, test, sig, what = MUTANTS[name]
    rtl_copy = TB / "build" / "mut" / name / "ref" / "rtl"
    if rtl_copy.exists():
        shutil.rmtree(rtl_copy)
    rtl_copy.mkdir(parents=True)
    for f in RTL.iterdir():
        if f.suffix in (".v", ".sv", ".vf"):
            shutil.copy2(f, rtl_copy / f.name)
    src = rtl_copy / fname
    text = src.read_text()
    if text.count(orig) != 1:
        return False, f"BROKEN   {name}: edit applies {text.count(orig)} times (need 1)"
    src.write_text(text.replace(orig, mut))
    b = run(["make", "--no-print-directory", "build", f"JOBS={jobs}",
             f"BDIR=build/mut/{name}/obj", f"RTL_VF=build/mut/{name}/ref/rtl/rtl.vf"])
    if b.returncode != 0:
        return False, f"BROKEN   {name}: mutant does not build\n{b.stdout[-800:]}{b.stderr[-800:]}"
    r = run(["scripts/run_test.sh", f"build/mut/{name}/obj", test, "1", f"fail:{sig}", *WAIVERS])
    ok = r.returncode == 0
    return ok, f"{'DETECTED' if ok else 'MISSED  '} {name}: {what}\n         {r.stdout.strip()}"


def main():
    # Mutants are independent (own RTL copy, build and log directory), so they
    # run MUT_JOBS at a time (default 2), each build with its
    # share of the cores. Reports print in the fixed M1..Mn order.
    only = sys.argv[1:]          # optional mutant names to run
    names = [n for n in MUTANTS if not only or n in only]
    cores = os.cpu_count() or 4
    par = max(1, int(os.environ.get("MUT_JOBS", 2)))
    # 2 builds x 3 compile jobs = 6 compiles at once: 16 at once (4 x 4)
    # exhausted the WSL instance (15 GB) and disconnected it.
    jobs = max(1, int(os.environ.get("MUT_BUILD_JOBS", 3)))
    with ThreadPoolExecutor(max_workers=par) as ex:
        results = list(ex.map(lambda n: one(n, jobs), names))
    missed = 0
    for ok, report in results:
        print(report)
        missed += not ok
    print(f"CHECKERS: {len(names) - missed}/{len(names)} mutants detected by the intended checker")
    # Scoreboard alone: every mutant again with all assertion failures
    # silenced (+fab_sva_silent, which also leaves out the coverage
    # collector), first on its own test, then on fab_random_test seed 1. A scoreboard
    # error (FAB_SB_MISMATCH, or FAB_SB_NOCHECK from its end-of-test completion
    # check) must be reported. Informational: a fault that only an assertion
    # can see in these tests is listed, not counted as a miss.
    sb_sig = r"UVM_ERROR.*\[FAB_SB_\(MISMATCH\|NOCHECK\)\]"
    sb_alone = 0
    for name in names:
        bdir = TB / "build" / "mut" / name / "obj"
        if not (bdir / "Vtb_top").exists():
            print(f"SVA-ONLY {name}: not built (see above)")
            continue
        hit = None
        for t in dict.fromkeys((MUTANTS[name][3], "fab_random_test")):
            r = run(["scripts/run_test.sh", str(bdir), t, "1", f"fail:{sb_sig}", *WAIVERS, "+fab_sva_silent"])
            if r.returncode == 0:
                hit = t
                break
        sb_alone += hit is not None
        print(f"{'SB-ALONE' if hit else 'SVA-ONLY'} {name}: " +
              (f"scoreboard error with every assertion silenced ({hit} seed 1)" if hit else
               "no scoreboard error with assertions silenced (own test, fab_random_test seed 1)"))
    print(f"SCOREBOARD-ALONE: {sb_alone}/{len(names)} mutants caught by the scoreboard with every assertion silenced")
    sys.exit(missed)


if __name__ == "__main__":
    main()
