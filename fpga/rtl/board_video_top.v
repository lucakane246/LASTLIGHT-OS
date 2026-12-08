module board_video_top #(parameter integer STARTUP_GRAPHICS = 1) (
    input  wire clk_27m,
    input  wire uart_rx,
    output wire uart_tx,
    output wire user_led,
    inout  wire usb_dm,
    inout  wire usb_dp,
    output wire ddc_oe,

    output wire sd_cs,
    output wire sd_clk,
    output wire sd_mosi,
    input  wire sd_miso,

    output wire hdmi_d2_p,
    output wire hdmi_d2_n,
    output wire hdmi_d1_p,
    output wire hdmi_d1_n,
    output wire hdmi_d0_p,
    output wire hdmi_d0_n,
    output wire hdmi_clk_p,
    output wire hdmi_clk_n
);

    reg [15:0] power_on_count = 16'd0;
    wire reset = !(&power_on_count);

    always @(posedge clk_27m) begin
        if (reset)
            power_on_count <= power_on_count + 16'd1;
    end

    reg [23:0] led_counter = 24'd0;

    always @(posedge clk_27m) begin
        if (reset)
            led_counter <= 24'd0;
        else
            led_counter <= led_counter + 24'd1;
    end

    assign user_led = led_counter[23];

    // Fixed video mode. Keep the unused DDC level shifter disabled.
    assign ddc_oe = 1'b0;

    wire usb_clk, usb_locked, keyboard_present;
    wire key_valid, key_ready;
    wire [7:0] key_byte;
    usb_clock keyboard_clock (
        .clock_27mhz(clk_27m), .reset(reset),
        .clock_60mhz(usb_clk), .locked(usb_locked)
    );
    usb_keyboard keyboard (
        .usb_clk(usb_clk), .cpu_clk(clk_27m), .reset(reset || !usb_locked),
        .usb_dp(usb_dp), .usb_dm(usb_dm),
        .keyboard_present(keyboard_present),
        .key_valid(key_valid), .key_byte(key_byte), .key_ready(key_ready)
    );

    wire [31:0] unused_alu_result;
    wire [7:0]  cpu_character;
    wire        cpu_character_valid;

    wire pixel_clk, pixel_reset, screen_ready;
    wire fifo_write_ready;
    (* async_reg = "true" *) reg [1:0] screen_ready_sync, keyboard_present_sync;

    always @(posedge clk_27m) begin
        if (reset) begin
            screen_ready_sync <= 2'b00;
            keyboard_present_sync <= 2'b00;
        end else begin
            screen_ready_sync <= {screen_ready_sync[0], screen_ready};
            keyboard_present_sync <= {keyboard_present_sync[0], keyboard_present};
        end
    end

    // If the video domain is offline, serial recovery remains available.
    // A working display applies backpressure before its FIFO fills.
    cpu_top #(.UART_TX_QUEUE_ADDR_BITS(11), .BOARD_ID(1),
              .VIDEO_MODE({16'd1024, 16'd600}), .STARTUP_GRAPHICS(STARTUP_GRAPHICS)) cpu (
        .peripheral_status({keyboard_present_sync[1], screen_ready_sync[1]}),
        .clk(clk_27m),
        .reset(reset),
        .uart_rx_pin(uart_rx),
        .uart_tx_pin(uart_tx),
        .key_valid(key_valid), .key_byte(key_byte), .key_ready(key_ready),
        .alu_result_out(unused_alu_result),
        .console_blocked(screen_ready_sync[1] && !fifo_write_ready),
        .console_write(cpu_character_valid),
        .console_byte(cpu_character),
        .sd_cs(sd_cs),
        .sd_clk(sd_clk),
        .sd_mosi(sd_mosi),
        .sd_miso(sd_miso)
    );

    wire [7:0] queued_character;
    wire       queued_valid;
    wire       queued_ready;

    console_async_fifo character_fifo (
        .write_clk(clk_27m),
        .read_clk(pixel_clk),
        .reset(reset),
        .write_data(cpu_character),
        .write_valid(cpu_character_valid),
        .write_ready(fifo_write_ready), .write_empty(),
        .read_data(queued_character),
        .read_valid(queued_valid),
        .read_ready(queued_ready)
    );

    wire        text_write_enable;
    wire [12:0] text_write_address;
    wire [9:0]  text_write_character;
    wire [6:0]  cursor_column;
    wire [5:0]  cursor_row;
    wire image_visible, image_write;
    wire [14:0] image_address;
    wire [7:0] image_data;

    console_writer #(.WIDE(1)) writer (
        .clk(pixel_clk),
        .reset(pixel_reset),
        .screen_ready(screen_ready),
        .character_in(queued_character),
        .character_valid(queued_valid),
        .character_ready(queued_ready),
        .write_enable(text_write_enable),
        .write_address(text_write_address),
        .write_character(text_write_character),
        .cursor_column(cursor_column),
        .cursor_row(cursor_row),
        .image_visible(image_visible), .image_write(image_write),
        .image_address(image_address), .image_data(image_data)
    );

    video_system video (
        .clock_27mhz(clk_27m),
        .reset(reset),
        .write_enable(text_write_enable),
        .write_address(text_write_address),
        .write_character(text_write_character),
        .cursor_column(cursor_column),
        .cursor_row(cursor_row),
        .image_visible(image_visible), .image_write(image_write),
        .image_address(image_address), .image_data(image_data),
        .text_ready(screen_ready),
        .pixel_clk(pixel_clk),
        .pixel_reset(pixel_reset),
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
