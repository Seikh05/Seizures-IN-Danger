# Cadence Genus Common UI synthesis for SCL 180 nm.
# Run from asic/genus on Linux with unzip on PATH.
# Set SCL180_LIB to override the lab's default FS120 slow-corner library.
# MODE=dot PERIOD_NS=20 genus -files run.tcl
# MODE=audit PERIOD_NS=20 genus -files run.tcl
# Exploratory constraints only. Validate time units, I/O drive/load and timing coverage.
# Power is vectorless, pre-layout. Do not treat it as measured power.
set base [file dirname [file normalize [info script]]]
foreach key {MODE PERIOD_NS} {
    if {![info exists ::env($key)]} {error "Missing environment variable $key"}
}
set mode $::env(MODE)
if {$mode ni {dot audit}} {error "Use dot or audit. Full mapping requires portable floating-point IP and memory review."}
set lib /home/edcsd11/SCL_PDK/scl180/stdcell/fs120/6M1L/liberty/lib_flow_ss/tsl18fs120_scl_ss.lib
if {[info exists ::env(SCL180_LIB)] && $::env(SCL180_LIB) ne ""} {
    set lib [file normalize $::env(SCL180_LIB)]
}
if {![file isfile $lib] || ![file readable $lib]} {
    error "Cannot read SCL 180 nm Liberty file: $lib. Set SCL180_LIB to the correct lab path."
}
set period $::env(PERIOD_NS)
if {![regexp {^[0-9]+([.][0-9]+)?$} $period] || $period <= 0} {error "Bad period"}
set out [file join $base results $mode-$period]
file mkdir $out
set run_info [open [file join $out run_info.txt] w]
puts $run_info "Target process: SCL 180 nm"
puts $run_info "Liberty file: $lib"
puts $run_info "Mode: $mode"
if {$mode eq "dot"} {puts $run_info "Requested clock period (ns): $period"}
close $run_info
set archive [file normalize [file join $base .. .. hls exported_ip xilinx_com_hls_transformer_axi_top_1_0.zip]]
if {![file isfile $archive]} {error "Missing project IP archive $archive"}
set rtl [file join $out rtl]
file mkdir $rtl
exec unzip -oqj $archive {hdl/verilog/*.v} {hdl/verilog/*.dat} -d $rtl
cd $rtl
set_db library [list $lib]
if {$mode eq "dot"} {
    set top transformer_axi_top_dot_par_ap_fixed_ap_fixed_16_6_4_0_0_ap_fixed_16_2_4_0_0_s
    set files [list $top.v transformer_axi_top_mul_16s_16s_32_1_1.v transformer_axi_top_mac_muladd_16s_16s_32s_33_4_1.v]
} else {
    set top transformer_axi_top
    set files [lsort [glob *.v]]
}
read_hdl $files
elaborate $top
check_design -unresolved > $out/unresolved.rpt
if {$mode eq "audit"} {
    puts "Audit only. Review $out/unresolved.rpt and log."
    exit
}
# Assumes SDC time unit ns. Verify report_timing period against requested value.
create_clock -name core -period $period [get_ports ap_clk]
set_input_delay -clock core [expr {0.10*$period}] [all_inputs -no_clocks]
set_output_delay -clock core [expr {0.10*$period}] [all_outputs]
set_clock_uncertainty [expr {0.05*$period}] [get_clocks core]
check_timing_intent > $out/constraints.rpt
syn_generic
syn_map
syn_opt
report_area > $out/area.rpt
report_timing > $out/timing.rpt
report_power > $out/power_vectorless.rpt
write_hdl > $out/mapped.v
write_sdc > $out/mapped.sdc
exit

