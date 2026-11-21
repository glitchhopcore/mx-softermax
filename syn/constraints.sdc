# Timing constraints: 200 MHz target (spec section 13).
# Works for mx_dot_unit on its own and for the whole core (mxattn_top).
# Replace the drive and load lines with your lab's values if it gives them.

set CLK_PERIOD 5.0

create_clock -name clk -period $CLK_PERIOD [get_ports clk]
set_clock_uncertainty 0.25 [get_clocks clk]

# Inputs arrive 1.5 ns after the clock edge; outputs must be ready 1.5 ns before it
set_input_delay  1.5 -clock clk [remove_from_collection [all_inputs] [get_ports {clk rst_n}]]
set_output_delay 1.5 -clock clk [all_outputs]

# rst_n goes through the reset synchronizer, so it is not timed as a data input
set_false_path -from [get_ports rst_n]

# set_driving_cell -lib_cell <your BUFX2 cell> [remove_from_collection [all_inputs] [get_ports clk]]
# set_load <your value, e.g. 4x an inverter input> [all_outputs]
