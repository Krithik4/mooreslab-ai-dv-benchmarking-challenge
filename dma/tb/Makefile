# Multi-channel DMA controller: UVM environment on Verilator.
#
#   make build    [CFG=d32|d64]
#   make run      TEST=dma_smoke_test [SEED=1] [CFG=d32] [TRACE=1] [WAIVERS="..."] [EXTRA=...]
#   make regress  [CFGS="d32 d64"] [SEEDS="1 7 42"]
#   make known-bug                                     DMA-BUG reproductions
#   make checkers                                      mutation / checker-efficacy runs
#
# The toolchain probe lives in ../../arbiter/tb (make probe); it covers this flow too.

SHELL     := /bin/bash
OSS_CAD   ?= $(HOME)/oss-cad-suite
VERILATOR ?= $(OSS_CAD)/bin/verilator
export PATH := $(OSS_CAD)/bin:$(PATH)
UVM_DIR   ?= $(HOME)/tools/verilator-src/test_regress/t/uvm
UVM_PKG   ?= $(UVM_DIR)/uvm_pkg_all_v2020_3_2_dpi.svh
UVM_DPI   ?= $(UVM_DIR)/v2020_3_2/dpi/uvm_dpi.cc

BUILD     := build
JOBS      ?= 8
RTL_VF    ?= ../ref/rtl/rtl.vf
CFG       ?= d32
BDIR      ?= $(BUILD)/$(CFG)
CFG_DEFS_d32 := +define+DMA_DATA_W=32
CFG_DEFS_d64 := +define+DMA_DATA_W=64

# RTL interfaces (from the filelist) must precede the package that uses them.
TB_PRE  := src/dma_params_pkg.sv src/dma_tap_if.sv src/dma_ctl_if.sv
TB_POST := src/dma_pkg.sv src/dma_sva.sv src/tb_top.sv
TB_DEPS := $(TB_PRE) $(TB_POST) $(wildcard src/*.svh) waivers.vlt
VFLAGS  := --binary --timing --assert -j $(JOBS) -Wall -Wno-DECLFILENAME waivers.vlt
TBFLAGS := $(VFLAGS) -Wno-fatal --vpi --timescale 1ns/1ps --top-module tb_top \
           +incdir+src +incdir+$(UVM_DIR) +incdir+$(dir $(RTL_VF))

TEST    ?= dma_smoke_test
SEED    ?= 1
SEEDS   ?= 1 7 42
CFGS    ?= d32 d64
WAIVERS ?= +waive_DMA_BUG_001
TESTS   ?= dma_smoke_test dma_reg_test dma_block_test dma_packet_test dma_multi_channel_test \
           dma_sync_test dma_error_test dma_stress_test dma_random_test

.PHONY: build run regress known-bug checkers clean

$(BDIR)/Vtb_top: $(TB_DEPS) $(RTL_VF) $(wildcard $(dir $(RTL_VF))*.sv)
	@mkdir -p $(BDIR)
	$(VERILATOR) $(TBFLAGS) $(CFG_DEFS_$(CFG)) -Mdir $(BDIR) -o Vtb_top \
	  $(UVM_PKG) $(UVM_DPI) $(TB_PRE) -F $(RTL_VF) $(TB_POST) > $(BDIR)/compile.log 2>&1 \
	  || (grep -E '%Error' $(BDIR)/compile.log | head -30; exit 1)
	@echo "built $(BDIR): $$(grep -cE '^%Warning' $(BDIR)/compile.log) warnings in $(BDIR)/compile.log"

build: $(BDIR)/Vtb_top

run: build
	@scripts/run_test.sh $(BDIR) $(TEST) $(SEED) pass $(if $(TRACE),+trace) $(WAIVERS) $(EXTRA)

regress:
	@scripts/regress.sh "$(CFGS)" "$(TESTS)" "$(SEEDS)" "$(WAIVERS)"

known-bug:
	@$(MAKE) --no-print-directory build CFG=d32
	@scripts/run_test.sh $(BUILD)/d32 dma_block_test 1 fail:DMA-BUG-001
	@scripts/run_test.sh $(BUILD)/d32 dma_partial_tail_test 1 fail:DMA-BUG-002 $(WAIVERS)
	@scripts/run_test.sh $(BUILD)/d32 dma_zero_len_test 1 fail:DMA-BUG-003 $(WAIVERS)
	@scripts/run_test.sh $(BUILD)/d32 dma_reset_glitch_test 1 fail:DMA_SB_MISMATCH $(WAIVERS)
	@scripts/run_test.sh $(BUILD)/d32 dma_large_test 1 fail:read\ beats\ requested $(WAIVERS)

checkers:
	@python3 -I scripts/mutate.py

clean:
	rm -rf $(BUILD)
