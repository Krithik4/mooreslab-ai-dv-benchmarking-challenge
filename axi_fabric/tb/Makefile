# AXI4 NIC fabric: UVM environment on Verilator.
#
#   make build
#   make run      TEST=fab_smoke_test [SEED=1] [WAIVERS=...] [EXTRA=+UVM_VERBOSITY=UVM_DEBUG]
#                 [TRACE=1 BDIR=build/trace]               VCD in $(BDIR)/wave.vcd
#   make regress  [SEEDS="1 7 42"]
#   make known-bug                                     FAB-BUG reproductions
#   make checkers [ONLY=M3]                            mutation / checker-efficacy runs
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
# Build speed: all cores, and a compiler cache when one is installed (a mutant
# rebuild then recompiles only the C++ of the modules that changed). Verilator's
# generated makefile prefixes every compile with $(OBJCACHE). Set OBJCACHE= to
# build without it; results do not depend on it.
JOBS      ?= 6
CCACHE    ?= $(firstword $(wildcard $(HOME)/tools/ccache/bin/ccache) $(shell command -v ccache 2>/dev/null))
export OBJCACHE ?= $(CCACHE)
RTL_VF    ?= ../ref/rtl/rtl.vf
BDIR      ?= $(BUILD)/default

TB_PRE  := src/fab_params_pkg.sv src/fab_axi_if.sv
TB_POST := src/fab_pkg.sv src/fab_port_sva.sv src/tb_top.sv
TB_DEPS := $(TB_PRE) $(TB_POST) $(wildcard src/*.svh) waivers.vlt
VFLAGS  := --binary --timing --assert -j $(JOBS) -Wall -Wno-DECLFILENAME waivers.vlt
# The Forencich RTL is Verilog-2001 with `default_nettype none and `resetall.
TBFLAGS := $(VFLAGS) -Wno-fatal --vpi --coverage-user --timescale 1ns/1ps --top-module tb_top \
           +incdir+src +incdir+$(UVM_DIR) +incdir+$(dir $(RTL_VF)) $(if $(TRACE),--trace) \
           +define+FAB_SVA_UVM

TEST    ?= fab_smoke_test
SEED    ?= 1
SEEDS   ?= 1 7 42
EXTRA   ?=
# Known-defect waivers for regression (docs/bugs.md); reproductions run without them.
WAIVERS ?= +waive_FAB_BUG_001 +waive_FAB_BUG_002 +waive_FAB_BUG_003 +waive_FAB_BUG_004 +waive_FAB_BUG_005
TESTS   ?= fab_smoke_test fab_routing_test fab_burst_test fab_error_test fab_concurrency_test fab_ordering_test fab_same_id_test \
           fab_outstanding_test fab_exclusive_test fab_reset_test fab_perf_test fab_fairness_test fab_random_test fab_recovery_test            fab_ready_after_valid_test

.PHONY: xinit evidence build run regress known-bug checkers cov-summary clean

$(BDIR)/Vtb_top: $(TB_DEPS) $(RTL_VF) $(wildcard $(dir $(RTL_VF))*.v) $(wildcard $(dir $(RTL_VF))*.sv)
	@mkdir -p $(BDIR)
	$(VERILATOR) $(TBFLAGS) $(XFLAGS) -Mdir $(BDIR) -o Vtb_top \
	  $(UVM_PKG) $(UVM_DPI) $(TB_PRE) -F $(RTL_VF) $(TB_POST) > $(BDIR)/compile.log 2>&1 \
	  || (grep -E '%Error' $(BDIR)/compile.log | head -30; exit 1)
	@echo "built $(BDIR): $$(grep -cE '^%Warning' $(BDIR)/compile.log) warnings in $(BDIR)/compile.log"

build: $(BDIR)/Vtb_top

run: build
	@scripts/run_test.sh $(BDIR) $(TEST) $(SEED) pass $(WAIVERS) $(if $(TRACE),+trace) $(EXTRA)

regress:
	@scripts/regress.sh "$(TESTS)" "$(SEEDS)" "$(WAIVERS) $(EXTRA)"

known-bug: build
	@scripts/run_test.sh $(BDIR) fab_decerr_test 1 fail:FAB-BUG-001
	@scripts/run_test.sh $(BDIR) fab_narrow_burst_test 1 fail:FAB-BUG-002
	@scripts/run_test.sh $(BDIR) fab_recovery_test 1 fail:FAB-BUG-003 +waive_FAB_BUG_001 +waive_FAB_BUG_004
	@scripts/run_test.sh $(BDIR) fab_r_interleave_test 1 "fail:with no outstanding read"
	@scripts/run_test.sh $(BDIR) fab_outstanding_test 1 fail:FAB-BUG-005 +waive_FAB_BUG_001 +waive_FAB_BUG_002 +waive_FAB_BUG_003 +waive_FAB_BUG_004

# Uninitialized state (Verilator is 2-state; testplan "Known gaps"). A build
# with --x-assign unique --x-initial unique, run with +verilator+rand+reset+2,
# starts every register without a declared initial value, and every X the RTL
# assigns, at a random value per seed instead of 0. The tests must pass on
# every seed. Note: the upstream verilog-axi RTL gives its control registers
# a declared power-up value (e.g. `reg m_axi_avalid_reg = 1'b0`), so random
# power-up reaches only its data registers; a missing reset of a control
# register shows only after a reset in mid-traffic. Efficacy: an RTL copy
# whose reset leaves the crossbar address stage's request valid alone must
# fail fab_reset_test (resets with requests in flight).
XI_FLAGS := --x-assign unique --x-initial unique
XI_TESTS ?= fab_smoke_test fab_reset_test fab_random_test
XI_SEEDS ?= 1 7 42 1001 2002
XI_MUT   := $(BUILD)/xinit_mut
xinit:
	@$(MAKE) --no-print-directory build BDIR=$(BUILD)/xinit XFLAGS="$(XI_FLAGS)"
	@for s in $(XI_SEEDS); do for t in $(XI_TESTS); do 	  scripts/run_test.sh $(BUILD)/xinit $$t $$s pass $(WAIVERS) +verilator+rand+reset+2 || exit 1; done; done
	@python3 -I scripts/xinit_mut.py $(XI_MUT)/rtl axi_crossbar_addr.v "        m_axi_avalid_reg <= 1'b0;"
	@$(MAKE) --no-print-directory build BDIR=$(XI_MUT)/obj RTL_VF=$(XI_MUT)/rtl/rtl.vf XFLAGS="$(XI_FLAGS)"
	@echo "efficacy: RTL copy whose reset leaves the address stage's request valid alone (must fail):"
	@scripts/run_test.sh $(XI_MUT)/obj fab_reset_test 1 fail:a_w_beats $(WAIVERS) +verilator+rand+reset+2

checkers:
	@python3 -I scripts/mutate.py $(ONLY)

# Merge the per-run coverage files of the last regression.
cov-summary:
	@python3 -I scripts/cov_merge.py $(BUILD) default

clean:
	rm -rf $(BUILD)

# Regenerate ../docs/results/ from real runs (regress, cov-summary, known-bug,
# checkers). STEPS="regress cov" runs a subset.
evidence:
	@scripts/evidence.sh $(STEPS)
