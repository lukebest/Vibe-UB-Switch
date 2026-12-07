# Vibe-UB-Switch verification (AS-0.1 / SPEC-0.2).
# Native SystemVerilog + Icarus Verilog / Verilator lint / Yosys synthesis.

ROOT      := $(abspath ../..)
RTL       := $(ROOT)/rtl
TB        := $(ROOT)/tb/vibe
RES       := $(TB)/results
INC       := -I$(RTL)/common -I$(TB)/common -I$(TB)/env -I$(TB)/tests -I$(RES)
IVERILOG  ?= iverilog
VVP       ?= vvp
VERILATOR ?= verilator

.PHONY: all sim sim-icarus suite units top neg lint synth cov waves clean help

all: sim

help:
	@echo "make sim            - suite + units (92 TCs) + top + neg + lint + synth"
	@echo "make suite          - fabric+mgmt suite (Icarus)"
	@echo "make suite TC=name  - run single suite test case"
	@echo "make units          - all 92 standalone unit/E2E tests"
	@echo "make top            - top-level tc_top_smoke + tc_top_e2e"
	@echo "make neg            - scan_absent.sh + scan_official_neg.py"
	@echo "make lint           - Verilator full-chip lint (reports/lint/run_lint.sh)"
	@echo "make synth          - Yosys synthesis check (scripts/synth/check_yosys.sh)"
	@echo "make clean          - remove simulation results and build artifacts"

$(RES):
	mkdir -p $(RES)

suite: $(RES)
	$(MAKE) -C $(TB) -f $(TB)/Makefile.icarus suite TC="$(TC)"

units: $(RES)
	$(TB)/scripts/run_units.sh

top: $(RES)
	$(MAKE) -C $(TB) -f $(TB)/Makefile.icarus top
	$(IVERILOG) -g2012 $(INC) -o $(RES)/tc_top_e2e.vvp \
	  $(TB)/tests/tc_top_e2e.sv \
	  $(RTL)/cdc/vibe_sync2.sv $(RTL)/cdc/vibe_afifo.sv \
	  $(RTL)/cdc/vibe_rst_sync.sv $(RTL)/cdc/vibe_gear_160_128.sv \
	  $(RTL)/cdc/vibe_gear_128_160.sv \
	  $(RTL)/pma/vibe_pma_bnd.sv \
	  $(wildcard $(RTL)/pcs/*.sv) \
	  $(RTL)/lmsm/vibe_lmsm.sv \
	  $(wildcard $(RTL)/dll/*.sv) \
	  $(RTL)/nw/vibe_nw_adapt.sv $(RTL)/nw/vibe_icrc.sv \
	  $(wildcard $(RTL)/fabric/*.sv) \
	  $(wildcard $(RTL)/mgmt/*.sv) \
	  $(RTL)/port/vibe_port.sv \
	  $(RTL)/top/vibe_ub_switch.sv
	$(VVP) $(RES)/tc_top_e2e.vvp | tee $(RES)/tc_top_e2e.log
	! grep -q '^FAIL ' $(RES)/tc_top_e2e.log

neg: $(RES)
	python3 $(TB)/scripts/scan_official_neg.py --inc $(RES)/neg_official_scan.inc $(RTL)
	$(TB)/scripts/scan_absent.sh $(RTL) | tee $(RES)/neg_absent.log

lint: $(RES)
	sh $(ROOT)/reports/lint/run_lint.sh
	! grep -qE '%Error-[A-Z]' $(ROOT)/reports/lint/vibe_ub_switch.lint.log

synth: $(RES)
	bash $(ROOT)/scripts/synth/check_yosys.sh | tee $(RES)/yosys_synth.log

sim: suite units top neg lint synth
	@$(TB)/scripts/summarize.sh $(RES)

sim-icarus: sim

waves: $(RES)
	TC="$(TC)" $(TB)/scripts/run_waves.sh

cov: $(RES)
	$(TB)/scripts/run_verilator_cov.sh | tee $(RES)/cov.log

clean:
	rm -rf $(RES)/*
	rm -rf $(TB)/obj_dir
	rm -rf xsim.dir xvlog.pb xelab.pb webtalk* *.wdb *.jou *.log
	rm -rf $(TB)/xsim.dir $(TB)/xvlog.pb $(TB)/xelab.pb $(TB)/*.wdb $(TB)/*.jou
