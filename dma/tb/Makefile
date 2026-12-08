# Multi-channel DMA controller: UVM environment on Verilator.
#
#   make build    [CFG=d32|d64]
#   make run      TEST=dma_smoke_test [SEED=1] [CFG=d32] [TRACE=1] [WAIVERS="..."] [EXTRA=...]
#   make regress  [CFGS="d32 d64"] [SEEDS="1 7 42"]
#   make known-bug                                     DMA-BUG reproductions
#   make checkers                                      mutation / checker-efficacy runs
#   make cov-summary                                   merged functional coverage of the last regression
#
# Tool features this flow relies on, and their limits: docs/toolchain.md.

SHELL     := /bin/bash
OSS_CAD   ?= $(HOME)/oss-cad-suite
VERILATOR ?= $(OSS_CAD)/bin/verilator
export PATH := $(OSS_CAD)/bin:$(PATH)
UVM_DIR   ?= $(HOME)/tools/verilator-src/test_regress/t/uvm
UVM_PKG   ?= $(UVM_DIR)/uvm_pkg_all_v2020_3_2_dpi.svh
UVM_DPI   ?= $(UVM_DIR)/v2020_3_2/dpi/uvm_dpi.cc

BUILD     := build
XFLAGS    ?=
JOBS      ?= 4
RTL_VF    ?= ../ref/rtl/rtl.vf
CFG       ?= d32
BDIR      ?= $(BUILD)/$(CFG)
CFG_DEFS_d32 := +define+DMA_DATA_W=32
CFG_DEFS_d64 := +define+DMA_DATA_W=64

