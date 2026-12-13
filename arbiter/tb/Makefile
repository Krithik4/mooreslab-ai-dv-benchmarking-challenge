# Weighted round robin arbiter: UVM environment on Verilator.
#
#   make build    [CFG=default]                    compile one configuration
#   make run      TEST=wrr_smoke_test [SEED=1] [CFG=default] [TRACE=1]
#   make regress  [SEEDS="1 7 42"] [CFGS="default n4 n2 n64 n128 pw1 pw2 pw6 n128pw6"]
#   make known-bug                                 expected-defect reproduction
#   make cfg-check                                 illegal CREDIT_W, N and ID_BITS must be rejected
#   make cov-summary                               coverage merged over all runs, per config, with holes
#   make plan-csv                                  CSV copies of the plan tables (docs/testplan_*.csv)
#   make checkers                                  mutation / checker-efficacy runs
#   make rtl-lint                                  lint of the supplied RTL alone (MAS §18.1 record)
#   make probe                                     toolchain probe
#
# Tool paths are explicit so non-interactive shells work.

SHELL     := /bin/bash
OSS_CAD   ?= $(HOME)/oss-cad-suite
VERILATOR ?= $(OSS_CAD)/bin/verilator
# Verilator's randomize() calls the z3 SMT solver from PATH, so expose the suite.
export PATH := $(OSS_CAD)/bin:$(PATH)
# UVM: IEEE 1800.2-2020 3.2 package adapted for Verilator, taken from the
# Verilator source tree at the installed revision (see ../docs/README.md).
UVM_DIR   ?= $(HOME)/tools/verilator-src/test_regress/t/uvm
UVM_PKG   ?= $(UVM_DIR)/uvm_pkg_all_v2020_3_2_dpi.svh
UVM_DPI   ?= $(UVM_DIR)/v2020_3_2/dpi/uvm_dpi.cc

BUILD     := build
JOBS      ?= 8
RTL_VF    := ../ref/rtl/rtl.vf

# Parameter configurations. MAS §15: N must be a power of 2 and CREDIT_W must
# hold the largest refill (MAX_PRIO + 1). §12.4 ("efficient up to N = 64") and
# §19 ("does not scale well beyond 128") make 128 the largest size built (D9).
CFG       ?= default
CFG_DEFS_default := +define+WRR_N=32 +define+WRR_PRIORITY_W=4 +define+WRR_CREDIT_W=8
CFG_DEFS_n4      := +define+WRR_N=4  +define+WRR_PRIORITY_W=4 +define+WRR_CREDIT_W=8
CFG_DEFS_n2      := +define+WRR_N=2  +define+WRR_PRIORITY_W=4 +define+WRR_CREDIT_W=8
CFG_DEFS_pw1     := +define+WRR_N=8  +define+WRR_PRIORITY_W=1 +define+WRR_CREDIT_W=2
CFG_DEFS_n64     := +define+WRR_N=64 +define+WRR_PRIORITY_W=4 +define+WRR_CREDIT_W=8
CFG_DEFS_n128    := +define+WRR_N=128 +define+WRR_PRIORITY_W=4 +define+WRR_CREDIT_W=8
# Narrowest legal widths: weights 0..3, refill up to 4 in a 3-bit counter.
CFG_DEFS_pw2     := +define+WRR_N=8  +define+WRR_PRIORITY_W=2 +define+WRR_CREDIT_W=3
# Wide weights 0..63, refill up to 64 in a 7-bit counter (narrowest legal width).
CFG_DEFS_pw6     := +define+WRR_N=16 +define+WRR_PRIORITY_W=6 +define+WRR_CREDIT_W=7
# Both extremes at once: the largest N with the widest weights.
CFG_DEFS_n128pw6 := +define+WRR_N=128 +define+WRR_PRIORITY_W=6 +define+WRR_CREDIT_W=7
# Illegal on purpose: refill 16 does not fit 4 bits. Only used by cfg-check.
CFG_DEFS_badcw   := +define+WRR_N=8  +define+WRR_PRIORITY_W=4 +define+WRR_CREDIT_W=4
# Illegal on purpose: N=12 is not a power of 2 (MAS §15). Only used by cfg-check.
CFG_DEFS_badn    := +define+WRR_N=12 +define+WRR_PRIORITY_W=4 +define+WRR_CREDIT_W=8
# Illegal on purpose: ID_BITS=4 for N=8, so pointer_r and prio_id could reach N
# (MAS §16.1, ARB-REQ-014/015). Only used by cfg-check.
CFG_DEFS_badid   := +define+WRR_N=8  +define+WRR_PRIORITY_W=4 +define+WRR_CREDIT_W=8 +define+WRR_ID_BITS=4

