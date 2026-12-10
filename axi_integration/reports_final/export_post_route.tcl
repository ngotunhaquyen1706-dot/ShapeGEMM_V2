set output_dir [file dirname [file normalize [info script]]]
set checkpoint [file normalize [file join $output_dir ../build/ooc-registered-reset/post_route/top.dcp]]

open_checkpoint $checkpoint
report_utilization -file [file join $output_dir utilization.rpt]
report_timing_summary -file [file join $output_dir timing_summary.rpt]
report_route_status -file [file join $output_dir route_status.rpt]
report_power -verbose -file [file join $output_dir power.rpt]
