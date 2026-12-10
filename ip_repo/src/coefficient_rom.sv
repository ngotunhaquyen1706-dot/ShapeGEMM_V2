`timescale 1ns/1ps
// 3 profiles x 24 layers x 14 heads. Entry packs U15 lambda and S24 delta.
module coefficient_rom #(
    parameter INIT_FILE = "ShapeGEMM_V2/coefficients.mem"
) (
    input logic clk, rst, rd_en,
    input  logic [1:0] profile,
    input  logic [4:0] layer,
    input  logic [3:0] head,
    output logic       valid,
    output logic [14:0] lambda_q14,
    output logic signed [23:0] delta_q12
);
    localparam integer DEPTH = 3 * 24 * 14;
    (* rom_style = "block" *) logic [38:0] rom [0:DEPTH-1];
    // The calibrated table must be supplied as the synthesis/simulation init
    // file. Leaving the ROM uninitialized prevents missing data from silently
    // turning into a plausible all-zero coefficient set.
    initial begin
`ifndef SYNTHESIS
        int init_handle;
        init_handle = $fopen(INIT_FILE, "r");
        if (!init_handle) $fatal(1, "Missing coefficient table: %s", INIT_FILE);
        $fclose(init_handle);
`endif
        if (INIT_FILE != "") $readmemh(INIT_FILE, rom);
`ifndef SYNTHESIS
        for (int index = 0; index < DEPTH; index++)
            if ($isunknown(rom[index]))
                $fatal(1, "Missing or invalid coefficient word at address %0d", index);
`endif
    end

    logic address_valid;
    logic [9:0] address;
    logic [38:0] coeff_word;
    assign address_valid = profile < 3 && layer < 24 && head < 14;
    assign address = 10'(profile*336 + layer*14 + head);
    assign {lambda_q14, delta_q12} = coeff_word;
    always_ff @(posedge clk) begin
        valid <= !rst && rd_en && address_valid;
        if (rd_en && address_valid) coeff_word <= rom[address];
    end
endmodule
