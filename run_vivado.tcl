################################################################################
# run_vivado.tcl
# Synthesizes and implements uart_bridge_top, then writes the timing, CDC and
# utilization reports to reports/.
#
# From the Vivado GUI:   Tools > Run Tcl Script... > pick this file
# From a terminal:       vivado -mode batch -source scripts/run_vivado.tcl
#
# Change PART if your Vivado doesn't have the Artix-7 35T installed.
################################################################################

set PART xc7a35tcpg236-1          ;# Artix-7 35T (the chip on a Basys 3 board)
set ROOT [file normalize [file join [file dirname [info script]] ..]]
set OUT  [file join $ROOT reports]
file mkdir $OUT

# Sources and constraints (non-project mode: everything stays in memory)
read_verilog [glob [file join $ROOT rtl *.v]]
read_xdc     [file join $ROOT constraints uart_bridge.xdc]

# Synthesis and implementation
synth_design -top uart_bridge_top -part $PART
opt_design
place_design
route_design

# Reports
report_timing_summary    -file [file join $OUT timing_summary.txt]
report_clock_interaction -file [file join $OUT clock_interaction.txt]
report_cdc -details      -file [file join $OUT cdc.txt]
report_utilization       -file [file join $OUT utilization.txt]

puts "Reports written to $OUT"
# No bitstream: the I/O pins aren't assigned to a board, so write_bitstream
# would stop with DRC errors. Timing results are valid without it.
