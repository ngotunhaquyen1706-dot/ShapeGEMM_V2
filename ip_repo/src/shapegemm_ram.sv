`timescale 1ns/1ps
module shapegemm_ram #(
    parameter integer WIDTH = 256,
    parameter integer ADDR = 9,
    parameter STYLE = "block"
) (
    input logic clk,
    input logic wr, rd,
    input logic [ADDR-1:0] wr_addr, rd_addr,
    input logic [WIDTH-1:0] wr_data,
    output logic [WIDTH-1:0] rd_data
);
    (* ram_style = STYLE *) logic [WIDTH-1:0] mem [0:(1<<ADDR)-1];

    always_ff @(posedge clk) begin
        if (wr) mem[wr_addr] <= wr_data;
        if (rd) rd_data <= mem[rd_addr];
    end
endmodule
