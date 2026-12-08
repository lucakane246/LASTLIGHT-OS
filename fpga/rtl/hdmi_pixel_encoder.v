module hdmi_pixel_encoder (
    input  wire       pixel_clk,
    input  wire       reset,
    input  wire       video_enable,
    input  wire       hsync,
    input  wire       vsync,
    input  wire [7:0] red,
    input  wire [7:0] green,
    input  wire [7:0] blue,
    output wire [9:0] red_tmds,
    output wire [9:0] green_tmds,
    output wire [9:0] blue_tmds
);

    tmds_encoder red_encoder (
        .pixel_clk(pixel_clk),
        .reset(reset),
        .video_data(red),
        .video_enable(video_enable),
        .control(2'b00),
        .tmds_data(red_tmds)
    );

    tmds_encoder green_encoder (
        .pixel_clk(pixel_clk),
        .reset(reset),
        .video_data(green),
        .video_enable(video_enable),
        .control(2'b00),
        .tmds_data(green_tmds)
    );

    // HDMI carries horizontal and vertical sync on the blue
    // channel during blanking.
    tmds_encoder blue_encoder (
        .pixel_clk(pixel_clk),
        .reset(reset),
        .video_data(blue),
        .video_enable(video_enable),
        .control({vsync, hsync}),
        .tmds_data(blue_tmds)
    );

endmodule