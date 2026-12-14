# Serial data receiver: UVM environment on Verilator.
#
#   make build                                    compile
#   make run      TEST=srx_smoke_test [SEED=1] [TRACE=1] [WAIVE=1]
#   make regress  [SEEDS="1 7 42"]                 all tests (waiver only where bad-parity frames occur), plus the
#                                                  unwaived SRX-BUG-001 run as a tracked expected failure
#   make known-bug                                 SRX-BUG-001 reproduction (no waiver)
#   make cov-summary                               coverage merged over all runs, with holes
#   make plan-csv                                  CSV copies of the plan tables (docs/testplan_*.csv)
#   make checkers                                  mutation / checker-efficacy runs
#   make sweep    [SWEEP_N=5] [SWEEP_SEEDS=...]    all tests on fresh seeds derived from the date
#
# The toolchain probe lives in ../../arbiter/tb (make probe); it covers this flow too.

SHELL     := /bin/bash
OSS_CAD   ?= $(HOME)/oss-cad-suite
VERILATOR ?= $(OSS_CAD)/bin/verilator
# Verilator's randomize() calls the z3 SMT solver from PATH, so expose the suite.
export PATH := $(OSS_CAD)/bin:$(PATH)
# UVM: IEEE 1800.2-2020 3.2 package adapted for Verilator (see ../docs/README.md).
UVM_DIR   ?= $(HOME)/tools/verilator-src/test_regress/t/uvm
UVM_PKG   ?= $(UVM_DIR)/uvm_pkg_all_v2020_3_2_dpi.svh
UVM_DPI   ?= $(UVM_DIR)/v2020_3_2/dpi/uvm_dpi.cc

BUILD     := build
JOBS      ?= 8
RTL_VF    ?= ../ref/rtl/rtl.vf
BDIR      ?= $(BUILD)/default
XFLAGS    ?=

TB_SRCS := src/srx_if.sv src/srx_state_if.sv src/srx_dp_if.sv src/srx_pkg.sv src/srx_frame_tracker.sv src/srx_output_sva.sv src/srx_timing_sva.sv \
           src/srx_fsm_sva.sv src/srx_stop_sva.sv src/srx_reset_sva.sv src/srx_parity_sva.sv src/srx_bitcount_sva.sv \
           src/srx_parity_path_sva.sv src/srx_env_sva.sv src/tb_top.sv
