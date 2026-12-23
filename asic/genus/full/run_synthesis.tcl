###############################################################################
## Genus RTL-to-gate synthesis -- transformer_axi_top (EEG accelerator)
## Target: SCL 180 nm FS120 6M1L, 50 MHz. Use Genus Common UI.
###############################################################################
set DESIGN transformer_axi_top
set ROOT [file dirname [file normalize [info script]]]
set RTL_DIR [file join $ROOT rtl]
set SYN_WORK [file join $ROOT synth_out]
set OUTPUTS [file join $SYN_WORK outputs]
set REPORTS [file join $SYN_WORK reports]
foreach directory [list $OUTPUTS $REPORTS] {file mkdir $directory}

###############################################################################
## 1. LIBRARIES
###############################################################################
set PDK_ROOT /home/SCL_PDK/scl180
if {[info exists ::env(SCL180_PDK_ROOT)]} {set PDK_ROOT $::env(SCL180_PDK_ROOT)}
set lib [file join $PDK_ROOT stdcell fs120 6M1L liberty lib_flow_ss tsl18fs120_scl_ss.lib]
if {[info exists ::env(SCL180_LIB)] && $::env(SCL180_LIB) ne ""} {
    set lib [file normalize $::env(SCL180_LIB)]
}
if {![file isfile $lib] || ![file readable $lib]} {
    error "Cannot read SCL 180 nm Liberty library $lib. Set SCL180_LIB."
}

###############################################################################
## 2. HIERARCHY AND HDL
###############################################################################
set v_files [lsort [glob -directory $RTL_DIR *.v]]
set required_modules {
    transformer_axi_top_fadd_32ns_32ns_32_5_full_dsp_1_ip
    transformer_axi_top_fdiv_32ns_32ns_32_16_no_dsp_1_ip
    transformer_axi_top_fexp_32ns_32ns_32_10_full_dsp_1_ip
    transformer_axi_top_fmul_32ns_32ns_32_4_max_dsp_1_ip
    transformer_axi_top_fpext_32ns_64_2_no_dsp_1_ip
    transformer_axi_top_fsqrt_32ns_32ns_32_16_no_dsp_1_ip
}
# Check definitions before mapping. The HLS export contains wrappers for these
# IPs. Their portable implementations must be supplied in rtl/ as Verilog.
set missing {}
foreach module $required_modules {
    set pattern [format {(?m)^\s*(\(\*.*?\*\)\s*)?module\s+%s\M} $module]
    set defined 0
    foreach filename $v_files {
        set handle [open $filename r]
        set contents [read $handle]
        close $handle
        if {[regexp $pattern $contents]} {
            set defined 1
            break
        }
    }
    if {!$defined} {lappend missing $module}
}
if {[llength $missing]} {
    error "Missing synthesizable implementations in rtl/: [join $missing {, }]"
}

set_db library [list $lib]
set_db auto_ungroup none
set_db init_hdl_search_path [list $RTL_DIR]
# HLS memory initialization files use relative paths.
cd $RTL_DIR
read_hdl $v_files

###############################################################################
## 3. ELABORATE AND CONSTRAIN
###############################################################################
elaborate $DESIGN
check_design -unresolved > [file join $REPORTS unresolved.rpt]
set handle [open [file join $REPORTS unresolved.rpt] r]
set resolution_report [read $handle]
close $handle
if {![string match {*No unresolved references*} $resolution_report] ||
    ![string match {*No empty modules*} $resolution_report]} {
    error "Review unresolved.rpt before synthesis. Expected zero unresolved references and empty modules."
}
read_sdc [file join $ROOT constraints.sdc]
check_timing_intent > [file join $REPORTS constraints.rpt]

###############################################################################
## 4. GENERIC, MAP AND OPTIMIZE
###############################################################################
set_db syn_generic_effort medium
syn_generic
set_db syn_map_effort high
syn_map
set_db syn_opt_effort high
syn_opt

###############################################################################
## 5. FINAL REPORTS AND EXPORTS
###############################################################################
report_area > [file join $REPORTS final_area.rpt]
report_timing > [file join $REPORTS final_timing.rpt]
report_power > [file join $REPORTS final_power_vectorless.rpt]
write_hdl > [file join $OUTPUTS transformer_axi_top_final.v]
write_sdc > [file join $OUTPUTS transformer_axi_top_final.sdc]
puts "Synthesis finished. Reports: $REPORTS"
