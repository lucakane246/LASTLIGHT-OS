module text_address #(parameter integer WIDE = 0) (
    input  wire [10:0] x,
    input  wire [9:0]  y,

    output wire [12:0] character_address,
    output wire [2:0]  pixel_in_character_x,
    output wire [3:0]  pixel_in_character_y
);

    // 128 columns fit the wide raster with a power-of-two row stride.
    wire [12:0] row = {7'd0, y[9:4]};
    wire [12:0] column = {6'd0, x[9:3]};
    assign character_address = (row << 6) + (row << (WIDE ? 6 : 4)) + column;

    assign pixel_in_character_x = x[2:0];
    assign pixel_in_character_y = y[3:0];

endmodule