# RTL interfaces (from the filelist) must precede the package that uses them.
TB_PRE  := src/dma_params_pkg.sv src/dma_tap_if.sv src/dma_ctl_if.sv
TB_POST := src/dma_pkg.sv src/dma_sva.sv src/dma_fifo_sva.sv src/tb_top.sv
TB_DEPS := $(TB_PRE) $(TB_POST) $(wildcard src/*.svh) waivers.vlt Makefile
VFLAGS  := --binary --timing --assert -j $(JOBS) -Wall -Wno-DECLFILENAME waivers.vlt
TBFLAGS := $(VFLAGS) -Wno-fatal --vpi --coverage-user --timescale 1ns/1ps --top-module tb_top \
           +incdir+src +incdir+$(UVM_DIR) +incdir+$(dir $(RTL_VF))

TEST    ?= dma_smoke_test
SEED    ?= 1
SEEDS   ?= 1 7 42
CFGS    ?= d32 d64
WAIVERS ?= +waive_DMA_BUG_001 +waive_DMA_BUG_002 +waive_DMA_BUG_003 +waive_DMA_BUG_006 +waive_DMA_BUG_007
TESTS   ?= dma_smoke_test dma_reg_test dma_block_test dma_packet_test dma_multi_channel_test \
           dma_sync_test dma_error_test dma_irq_test dma_arb_test dma_reset_test dma_stress_test \
           dma_random_test dma_zero_len_test dma_busy_latch_test dma_max_len_test dma_fifo_fill_test            dma_fairness_test

.PHONY: xinit evidence build run regress known-bug checkers cov-summary clean

$(BDIR)/Vtb_top: $(TB_DEPS) $(RTL_VF) $(wildcard $(dir $(RTL_VF))*.sv)
	@mkdir -p $(BDIR)
	$(VERILATOR) $(TBFLAGS) $(XFLAGS) $(CFG_DEFS_$(CFG)) -Mdir $(BDIR) -o Vtb_top \
	  $(UVM_PKG) $(UVM_DPI) $(TB_PRE) -F $(RTL_VF) $(TB_POST) > $(BDIR)/compile.log 2>&1 \
	  || (grep -E '%Error' $(BDIR)/compile.log | head -30; exit 1)
	@echo "built $(BDIR): $$(grep -cE '^%Warning' $(BDIR)/compile.log) warnings in $(BDIR)/compile.log"

build: $(BDIR)/Vtb_top

run: build
	@scripts/run_test.sh $(BDIR) $(TEST) $(SEED) pass $(if $(TRACE),+trace) $(WAIVERS) $(EXTRA)

regress:
	@scripts/regress.sh "$(CFGS)" "$(TESTS)" "$(SEEDS)" "$(WAIVERS)"

# Each reproduction runs without its own waiver (the others stay on).
known-bug:
	@$(MAKE) --no-print-directory build CFG=d32
	@scripts/run_test.sh $(BUILD)/d32 dma_block_test 1 fail:DMA-BUG-001 +waive_DMA_BUG_002 +waive_DMA_BUG_003 +waive_DMA_BUG_006 +waive_DMA_BUG_007
	@scripts/run_test.sh $(BUILD)/d32 dma_partial_tail_test 1 fail:DMA-BUG-002 +waive_DMA_BUG_001 +waive_DMA_BUG_003 +waive_DMA_BUG_006 +waive_DMA_BUG_007
	@scripts/run_test.sh $(BUILD)/d32 dma_zero_len_test 1 fail:DMA-BUG-003 +waive_DMA_BUG_001 +waive_DMA_BUG_002 +waive_DMA_BUG_006 +waive_DMA_BUG_007
	@scripts/run_test.sh $(BUILD)/d32 dma_reset_glitch_test 1 fail:DMA_SB_MISMATCH $(WAIVERS)
	@scripts/run_test.sh $(BUILD)/d32 dma_large_test 1 fail:a_fifo_no_overflow $(WAIVERS)
	@scripts/run_test.sh $(BUILD)/d32 dma_arb_test 1 fail:DMA-BUG-006 +waive_DMA_BUG_001 +waive_DMA_BUG_002 +waive_DMA_BUG_003 +waive_DMA_BUG_007
	@scripts/run_test.sh $(BUILD)/d32 dma_aw_w_dep_test 1 fail:a_w_not_after_awready +waive_DMA_BUG_001 +waive_DMA_BUG_002 +waive_DMA_BUG_003 +waive_DMA_BUG_006

# Uninitialized state (Verilator is 2-state; testplan "Known gaps"). A build
# with --x-assign unique --x-initial unique, run with +verilator+rand+reset+2,
# starts every register and every X the RTL assigns at a random value per seed
# instead of 0. The tests must pass on every seed: the reset sets all the state
# that matters. Efficacy: the same flow on an RTL copy whose reset leaves
# the read engine state alone must fail (the zero-initialized default build cannot notice that
# defect, since RD_IDLE is 0).
XI_FLAGS := --x-assign unique --x-initial unique
XI_TESTS ?= dma_smoke_test dma_reset_test dma_random_test
XI_SEEDS ?= 1 7 42 1001 2002
XI_MUT   := $(BUILD)/xinit_mut
xinit:
	@$(MAKE) --no-print-directory build BDIR=$(BUILD)/xinit XFLAGS="$(XI_FLAGS)"
	@for s in $(XI_SEEDS); do for t in $(XI_TESTS); do 	  scripts/run_test.sh $(BUILD)/xinit $$t $$s pass $(WAIVERS) +verilator+rand+reset+2 || exit 1; done; done
	@python3 -I scripts/xinit_mut.py $(XI_MUT)/rtl dma_axi_mm_engine.sv "      rd_state       <= RD_IDLE;"
	@$(MAKE) --no-print-directory build BDIR=$(XI_MUT)/obj RTL_VF=$(XI_MUT)/rtl/rtl.vf XFLAGS="$(XI_FLAGS)"
	@echo "efficacy: RTL copy whose reset leaves the read engine state alone (must fail):"
	@scripts/run_test.sh $(XI_MUT)/obj dma_smoke_test 1 fail:a_reset_idle $(WAIVERS) +verilator+rand+reset+2

checkers:
	@python3 -I scripts/mutate.py

# Merge the per-run coverage files of the last regression, per config.
cov-summary:
	@python3 -I scripts/cov_merge.py $(BUILD) $(CFGS)

clean:
	rm -rf $(BUILD)

# Regenerate ../docs/results/ from real runs (regress, cov-summary, known-bug,
# checkers). STEPS="regress cov" runs a subset.
evidence:
	@scripts/evidence.sh $(STEPS)
