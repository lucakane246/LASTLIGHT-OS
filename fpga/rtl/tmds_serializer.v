module tmds_serializer (
    input  wire       pixel_clk,
    input  wire       pixel_clk_5x,
    input  wire       reset,
    input  wire [9:0] tmds_data,
    output wire       serial_data
);

    // Gowin hardware serializer: sends bit 0 first.
    OSER10 #(
        .GSREN("false"),
        .LSREN("true")
    ) serializer (
        .PCLK  (pixel_clk),
        .FCLK  (pixel_clk_5x),
        .RESET (reset),
        .D0    (tmds_data[0]),
        .D1    (tmds_data[1]),
        .D2    (tmds_data[2]),
        .D3    (tmds_data[3]),
        .D4    (tmds_data[4]),
        .D5    (tmds_data[5]),
        .D6    (tmds_data[6]),
        .D7    (tmds_data[7]),
        .D8    (tmds_data[8]),
        .D9    (tmds_data[9]),
        .Q     (serial_data)
    );

endmodule