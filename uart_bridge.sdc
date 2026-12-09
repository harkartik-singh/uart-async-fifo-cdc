################################################################################
# uart_bridge.sdc  (Quartus / TimeQuest)
# Same intent as uart_bridge.xdc, written the Intel way.
################################################################################

# ---- Clocks ------------------------------------------------------------------
create_clock -name clk_a -period 10.000 [get_ports clk_a]
create_clock -name clk_b -period 13.333 [get_ports clk_b]
derive_clock_uncertainty

# ---- Clock-domain crossings --------------------------------------------------
# The clocks are unrelated: cut normal setup/hold analysis between them...
set_clock_groups -asynchronous -group [get_clocks clk_a] -group [get_clocks clk_b]

# ...but still bound the routing delay of the gray-coded pointer crossings so
# every bit of a pointer reaches its synchronizer within one clk_a period.
# (Check with: report_net_delay in TimeQuest.)
set_net_delay -max 10.000 -from [get_registers {*u_fifo|wptr*}] -to [get_registers {*u_fifo|u_sync_w2r|meta*}]
set_net_delay -max 10.000 -from [get_registers {*u_fifo|rptr*}] -to [get_registers {*u_fifo|u_sync_r2w|meta*}]

# ---- Asynchronous inputs / slow outputs --------------------------------------
set_false_path -from [get_ports {arst_n rx}]
set_false_path -to   [get_ports {tx overflow frame_err}]
