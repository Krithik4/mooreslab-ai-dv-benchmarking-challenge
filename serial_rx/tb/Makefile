# Serial data receiver: UVM environment on Verilator.
#
#   make build    [RTL=supplied]                  compile (default: the reference-fixed RTL copy)
#   make run      TEST=srx_smoke_test [SEED=1] [TRACE=1] [RTL=supplied]
#   make regress  [SEEDS="1 7 42"]                 all tests on the reference-fixed RTL (must pass), then the
#                                                  one-bug RTL copies, the supplied RTL, and the supplied RTL
#                                                  under its own readings (scripts/regress.sh)
#   make known-bug                                 SRX-BUG-001/002/003 reproductions (each bug alone fails,
#                                                  fixed passes)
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
XFLAGS    ?=
# RTL builds (docs/testplan.md, "Known defect handling"):
#   fixed     build/fixed_rtl = ../ref/rtl with the docs/bugs.md fixes for
#             SRX-BUG-001/002/003 (scripts/fix_rtl.py); the passing baseline.
#             Default.
#   bug00n    the same with only SRX-BUG-00n left in (fix_rtl.py --keep):
#             each bug reproduced alone.
#   supplied  ../ref/rtl as delivered.
# Every check is the MAS one on all of them: nothing is waived or switched
# off. Coverage is merged from the fixed build only.
FIXED_RTL := $(BUILD)/fixed_rtl
RTL       ?= fixed
ifeq ($(RTL),supplied)
RTL_VF    ?= ../ref/rtl/rtl.vf
BDIR      ?= $(BUILD)/supplied
else
RTL_VF    ?= $(FIXED_RTL)/rtl.vf
BDIR      ?= $(BUILD)/fixed
endif
FIXED_ARGS    := BDIR=$(BUILD)/fixed RTL_VF=$(FIXED_RTL)/rtl.vf
SUPPLIED_ARGS := BDIR=$(BUILD)/supplied RTL_VF=../ref/rtl/rtl.vf
BUGS          := 001 002 003
bug_args       = BDIR=$(BUILD)/bug$(1) RTL_VF=$(BUILD)/bug$(1)_rtl/rtl.vf

TB_SRCS := src/srx_if.sv src/srx_state_if.sv src/srx_dp_if.sv src/srx_pkg.sv src/srx_frame_tracker.sv src/srx_pin_framer.sv src/srx_output_sva.sv src/srx_timing_sva.sv \
           src/srx_fsm_sva.sv src/srx_stop_sva.sv src/srx_reset_sva.sv src/srx_parity_sva.sv src/srx_bitcount_sva.sv \
           src/srx_parity_path_sva.sv src/srx_env_sva.sv src/srx_sva_bridge.sv src/tb_top.sv
