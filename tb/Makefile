# All simulations except the system tests (those are in tb/system).
#   make unit     one small testbench per block        make lane     processor against its model
#   make system   the whole chip with real protocols   make formal   proofs
#   make all
R     = ../rtl
BUILD = build
RTL   = $(R)/pg_pkg.sv $(R)/pg_timebase.sv $(R)/pg_bitpath.sv $(R)/pg_queues.sv $(R)/pg_sram.sv $(R)/pg_pinmux.sv $(R)/pg_host.sv $(R)/pg_lane.sv
IV    = iverilog -g2012 -DPG_GENERIC_SRAM
UNITS = timebase bitpath queues pinmux host
SEED ?= 1
PROGRAMS ?= 200
CYCLES   ?= 800

all: unit lane system formal

unit: $(UNITS:%=unit-%)
unit-%: | $(BUILD)
	$(IV) -s tb_$* -o $(BUILD)/$*.vvp $(RTL) unit/tb_$*.sv
	vvp -n $(BUILD)/$*.vvp | tee $(BUILD)/$*.log
	@grep -q '^PASS' $(BUILD)/$*.log

lane: | $(BUILD)
	cd lane && python3 gen_vectors.py $(SEED) $(PROGRAMS) $(CYCLES) > vectors.txt
	$(IV) -s tb_lane -o $(BUILD)/lane.vvp $(RTL) lane/tb_lane.sv
	cd lane && vvp -n ../$(BUILD)/lane.vvp | tee ../$(BUILD)/lane.log
	@grep -q '^PASS' $(BUILD)/lane.log

system:
	$(MAKE) -C system

formal:
	$(MAKE) -C formal

$(BUILD):
	mkdir -p $@

clean:
	rm -rf $(BUILD) system/sim_build system/results.xml

.PHONY: all unit lane system formal clean
