# System tests with cocotb. "make" = RTL, "GATES=yes make" = gate-level netlist after layout.
#   make COCOTB_TEST_FILTER=uart    one test          make WAVES=1    also write tb.fst
#   make MACROS=1                   RTL with the SRAM models of the chip factory
SIM           ?= icarus
TOPLEVEL_LANG ?= verilog
RTL           := $(CURDIR)/../../rtl
MODEL         := $(CURDIR)/../sram_model
PROJECT_SOURCES = pg_pkg.sv pg_timebase.sv pg_bitpath.sv pg_lane.sv pg_queues.sv pg_sram.sv \
                  pg_pinmux.sv pg_host.sv tt_um_segfault610_polyglot.sv
COMPILE_ARGS  += -g2012

ifeq ($(WAVES),1)
COMPILE_ARGS  += -DWAVES
PLUSARGS      += -fst
endif

ifneq ($(GATES),yes)
ifeq ($(MACROS),1)
# RTL together with the vendor's model of the SRAM macros
SIM_BUILD       = sim_build/macros
COMPILE_ARGS   += -DFUNCTIONAL
VERILOG_SOURCES += $(wildcard $(MODEL)/*.v)
else
SIM_BUILD       = sim_build/rtl
COMPILE_ARGS   += -DPG_GENERIC_SRAM
endif
VERILOG_SOURCES += $(addprefix $(RTL)/,$(PROJECT_SOURCES))
else
# Gate level: the netlist after layout, the cell models of the process and the SRAM models.
# PDK_ROOT must point to the PDK; the GitHub action puts the netlist here.
SIM_BUILD       = sim_build/gl
NETLIST        ?= $(CURDIR)/gate_level_netlist.v
CELLS           = $(PDK_ROOT)/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog
COMPILE_ARGS   += -DFUNCTIONAL -DSIM -DGL_TEST
VERILOG_SOURCES += $(wildcard $(CELLS)/sg13cmos5l_udp.v) $(CELLS)/sg13cmos5l_stdcell.v $(wildcard $(MODEL)/*.v) $(NETLIST)
endif

VERILOG_SOURCES += $(CURDIR)/tb.sv
TOPLEVEL = tb
COCOTB_TEST_MODULES ?= test_protocols,test_advanced

include $(shell cocotb-config --makefiles)/Makefile.sim