TB_DEPS := $(TB_SRCS) $(wildcard src/*.svh) waivers.vlt Makefile
VFLAGS  := --binary --timing --assert -j $(JOBS) -Wall -Wno-DECLFILENAME waivers.vlt
# --coverage-user: every run writes its covergroup bins and cover-property hits
# to <test>_s<seed>.dat, merged by scripts/cov_merge.py (make cov-summary).
TBFLAGS := $(VFLAGS) -Wno-fatal --vpi --coverage-user --timescale 1ns/1ps --top-module tb_top \
           +incdir+src +incdir+$(UVM_DIR) +define+SRX_ENV_TIMING

TEST    ?= srx_smoke_test
SEED    ?= 1
SEEDS   ?= 1 7 42
TESTS   ?= srx_model_selftest srx_smoke_test srx_spec_example_test srx_spec_as_drawn_test srx_all_bytes_test \
           srx_parity_error_test srx_stop_error_test srx_back_to_back_test srx_reset_test \
           srx_invalid_b2b_test srx_line_break_test srx_noise_test srx_random_test

.PHONY: plan-csv evidence build run regress known-bug bug-builds xinit cov-summary checkers sweep sva-standalone clean

# The nine checker modules, the frame tracker and the supplied RTL compiled
# alone, without the UVM package and without this bench's UVM bridge
# (srx_sva_bridge.sv): the checkers are the same files the bench uses, so
# they bind into any environment.
SVA_SRCS := $(filter-out src/srx_if.sv src/srx_state_if.sv src/srx_dp_if.sv src/srx_pkg.sv src/srx_sva_bridge.sv src/tb_top.sv,$(TB_SRCS))
sva-standalone:
	$(VERILATOR) --lint-only --timing --assert -Wall -Wno-DECLFILENAME -Wno-fatal waivers.vlt \
	  +incdir+src --top-module serial_dp $(SVA_SRCS) -F ../ref/rtl/rtl.vf
	@echo "sva-standalone: $(words $(SVA_SRCS)) checker sources compiled with the RTL, no UVM package"


$(FIXED_RTL)/rtl.vf: scripts/fix_rtl.py $(wildcard ../ref/rtl/*.sv) ../ref/rtl/rtl.vf
	@python3 -I scripts/fix_rtl.py $(FIXED_RTL)

$(BDIR)/Vtb_top: $(TB_DEPS) $(RTL_VF) $(wildcard $(dir $(RTL_VF))*.sv)
	@mkdir -p $(BDIR)
	$(VERILATOR) $(TBFLAGS) $(XFLAGS) -Mdir $(BDIR) -o Vtb_top \
	  $(UVM_PKG) $(UVM_DPI) $(TB_SRCS) -F $(RTL_VF) > $(BDIR)/compile.log 2>&1 \
	  || (grep -E '%Error' $(BDIR)/compile.log | head -30; exit 1)
	@echo "built $(BDIR): $$(grep -cE '^%Warning' $(BDIR)/compile.log) warnings in $(BDIR)/compile.log"

build: $(BDIR)/Vtb_top

run: build
	@scripts/run_test.sh $(BDIR) $(TEST) $(SEED) pass $(RUN_ARGS) $(if $(TRACE),+trace)

# The one-bug RTL copies: the fixed RTL with only SRX-BUG-00n left in.
$(BUILD)/bug%_rtl/rtl.vf: scripts/fix_rtl.py $(wildcard ../ref/rtl/*.sv) ../ref/rtl/rtl.vf
	@python3 -I scripts/fix_rtl.py $(BUILD)/bug$*_rtl --keep BUG-$*
bug-builds:
	@for b in $(BUGS); do $(MAKE) --no-print-directory $(BUILD)/bug$${b}_rtl/rtl.vf || exit 1; \
	  $(MAKE) --no-print-directory build BDIR=$(BUILD)/bug$$b RTL_VF=$(BUILD)/bug$${b}_rtl/rtl.vf || exit 1; done

# Regression (scripts/regress.sh has the policy).
regress:
	@$(MAKE) --no-print-directory build $(FIXED_ARGS)
	@$(MAKE) --no-print-directory build $(SUPPLIED_ARGS)
	@$(MAKE) --no-print-directory bug-builds
	@scripts/regress.sh "$(TESTS)" "$(SEEDS)" $(BUILD)/fixed $(BUILD)/supplied $(BUILD)/bug001 $(BUILD)/bug002 $(BUILD)/bug003

# Each bug alone (docs/bugs.md), on the fixed RTL with only that bug left in;
# the same test and seed must pass on the reference-fixed RTL.
#   SRX-BUG-001: after a bad-parity frame MAS §6 enters WAIT_STOP:
#     a_stop_bad_parity, the state scoreboard (DUT in IDLE) and the
#     cg_stop_exit illegal bin idle_after_fail must fire, in that cycle.
#   SRX-BUG-002: START must take D0 (DEC-1); in the first MAS §17 frame the
#     RTL restarts the parity checker in START and feeds it nothing:
#     a_pp_feed and the cg_pck_event illegal bin mid_frame must fire.
#   SRX-BUG-003: out_byte must hold the delivered byte between done pulses
#     (MAS §7.1); the RTL shows its shift register.
known-bug:
	@$(MAKE) --no-print-directory build $(FIXED_ARGS)
	@$(MAKE) --no-print-directory bug-builds
	@echo "SRX-BUG-001 alone (must fail):"
	@scripts/run_test.sh $(BUILD)/bug001 srx_parity_b2b_test 1 fail:a_stop_bad_parity
	@grep -q "Illegal bin 'idle_after_fail'" $(BUILD)/bug001/srx_parity_b2b_test_s1.log \
	  && echo "      cg_stop_exit illegal bin idle_after_fail also hit (required)" \
	  || (echo "UNEXPECTED: illegal bin idle_after_fail not hit"; exit 1)
	@grep -m1 "SRX_SSB_MISMATCH" $(BUILD)/bug001/srx_parity_b2b_test_s1.log | sed 's/^/      /' \
	  && echo "      the state scoreboard also fired (required)" \
	  || (echo "UNEXPECTED: the state scoreboard did not fire"; exit 1)
	@echo "SRX-BUG-002 alone (must fail):"
	@scripts/run_test.sh $(BUILD)/bug002 srx_spec_as_drawn_test 1 fail:a_pp_feed
	@grep -q "Illegal bin 'mid_frame'" $(BUILD)/bug002/srx_spec_as_drawn_test_s1.log \
	  && echo "      cg_pck_event illegal bin mid_frame also hit (required)" \
	  || (echo "UNEXPECTED: illegal bin mid_frame not hit"; exit 1)
	@echo "SRX-BUG-003 alone (must fail):"
	@scripts/run_test.sh $(BUILD)/bug003 srx_smoke_test 1 fail:SRX_SB_OUT_BYTE
	@grep -q "a_out_byte_hold" $(BUILD)/bug003/srx_smoke_test_s1.log \
	  && echo "      a_out_byte_hold also fired (required)" \
	  || (echo "UNEXPECTED: a_out_byte_hold did not fire"; exit 1)
	@echo "reference-fixed RTL (the bugs.md fixes; the same tests and seed must pass):"
	@scripts/run_test.sh $(BUILD)/fixed srx_parity_b2b_test 1 pass
	@scripts/run_test.sh $(BUILD)/fixed srx_spec_as_drawn_test 1 pass
	@scripts/run_test.sh $(BUILD)/fixed srx_smoke_test 1 pass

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
xinit: $(FIXED_RTL)/rtl.vf
	@$(MAKE) --no-print-directory build BDIR=$(BUILD)/xinit RTL_VF=$(FIXED_RTL)/rtl.vf XFLAGS="$(XI_FLAGS)"
	@for s in $(XI_SEEDS); do for t in $(XI_TESTS); do \
	  scripts/run_test.sh $(BUILD)/xinit $$t $$s pass +verilator+rand+reset+2 || exit 1; done; done
	@rm -rf $(XI_MUT)/rtl && mkdir -p $(XI_MUT)/rtl && cp $(FIXED_RTL)/*.sv $(FIXED_RTL)/rtl.vf $(XI_MUT)/rtl/
	@[ "$$(grep -c 'state       <= IDLE;' $(XI_MUT)/rtl/serial_dp.sv)" = 1 ] || { echo "xinit: mutant edit does not apply"; exit 1; }
	@sed -i 's|state       <= IDLE;|// xinit mutant: state not reset|' $(XI_MUT)/rtl/serial_dp.sv
	@$(MAKE) --no-print-directory build BDIR=$(XI_MUT)/obj RTL_VF=$(XI_MUT)/rtl/rtl.vf XFLAGS="$(XI_FLAGS)"
	@echo "efficacy: RTL copy whose reset leaves state alone (must fail):"
	@scripts/run_test.sh $(XI_MUT)/obj srx_smoke_test 1 fail:a_reset +verilator+rand+reset+2

# Seed sweep beyond the fixed gating seeds (scripts/sweep.sh has the policy).
SWEEP_N ?= 5
sweep:
	@$(MAKE) --no-print-directory build $(FIXED_ARGS)
	@scripts/sweep.sh "$(TESTS)" $(SWEEP_N)

# Coverage is closed on the reference-fixed RTL's runs (the supplied RTL's
# failing runs stop early and are not merged).
cov-summary:
	@python3 -I scripts/cov_merge.py $(BUILD) fixed sweep xinit

# CSV copies of the plan's requirements and test tables (docs/testplan_*.csv).
plan-csv:
	@python3 -I scripts/plan_csv.py

checkers: $(FIXED_RTL)/rtl.vf
	@python3 -I scripts/mutate.py

clean:
	rm -rf $(BUILD)

# Regenerate ../docs/results/ from real runs (regress, cov-summary, known-bug,
# checkers). STEPS="regress cov" runs a subset.
evidence:
	@scripts/evidence.sh $(STEPS)
