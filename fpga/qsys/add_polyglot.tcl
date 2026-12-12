# qsys-script: 60 MHz PLL and the harness at LW-bridge offset 0x30000 (0xFF230000 for Linux).
package require -exact qsys 16.0
load_system CV96_QSYS.qsys
add_instance pll_0 altera_pll
set_instance_parameter_value pll_0 gui_reference_clock_frequency 100.0
set_instance_parameter_value pll_0 gui_output_clock_frequency0 60.0
set_instance_parameter_value pll_0 gui_use_locked 0
add_connection hps_0.h2f_user0_clock pll_0.refclk
add_connection reset_bridge_0.out_reset pll_0.reset
add_instance polyglot_0 polyglot_harness
add_connection pll_0.outclk0 polyglot_0.clock
add_connection reset_bridge_0.out_reset polyglot_0.reset
add_connection hps_0.h2f_lw_axi_master polyglot_0.s0
set_connection_parameter_value hps_0.h2f_lw_axi_master/polyglot_0.s0 baseAddress 0x00030000
save_system CV96_QSYS.qsys
