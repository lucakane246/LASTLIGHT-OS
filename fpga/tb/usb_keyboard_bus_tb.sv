`timescale 1ns/1ps

// A directly attached low- or full-speed keyboard. Decode host traffic from the two
// bidirectional pins and answer with NRZI, bit stuffing, EOP and real CRC16.
module usb_keyboard_bus_tb #(
    parameter integer REPEAT_DELAY_MS = 400,
    parameter integer REPEAT_PIN_ONLY = 0
);
    reg clk = 0, usb_clk = 0, reset = 1, uart_rx = 1, pll_locked = 0;
    always #18.519 clk = ~clk;
    always #8.333 usb_clk = ~usb_clk;

    tri dp, dm;
    bit attached = 0, device_drive = 0, device_dp = 1, device_dm = 0;
    wire low_speed = $test$plusargs("low_speed");
    wire repeat_keys = $test$plusargs("repeat_keys");
    wire reconnect_keys = $test$plusargs("reconnect_keys");
    wire production_timing = $test$plusargs("production");
    wire idle_dp = !low_speed;
    wire [1:0] idle_bus = {idle_dp, !idle_dp};
`ifdef USB_LOGICAL_BUS
    // Resolve the bus logically for the Verilator timing checks. The
    // Icarus run separately checks the strength-resolved pin model.
    assign {dp, dm} = keyboard.host_driving ? {keyboard.dp_out, keyboard.dm_out} :
                      device_drive ? {device_dp, device_dm} : attached ? idle_bus : 2'b00;
