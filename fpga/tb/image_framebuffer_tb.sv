`timescale 1ns/1ps

module image_framebuffer_tb;
    reg clk = 0;
    always #5 clk = !clk;

    reg reset = 1, valid = 0;
    reg [7:0] byte_in = 0;
    wire ready, text_write;
    wire image_visible, image_write, image_pixel;
    wire [14:0] image_address;
    wire [7:0] image_data, gray;
    reg [10:0] x = 0;
    reg [9:0] y = 0;
    integer image_bytes = 0, text_bytes = 0;

    console_writer writer (
        .clk(clk), .reset(reset), .screen_ready(1'b1),
        .character_in(byte_in), .character_valid(valid), .character_ready(ready),
        .write_enable(text_write), .write_address(), .write_character(),
        .cursor_column(), .cursor_row(),
        .image_visible(image_visible), .image_write(image_write),
        .image_address(image_address), .image_data(image_data)
    );
    image_framebuffer framebuffer (
        .clk(clk), .reset(reset), .visible(image_visible), .write_enable(image_write),
        .write_address(image_address), .write_data(image_data), .x(x), .y(y),
        .image_pixel(image_pixel), .gray(gray)
    );

    always @(posedge clk) begin
        if (image_write)
            image_bytes <= image_bytes + 1;
        if (text_write)
            text_bytes <= text_bytes + 1;
    end

    task automatic send(input [7:0] value);
        @(negedge clk);
        byte_in = value;
        valid = 1;
        do @(posedge clk); while (!ready);
        @(negedge clk);
        valid = 0;
    endtask

    task automatic check_pixel(input [9:0] sample_x, sample_y, input enabled, input [7:0] expected);
        @(negedge clk);
        x = sample_x;
        y = sample_y;
        @(negedge clk);
        if (image_pixel !== enabled || (enabled && gray !== expected))
            $fatal(1, "Unexpected image pixel at %0d,%0d (valid=%b, gray=%02x)", x, y, image_pixel, gray);
    endtask

    initial begin
        repeat (2) @(negedge clk);
        reset = 0;
        send("A");
        send(8'h12);
        for (integer i = 0; i < 18432; ++i) begin
            if (i == 0)
                send(8'h3d);
            else if (i == 144)
                send(8'h9a);
            else if (i == 18431)
                send(8'hf1);
            else
                send(i[0] ? 8'h0c : 8'h12);
            if (i < 18431 && image_visible)
                $fatal(1, "Incomplete frame was exposed");
        end
        if (image_bytes != 18432 || text_bytes != 1)
            $fatal(1, "Transfer wrote %0d image bytes and %0d text cells", image_bytes, text_bytes);
        check_pixel(31, 112, 0, 0);
        check_pixel(32, 112, 1, 8'h33);
        check_pixel(33, 113, 1, 8'h33);
        check_pixel(34, 112, 1, 8'hdd);
        check_pixel(35, 113, 1, 8'hdd);
        check_pixel(32, 114, 1, 8'h99);
        check_pixel(607, 367, 1, 8'h11);
        check_pixel(608, 367, 0, 0);
        check_pixel(607, 368, 0, 0);
        send(8'h13);
        for (integer i = 0; i < 18432; ++i) begin
            send(i == 0 ? 8'hbc : 8'h13);
            if (!image_visible)
                $fatal(1, "Animation hid the framebuffer while updating");
        end
        if (image_bytes != 36864 || text_bytes != 1)
            $fatal(1, "Animation data did not stay on the image path");
        check_pixel(32, 112, 1, 8'hbb);
        check_pixel(34, 112, 1, 8'hcc);
        send(8'h0c);
        check_pixel(32, 112, 0, 0);
        $display("PASS binary image transfer and in-place animation, 16-level raster, scaling and return to text");
        $finish;
    end

    initial #1_000_000 $fatal(1, "Timed out in image test");
endmodule
