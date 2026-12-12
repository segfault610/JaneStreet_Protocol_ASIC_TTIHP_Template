# The chip clock comes from a PLL: let Quartus work out its frequency (60 MHz).
derive_pll_clocks
derive_clock_uncertainty
# The bus bridge between the 100 MHz and the 60 MHz side uses handshakes.
set_clock_groups -asynchronous -group [get_clocks {*h2f_user0_clk}] -group [get_clocks {*pll_0*}]
