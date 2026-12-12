# Platform Designer component: the Polyglot test harness on the HPS lightweight bridge.
package require -exact qsys 16.0
set_module_property NAME polyglot_harness
set_module_property VERSION 1.0
set_module_property DISPLAY_NAME "Polyglot harness"
set_module_property INSTANTIATE_IN_SYSTEM_MODULE true
set_module_property EDITABLE false

add_fileset QUARTUS_SYNTH QUARTUS_SYNTH "" ""
set_fileset_property QUARTUS_SYNTH TOP_LEVEL polyglot_harness
foreach f {pg_pkg pg_timebase pg_bitpath pg_lane pg_queues pg_sram pg_pinmux pg_host
           tt_um_segfault610_polyglot polyglot_harness} {
    add_fileset_file $f.sv SYSTEM_VERILOG PATH ../../rtl/$f.sv
}

add_fileset_file polyglot_harness.sdc SDC PATH ../../rtl/polyglot_harness.sdc

add_interface clock clock end
add_interface_port clock clk clk Input 1
add_interface reset reset end
set_interface_property reset associatedClock clock
set_interface_property reset synchronousEdges DEASSERT
add_interface_port reset reset reset Input 1

add_interface s0 avalon end
set_interface_property s0 addressUnits WORDS
set_interface_property s0 associatedClock clock
set_interface_property s0 associatedReset reset
set_interface_property s0 readLatency 1
set_interface_property s0 maximumPendingReadTransactions 0
set_interface_property s0 readWaitTime 0
set_interface_property s0 writeWaitTime 0
add_interface_port s0 avs_address address Input 3
add_interface_port s0 avs_write write Input 1
add_interface_port s0 avs_writedata writedata Input 32
add_interface_port s0 avs_read read Input 1
add_interface_port s0 avs_readdata readdata Output 32
