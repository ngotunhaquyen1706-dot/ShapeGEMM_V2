`timescale 1ns/1ps
// 3 profiles x 24 layers x 14 heads. Entry packs U15 lambda and S24 delta.
module coefficient_ram (
    input logic wr_en,
    input logic [9:0] wr_addr,
    input logic [38:0] wr_data,
    input logic clk, rst, rd_en,
    input  logic [1:0] profile,
    input  logic [4:0] layer,
    input  logic [3:0] head,
    output logic       valid,
    output logic [14:0] lambda_q14,
    output logic signed [23:0] delta_q12
);
    localparam integer DEPTH = 3 * 24 * 14;
    (* ram_style = "block" *) logic [38:0] ram [0:DEPTH-1];
    always_ff @(posedge clk)
        if (wr_en) ram[wr_addr] <= wr_data;

    logic address_valid;
    logic [9:0] address;
    logic [38:0] coeff_word;
    assign address_valid = profile < 3 && layer < 24 && head < 14;
    assign address = 10'(profile*336 + layer*14 + head);
    assign {lambda_q14, delta_q12} = coeff_word;
    always_ff @(posedge clk) begin
        valid <= !rst && rd_en && address_valid;
        if (rd_en && address_valid) coeff_word <= ram[address];
    end
endmodule
