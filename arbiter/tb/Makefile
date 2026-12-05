# Arbiter verification Makefile. Currently only the toolchain probe.
# Tool paths are explicit so non-interactive shells work.

OSS_CAD   ?= $(HOME)/oss-cad-suite
VERILATOR ?= $(OSS_CAD)/bin/verilator
# Verilator's randomize() calls the z3 SMT solver from PATH, so expose the suite.
export PATH := $(OSS_CAD)/bin:$(PATH)
# UVM: IEEE 1800.2-2020 3.2 package adapted for Verilator, taken from the
# Verilator source tree at the installed revision (see docs/README.md).
UVM_DIR   ?= $(HOME)/tools/verilator-src/test_regress/t/uvm
UVM_PKG   ?= $(UVM_DIR)/uvm_pkg_all_v2020_3_2_dpi.svh
UVM_DPI   ?= $(UVM_DIR)/v2020_3_2/dpi/uvm_dpi.cc

SHELL     := /bin/bash
BUILD     := build
JOBS      ?= 8
# DECLFILENAME off: probe files hold several units by design.
VFLAGS    := --binary --timing --assert -j $(JOBS) -Wall -Wno-DECLFILENAME waivers.vlt

.PHONY: probe probe-features probe-cov probe-sva probe-uvm clean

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

$(BUILD)/features/Vprobe_features: probe/probe_features.sv
	$(VERILATOR) $(VFLAGS) --trace-vcd --top-module probe_features \
	  -Mdir $(BUILD)/features $< > $(BUILD)/features.compile.log 2>&1 \
	  || (cat $(BUILD)/features.compile.log; exit 1)

probe-features: | $(BUILD)
	@$(MAKE) --no-print-directory $(BUILD)/features/Vprobe_features
	$(call expect_pass,$(BUILD)/features/Vprobe_features,+trace +verilator+seed+1,$(BUILD)/features.pass.log)
	$(call expect_pass,$(BUILD)/features/Vprobe_features,+verilator+seed+7,$(BUILD)/features.seed7.log)
	$(call expect_fail,$(BUILD)/features/Vprobe_features,+BAD,$(BUILD)/features.bad.log)

$(BUILD)/cov/Vprobe_cov: probe/probe_cov.sv
	$(VERILATOR) $(VFLAGS) --top-module probe_cov -Mdir $(BUILD)/cov $< \
	  > $(BUILD)/cov.compile.log 2>&1 || (cat $(BUILD)/cov.compile.log; exit 1)

probe-cov: | $(BUILD)
	@$(MAKE) --no-print-directory $(BUILD)/cov/Vprobe_cov
	$(call expect_pass,$(BUILD)/cov/Vprobe_cov,,$(BUILD)/cov.pass.log)
	$(call expect_fail,$(BUILD)/cov/Vprobe_cov,+ILLEGAL,$(BUILD)/cov.illegal.log)

# Records which SVA constructs are enforced; fails if tool behavior changes.
probe-sva: | $(BUILD)
	python3 -I probe/sva_probe.py $(VERILATOR) $(BUILD)/sva > $(BUILD)/sva.log 2>&1; \
	  rc=$$?; cat $(BUILD)/sva.log; exit $$rc

# UVM sources produce many lint warnings, so -Wno-fatal here; warnings stay in the log.
$(BUILD)/uvm/Vprobe_uvm: probe/probe_uvm.sv
	$(VERILATOR) $(VFLAGS) -Wno-fatal --vpi --top-module probe_uvm \
	  +incdir+$(UVM_DIR) -Mdir $(BUILD)/uvm \
	  $(UVM_PKG) $(UVM_DPI) $< > $(BUILD)/uvm.compile.log 2>&1 \
	  || (tail -40 $(BUILD)/uvm.compile.log; exit 1)

probe-uvm: | $(BUILD)
	@$(MAKE) --no-print-directory $(BUILD)/uvm/Vprobe_uvm
	$(call expect_pass,$(BUILD)/uvm/Vprobe_uvm,+UVM_NO_RELNOTES,$(BUILD)/uvm.pass.log)
	$(call expect_fail,$(BUILD)/uvm/Vprobe_uvm,+UVM_NO_RELNOTES +BAD,$(BUILD)/uvm.bad.log)
	$(call expect_fail,$(BUILD)/uvm/Vprobe_uvm,+UVM_NO_RELNOTES +FATAL,$(BUILD)/uvm.fatal.log)

$(BUILD):
	mkdir -p $@

clean:
	rm -rf $(BUILD)
