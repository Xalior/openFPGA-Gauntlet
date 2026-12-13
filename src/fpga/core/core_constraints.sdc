#
# user core constraints
#
# put your clock groups in here as well as any net assignments
#

set_clock_groups -asynchronous \
 -group { bridge_spiclk } \
 -group { clk_74a } \
 -group { clk_74b } \
 -group { ic|mp1|mf_pllbase_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk } \
 -group { ic|mp1|mf_pllbase_inst|altera_pll_i|general[1].gpll~PLL_OUTPUT_COUNTER|divclk } \
 -group { ic|mp1|mf_pllbase_inst|altera_pll_i|general[2].gpll~PLL_OUTPUT_COUNTER|divclk }

derive_clock_uncertainty

# Save state clock crossings (savestate.sv). clk_sys (PLL output 3) is in no
# group above, so the tools time it against clk_74a and clk_14. Each of these
# crossings goes through a synchroniser or a dcfifo, and the data beside each
# toggle is stable before the toggle changes, so none of them is a timed path.
set ss_clk_sys [get_clocks {ic|mp1|mf_pllbase_inst|altera_pll_i|general[3].gpll~PLL_OUTPUT_COUNTER|divclk}]
set ss_clk_14  [get_clocks {ic|mp1|mf_pllbase_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}]
set_false_path -from [get_clocks {clk_74a}] -to [get_registers {core_top:ic|ss_engine:ss_engine|* core_top:ic|ss_bridge_rd:ss_bridge_rd|* core_top:ic|data_loader:ss_loader|*}]
set_false_path -from $ss_clk_sys -to [get_registers {core_top:ic|ss_host:ss_host|* core_top:ic|ss_bridge_rd:ss_bridge_rd|* core_top:ic|ss_gate:ss_gate|*}]
set_false_path -from $ss_clk_14 -to [get_registers {core_top:ic|ss_engine:ss_engine|*}]
# game_id is written once by the instance JSON before the core leaves reset,
# and picks which EEPROM answers on the save state bus (clk_sys).
set_false_path -from [get_registers {core_top:ic|game_id[*]}] -to $ss_clk_sys