`else
    pulldown (weak0) host_dp(dp);
    pulldown (weak0) host_dm(dm);
    assign (pull1, pull0) dp = attached && !low_speed ? 1'b1 : 1'bz;
    assign (pull1, pull0) dm = attached && low_speed ? 1'b1 : 1'bz;
    assign dp = device_drive ? device_dp : 1'bz;
    assign dm = device_drive ? device_dm : 1'bz;
`endif

    wire key_valid, key_ready, uart_tx, console_write;
    wire [7:0] key_byte, console_byte;
    usb_keyboard #(.REPEAT_DELAY_MS(REPEAT_DELAY_MS)) keyboard (
        .usb_clk(usb_clk), .cpu_clk(clk), .reset(reset || !pll_locked),
        .usb_dp(dp), .usb_dm(dm),
        .key_valid(key_valid), .key_byte(key_byte), .key_ready(key_ready)
    );
    generate
        if (REPEAT_PIN_ONLY) begin : pin_only
            assign key_ready = 1'b1;
            assign uart_tx = 1'b1;
            assign console_write = 1'b0;
            assign console_byte = 8'd0;
        end else begin : with_cpu
            cpu_top #(.UART_TX_QUEUE_ADDR_BITS(11)) cpu (
                .clk(clk), .reset(reset), .uart_rx_pin(uart_rx), .uart_tx_pin(uart_tx),
                .key_valid(key_valid), .key_byte(key_byte), .key_ready(key_ready), .alu_result_out(),
                .console_blocked(1'b0),
                .console_write(console_write), .console_byte(console_byte),
                .sd_cs(), .sd_clk(), .sd_mosi(), .sd_miso(1'b1)
            );
        end
    endgenerate

    byte tx_bytes [0:31], rx_bytes [0:31], descriptor [0:31];
    integer count, command = -1, address = 0, reports = 0, setups = 0, resets = 0;
    bit home_ready = 0;
    integer keys = 0;
    bit reattached = 0;
    wire [31:0] key_limit = repeat_keys || reconnect_keys ? 4 : 3;
    bit pending_setup = 0, pending_out = 0, sent_data = 0, packet_toggle = 0;
    integer tx_ones, descriptor_offset = 0;
    bit control_toggle = 1, is_reset, boot_protocol = 0;

    task automatic bit_time;
        repeat (low_speed ? 40 : 5) @(negedge usb_clk);
    endtask

    task automatic send_byte(input [7:0] value);
        integer i;
        for (i = 0; i < 8; i++) begin
            if (!value[i]) begin
                {device_dp, device_dm} = {device_dm, device_dp};
                tx_ones = 0;
            end else
                tx_ones++;
            bit_time();
            if (tx_ones == 6) begin
                {device_dp, device_dm} = {device_dm, device_dp};
                bit_time();
                tx_ones = 0;
            end
        end
    endtask

    task automatic send_packet(input [7:0] pid, input integer length);
        reg [15:0] crc;
        integer i, b;
        begin
            // Respond two bit times after the host released its pins.
            bit_time();
            bit_time();
            tx_ones = 0;
            {device_dp, device_dm} = idle_bus;
            device_drive = 1;
            send_byte(8'h80);
            send_byte(pid);
            if (length >= 0) begin
                crc = 16'hffff;
                for (i = 0; i < length; i++) begin
                    send_byte(tx_bytes[i]);
                    for (b = 0; b < 8; b++)
                        crc = (crc >> 1) ^ ((crc[0] ^ tx_bytes[i][b]) ? 16'ha001 : 16'b0);
                end
                crc = ~crc;
                send_byte(crc[7:0]);
                send_byte(crc[15:8]);
            end
            {device_dp, device_dm} = 2'b00;
            bit_time();
            bit_time();
            {device_dp, device_dm} = idle_bus;
            bit_time();
            device_drive = 0;
        end
    endtask

    task automatic capture_packet;
        bit prior, data_bit;
        integer i, ones;
        time started;
        begin
            count = 0;
            i = 0;
            ones = 0;
            prior = idle_dp;
            started = $time;
            repeat (low_speed ? 20 : 2) @(negedge usb_clk);
            while ({dp, dm} != 2'b00 && keyboard.drive_bus) begin
                if (({dp, dm} !== 2'b01 && {dp, dm} !== 2'b10) || count >= 32)
                    $fatal(1, "Invalid differential signaling from host");
                data_bit = dp == prior;
                prior = dp;
                if (ones == 6) begin
                    if (data_bit)
                        $fatal(1, "Host sent invalid bit stuffing");
                    ones = 0;
                end else begin
                    ones = data_bit ? ones + 1 : 0;
                    rx_bytes[count][i] = data_bit;
                    if (++i == 8) begin
                        count++;
                        i = 0;
                    end
                end
                bit_time();
            end
            if (i != 0 || (count != 0 && rx_bytes[0] !== 8'h80))
                $fatal(1, "Incomplete host packet: %0d bytes, %0d bits, sync=%h",
                       count, i, rx_bytes[0]);
            wait (!keyboard.drive_bus);
            is_reset = count == 0 && $time - started > 20_000;
        end
    endtask

    task automatic control_read;
        integer i, length, chunk_size;
        begin
            for (i = 0; i < 18; i++)
                descriptor[i] = 0;
            case (command)
                'h101: begin
                    descriptor[0] = 18; descriptor[1] = 1;
                    descriptor[3] = 2;  descriptor[7] = low_speed ? 8 : 64;
                    descriptor[8] = 'h34; descriptor[9] = 'h12;
                    descriptor[10] = 'h78; descriptor[11] = 'h56;
                    length = 16;
                end
                'h102: begin
                    descriptor[0] = 9;  descriptor[1] = 2;  descriptor[2] = 34;
                    descriptor[4] = 1;  descriptor[5] = 1;  descriptor[7] = 'h80;
                    descriptor[9] = 9;  descriptor[10] = 4; descriptor[13] = 1;
                    descriptor[14] = 3; descriptor[15] = 1; descriptor[16] = 1;
                    length = 18;
                end
                'h122: begin
                    descriptor[0] = 'h05; descriptor[1] = 'h01; descriptor[2] = 'h09;
                    descriptor[3] = 'h06; descriptor[4] = 'ha1; descriptor[5] = 'h01;
                    descriptor[6] = 'h05; descriptor[7] = 'h07; descriptor[8] = 'h19;
                    length = 9;
                end
                5, 9, 10, 11: length = 0;
                default: $fatal(1, "Unexpected control read, request %h", command);
            endcase
            chunk_size = length - descriptor_offset;
            if (low_speed && chunk_size > 8)
                chunk_size = 8;
            for (i = 0; i < chunk_size; i++)
                tx_bytes[i] = descriptor[descriptor_offset + i];
            send_packet(control_toggle ? 8'h4b : 8'hc3, chunk_size);
            descriptor_offset += chunk_size;
            control_toggle = !control_toggle;
            sent_data = 1;
        end
    endtask

    initial forever begin : device
        integer endpoint, i;
        @(posedge keyboard.drive_bus);
        if (!attached && !reconnect_keys)
            $fatal(1, "Host drove a disconnected bus");
        capture_packet();
        if (attached && is_reset) begin
            resets++;
            address = 0;
            command = -1;
            pending_setup = 0;
            pending_out = 0;
            sent_data = 0;
            packet_toggle = 0;
            boot_protocol = 0;
        end else if (attached && count != 0) begin
            endpoint = {rx_bytes[3][2:0], rx_bytes[2][7]};
            case (rx_bytes[1])
                8'ha5: ; // SOF
                8'h2d: begin
                    if (endpoint != 0 || int'(rx_bytes[2][6:0]) != address)
                        $fatal(1, "SETUP address mismatch");
                    pending_setup = 1;
                    pending_out = 0;
                end
                8'he1: begin
                    if (endpoint != 0 || int'(rx_bytes[2][6:0]) != address)
                        $fatal(1, "OUT address mismatch");
                    pending_out = 1;
                end
                8'hc3: begin
                    if (!pending_setup || count != 12)
                        $fatal(1, "DATA0 without an eight-byte setup request");
                    pending_setup = 0;
                    command = int'(rx_bytes[3]);
                    if (command == 11 && {rx_bytes[2], rx_bytes[4], rx_bytes[5],
                                         rx_bytes[6], rx_bytes[7], rx_bytes[8], rx_bytes[9]}
                                         !== 56'h21_0000_0000_0000)
                        $fatal(1, "SET_PROTOCOL must select boot mode on interface 0");
                    if (command == 6)
                        command = 'h100 + int'(rx_bytes[5]);
                    descriptor_offset = 0;
                    control_toggle = 1;
                    setups++;
                    send_packet(8'hd2, -1);
                end
                8'h4b: begin
                    if (!pending_out || count != 4)
                        $fatal(1, "Expected an empty DATA1 OUT status packet");
                    pending_out = 0;
                    send_packet(8'hd2, -1);
                end
                8'h69: begin
                    if (int'(rx_bytes[2][6:0]) != address)
                        $fatal(1, "IN address mismatch");
                    if (endpoint == 0)
                        control_read();
                    else if (endpoint == 1 && address == 1) begin
                        if (!boot_protocol)
                            $fatal(1, "Keyboard poll before boot protocol was selected");
                        for (i = 0; i < 8; i++)
                            tx_bytes[i] = 0;
                        if (reconnect_keys) case (reports)
                            0, 1: tx_bytes[2] = 8'h51; // same arrow on both attachments
                            2: tx_bytes[2] = 8'h3b; // F2 after reconnect
                            3: begin
                                tx_bytes[0] = 8'h20;
                                tx_bytes[2] = 8'h16; // shifted S: status
                            end
                            default: ;
                        endcase else case (reports)
                            0, 1: tx_bytes[2] = 8'h51; // down, then held down
                            2: tx_bytes[2] = 8'h01;    // error/rollover
                            3: tx_bytes[2] = 8'h51;    // still held
                            4: ;                      // release
                            5: tx_bytes[2] = 8'h3b;    // F2
                            6: begin
                                tx_bytes[0] = 8'h20;  // right shift
                                tx_bytes[2] = 8'h16;  // S: status
                            end
                            default: ;
                        endcase
                        // A keyboard may NAK unchanged input. In the repeat
                        // run, hold the first arrow until the CPU sees it twice.
                        if (home_ready && reports < (reconnect_keys ? (reattached ? 4 : 1) : 7) &&
                            !(repeat_keys && reports == 1 && keys < 2)) begin
                            send_packet(packet_toggle ? 8'h4b : 8'hc3, 8);
                            packet_toggle = !packet_toggle;
                            reports++;
                        end else begin
                            send_packet(8'h5a, -1); // NAK while no events are pending
                        end
                    end else
                        $fatal(1, "Unexpected interrupt endpoint %0d", endpoint);
                end
                8'hd2: begin
                    if (sent_data && command == 5)
                        address = 1;
                    if (sent_data && command == 11)
                        boot_protocol = 1;
                    sent_data = 0;
                end
                default: $fatal(1, "Unknown host PID %02h", rx_bytes[1]);
            endcase
        end
    end

    reg [7:0] expected_keys [0:13];
    always @(posedge clk)
        if (key_valid && key_ready) begin
            if (reconnect_keys && keys != 0 && !reattached)
                $fatal(1, "Stale key %02h before keyboard reattachment", key_byte);
            if (keys >= key_limit || key_byte !== expected_keys[keys])
                $fatal(1, "Key %0d has value %02h, expected %02h (limit %0d)",
                       keys, key_byte, expected_keys[keys], key_limit);
            keys++;
        end

    always @(negedge usb_clk)
        if (device_drive && keyboard.drive_bus && pll_locked)
            $fatal(1, "USB bus contention");

    realtime previous_frame = 0;
    integer timed_frames = 0;
    always @(posedge usb_clk) begin
        if (!attached || !boot_protocol || keyboard.host_reset)
            previous_frame = 0;
        else if (production_timing && keyboard.host.ukp.interval_frame) begin
            if (previous_frame != 0 &&
                ($realtime - previous_frame < 999_900 || $realtime - previous_frame > 1_000_100))
                $fatal(1, "Expected 1 ms USB frame cadence, got %0.3f ns", $realtime - previous_frame);
            previous_frame = $realtime;
            timed_frames++;
        end
    end

    integer received = 0, checked = 0, serial_count = 0;
    reg [7:0] transcript [0:8191], serial_byte;
    always @(posedge clk)
        if (!reset && console_write) begin
            if (received == $size(transcript))
                $fatal(1, "USB console transcript overflow");
            transcript[received] = console_byte;
            received++;
        end

    // Independently receive the CPU's 115200 8N1 UART bitstream.
    initial begin
        wait (!reset);
        forever begin
            @(negedge uart_tx);
            repeat (117) @(negedge clk);
            if (uart_tx !== 1'b0)
                $fatal(1, "UART TX framing error at start");
            for (integer i = 0; i < 8; i++) begin
                repeat (234) @(negedge clk);
                serial_byte[i] = uart_tx;
            end
            repeat (234) @(negedge clk);
            if (uart_tx !== 1'b1 || serial_byte !== transcript[serial_count])
                $fatal(1, "UART byte %0d: expected %02h, got %02h with stop bit %b",
                       serial_count, transcript[serial_count], serial_byte, uart_tx);
            serial_count++;
        end
    end

    task automatic expect_text(input string message);
        integer i;
        bit match;
        begin
            match = 0;
            while (!match) begin
                @(negedge clk);
                // Calculator keys follow the console write stream. USB input
                // and UART RX still use wire timing, and the UART TX checker
                // compares every character it receives while the test runs.
                while (checked + message.len() <= (serial_count) && !match) begin
                    match = 1;
                    for (i = 0; i < message.len(); i++)
                        if (transcript[checked+i] !== message[i])
                            match = 0;
                    checked += match ? message.len() : 1;
                end
            end
        end
    endtask

    task automatic send_uart(input [7:0] value);
        integer i;
        begin
            @(negedge clk);
            uart_rx = 0;
            repeat (234) @(negedge clk);
            for (i = 0; i < 8; i++) begin
                uart_rx = value[i];
                repeat (234) @(negedge clk);
            end
            uart_rx = 1;
            repeat (234) @(negedge clk);
        end
    endtask

    task automatic send_line(input string line);
        for (int i = 0; i < line.len(); ++i)
            send_uart(line[i]);
        send_uart(13);
    endtask

    wire sim_frame = keyboard.host.ukp.interval == 4096;
    initial begin : run_flow
        realtime detached_at, reconnect_at;
        #1; // Let the plusarg-derived wires settle before building the scoreboard.
        expected_keys[0] = 8'h81;
        expected_keys[1] = repeat_keys || reconnect_keys ? 8'h81 : 8'h84;
        expected_keys[2] = repeat_keys || reconnect_keys ? 8'h84 : "S";
        expected_keys[3] = "S";
        // Shorten the frame timer. Preserve bit timing, USB traffic and FSM.
        if (!production_timing)
            force keyboard.host.ukp.interval_frame = sim_frame;
        repeat (10) @(negedge clk);
        if ({dp, dm} !== 2'b00)
            $fatal(1, "Host did not release bus in reset");
        reset = 0;
        attached = 1;
        repeat (10) @(negedge usb_clk);
        if ({dp, dm} !== idle_bus || !keyboard.usb_reset)
            $fatal(1, "Unlocked host disturbed attached idle");
        pll_locked = 1;
        if (!REPEAT_PIN_ONLY)
            expect_text("F2 CONSOLE");
        home_ready = 1;
        if (reconnect_keys) begin
            expect_text({8'h0f, "  FILES"});
            wait (reports == 1 && !keyboard.drive_bus && !device_drive);
            @(negedge usb_clk);
            attached = 0;
            detached_at = $realtime;
            wait (keyboard.device_type == 0);
            if ($realtime - detached_at > 100_000)
                $fatal(1, "USB detach detection exceeded 100 us");
            $display("Cleared the USB keyboard type after %0.3f us",
                     ($realtime - detached_at) / 1000);
            reconnect_at = detached_at + 450_000_000;
            send_uart(8'h84);
            expect_text("LASTLIGHT OS / CONSOLE");
            expect_text("> ");
            send_line("status");
            expect_text("UART RX dropped: 0\n");
            expect_text("> ");
            send_uart(27);
            expect_text({8'h0f, "  FILES"});
            expect_text("F2 CONSOLE");
            if ($realtime >= reconnect_at)
                $fatal(1, "UART console did not finish within the disconnect window");
            #(reconnect_at - $realtime); // Longer than the shipping 400 ms first repeat delay.
            if (!pll_locked || reset || keys != 1)
                $fatal(1, "Keyboard removal disturbed the CPU or left a pending key");
            $display("No stale keys in %0.3f ms without a keyboard",
                     ($realtime - detached_at) / 1_000_000);
            @(negedge usb_clk);
            attached = 1;
            reattached = 1;
            expect_text({8'h0f, "  NOTES"});
            expect_text("LASTLIGHT OS / CONSOLE");
            expect_text("ll:/> S");
            send_line("tatus");
            expect_text("SD: No readable SDHC card");
            expect_text("UART RX dropped: 0\n");
        end else if (!REPEAT_PIN_ONLY) begin
            expect_text({8'h0f, "  FILES"});
            if (repeat_keys)
                expect_text({8'h0f, "  NOTES"});
            expect_text("LASTLIGHT OS / CONSOLE");
            expect_text("ll:/> S");
            send_line("tatus");
            expect_text("SD: No readable SDHC card");
            expect_text("UART RX dropped: 0\n");
        end
        wait (reports == (reconnect_keys ? 4 : 7) && keys == key_limit);
        if (resets != (reconnect_keys ? 4 : 2) || setups != (reconnect_keys ? 14 : 7))
            $fatal(1, "Unexpected enumeration: %0d resets, %0d setup requests",
                   resets, setups);
        if (production_timing) begin
            if (timed_frames < 2)
                $fatal(1, "Insufficient USB frames to verify the scheduler");
            $display("Checked 1 ms USB cadence across %0d frames", timed_frames);
        end

        // Drop lock in the middle of an active SOF and verify release with the
        // keyboard still attached. UART firmware remains operational.
        wait (keyboard.drive_bus);
        @(negedge usb_clk);
        pll_locked = 0;
        #1;
        if ({dp, dm} !== idle_bus || !keyboard.usb_reset)
            $fatal(1, "Pins were not released promptly on PLL lock loss");
        if (!REPEAT_PIN_ONLY) begin
            send_line("pwd");
            expect_text("pwd\n/\nll:/> ");
            wait (serial_count == received);
            $display("Checked %0d ordered UART bytes", serial_count);
        end
        if (keys != key_limit || key_valid)
            $fatal(1, "Unexpected keyboard input after lock loss");
        if (reconnect_keys)
            $display("PASS USB %s-speed unplug while held, UART during detach, re-enumeration and lock-loss recovery",
                     low_speed ? "low" : "full");
        else if (repeat_keys)
            $display("PASS held arrow repeat reached the CPU-side queue after NAKs (%s-speed)",
                     low_speed ? "low" : "full");
        else if (low_speed)
            $display("PASS USB pin traffic, low-speed keyboard, HID-to-UART monitor, lock-loss release");
        else
            $display("PASS USB pin traffic, full-speed keyboard, HID-to-UART monitor, lock-loss release");
        $finish;
    end

    initial begin
        if ($test$plusargs("reconnect_keys"))
            #2_600_000_000;
        else if ($test$plusargs("production"))
            #550_000_000;
        else
            #500_000_000;
        $fatal(1, "USB test timed out: resets=%0d setups=%0d reports=%0d keys=%0d",
               resets, setups, reports, keys);
    end
endmodule
