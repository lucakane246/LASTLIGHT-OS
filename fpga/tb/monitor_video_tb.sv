`timescale 1ns/1ps

module monitor_video_tb #(
    parameter integer UART_TX_QUEUE_ADDR_BITS = 0
);
    reg clk = 0, pixel_clk = 0, reset = 1, uart_rx = 1;
    always #18.519 clk = ~clk;
    always #9.747 pixel_clk = ~pixel_clk;

    reg key_valid = 0;
    reg [7:0] key_byte = 0;
    wire key_ready;
    wire console_write, fifo_write_ready, valid, take, ready, write_enable;
    wire [7:0] console_byte, data;
    wire [9:0] write_character;
    wire [12:0] address;
    wire [6:0] column;
    wire [5:0] row;
    reg [10:0] x = 0;
    reg [9:0] y = 0;
    wire [7:0] red, green, blue;

    wire uart_tx;
    cpu_top #(.UART_TX_QUEUE_ADDR_BITS(UART_TX_QUEUE_ADDR_BITS)) cpu (
        .clk(clk), .reset(reset), .alu_result_out(),
        .uart_rx_pin(uart_rx), .uart_tx_pin(uart_tx),
        .key_valid(key_valid), .key_byte(key_byte), .key_ready(key_ready),
        .console_blocked(!fifo_write_ready),
        .console_write(console_write), .console_byte(console_byte),
        .sd_cs(), .sd_clk(), .sd_mosi(), .sd_miso(1'b1)
    );
    console_async_fifo fifo (
        .write_clk(clk), .read_clk(pixel_clk), .reset(reset),
        .write_data(console_byte), .write_valid(console_write), .write_ready(fifo_write_ready), .write_empty(),
        .read_data(data), .read_valid(valid), .read_ready(take)
    );
    console_writer #(.WIDE(1)) writer (
        .clk(pixel_clk), .reset(reset), .screen_ready(ready),
        .character_in(data), .character_valid(valid), .character_ready(take),
        .write_enable(write_enable), .write_address(address), .write_character(write_character),
        .cursor_column(column), .cursor_row(row)
    );
    text_display #(
        .WIDE(1),
        .TEXT_R(8'hf2), .TEXT_G(8'hf2), .TEXT_B(8'hf2),
        .BACK_R(8'h00), .BACK_G(8'h00), .BACK_B(8'h00)
    ) display (
        .pixel_clk(pixel_clk), .reset(reset), .x(x), .y(y),
        .video_enable(1'b1), .hsync(1'b1), .vsync(1'b1),
        .write_enable(write_enable), .write_address(address), .write_character(write_character),
        .ready(ready), .red(red), .green(green), .blue(blue),
        .video_enable_out(), .hsync_out(), .vsync_out()
    );

    localparam integer LEFT = 10, TOP = 1;
    integer accepted = 0, offered = 0, serial_received = 0;
    integer redraw_mark;
    realtime redraw_start;
    reg [7:0] transcript [0:16383];
    always @(posedge clk)
        if (!reset) begin
            if (console_write) begin
                if (!fifo_write_ready)
                    $fatal(1, "Display FIFO lost a monitor byte");
                if (offered == $size(transcript))
                    $fatal(1, "Monitor transcript overflow");
                transcript[offered] = console_byte;
                offered++;
            end
        end

    initial forever begin
        reg [7:0] received;
        @(negedge uart_tx);
        repeat (351) @(negedge clk);
        for (int bit_index = 0; bit_index < 8; bit_index++) begin
            received[bit_index] = uart_tx;
            repeat (234) @(negedge clk);
        end
        if (uart_tx !== 1'b1)
            $fatal(1, "Invalid serial stop bit");
        if (serial_received >= offered || received !== transcript[serial_received])
            $fatal(1, "Serial mirror byte %0d: expected %02x, got %02x",
                   serial_received, transcript[serial_received], received);
        serial_received++;
    end

    always @(posedge pixel_clk)
        if (!reset && valid && take)
            accepted++;

    task automatic check_row(input integer screen_row, input string expected);
        integer col;
        reg [7:0] wanted;
        for (col = 0; col < 128; col++) begin
            wanted = col >= LEFT && col - LEFT < expected.len() ? expected[col - LEFT] : 8'h20;
            if (display.character_memory.characters[(screen_row + TOP)*128 + col][6:0] !== wanted[6:0])
                $fatal(1, "Wrong character at row %0d col %0d, expected %02x got %02x",
                    screen_row, col, wanted, display.character_memory.characters[(screen_row + TOP)*128 + col]);
        end
    endtask

    task automatic check_tile(input int screen_row, input logic [1:0] style, input string label);
        for (integer col = 12; col < 116; ++col) begin
            logic [7:0] wanted;
            wanted = col >= 14 && col - 14 < label.len() ? label[col - 14] : 8'h20;
            if (display.character_memory.characters[(screen_row + TOP)*128 + col] !== {style, wanted[6:0]})
                $fatal(1, "Wrong tile at row %0d, column %0d", screen_row, col);
        end
    endtask

    task automatic snapshot(input string path);
        int fd;
        fd = $fopen(path, "wb");
        if (!fd)
            $fatal(1, "Cannot write %s", path);
        $fwrite(fd, "P5\n1024 600\n255\n");
        for (int py = 0; py < 600; py++) begin
            for (int px = 0; px < 1024; px++) begin
                x = px[10:0];
                y = py[9:0];
                @(negedge pixel_clk);
                if ((px < 80 || px >= 944 || py < 16 || py >= 592) &&
                    {red, green, blue} !== 24'h0)
                    $fatal(1, "Snapshot %s has a lit pixel in the safety margin at %0d,%0d", path, px, py);
                $fwrite(fd, "%c", red);
            end
        end
        $fclose(fd);
    endtask

    task automatic send_uart(input [7:0] data_byte);
        integer i;
        begin
            @(negedge clk);
            uart_rx = 0;
            repeat (234) @(negedge clk);
            for (i = 0; i < 8; ++i) begin
                uart_rx = data_byte[i];
                repeat (234) @(negedge clk);
            end
            uart_rx = 1;
            repeat (234) @(negedge clk);
        end
    endtask

    task automatic press(input [7:0] code);
        @(negedge clk);
        key_byte = code;
        key_valid = 1;
        do @(posedge clk); while (!key_ready);
        @(negedge clk);
        key_valid = 0;
    endtask

    task automatic type_line(input string value);
        for (int i = 0; i < value.len(); i++)
            press(value[i]);
        press(13);
    endtask

    initial begin
        repeat (10) @(negedge clk);
        reset = 0;
        repeat (10000) @(negedge clk);
        send_uart(8'h84); // Startup F2 is discarded.
        wait (row == TOP + 28 && column == LEFT && accepted > 200 && !writer.clearing_row);
        @(negedge pixel_clk);
        check_row(0, "  LASTLIGHT OS / DIRECTORY");
        check_tile(5, 2'd2, "LIBRARY");
        check_tile(23, 2'd1, "SYSTEM");
        if ($test$plusargs("snapshots"))
            snapshot("../logs/previews/fpga-home.pgm");
        y = 0;

        // Check an illuminated pixel and the black gutter after the read pipeline.
        x = 0;
        @(negedge pixel_clk);
        if ({red, green, blue} !== 24'h000000)
            $fatal(1, "Expected black gutter");
        begin
            integer lit;
            lit = 0;
            for (integer px = 96; px < 320; px++) begin
                x = px[10:0];
                y = 23;
                @(negedge pixel_clk);
                if ({red, green, blue} === 24'hf2f2f2)
                    lit++;
            end
            if (!lit)
                $fatal(1, "Header produced no monochrome foreground pixels");
        end

        redraw_start = $realtime;
        redraw_mark = accepted;
        send_uart(8'h80); // Wrap to SYSTEM.
        wait (row == TOP + 28 && column == LEFT && accepted > redraw_mark && !writer.clearing_row);
        @(negedge pixel_clk);
        check_tile(5, 2'd1, "LIBRARY");
        check_tile(23, 2'd2, "SYSTEM");
        $display("MEASURE menu redraw %.3f ms", ($realtime - redraw_start) / 1_000_000);
        send_uart(8'h84);
        wait (row == TOP + 4 && column == LEFT + 6);
        @(negedge pixel_clk);
        check_row(0, "  LASTLIGHT OS / CONSOLE");
        check_row(4, "ll:/> ");
        if ($test$plusargs("snapshots"))
            snapshot("../logs/previews/fpga-console.pgm");
        type_line("pwd");
        wait (row == TOP + 6 && column == LEFT + 6);
        @(negedge pixel_clk);
        check_row(5, "/");
        check_row(6, "ll:/> ");
        press(27);
        wait (row == TOP + 28 && column == LEFT && !writer.clearing_row);
        @(negedge pixel_clk);
        check_tile(23, 2'd2, "SYSTEM");
        wait (serial_received == offered && !cpu.uart_busy);
        if (accepted != offered || accepted < 100)
            $fatal(1, "Video received %0d of %0d bytes", accepted, offered);
        $display("PASS CPU monitor to video VRAM and ordered 115200-baud serial mirror (%0d bytes)", accepted);
        $finish;
    end

    initial begin
        #1_750_000_000;
        $fatal(1, "Monitor-to-video timed out at row %0d column %0d", row, column);
    end
endmodule
