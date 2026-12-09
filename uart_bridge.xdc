################################################################################
# uart_bridge.xdc  (Vivado)
# Timing constraints for uart_bridge_top: two unrelated clocks plus CDC rules.
################################################################################

# ---- Clocks ------------------------------------------------------------------
# Two independent oscillators: 100 MHz and 75 MHz.
create_clock -name clk_a -period 10.000 [get_ports clk_a]
create_clock -name clk_b -period 13.333 [get_ports clk_b]

# ---- Clock-domain crossings --------------------------------------------------
# clk_a and clk_b have no fixed phase relationship, so the normal setup/hold
# analysis between them is meaningless. But we can't just ignore these paths:
# the gray-coded FIFO pointers must reach their synchronizers within about one
# clock period, or bits of one pointer value could arrive in different cycles.
#
# set_max_delay -datapath_only bounds the routing delay of every crossing to
# 10 ns (the faster clock's period) while ignoring clock skew, which is
# meaningless between unrelated clocks. This covers the gray pointers and the
# FIFO memory read path (data is written >= 2 clk_b cycles before the read
# side can see it, so it is stable when sampled).
set_max_delay -datapath_only -from [get_clocks clk_a] -to [get_clocks clk_b] 10.000
set_max_delay -datapath_only -from [get_clocks clk_b] -to [get_clocks clk_a] 10.000

# ---- Asynchronous inputs -----------------------------------------------------
# arst_n goes through a reset synchronizer in each domain, and rx through a
# 2-FF synchronizer, so the path from the pin to the first flop isn't timed.
set_false_path -from [get_ports arst_n]
set_false_path -from [get_ports rx]

# ---- Slow outputs -------------------------------------------------------------
# tx toggles at the baud rate and the status flags are sticky, so their
# output timing doesn't matter.
set_false_path -to [get_ports {tx overflow frame_err}]
