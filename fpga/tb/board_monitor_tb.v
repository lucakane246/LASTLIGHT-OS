`timescale 1ns/1ps

module board_monitor_tb;
    reg clk_27m = 0, uart_rx = 1;
    always #18.519 clk_27m = ~clk_27m;

    tri usb_dp, usb_dm;
    pulldown(usb_dp);
    pulldown(usb_dm);
    wire uart_tx, led, ddc_oe, cs;
    wire hdmi_clk_p, hdmi_clk_n;
    wire hdmi_d0_p, hdmi_d0_n;
    board_video_top #(.STARTUP_GRAPHICS(0)) dut (
        .clk_27m(clk_27m), .uart_rx(uart_rx), .uart_tx(uart_tx), .user_led(led),
        .usb_dp(usb_dp), .usb_dm(usb_dm), .ddc_oe(ddc_oe),
        .sd_cs(cs), .sd_clk(), .sd_mosi(), .sd_miso(1'b1),
        .hdmi_d2_p(), .hdmi_d2_n(), .hdmi_d1_p(), .hdmi_d1_n(),
        .hdmi_d0_p(hdmi_d0_p), .hdmi_d0_n(hdmi_d0_n),
        .hdmi_clk_p(hdmi_clk_p), .hdmi_clk_n(hdmi_clk_n)
    );

    task receive_uart(output reg [7:0] data);
        integer bit_index;
        begin
            @(negedge uart_tx);
            repeat (351) @(negedge clk_27m); // Center of first data bit.
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                data[bit_index] = uart_tx;
                repeat (234) @(negedge clk_27m);
            end
            if (uart_tx !== 1) $fatal(1, "Invalid UART stop bit");
        end
    endtask

    task send_uart(input [7:0] data, input stop_bit);
        integer bit_index;
        begin
            @(negedge clk_27m);
            uart_rx = 0;
            repeat (234) @(negedge clk_27m);
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                uart_rx = data[bit_index];
                repeat (234) @(negedge clk_27m);
            end
            uart_rx = stop_bit;
            repeat (234) @(negedge clk_27m);
            uart_rx = 1;
        end
    endtask

    integer rx_bytes = 0;
    wire [4:0] pending_uart = dut.cpu.u_dmem.rx_write_pointer - dut.cpu.u_dmem.rx_read_pointer;
    always @(negedge clk_27m)
        if (dut.cpu.rx_strobe)
            rx_bytes = rx_bytes + 1;

    string banner = {8'h0c, "  LASTLIGHT OS / DIRECTORY"};
    string reply = {8'h0c, "  LASTLIGHT OS / CONSOLE"};
    string help_reply = "help\nls | cd DIR | cd .. | pwd | cat FILE.TXT | clear\nlibrary | notes | status | mount | calc EXPR | convert VALUE FROM TO\nll:/> ";
    string status_reply = {"status\nBoard profile: GW2AR-LV18\n",
                           "CPU: RV32I | Configured clock: 27000000 Hz\n",
                           "Memory: 48 KiB ROM | 16 KiB RAM\n",
                           "Video output: 1024 x 600 | Controller ready\n",
                           "USB keyboard: Undetected\nSD: No readable SDHC card\n",
                           "UART RX dropped: 2\nll:/> "};
    task automatic send_line(input string line);
        integer i;
        begin
            for (i = 0; i < line.len(); i++)
                send_uart(line[i], 1'b1);
            send_uart(13, 1'b1);
        end
    endtask
    integer index, serial_received = 0, captured = 0, reply_start;
    string phase = "initial directory";
    reg [7:0] transcript [0:2047];
    reg [7:0] byte_out;
    always @(posedge clk_27m)
        if (dut.cpu_character_valid) begin
            if (captured == 2048)
                $fatal(1, "Board transcript overflow");
            transcript[captured] = dut.cpu_character;
            captured++;
        end

    initial forever begin
        receive_uart(byte_out);
        if (serial_received >= captured || byte_out !== transcript[serial_received])
            $fatal(1, "Serial mirror mismatch at byte %0d: expected %h, got %h",
                   serial_received, transcript[serial_received], byte_out);
        serial_received++;
    end
    realtime tick;
    initial begin
        wait (serial_received >= banner.len());
        for (index = 0; index < banner.len(); index = index + 1)
            if (transcript[index] !== banner[index])
                $fatal(1, "UART banner byte %0d is %h", index, transcript[index]);
        wait (dut.video.display.character_memory.characters[140] == "L");
        for (index = 1; index < banner.len(); index = index + 1)
            if (dut.video.display.character_memory.characters[138 + index - 1] !== banner[index])
                $fatal(1, "HDMI text memory lost banner byte %0d", index);

        @(posedge dut.usb_clk);
        tick = $realtime;
        @(posedge dut.usb_clk);
        if ($realtime - tick < 16.65 || $realtime - tick > 16.69)
            $fatal(1, "USB PLL model period %f ns", $realtime - tick);
        @(posedge hdmi_clk_p);
        tick = $realtime;
        @(posedge hdmi_clk_p);
        if ($realtime - tick < 19.46 || $realtime - tick > 19.53)
            $fatal(1, "Pixel clock model period %f ns", $realtime - tick);

        @(negedge dut.video.pixel_clk_5x);
        #1;
        if (hdmi_clk_p !== !hdmi_clk_n || hdmi_d0_p !== !hdmi_d0_n ||
            {usb_dp, usb_dm, ddc_oe, cs} !== 4'b0001)
            $fatal(1, "Unexpected top-level pin states");

        phase = "home and UART drain";
        // Wait for the directory controls, then exercise malformed serial input.
        // The clear sweep also visits row 36 before the menu is written.
        wait (dut.writer.cursor_row == 30 && dut.writer.cursor_column == 10 &&
              !dut.writer.clearing_row);
        wait (serial_received == captured && !dut.cpu.uart_busy);
        reply_start = captured;
        phase = "malformed input";
        @(negedge clk_27m);
        uart_rx = 0;
        repeat (32) @(negedge clk_27m);
        uart_rx = 1;
        repeat (2340) @(negedge clk_27m);
        if (rx_bytes != 0)
            $fatal(1, "UART accepted a short false start");
        send_uart(8'h68, 1'b0);
        repeat (2340) @(negedge clk_27m);
        if (rx_bytes != 0)
            $fatal(1, "UART accepted a frame with a low stop bit");

        phase = "UART break";
        uart_rx = 0;
        repeat (25 * 234) @(negedge clk_27m);
        uart_rx = 1;
        repeat (12 * 234) @(negedge clk_27m);
        if (rx_bytes != 0)
            $fatal(1, "UART emitted %0d phantom bytes after a break", rx_bytes);

        phase = "console reply";
        send_uart(8'h84, 1'b1);
        wait (serial_received >= reply_start + reply.len());
        for (index = 0; index < reply.len(); index = index + 1)
            if (transcript[reply_start + index] !== reply[index])
                $fatal(1, "UART recovery byte %0d is %h", index, transcript[reply_start + index]);
        wait (serial_received == captured && !dut.cpu.uart_busy);
        reply_start = captured;
        phase = "serial with video stopped";
        force dut.screen_ready = 1'b0;
        force dut.cpu.transmit_full = 1'b1;
        repeat (4) @(negedge clk_27m);
        send_line("help");
        send_line("help");
        send_line("help");
        if (serial_received != reply_start || pending_uart != 14)
            $fatal(1, "Expected 14 queued bytes while stalled, got %0d", pending_uart);
        release dut.cpu.transmit_full;
        wait (serial_received == reply_start + 3 * help_reply.len());
        if (dut.fifo_write_ready)
            $fatal(1, "Offline display never filled its write FIFO");
        for (index = 0; index < 3 * help_reply.len(); index = index + 1)
            if (transcript[reply_start + index] !== help_reply[index % help_reply.len()])
                $fatal(1, "Offline serial reply byte %0d is %h", index, transcript[reply_start + index]);
        release dut.screen_ready;
        if (rx_bytes != 16)
            $fatal(1, "Expected exactly 16 valid UART bytes, received %0d", rx_bytes);

        phase = "overflow status";
        reply_start = captured;
        force dut.cpu.transmit_full = 1'b1;
        send_line("status");
        repeat (12) send_uart("?", 1'b1);
        if (pending_uart != 16)
            $fatal(1, "Expected a full UART queue, got %0d pending bytes", pending_uart);
        release dut.cpu.transmit_full;
        wait (serial_received >= reply_start + status_reply.len());
        for (index = 0; index < status_reply.len(); index = index + 1)
            if (transcript[reply_start + index] !== status_reply[index])
                $fatal(1, "UART status byte %0d is %h, expected %h", index,
                       transcript[reply_start + index], status_reply[index]);
        $display("PASS board top: UART break recovery, queued commands with offline video, and serial overflow status");
        $finish;
    end

    initial begin
        #450_000_000;
        $fatal(1, "Board test timed out in %s (serial %0d/%0d, RX %0d, PC %h, writer row %0d col %0d, clearing %b)",
               phase, serial_received, captured, rx_bytes, dut.cpu.pc_current,
               dut.writer.cursor_row, dut.writer.cursor_column, dut.writer.clearing_row);
    end
endmodule

// Functional clock and I/O models for the board test. They model the digital
// interfaces used by the design, with no analog or routed timing assumptions.
module rPLL #(
    parameter FCLKIN = "27", IDIV_SEL = 0, FBDIV_SEL = 0, ODIV_SEL = 8,
    parameter DEVICE = ""
) (
    input wire CLKIN, CLKFB, RESET, RESET_P,
    input wire [5:0] FBDSEL, IDSEL, ODSEL,
    input wire [3:0] DUTYDA, PSDA, FDLY,
    output wire CLKOUT, CLKOUTP, CLKOUTD,
    output reg CLKOUTD3 = 0, LOCK = 0
);
    localparam real HALF_NS = 500.0 * (IDIV_SEL + 1) / (27.0 * (FBDIV_SEL + 1));
    reg oscillator = 0;
    assign CLKOUT = LOCK && oscillator;
    assign CLKOUTP = 1'b0;
    assign CLKOUTD = 1'b0;
    always #(HALF_NS) oscillator = !oscillator;
    always #(HALF_NS * 3) CLKOUTD3 = LOCK && !CLKOUTD3;
    always @(posedge CLKIN) LOCK <= !RESET;
endmodule

module CLKDIV #(
    parameter DIV_MODE = "5", GSREN = "false"
) (
    input wire HCLKIN, RESETN, CALIB,
    output wire CLKOUT
);
    reg [2:0] count = 0;
    always @(posedge HCLKIN or negedge RESETN)
        if (!RESETN || count == 4)
            count <= 0;
        else
            count <= count + 1;
    assign CLKOUT = RESETN && count >= 3;
endmodule

module OSER10 #(
    parameter GSREN = "false", LSREN = "true"
) (
    input wire PCLK, FCLK, RESET, D0, D1, D2, D3, D4, D5, D6, D7, D8, D9,
    output reg Q = 0
);
    reg [9:0] data;
    integer bit_number = 0;
    always @(posedge PCLK)
        data <= {D9,D8,D7,D6,D5,D4,D3,D2,D1,D0};
    always @(FCLK) begin
        if (RESET) begin
            bit_number <= 0;
            Q <= 0;
        end else begin
            Q <= data[bit_number];
            bit_number <= bit_number == 9 ? 0 : bit_number + 1;
        end
    end
endmodule

module TLVDS_OBUF (input wire I, output wire O, OB);
    assign O = I;
    assign OB = !I;
endmodule
