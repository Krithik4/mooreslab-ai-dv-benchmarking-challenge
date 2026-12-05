#!/usr/bin/env python3
"""Checker efficacy: each mutant must be caught by the intended checker.

Every mutant is one exact text edit applied to a COPY of the supplied RTL in
build/mut/<name>/ref/rtl/ (the original in ../ref is never touched). The copy
is built (DATA_W = 32), the listed test is run with the known-defect waivers on
(as in the regression), and the run must exit nonzero with the listed
signature in its log. Exit status: number of mutants not detected.
"""
import shutil
import subprocess
import sys
from pathlib import Path

TB = Path(__file__).resolve().parent.parent
RTL = TB.parent / "ref" / "rtl"
WAIVERS = ["+waive_DMA_BUG_001"]

# name: (file, original text, mutated text, test, expected signature, what it breaks)
MUTANTS = {
    "M1_read_data_corrupted": (
        "dma_axi_mm_engine.sv", "fifo_wdata   <= axi.RDATA;", "fifo_wdata   <= axi.RDATA ^ 1;",
        "dma_smoke_test", "write stream byte",
        "read data corrupted on its way into the FIFO (DMA-REQ-008)"),
    "M2_read_error_dropped": (
        "dma_axi_mm_engine.sv",
        "assign read_fault_now  = axi.RVALID && axi.RREADY && (axi.RRESP != AXI_RESP_OKAY);",
        "assign read_fault_now  = 1'b0;",
        "dma_error_test", "APB read 110 = 00000002, expected 00000004",
        "read SLVERR/DECERR not reported as a channel error (DMA-REQ-009)"),
    "M3_4kb_rule_broken": (
        "dma_axi_mm_engine.sv",
        "assign _rd_room       = 32'd4096 - {20'd0, _rd_off};",
        "assign _rd_room       = 32'd8192 - {20'd0, _rd_off};",
        "dma_block_test", "a_ar_shape",
        "read bursts may cross a 4 KB boundary (DMA-REQ-006)"),
    "M4_wlast_early": (
        "dma_axi_mm_engine.sv",
        "axi.WLAST  = wr_data_phase && (wr_beats_left == 8'd1) && ~fifo_empty;",
        "axi.WLAST  = wr_data_phase && (wr_beats_left == 8'd2) && ~fifo_empty;",
        "dma_block_test", "WLAST=",
        "WLAST on the wrong beat (DMA-REQ-007)"),
    "M5_length_not_saturated": (
        "dma_apb_regs.sv",
        "8'h04: r_len_bytes[ch] <= (apb.Pwdata > MAX_BLOCK_BYTES) ? MAX_BLOCK_BYTES : apb.Pwdata;",
        "8'h04: r_len_bytes[ch] <= apb.Pwdata;",
        "dma_reg_test", "APB read",
        "LENGTH_BYTES not saturated at 1 MB (DMA-REQ-010)"),
    "M6_status_not_cleared_on_read": (
        "dma_apb_regs.sv",
        "r_done_sticky[i]  <= ch_done[i];",
        "r_done_sticky[i]  <= r_done_sticky[i];",
        "dma_smoke_test", "APB read",
        "CHANNEL_STATUS.DONE not read-to-clear (DMA-REQ-011)"),
    "M7_external_sync_ignored": (
        "dma_channel.sv",
        "assign sync_event = (sync_en ? ext_sync : 1'b0) | sw_start_pulse;",
        "assign sync_event = sw_start_pulse;",
        "dma_sync_test", "never completed",
        "external start input ignored (DMA-REQ-003)"),
}


def run(cmd):
    return subprocess.run(cmd, cwd=TB, text=True, capture_output=True)


def main():
    missed = 0
    for name, (fname, orig, mut, test, sig, what) in MUTANTS.items():
        rtl_copy = TB / "build" / "mut" / name / "ref" / "rtl"
        if rtl_copy.exists():
            shutil.rmtree(rtl_copy)
        rtl_copy.mkdir(parents=True)
        for f in RTL.iterdir():
            if f.suffix in (".sv", ".vf"):
                shutil.copy2(f, rtl_copy / f.name)
        src = rtl_copy / fname
        text = src.read_text()
        if text.count(orig) != 1:
            print(f"BROKEN   {name}: edit applies {text.count(orig)} times (need 1)")
            missed += 1
            continue
        src.write_text(text.replace(orig, mut))
        b = run(["make", "--no-print-directory", "build", "CFG=d32",
                 f"BDIR=build/mut/{name}/obj", f"RTL_VF=build/mut/{name}/ref/rtl/rtl.vf"])
        if b.returncode != 0:
            print(f"BROKEN   {name}: mutant does not build\n{b.stdout[-800:]}{b.stderr[-800:]}")
            missed += 1
            continue
        r = run(["scripts/run_test.sh", f"build/mut/{name}/obj", test, "1", f"fail:{sig}", *WAIVERS])
        ok = r.returncode == 0
        print(f"{'DETECTED' if ok else 'MISSED  '} {name}: {what}\n         {r.stdout.strip()}")
        missed += not ok
    print(f"CHECKERS: {len(MUTANTS) - missed}/{len(MUTANTS)} mutants detected by the intended checker")
    sys.exit(missed)


if __name__ == "__main__":
    main()
