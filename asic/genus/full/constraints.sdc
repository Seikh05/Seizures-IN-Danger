###############################################################################
## SDC CONSTRAINTS -- transformer_axi_top
## SCL 180 nm, 50 MHz, pre-layout accelerator boundary
###############################################################################
set_units -time 1.0ns
set_units -capacitance 1.0pF

set CLOCK_PERIOD 20.0
create_clock -name core -period $CLOCK_PERIOD [get_ports ap_clk]

# Exploratory interface timing and electrical loading.
set DATA_INPUTS [all_inputs -no_clocks]
set DATA_OUTPUTS [all_outputs]
set_input_delay -clock core 2.0 $DATA_INPUTS
set_output_delay -clock core 2.0 $DATA_OUTPUTS
set_clock_uncertainty 1.0 [get_clocks core]
set_input_transition 0.300 $DATA_INPUTS
set_load 0.019356 $DATA_OUTPUTS

# Keep reset timed at this boundary until the system reset policy is defined.
