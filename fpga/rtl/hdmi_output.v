module hdmi_output (
    input  wire       pixel_clk,
    input  wire       pixel_clk_5x,
    input  wire       reset,

    input  wire [9:0] red_tmds,
    input  wire [9:0] green_tmds,
    input  wire [9:0] blue_tmds,

    output wire       hdmi_d2_p,
    output wire       hdmi_d2_n,
    output wire       hdmi_d1_p,
    output wire       hdmi_d1_n,
    output wire       hdmi_d0_p,
    output wire       hdmi_d0_n,
    output wire       hdmi_clk_p,
    output wire       hdmi_clk_n
);

    wire red_serial;
    wire green_serial;
    wire blue_serial;

    tmds_serializer red_serializer (
        .pixel_clk(pixel_clk),
        .pixel_clk_5x(pixel_clk_5x),
        .reset(reset),
        .tmds_data(red_tmds),
        .serial_data(red_serial)
    );

    tmds_serializer green_serializer (
        .pixel_clk(pixel_clk),
        .pixel_clk_5x(pixel_clk_5x),
        .reset(reset),
        .tmds_data(green_tmds),
        .serial_data(green_serial)
    );

    tmds_serializer blue_serializer (
        .pixel_clk(pixel_clk),
        .pixel_clk_5x(pixel_clk_5x),
        .reset(reset),
        .tmds_data(blue_tmds),
        .serial_data(blue_serial)
    );

    TLVDS_OBUF red_output (
        .I(red_serial),
        .O(hdmi_d2_p),
        .OB(hdmi_d2_n)
    );

    TLVDS_OBUF green_output (
        .I(green_serial),
        .O(hdmi_d1_p),
        .OB(hdmi_d1_n)
    );

    TLVDS_OBUF blue_output (
        .I(blue_serial),
        .O(hdmi_d0_p),
        .OB(hdmi_d0_n)
    );

    TLVDS_OBUF clock_output (
        .I(pixel_clk),
        .O(hdmi_clk_p),
        .OB(hdmi_clk_n)
    );

endmodule