# Timing và tài nguyên AXI wrapper

Vivado 2022.2, part `xck26-sfvc784-2LV-c`, workspace 64 tile. Chạy OOC với clock `axi_clk` chu kỳ 10 ns và ROM fixture. [XDC](axi_ooc.xdc), [Log](build/ooc-registered-reset/vivado.log)

| Chỉ số | Lõi post-synthesis | Lõi post-route | Wrapper post-synthesis | Wrapper post-route |
|---|---:|---:|---:|---:|
| LUT | 25.506 | 25.374 | 26.819 (+1.313) | 26.700 (+1.326) |
| FF | 55.082 | 55.082 | 56.683 (+1.601) | 56.688 (+1.606) |
| DSP | 1.031 | 1.031 | 1.031 | 1.031 |
| BRAM tile | 113,5 | 113,5 | 113,5 | 113,5 |
| URAM | 15 | 15 | 15 | 15 |
| WNS / TNS, ns | +4,542 / 0 | +1,345 / 0 | +4,209 / 0 | +0,909 / 0 |
| WHS / THS, ns | +0,077 / 0 | +0,049 / 0 | +0,020 / 0 | +0,055 / 0 |

## Post-synthesis

PASS trên các đường đã constraint. Vivado báo 0 setup và 0 hold endpoint vi phạm trên 275.806 endpoint mỗi loại, gồm 47.268 endpoint trong nhóm async mặc định. Setup xấu nhất từ `core/query_block_reg[0]/C` tới `core/workspace/mem_reg_uram_0/BWE_B[3]`. Hold xấu nhất nằm trên đường tile counter tới RAM của scheduler. [STA](build/ooc-registered-reset/post_synth/timing_summary.rpt), [Setup](build/ooc-registered-reset/post_synth/setup_paths.rpt), [Hold](build/ooc-registered-reset/post_synth/hold_paths.rpt)

`check_timing` ghi 0 chân thanh ghi/latch thiếu clock, 0 pin nội bộ thiếu max-delay, 133 input thiếu input delay và 107 output thiếu output delay. Clock port OOC thiếu `HD.CLK_SRC` do chưa có vị trí buffer của Block Design. [Check timing](build/ooc-registered-reset/post_synth/check_timing.rpt), [Clock](build/ooc-registered-reset/post_synth/clocks.rpt)

Synthesis hoàn tất với 0 error và 0 critical warning. Resource delta trong bảng so với lõi ở cùng giai đoạn. [Tài nguyên](build/ooc-registered-reset/post_synth/utilization.rpt), [Tài nguyên phân cấp](build/ooc-registered-reset/post_synth/utilization_hierarchical.rpt), [DCP](build/ooc-registered-reset/post_synth/top.dcp)

## Post-route

PASS ở 100 MHz trên các đường OOC đã constraint. STA cuối ghi 0 endpoint vi phạm setup, hold và pulse width. Có 275.767 endpoint được kiểm tra cho mỗi loại setup/hold. Đường setup xấu nhất là feedback từ `core/state_reg[2]/C` đến `core/state_reg[2]/CE`, có delay 8,965 ns gồm 2,268 ns logic và 6,697 ns routing. Đường hold xấu nhất là từ weight buffer đến thanh ghi weight của PE, có delay 0,171 ns. [STA](build/ooc-registered-reset/post_route/timing_summary.rpt), [Setup](build/ooc-registered-reset/post_route/setup_paths.rpt), [Hold](build/ooc-registered-reset/post_route/hold_paths.rpt)

Post-route vẫn ghi 0 chân register/latch thiếu clock và 0 endpoint nội bộ thiếu max-delay. 133 input và 107 output thiếu delay ở ranh giới AXI. Router ghi cảnh báo vị trí chân `HD.PARTPIN_LOCS` của cổng OOC. Timing của PS, DMA và các đường giao tiếp DDR cần được đo trên Block Design. [Check timing](build/ooc-registered-reset/post_route/check_timing.rpt), [Clock](build/ooc-registered-reset/post_route/clocks.rpt)

`place_design` và `route_design` đã hoàn tất. Router ghi nghẽn CLB trong một vòng lặp và đưa số nút chồng lấn về 0. Cả 96.384 net cần route đã được route, với 0 lỗi routing. [Route status](build/ooc-registered-reset/post_route/route_status.rpt), [DCP](build/ooc-registered-reset/post_route/top.dcp) [Tài nguyên](build/ooc-registered-reset/post_route/utilization.rpt), [Tài nguyên phân cấp](build/ooc-registered-reset/post_route/utilization_hierarchical.rpt), [Log nghẽn CLB](build/ooc-registered-reset/iter_35_CongestedCLBsAndNets.txt)

DRC post-route ghi 0 error, 3.053 warning và 1.024 advisory, chủ yếu về pipelining DSP. [DRC](build/ooc-registered-reset/post_route/drc.rpt)

Baseline lấy từ lần timing recheck gần nhất của lõi. Timing OOC đánh giá clock nội bộ và ghi nhận các cổng chưa có delay của hệ thống. Timing Block Design còn phụ thuộc đường PS/DMA, clock/reset tích hợp và placement thực tế. [Báo cáo baseline](../fix_after_review/timing_recheck/TIMING_RECHECK_REPORT.md)

```powershell
$out = 'ShapeGEMM_V2/axi_integration/build/ooc-recheck'
New-Item -ItemType Directory -Force $out | Out-Null
& C:/VIVADO/Vivado/2022.2/bin/vivado.bat -mode batch -source ShapeGEMM_V2/axi_integration/run_axi_ooc.tcl -log "$out/vivado.log" -journal "$out/vivado.jou" -tclargs $out route
```





Nếu implementation bị gián đoạn trước khi có DCP post-route, mở checkpoint `build/ooc-registered-reset/post_synth/top.dcp` trong Vivado 2022.2 rồi chạy `opt_design`, `place_design`, `route_design`. Clock 10 ns đã nằm trong DCP. Dùng các lệnh báo cáo trong `run_axi_ooc.tcl` để xuất lại STA và tài nguyên sau route.
