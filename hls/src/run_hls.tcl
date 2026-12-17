# Vitis HLS build script for the EEG Transformer accelerator.
#
#   vitis_hls -f run_hls.tcl                       ;# float, PYNQ-Z2
#   vitis_hls -f run_hls.tcl -tclargs z2 fixed      ;# fixed point, PYNQ-Z2
#   vitis_hls -f run_hls.tcl -tclargs zu fixed      ;# fixed point, PYNQ-ZU
#
# Fixtures weights.bin, test_input.dat, golden_logits.dat and test_labels.dat
# must sit beside this script; C simulation reads them from the solution's
# working directory, which is why they are passed with -argv style copying below.

set board "z2"
set mode  "float"
if {$argc >= 1} { set board [lindex $argv 0] }
if {$argc >= 2} { set mode  [lindex $argv 1] }

switch -- $board {
    z2 { set part "xc7z020clg400-1" ; set period 10.0 }
    zu { set part "xczu5eg-sfvc784-1-e" ; set period 5.0 }
    default { puts "unknown board '$board' - use z2 or zu" ; exit 1 }
}

set flags "-std=c++14"
if {$mode eq "fixed"} { append flags " -DUSE_FIXED" }

set proj "hls_${board}_${mode}"
puts "=== part $part, period $period ns, $mode datapath, project $proj ==="

open_project  $proj -reset
set_top       transformer_axi_top
add_files     transformer_axi_top.cpp -cflags $flags
add_files -tb transformer_tb.cpp      -cflags $flags
add_files -tb weights.bin
add_files -tb test_input.dat
add_files -tb golden_logits.dat
add_files -tb test_labels.dat

open_solution "solution1" -reset -flow_target vivado
set_part      $part
create_clock -period $period -name default

# C simulation: must print PASS before anything else is worth doing
csim_design -clean

# synthesis and the resource report
csynth_design

# RTL/C co-simulation is slow for this design (hours). Enable deliberately.
# cosim_design -rtl verilog -trace_level none

export_design -format ip_catalog -rtl verilog \
    -display_name "EEG Transformer Accelerator" \
    -description  "Pre-norm Transformer encoder for EEG seizure detection" \
    -vendor "pmec" -library "hls" -version "1.0"

puts ""
puts "=== done ==="
puts "report : $proj/solution1/syn/report/transformer_axi_top_csynth.rpt"
puts "IP     : $proj/solution1/impl/ip"
exit