TB_SRCS := src/wrr_params_pkg.sv src/wrr_if.sv src/wrr_state_if.sv src/wrr_pkg.sv src/wrr_pin_sva.sv src/wrr_pin_sva_bind.sv \
           src/wrr_credit_sva.sv src/wrr_select_sva.sv src/wrr_prio_sva.sv src/wrr_reset_sva.sv \
           src/wrr_sva_bind.sv src/tb_top.sv
TB_DEPS := $(TB_SRCS) $(wildcard src/*.svh) waivers.vlt rtl_timing.vlt Makefile

# DECLFILENAME off: probe/top files hold several units by design.
VFLAGS  := --binary --timing --assert -j $(JOBS) -Wall -Wno-DECLFILENAME waivers.vlt
# The RTL has no `timescale; give it the TB's 1ns/1ps so its #2 is 2 ns.
# --coverage-user: every run writes its covergroup bins and cover-property hits
# to <test>_s<seed>.dat, merged per configuration by scripts/cov_merge.py.
TBFLAGS := $(VFLAGS) rtl_timing.vlt -Wno-fatal --vpi --coverage-user --timescale 1ns/1ps --top-module tb_top \
           +incdir+src +incdir+$(UVM_DIR) +define+WRR_SVA_UVM

TEST    ?= wrr_smoke_test
SEED    ?= 1
SEEDS   ?= 1 7 42
CFGS    ?= default n4 n2 n64 n128 pw1 pw2 pw6 n128pw6
# The regression excludes the expected-defect test (see make known-bug).
# Directed tests draw nothing from the seed (identical results on every seed),
# so they run once per configuration (seed 1); the others run on every seed.
DTESTS  ?= wrr_model_selftest wrr_smoke_test wrr_spec_scenario_test wrr_spec_as_drawn_test \
           wrr_refill_update_test
TESTS   ?= wrr_weights_test wrr_ack_stall_test wrr_prio_update_test wrr_req_churn_test \
           wrr_reset_test wrr_random_test

.PHONY: plan-csv evidence build run regress known-bug xinit sweep sva-lint rtl-lint cfg-check cov-summary checkers probe probe-features probe-cov probe-sva \
        probe-uvm clean

# ------------------------------------------------------------------ build/run
# BDIR/RTL_VF are overridden by scripts/mutate.py to build RTL mutants.
BDIR    ?= $(BUILD)/$(CFG)
XFLAGS  ?=

$(BDIR)/Vtb_top: $(TB_DEPS) $(RTL_VF) $(wildcard $(dir $(RTL_VF))*.sv)
	@mkdir -p $(BDIR)
	$(VERILATOR) $(TBFLAGS) $(XFLAGS) $(CFG_DEFS_$(CFG)) -Mdir $(BDIR) -o Vtb_top \
	  $(UVM_PKG) $(UVM_DPI) $(TB_SRCS) -F $(RTL_VF) > $(BDIR)/compile.log 2>&1 \
	  || (grep -E '%Error' $(BDIR)/compile.log | head -30; exit 1)
	@echo "built $(BDIR): $$(grep -cE '^%Warning' $(BDIR)/compile.log) warnings in $(BDIR)/compile.log"

build: $(BDIR)/Vtb_top

run: build
	@scripts/run_test.sh $(BDIR) $(TEST) $(SEED) pass $(if $(TRACE),+trace)

regress:
	@scripts/regress.sh "$(CFGS)" "$(TESTS)" "$(SEEDS)" "$(DTESTS)"

# The RTL's asynchronous reset (bugs.md ARB-BUG-001) must fail the glitch test
# with a scoreboard mismatch; a pass or any other failure is reported.
# Seed sweep beyond the fixed gating seeds (scripts/sweep.sh has the policy):
# the random tests on the default build, SWEEP_N fresh seeds derived from the date.
SWEEP_N ?= 5
sweep:
	@$(MAKE) --no-print-directory build CFG=default
	@scripts/sweep.sh "$(TESTS)" $(SWEEP_N)

# Every assertion module compiled on its own, without UVM: shows each can be
# reused in a non-UVM bench or a formal tool. wrr_pin_sva (pins only) reports
# with $error in every build; the four internal-state modules do so by
# default, and the testbench build adds WRR_SVA_UVM to route them to UVM.
sva-lint:
	$(VERILATOR) --lint-only -Wno-fatal -Wno-lint -Wno-style \
	  --top-module wrr_pin_sva src/wrr_pin_sva.sv && echo "sva-lint: wrr_pin_sva compiles without UVM"
	@for m in wrr_credit_sva wrr_select_sva wrr_prio_sva wrr_reset_sva; do \
	  $(VERILATOR) --lint-only -Wno-fatal -Wno-lint -Wno-style \
	    --top-module $$m src/$$m.sv && echo "sva-lint: $$m compiles without UVM" || exit 1; \
	done

# MAS §18.1 "Lint-clean under standard tools": the supplied RTL linted on its
# own with every warning enabled and no waivers (waivers.vlt is not passed).
# A record, not a gate: the findings belong to the RTL, which is never edited
# (testplan, "MAS text with no requirement row"). Exit status 0 either way.
rtl-lint:
	@mkdir -p $(BUILD)
	@$(VERILATOR) --lint-only -Wall --top-module weighted_round_robin -F $(RTL_VF) > $(BUILD)/rtl_lint.log 2>&1; \
	  grep -E '^%Warning' $(BUILD)/rtl_lint.log | sed -E 's|^%Warning-([A-Z0-9]+): [^:]*/([^/:]+):([0-9]+):[0-9]+: |\1 \2:\3 |'; \
	  echo "rtl-lint: $$(grep -c '^%Warning' $(BUILD)/rtl_lint.log) warning(s) on the supplied RTL, by rule:"; \
	  grep -oE '^%Warning-[A-Z0-9]+' $(BUILD)/rtl_lint.log | sed 's/^%Warning-//' | sort | uniq -c

known-bug:
	@for c in default n64; do \
	  $(MAKE) --no-print-directory build CFG=$$c || exit 1; \
	  scripts/run_test.sh $(BUILD)/$$c wrr_reset_glitch_test 1 fail:WRR_SB_MISMATCH || exit 1; \
	  log=$(BUILD)/$$c/wrr_reset_glitch_test_s1.log; \
	  echo "      scoreboard: $$(grep -m1 -oE 'checked=[0-9]+ .*mismatches=[0-9]+' $$log)"; \
	  echo "      rst_glitch=$$(grep -c 'WRR_RST_GLITCH' $$log) (reset pulses between clock edges, seen by wrr_reset_sva)"; \
	  echo "      state scoreboard: $$(grep -m1 -oE 'checked=[0-9]+ mismatches=[0-9]+ \(pointer [0-9]+, credit [0-9]+, prio [0-9]+\)' $$log)"; \
	  for a in a_prio_frame a_consume_frame a_consume_credit a_consume_pointer a_wait_eligible; do echo "      $$a failures: $$(grep -c "\.$$a:" $$log)"; done; \
	done
	@# Ordinary resets, without the waiver: the reset acts before the edge that
	@# samples it, which the synchronous-reset checks must flag.
	@WRR_WAIVE= scripts/run_test.sh $(BUILD)/default wrr_reset_test 1 fail:a_reset_is_sync || exit 1; \
	  log=$(BUILD)/default/wrr_reset_test_s1.log; \
	  echo "      state scoreboard: $$(grep -m1 -oE 'checked=[0-9]+ mismatches=[0-9]+ .*waived_bug001=[0-9]+' $$log)"; \
	  grep -q WRR_SSB_MISMATCH $$log || { echo "UNEXPECTED: the state scoreboard did not flag ARB-BUG-001"; exit 1; }; \
	  for a in a_reset_is_sync a_consume_frame a_prio_frame a_consume_credit a_consume_pointer; do echo "      $$a failures: $$(grep -c "\.$$a:" $$log)"; done

# Uninitialized state (Verilator is 2-state; testplan "Known gaps"). A build
# with --x-assign unique --x-initial unique, run with +verilator+rand+reset+2,
# starts every register and every X the RTL assigns at a random value per seed
# instead of 0. The tests must pass on every seed: the reset sets all state.
# Efficacy: the same flow on an RTL copy whose reset leaves pointer_r alone
# must fail (the zero-initialized default build cannot notice that defect).
XI_FLAGS := --x-assign unique --x-initial unique
XI_TESTS ?= wrr_smoke_test wrr_reset_test wrr_random_test
XI_SEEDS ?= 1 7 42 1001 2002
XI_MUT   := $(BUILD)/xinit_mut
xinit:
	@$(MAKE) --no-print-directory build BDIR=$(BUILD)/xinit XFLAGS="$(XI_FLAGS)"
	@for s in $(XI_SEEDS); do for t in $(XI_TESTS); do \
	  scripts/run_test.sh $(BUILD)/xinit $$t $$s pass +verilator+rand+reset+2 || exit 1; done; done
	@rm -rf $(XI_MUT)/rtl && mkdir -p $(XI_MUT)/rtl && cp ../ref/rtl/*.sv $(RTL_VF) $(XI_MUT)/rtl/
	@[ "$$(grep -c "pointer_r <= '0;" $(XI_MUT)/rtl/weighted_round_robin.sv)" = 1 ] || { echo "xinit: mutant edit does not apply"; exit 1; }
	@sed -i "s|pointer_r <= '0;|// xinit mutant: pointer_r not reset|" $(XI_MUT)/rtl/weighted_round_robin.sv
	@$(MAKE) --no-print-directory build BDIR=$(XI_MUT)/obj RTL_VF=$(XI_MUT)/rtl/rtl.vf XFLAGS="$(XI_FLAGS)"
	@echo "efficacy: RTL copy whose reset leaves pointer_r alone (must fail):"
	@scripts/run_test.sh $(XI_MUT)/obj wrr_smoke_test 1 fail:WRR_SB_MISMATCH +verilator+rand+reset+2

# MAS §15: a CREDIT_W too narrow for MAX_PRIO + 1, and an N that is not a
# power of 2, must each be reported (WRR_CFG).
cfg-check:
	@$(MAKE) --no-print-directory build CFG=badcw
	@scripts/run_test.sh $(BUILD)/badcw wrr_smoke_test 1 fail:WRR_CFG
	@$(MAKE) --no-print-directory build CFG=badn
	@scripts/run_test.sh $(BUILD)/badn wrr_smoke_test 1 fail:WRR_CFG
	@$(MAKE) --no-print-directory build CFG=badid
	@scripts/run_test.sh $(BUILD)/badid wrr_smoke_test 1 fail:WRR_CFG

cov-summary:
	@python3 -I scripts/cov_merge.py $(BUILD)

# CSV copies of the plan's requirements and test tables (docs/testplan_*.csv).
plan-csv:
	@python3 -I scripts/plan_csv.py

checkers:
	@python3 -I scripts/mutate.py

clean:
	rm -rf $(BUILD)

# ------------------------------------------------------------- toolchain probe
probe: probe-features probe-cov probe-sva probe-uvm
	@echo "PROBE: all checks behaved as expected"

# expect_pass / expect_fail: run a binary and check its exit status.
define expect_pass
	@$(1) $(2) > $(3) 2>&1; rc=$$?; \
	if [ $$rc -ne 0 ]; then echo "UNEXPECTED FAIL rc=$$rc: $(1) $(2) (see $(3))"; exit 1; fi; \
	echo "ok   (rc=0)  $(notdir $(1)) $(2)"
endef
define expect_fail
	@$(1) $(2) > $(3) 2>&1; rc=$$?; \
	if [ $$rc -eq 0 ]; then echo "UNEXPECTED PASS: $(1) $(2) (see $(3))"; exit 1; fi; \
	echo "ok   (rc=$$rc) $(notdir $(1)) $(2) failed as intended"
endef

$(BUILD)/probe/features/Vprobe_features: probe/probe_features.sv waivers.vlt
	@mkdir -p $(BUILD)/probe
	$(VERILATOR) $(VFLAGS) --trace-vcd --top-module probe_features \
	  -Mdir $(BUILD)/probe/features $< > $(BUILD)/probe/features.compile.log 2>&1 \
	  || (cat $(BUILD)/probe/features.compile.log; exit 1)

probe-features:
	@$(MAKE) --no-print-directory $(BUILD)/probe/features/Vprobe_features
	$(call expect_pass,$(BUILD)/probe/features/Vprobe_features,+trace +verilator+seed+1,$(BUILD)/probe/features.pass.log)
	$(call expect_pass,$(BUILD)/probe/features/Vprobe_features,+verilator+seed+7,$(BUILD)/probe/features.seed7.log)
	$(call expect_fail,$(BUILD)/probe/features/Vprobe_features,+BAD,$(BUILD)/probe/features.bad.log)

$(BUILD)/probe/cov/Vprobe_cov: probe/probe_cov.sv waivers.vlt
	@mkdir -p $(BUILD)/probe
	$(VERILATOR) $(VFLAGS) --top-module probe_cov -Mdir $(BUILD)/probe/cov $< \
	  > $(BUILD)/probe/cov.compile.log 2>&1 || (cat $(BUILD)/probe/cov.compile.log; exit 1)

probe-cov:
	@$(MAKE) --no-print-directory $(BUILD)/probe/cov/Vprobe_cov
	$(call expect_pass,$(BUILD)/probe/cov/Vprobe_cov,,$(BUILD)/probe/cov.pass.log)
	$(call expect_fail,$(BUILD)/probe/cov/Vprobe_cov,+ILLEGAL,$(BUILD)/probe/cov.illegal.log)

# Records which SVA constructs are enforced; fails if tool behavior changes.
probe-sva:
	@mkdir -p $(BUILD)/probe
	python3 -I probe/sva_probe.py $(VERILATOR) $(BUILD)/probe/sva > $(BUILD)/probe/sva.log 2>&1; \
	  rc=$$?; cat $(BUILD)/probe/sva.log; exit $$rc

# UVM sources produce many lint warnings, so -Wno-fatal here; warnings stay in the log.
$(BUILD)/probe/uvm/Vprobe_uvm: probe/probe_uvm.sv waivers.vlt
	@mkdir -p $(BUILD)/probe
	$(VERILATOR) $(VFLAGS) -Wno-fatal --vpi --top-module probe_uvm \
	  +incdir+$(UVM_DIR) -Mdir $(BUILD)/probe/uvm \
	  $(UVM_PKG) $(UVM_DPI) $< > $(BUILD)/probe/uvm.compile.log 2>&1 \
	  || (tail -40 $(BUILD)/probe/uvm.compile.log; exit 1)

probe-uvm:
	@$(MAKE) --no-print-directory $(BUILD)/probe/uvm/Vprobe_uvm
	$(call expect_pass,$(BUILD)/probe/uvm/Vprobe_uvm,+UVM_NO_RELNOTES,$(BUILD)/probe/uvm.pass.log)
	$(call expect_fail,$(BUILD)/probe/uvm/Vprobe_uvm,+UVM_NO_RELNOTES +BAD,$(BUILD)/probe/uvm.bad.log)
	$(call expect_fail,$(BUILD)/probe/uvm/Vprobe_uvm,+UVM_NO_RELNOTES +FATAL,$(BUILD)/probe/uvm.fatal.log)

# Regenerate ../docs/results/ from real runs (regress, cov-summary, known-bug,
# checkers). STEPS="regress cov" runs a subset.
evidence:
	@scripts/evidence.sh $(STEPS)
