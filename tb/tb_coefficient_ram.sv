`timescale 1ns/1ps
module tb_coefficient_ram;
    logic clk=0, rst=0, rd_en=0;
    always #5 clk=~clk;
    logic [1:0] profile;
    logic [4:0] layer;
    logic [3:0] head;
    logic valid;
    logic [14:0] lambda_q14;
    logic signed [23:0] delta_q12;
    int address;
    logic wr_en = 0;
    logic [9:0] wr_addr;
    logic [38:0] wr_data;
    coefficient_ram dut (.*);
    initial begin
        for (int i=0; i<1008; i++) begin
            @(negedge clk);
            wr_en=1; wr_addr=10'(i); wr_data={15'(i+1),24'(i-500)};
        end
        @(negedge clk); wr_en=0;
        if (valid !== 1'b0) $fatal(1,"read valid without a request");
        rd_en=1;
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
                        $fatal(1,"invalid RAM address returned data");
                end
        @(negedge clk); rd_en=0; wr_en=1; wr_addr=10'd336;
        wr_data={15'h7fff,24'h800000};
        @(negedge clk); wr_en=0; rd_en=1; profile=1; layer=0; head=0;
        @(posedge clk); #1;
        if (valid !== 1'b1 || lambda_q14 !== 15'h7fff || delta_q12 !== 24'h800000)
            $fatal(1,"replacement word mismatch");
        $display("PASS: coefficient RAM all addresses, invalid IDs, signed fields and overwrite");
        $finish;
    end
endmodule
