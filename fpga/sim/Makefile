# Simulate the FPGA harness with the tests that also run on the board:  make
SIM ?= icarus
TOPLEVEL_LANG = verilog
R = $(PWD)/../../rtl
VERILOG_SOURCES = $(R)/pg_pkg.sv $(filter-out $(R)/pg_pkg.sv,$(wildcard $(R)/*.sv)) $(PWD)/../rtl/polyglot_harness.sv
COMPILE_ARGS += -g2012 -DPG_GENERIC_SRAM
TOPLEVEL = polyglot_harness
COCOTB_TEST_MODULES = test_harness
include $(shell cocotb-config --makefiles)/Makefile.sim
