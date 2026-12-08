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
WAIVERS = ["+waive_DMA_BUG_001", "+waive_DMA_BUG_002", "+waive_DMA_BUG_006", "+waive_DMA_BUG_007"]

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
        "dma_error_test", "= 00000002, expected 00000004",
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
    "M8_arbiter_fixed_priority": (
        "dma_rr_arbiter.sv",
        "else if (accept) rr_ptr <= (rr_ptr == N-1) ? '0 : rr_ptr + 1'b1;",
        "else if (accept) rr_ptr <= rr_ptr;",
        "dma_arb_test", "service order:",
        "priority never rotates: fixed priority instead of round robin (DMA-REQ-004)"),
    "M9_ch_irq_ignores_enable": (
        "dma_channel.sv", "assign irq        = irq_en & (done | error);",
        "assign irq        = (done | error);",
        "dma_irq_test", "pulsed while IRQ_ENABLE=0",
        "ch_irq pulses with IRQ_ENABLE=0 (DMA-REQ-012)"),
    "M10_dma_irq_unmasked": (
        "dma.sv", "assign dma_irq = |(w_irq_status_ro & w_irq_enable_mask);",
        "assign dma_irq = |w_irq_status_ro;",
        "dma_irq_test", "dma_irq pulsed with no masked-in channel",
        "global interrupt ignores IRQ_ENABLE_MASK (DMA-REQ-015)"),
    "M11_error_code_zero": (
        "dma.sv", "ch_xfer_error_code[i] = ch_xfer_error[i] ? eng_error_code : 8'h00;",
        "ch_xfer_error_code[i] = 8'h00;",
        "dma_error_test", "ERROR set with ERR_CODE 0",
        "channel ERROR reported with a zero ERR_CODE (DMA-REQ-009)"),
    "M12_start_while_disabled": (
        "dma_channel.sv", "if (enable && sync_event) begin", "if (sync_event) begin",
        "dma_reg_test", "= 00000001, expected 00000000",
        "START accepted with ENABLE=0 (DMA-REQ-016)"),
    "M13_busy_never_set": (
        "dma_channel.sv", "busy         <= 1'b1;", "busy         <= 1'b0;",
        "dma_irq_test", "BUSY=0, expected 1",
        "STATUS.BUSY not set while the transfer executes (DMA-REQ-011)"),
    "M14_bready_withheld": (
        "dma_axi_mm_engine.sv", "axi.BREADY  = 1'b1;", "axi.BREADY  = 1'b0;",
        "dma_smoke_test", "a_bready_live",
        "write responses never accepted (DMA-REQ-007)"),
    "M15_error_clears_done": (
        "dma_apb_regs.sv",
        "if (ch_error[i]) r_error_sticky[i] <= 1'b1;",
        "if (ch_error[i]) begin r_error_sticky[i] <= 1'b1; r_done_sticky[i] <= 1'b0; end",
        "dma_error_test", "expected 00000006",
        "an error completion clears a DONE not yet read (DMA-REQ-011, D6)"),
    "M16_err_code_reset_nonzero": (
        "dma_channel.sv",
        "last_err_code <= 8'd0; sync_latched <= 1'b0;",
        "last_err_code <= 8'd5; sync_latched <= 1'b0;",
        "dma_reg_test", "= 00000050, expected 00000000",
        "ERR_CODE nonzero out of reset, before any error (DMA-REQ-011, D5)"),
}


def run(cmd):
    return subprocess.run(cmd, cwd=TB, text=True, capture_output=True)


def main():
    missed = 0
    only = set(sys.argv[1:])          # optional: mutant names to run
    todo = {k: v for k, v in MUTANTS.items() if not only or k in only}
    for name, (fname, orig, mut, test, sig, what) in todo.items():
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
    print(f"CHECKERS: {len(todo) - missed}/{len(todo)} mutants detected by the intended checker")
    # Scoreboard alone: every mutant again with all assertion failures
    # silenced (+dma_sva_silent, which also leaves out the coverage
    # collector), first on its own test, then on dma_random_test seed 1. A scoreboard
    # error (DMA_SB_MISMATCH, or DMA_SB_NOCHECK from its end-of-test completion
    # check) must be reported. Informational: a fault that only an assertion
    # can see in these tests is listed, not counted as a miss.
    sb_sig = r"UVM_ERROR.*\[DMA_SB_\(MISMATCH\|NOCHECK\)\]"
    sb_alone = 0
    for name in todo:
        bdir = TB / "build" / "mut" / name / "obj"
        if not (bdir / "Vtb_top").exists():
            print(f"SVA-ONLY {name}: not built (see above)")
            continue
        hit = None
        for t in dict.fromkeys((todo[name][3], "dma_random_test")):
            r = run(["scripts/run_test.sh", str(bdir), t, "1", f"fail:{sb_sig}", *WAIVERS, "+waive_DMA_BUG_003", "+dma_sva_silent"])
            if r.returncode == 0:
                hit = t
                break
        sb_alone += hit is not None
        print(f"{'SB-ALONE' if hit else 'SVA-ONLY'} {name}: " +
              (f"scoreboard error with every assertion silenced ({hit} seed 1)" if hit else
               "no scoreboard error with assertions silenced (own test, dma_random_test seed 1)"))
    print(f"SCOREBOARD-ALONE: {sb_alone}/{len(todo)} mutants caught by the scoreboard with every assertion silenced")
    sys.exit(missed)


if __name__ == "__main__":
    main()
