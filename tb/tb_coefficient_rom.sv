`timescale 1ns/1ps
module tb_coefficient_rom;
    logic clk=0, rst=0, rd_en=1;
    always #5 clk=~clk;
    logic [1:0] profile;
    logic [4:0] layer;
    logic [3:0] head;
    logic valid;
    logic [14:0] lambda_q14;
    logic signed [23:0] delta_q12;
    int address;
    coefficient_rom #(.INIT_FILE("ShapeGEMM_V2/sim/coefficients_test.mem")) dut (.*);
    initial begin
        for (int p=0; p<4; p++)
            for (int l=0; l<32; l++)
                for (int h=0; h<16; h++) begin
                    @(negedge clk); profile=p; layer=l; head=h; @(posedge clk); #1;
                    address=p*336+l*14+h;
                    // The synthetic fixture encodes each address uniquely.
                    if (p<3 && l<24 && h<14) begin
                        if (valid !== 1'b1 || lambda_q14 !== 15'(address+1) ||
                            delta_q12 !== 24'(address-500))
                            $fatal(1,"fixture decode mismatch at [%0d,%0d,%0d]",p,l,h);
                    end else if (valid !== 1'b0)
                        $fatal(1,"invalid ROM address returned data");
                end
        $display("PASS: coefficient_rom address/decode self-check (fixture only)");
        $finish;
    end
endmodule
