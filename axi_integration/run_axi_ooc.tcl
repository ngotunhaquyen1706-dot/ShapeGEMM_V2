# Run from any directory. Argument: output directory, optional "route".
set here [file dirname [file normalize [info script]]]
set root [file normalize [file join $here ../..]]
if {$argc < 1 || $argc > 2 || ($argc == 2 && [lindex $argv 1] ne "route")} {
    error "Usage: run_axi_ooc.tcl <output directory> ?route?"
}
set out [file normalize [lindex $argv 0]]
file mkdir $out
cd $root
source ShapeGEMM_V2/synthesis/shapegemm_sources.tcl
read_verilog -sv [concat $shapegemm_sources [list $here/shapegemm_v2_axi_top.sv]]
read_xdc $here/axi_ooc.xdc
synth_design -mode out_of_context -top shapegemm_v2_axi_top -part xck26-sfvc784-2LV-c \
    -generic {WORKSPACE_TILES=64}
proc save_reports {dir} {
    file mkdir $dir
    report_clocks -file $dir/clocks.rpt
    check_timing -verbose -file $dir/check_timing.rpt
    report_timing_summary -delay_type min_max -report_unconstrained -file $dir/timing_summary.rpt
    report_timing -delay_type max -max_paths 10 -file $dir/setup_paths.rpt
    report_timing -delay_type min -max_paths 10 -file $dir/hold_paths.rpt
    report_utilization -file $dir/utilization.rpt
    report_utilization -hierarchical -file $dir/utilization_hierarchical.rpt
    write_checkpoint $dir/top.dcp
}
save_reports $out/post_synth
if {$argc == 2} {
    opt_design
    place_design
    route_design
    save_reports $out/post_route
    report_route_status -file $out/post_route/route_status.rpt
    report_drc -file $out/post_route/drc.rpt
}
