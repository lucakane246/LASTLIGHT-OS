module video_system (
    input  wire        clock_27mhz,
    input  wire        reset,

    input  wire        write_enable,
    input  wire [12:0] write_address,
    input  wire [9:0]  write_character,
    input  wire [6:0]  cursor_column,
    input  wire [5:0]  cursor_row,
    input  wire        image_visible,
    input  wire        image_write,
    input  wire [14:0] image_address,
    input  wire [7:0]  image_data,

    output wire        text_ready,
    output wire        pixel_clk,
    output wire        pixel_reset,

    output wire        hdmi_d2_p,
    output wire        hdmi_d2_n,
    output wire        hdmi_d1_p,
    output wire        hdmi_d1_n,
    output wire        hdmi_d0_p,
    output wire        hdmi_d0_n,
    output wire        hdmi_clk_p,
    output wire        hdmi_clk_n
);

    wire pixel_clk_5x;
    wire clocks_locked;

    wire [10:0] x;
    wire [9:0] y;
    wire timing_enable;
    wire timing_hsync;
    wire timing_vsync;

    wire [7:0] text_red;
    wire [7:0] text_green;
    wire [7:0] text_blue;

    wire [7:0] final_red;
    wire [7:0] final_green;
    wire [7:0] final_blue;

    wire display_enable;
    wire display_hsync;
    wire display_vsync;

    wire [9:0] red_tmds;
    wire [9:0] green_tmds;
    wire [9:0] blue_tmds;

    // CLKDIV stops the pixel clock until the PLL locks. Hold reset for
    // rising pixel edges after lock so synchronous video state initializes.
    reset_release pixel_domain_reset (
        .clk(pixel_clk), .async_reset(reset || !clocks_locked), .reset(pixel_reset)
    );

    video_clocks clocks (
        .clock_27mhz(clock_27mhz),
        .reset(reset),
        .pixel_clk(pixel_clk),
        .pixel_clk_5x(pixel_clk_5x),
        .locked(clocks_locked)
    );

    video_timing_1024x600 timing (
        .pixel_clk(pixel_clk),
        .reset(pixel_reset),
        .x(x),
        .y(y),
        .video_enable(timing_enable),
        .hsync(timing_hsync),
        .vsync(timing_vsync)
    );

    text_display #(
        .WIDE(1),
        .TEXT_R(8'hf2), .TEXT_G(8'hf2), .TEXT_B(8'hf2),
        .BACK_R(8'h00), .BACK_G(8'h00), .BACK_B(8'h00)
    ) display (
        .pixel_clk(pixel_clk),
        .reset(pixel_reset),
        .x(x),
        .y(y),
        .video_enable(timing_enable),
        .hsync(timing_hsync),
        .vsync(timing_vsync),
        .write_enable(write_enable),
        .write_address(write_address),
        .write_character(write_character),
        .ready(text_ready),
        .red(text_red),
        .green(text_green),
        .blue(text_blue),
        .video_enable_out(display_enable),
        .hsync_out(display_hsync),
        .vsync_out(display_vsync)
    );

    wire image_pixel;
    wire [7:0] image_gray;
    image_framebuffer #(.WIDE(1)) image (
        .clk(pixel_clk), .reset(pixel_reset), .visible(image_visible),
        .write_enable(image_write), .write_address(image_address), .write_data(image_data),
        .x(x), .y(y), .image_pixel(image_pixel), .gray(image_gray)
    );

    cursor_overlay cursor (
        .pixel_clk(pixel_clk),
        .reset(pixel_reset),
        .x(x[9:0]),
        .y(y),
        .video_enable(display_enable && !image_visible),
        .cursor_column(cursor_column),
        .cursor_row(cursor_row),
        .red_in(image_pixel ? image_gray : text_red),
        .green_in(image_pixel ? image_gray : text_green),
        .blue_in(image_pixel ? image_gray : text_blue),
        .red_out(final_red),
        .green_out(final_green),
        .blue_out(final_blue)
    );

    // Separate VRAM/font/cursor logic from the TMDS encoder's combinational path.
    reg [7:0] pixel_red, pixel_green, pixel_blue;
    reg pixel_enable, pixel_hsync, pixel_vsync;
    always @(posedge pixel_clk) begin
        pixel_red <= final_red;
        pixel_green <= final_green;
        pixel_blue <= final_blue;
        pixel_enable <= display_enable;
        pixel_hsync <= display_hsync;
        pixel_vsync <= display_vsync;
    end

    hdmi_pixel_encoder encoder (
        .pixel_clk(pixel_clk),
        .reset(pixel_reset),
        .video_enable(pixel_enable),
        .hsync(pixel_hsync),
        .vsync(pixel_vsync),
        .red(pixel_red),
        .green(pixel_green),
        .blue(pixel_blue),
        .red_tmds(red_tmds),
        .green_tmds(green_tmds),
        .blue_tmds(blue_tmds)
    );

    hdmi_output output_pins (
        .pixel_clk(pixel_clk),
        .pixel_clk_5x(pixel_clk_5x),
        .reset(pixel_reset),
        .red_tmds(red_tmds),
        .green_tmds(green_tmds),
        .blue_tmds(blue_tmds),
        .hdmi_d2_p(hdmi_d2_p),
        .hdmi_d2_n(hdmi_d2_n),
        .hdmi_d1_p(hdmi_d1_p),
        .hdmi_d1_n(hdmi_d1_n),
        .hdmi_d0_p(hdmi_d0_p),
        .hdmi_d0_n(hdmi_d0_n),
        .hdmi_clk_p(hdmi_clk_p),
        .hdmi_clk_n(hdmi_clk_n)
    );

endmodule
