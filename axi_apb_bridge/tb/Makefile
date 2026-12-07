# AXI4-Lite to APB3 bridge: UVM environment on Verilator.
#
#   make build    [CFG=d32|d64]
#   make run      TEST=brg_smoke_test [SEED=1] [CFG=d32] [TRACE=1] [WAIVE=1]
#   make regress  [CFGS="d32 d64"] [SEEDS="1 7 42"]   all known-defect waivers on
#   make known-bug                                     BRG-BUG-001..004 reproductions
#   make checkers                                      mutation / checker-efficacy runs
#   make cov-summary                                   merged functional coverage of the last regression
#   make plan-csv                                      CSV copies of the plan tables; checks their traceability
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
CFG_DEFS_d32 := +define+BRG_DATA_W=32
CFG_DEFS_d64 := +define+BRG_DATA_W=64

# Interfaces from the RTL filelist must precede the package that uses them.
TB_PRE  := src/brg_params_pkg.sv src/brg_tap_if.sv src/brg_rst_if.sv
TB_POST := src/brg_pkg.sv src/brg_sva.sv src/tb_top.sv
TB_DEPS := $(TB_PRE) $(TB_POST) $(wildcard src/*.svh) waivers.vlt Makefile
VFLAGS  := --binary --timing --assert -j $(JOBS) -Wall -Wno-DECLFILENAME waivers.vlt
TBFLAGS := $(VFLAGS) -Wno-fatal --vpi --coverage-user --timescale 1ns/1ps --top-module tb_top \
           +incdir+src +incdir+$(UVM_DIR)

ALL_WAIVERS := +waive_BRG_BUG_001 +waive_BRG_BUG_002 +waive_BRG_BUG_003 +waive_BRG_BUG_004
TEST    ?= brg_smoke_test
SEED    ?= 1
SEEDS   ?= 1 7 42
CFGS    ?= d32 d64
TESTS   ?= brg_smoke_test brg_csr_test brg_apb_rw_test brg_partial_write_test brg_error_test \
           brg_apb_error_test brg_timeout_test brg_timeout_max_test brg_order_test brg_reset_test \
           brg_reset_phase_test brg_reset_csr_test brg_random_test

.PHONY: plan-csv evidence build run regress known-bug checkers cov-summary clean

$(BDIR)/Vtb_top: $(TB_DEPS) $(RTL_VF) $(wildcard $(dir $(RTL_VF))*.sv)
	@mkdir -p $(BDIR)
	$(VERILATOR) $(TBFLAGS) $(CFG_DEFS_$(CFG)) -Mdir $(BDIR) -o Vtb_top \
	  $(UVM_PKG) $(UVM_DPI) $(TB_PRE) -F $(RTL_VF) $(TB_POST) > $(BDIR)/compile.log 2>&1 \
	  || (grep -E '%Error' $(BDIR)/compile.log | head -30; exit 1)
	@echo "built $(BDIR): $$(grep -cE '^%Warning' $(BDIR)/compile.log) warnings in $(BDIR)/compile.log"

build: $(BDIR)/Vtb_top

run: build
	@scripts/run_test.sh $(BDIR) $(TEST) $(SEED) pass $(if $(TRACE),+trace) $(if $(WAIVE),$(ALL_WAIVERS))

regress:
	@scripts/regress.sh "$(CFGS)" "$(TESTS)" "$(SEEDS)" "$(ALL_WAIVERS)"

# Each reproduction keeps the other waivers (the initial reset of every test
# trips BRG-BUG-003) and must fail with its own check. BRG-BUG-004 exists only
# at DATA_W = 64.
known-bug:
	@$(MAKE) --no-print-directory build CFG=d32
	@$(MAKE) --no-print-directory build CFG=d64
	@scripts/run_test.sh $(BUILD)/d32 brg_unaligned_test 1 fail:a_paddr +waive_BRG_BUG_002 +waive_BRG_BUG_003
	@scripts/run_test.sh $(BUILD)/d32 brg_unaligned_csr_test 1 fail:BRG_SB_MISMATCH +waive_BRG_BUG_002 +waive_BRG_BUG_003
	@scripts/run_test.sh $(BUILD)/d32 brg_write_first_test 1 fail:a_write_first +waive_BRG_BUG_001 +waive_BRG_BUG_003
	@scripts/run_test.sh $(BUILD)/d32 brg_reset_outputs_test 1 fail:a_reset_ready_low +waive_BRG_BUG_001 +waive_BRG_BUG_002
	@scripts/run_test.sh $(BUILD)/d64 brg_csr_lanes_test 1 fail:BRG_SB_MISMATCH +waive_BRG_BUG_001 +waive_BRG_BUG_002 +waive_BRG_BUG_003

checkers:
	@python3 -I scripts/mutate.py

# Merge the per-run coverage files of the last regression, per config.
cov-summary:
	@python3 -I scripts/cov_merge.py $(BUILD) $(CFGS)

# CSV copies of the plan's requirements and test tables (docs/testplan_*.csv);
# fails if the two tables and the tests' reqs() disagree.
plan-csv:
	@python3 -I scripts/plan_csv.py

clean:
	rm -rf $(BUILD)

# Regenerate ../docs/results/ from real runs (regress, cov-summary, known-bug,
# checkers). STEPS="regress cov" runs a subset.
evidence:
	@scripts/evidence.sh $(STEPS)
