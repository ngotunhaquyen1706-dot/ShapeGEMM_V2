# Run against the pre-fix top_regression XSIM snapshot.
set top /tb_predictor_top/dut
for {set cycle 0} {$cycle < 80} {incr cycle} {
    run 10ns
    if {[get_value $top/dot_req] eq "1" || [get_value $top/dot_done] eq "1"} {
        puts "BASELINE t=[current_time] req=[get_value $top/dot_req] done=[get_value $top/dot_done] q=[get_value -radix unsigned $top/dot_query] k=[get_value -radix unsigned $top/dot_key]"
    }
}
quit