TB_DEPS := $(TB_SRCS) $(wildcard src/*.svh) waivers.vlt Makefile
VFLAGS  := --binary --timing --assert -j $(JOBS) -Wall -Wno-DECLFILENAME waivers.vlt
# --coverage-user: every run writes its covergroup bins and cover-property hits
# to <test>_s<seed>.dat, merged by scripts/cov_merge.py (make cov-summary).
TBFLAGS := $(VFLAGS) -Wno-fatal --vpi --coverage-user --timescale 1ns/1ps --top-module tb_top \
           +incdir+src +incdir+$(UVM_DIR)

TEST    ?= srx_smoke_test
SEED    ?= 1
SEEDS   ?= 1 7 42
TESTS   ?= srx_model_selftest srx_smoke_test srx_spec_example_test srx_spec_as_drawn_test srx_all_bytes_test \
           srx_parity_error_test srx_stop_error_test srx_back_to_back_test srx_reset_test \
           srx_invalid_b2b_test srx_line_break_test srx_noise_test srx_random_test

.PHONY: plan-csv evidence build run regress known-bug xinit cov-summary checkers sweep clean

$(BDIR)/Vtb_top: $(TB_DEPS) $(RTL_VF) $(wildcard $(dir $(RTL_VF))*.sv)
	@mkdir -p $(BDIR)
	$(VERILATOR) $(TBFLAGS) $(XFLAGS) -Mdir $(BDIR) -o Vtb_top \
	  $(UVM_PKG) $(UVM_DPI) $(TB_SRCS) -F $(RTL_VF) > $(BDIR)/compile.log 2>&1 \
	  || (grep -E '%Error' $(BDIR)/compile.log | head -30; exit 1)
	@echo "built $(BDIR): $$(grep -cE '^%Warning' $(BDIR)/compile.log) warnings in $(BDIR)/compile.log"

build: $(BDIR)/Vtb_top

run: build
	@scripts/run_test.sh $(BDIR) $(TEST) $(SEED) pass $(if $(TRACE),+trace) $(if $(WAIVE),+waive_SRX_BUG_001)

# Regression: the SRX-BUG-001 waiver is on so the rest of each test is still checked.
regress: build
	@scripts/regress.sh "$(TESTS)" "$(SEEDS)"

# SRX-BUG-001 without the waiver: a frame right after a bad-parity frame must be
# lost (MAS §6). Must fail with the scoreboard, the FSM assertion and the
# state scoreboard (DUT in IDLE where MAS §6 gives WAIT_STOP).
known-bug: build
	@scripts/run_test.sh $(BDIR) srx_parity_b2b_test 1 fail:SRX_SB_MISMATCH
	@grep -q "a_stop_bad_parity" $(BDIR)/srx_parity_b2b_test_s1.log \
	  && echo "      a_stop_bad_parity also fired (required)" \
	  || (echo "UNEXPECTED: a_stop_bad_parity did not fire"; exit 1)
	@grep -m1 "SRX_SSB_MISMATCH" $(BDIR)/srx_parity_b2b_test_s1.log | sed 's/^/      /' \
	  && echo "      the state scoreboard also fired (required)" \
	  || (echo "UNEXPECTED: the state scoreboard did not fire"; exit 1)
	@grep -h "\[SRX_SSB\] checked=" $(BDIR)/srx_parity_b2b_test_s1.log | sed 's/.*\[SRX_SSB\] /      state scoreboard: /'

# Uninitialized state (Verilator is 2-state; testplan "Known gaps"). A build
# with --x-assign unique --x-initial unique, run with +verilator+rand+reset+2,
# starts every register and every X the RTL assigns at a random value per seed
# instead of 0. The tests must pass on every seed: the reset sets all state.
# Efficacy: the same flow on an RTL copy whose reset leaves `state` alone must
# fail (the zero-initialized default build cannot notice that defect, since
# IDLE is 0).
XI_FLAGS := --x-assign unique --x-initial unique
XI_TESTS ?= srx_smoke_test srx_reset_test srx_random_test
XI_SEEDS ?= 1 7 42 1001 2002
XI_MUT   := $(BUILD)/xinit_mut
xinit:
	@$(MAKE) --no-print-directory build BDIR=$(BUILD)/xinit XFLAGS="$(XI_FLAGS)"
	@for s in $(XI_SEEDS); do for t in $(XI_TESTS); do \
	  scripts/run_test.sh $(BUILD)/xinit $$t $$s pass +waive_SRX_BUG_001 +verilator+rand+reset+2 || exit 1; done; done
	@rm -rf $(XI_MUT)/rtl && mkdir -p $(XI_MUT)/rtl && cp ../ref/rtl/*.sv $(RTL_VF) $(XI_MUT)/rtl/
	@[ "$$(grep -c 'state       <= IDLE;' $(XI_MUT)/rtl/serial_dp.sv)" = 1 ] || { echo "xinit: mutant edit does not apply"; exit 1; }
	@sed -i 's|state       <= IDLE;|// xinit mutant: state not reset|' $(XI_MUT)/rtl/serial_dp.sv
	@$(MAKE) --no-print-directory build BDIR=$(XI_MUT)/obj RTL_VF=$(XI_MUT)/rtl/rtl.vf XFLAGS="$(XI_FLAGS)"
	@echo "efficacy: RTL copy whose reset leaves state alone (must fail):"
	@scripts/run_test.sh $(XI_MUT)/obj srx_smoke_test 1 fail:a_reset +verilator+rand+reset+2

# Seed sweep beyond the fixed gating seeds (scripts/sweep.sh has the policy).
SWEEP_N ?= 5
sweep: build
	@scripts/sweep.sh "$(TESTS)" $(SWEEP_N)

cov-summary:
	@python3 -I scripts/cov_merge.py $(BUILD)

# CSV copies of the plan's requirements and test tables (docs/testplan_*.csv).
plan-csv:
	@python3 -I scripts/plan_csv.py

checkers:
	@python3 -I scripts/mutate.py

clean:
	rm -rf $(BUILD)

# Regenerate ../docs/results/ from real runs (regress, cov-summary, known-bug,
# checkers). STEPS="regress cov" runs a subset.
evidence:
	@scripts/evidence.sh $(STEPS)
