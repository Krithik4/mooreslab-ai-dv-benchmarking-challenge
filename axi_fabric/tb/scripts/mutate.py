#!/usr/bin/env python3
"""Checker efficacy: each mutant must be caught by the intended checker.

Every mutant is one exact text edit applied to a COPY of the supplied RTL in
build/mut/<name>/ref/rtl/ (the original in ../ref is never touched). The copy
is built, the listed test is run with the known-defect waivers on (as in the
regression), and the run must exit nonzero with the listed signature in its
log. Exit status: number of mutants not detected.
"""
import shutil
import subprocess
import sys
from pathlib import Path

TB = Path(__file__).resolve().parent.parent
RTL = TB.parent / "ref" / "rtl"
WAIVERS = ["+waive_FAB_BUG_001", "+waive_FAB_BUG_002", "+waive_FAB_BUG_003"]

# name: (file, original text, mutated text, test, expected signature, what it breaks)
MUTANTS = {
    "M1_window_shrunk": (
        "axi_nic_fabric_top.sv",
        ".M_ADDR_WIDTH({32'd38, 32'd38, 32'd38})",
        ".M_ADDR_WIDTH({32'd38, 32'd37, 32'd38})",
        "fab_routing_test", "expected 0",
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
}


def run(cmd):
    return subprocess.run(cmd, cwd=TB, text=True, capture_output=True)


def main():
    missed = 0
    only = sys.argv[1:]          # optional mutant names to run
    total = 0
    for name, (fname, orig, mut, test, sig, what) in MUTANTS.items():
        if only and name not in only:
            continue
        total += 1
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
            print(f"BROKEN   {name}: edit applies {text.count(orig)} times (need 1)")
            missed += 1
            continue
        src.write_text(text.replace(orig, mut))
        b = run(["make", "--no-print-directory", "build",
                 f"BDIR=build/mut/{name}/obj", f"RTL_VF=build/mut/{name}/ref/rtl/rtl.vf"])
        if b.returncode != 0:
            print(f"BROKEN   {name}: mutant does not build\n{b.stdout[-800:]}{b.stderr[-800:]}")
            missed += 1
            continue
        r = run(["scripts/run_test.sh", f"build/mut/{name}/obj", test, "1", f"fail:{sig}", *WAIVERS])
        ok = r.returncode == 0
        print(f"{'DETECTED' if ok else 'MISSED  '} {name}: {what}\n         {r.stdout.strip()}")
        missed += not ok
    print(f"CHECKERS: {total - missed}/{total} mutants detected by the intended checker")
    sys.exit(missed)


if __name__ == "__main__":
    main()
