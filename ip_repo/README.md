# ShapeGEMM_V2_AXI 2.0

Gói IP thử dùng ROM fixture. Toàn bộ 1.008 word trong `src/coefficients.mem` trùng với `ShapeGEMM_V2/sim/coefficients_test.mem`. Bảng Lambda/Delta hiệu chuẩn chưa có trong gói này.

VLNV là `fixture.invalid:accelerator:ShapeGEMM_V2_AXI:2.0`. Thêm thư mục cha `ShapeGEMM_V2/ip_repo` vào IP Repository trong Vivado 2022.2. Vivado đọc danh mục từ `component.xml`.

Gói được sao chép từ `axi_integration/build/package-validation-1796871942-20292/ip`. RTL trùng byte với bản cuối đã PASS regression 19/19 và post-route OOC 100 MHz trên các đường đã constraint. Setup WNS +0,909 ns và hold WHS +0,055 ns. Gói nguồn đã PASS IP integrity và Validate Design với AXI DMA 64 bit. [Báo cáo tích hợp](../../axi_integration/INTEGRATION_SUMMARY.md)
