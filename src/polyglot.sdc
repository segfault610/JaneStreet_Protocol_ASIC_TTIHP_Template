# Timing rules for place and route: LibreLane's standard rules with one change.
# The clock uncertainty (0.25 ns) covers clock jitter. A hold check compares the same clock edge with
# itself, so jitter does not matter there and 0.10 ns is enough for differences between simulation and
# chip. With 0.25 ns the tools add about 4000 delay buffers, and then the wires do not fit.
source $::env(SCRIPTS_DIR)/base.sdc
set_clock_uncertainty -hold 0.10 [get_clocks clk]
