`timescale 1ns/1ps

module monitor_sd_tb #(
    parameter bit CHECK_DOCUMENT_VIDEO = 0
);
    reg clk = 0, reset = 1, uart_rx = 1;
    always #18.519 clk = ~clk;

    wire uart_tx, console_write, sd_cs, sd_clk, sd_mosi, sd_miso;
    wire [7:0] console_byte;
    wire console_blocked;
    bit document_check = 0, document_checked = 0;
    string scenario;
    cpu_top #(.UART_TX_QUEUE_ADDR_BITS(CHECK_DOCUMENT_VIDEO ? 11 : 0)) dut (
        .clk(clk), .reset(reset), .uart_rx_pin(uart_rx), .uart_tx_pin(uart_tx),
        .key_valid(1'b0), .key_byte(8'd0), .key_ready(), .alu_result_out(),
        .console_blocked(console_blocked),
        .console_write(console_write), .console_byte(console_byte),
        .sd_cs(sd_cs), .sd_clk(sd_clk), .sd_mosi(sd_mosi), .sd_miso(sd_miso)
    );
    sdhc_card_model card (.cs(sd_cs), .sclk(sd_clk), .mosi(sd_mosi), .miso(sd_miso));

    localparam string FULL_WIDTH_ROW =
        "The reader fits seventy-six characters on this line all the way to the edge.";
    localparam string REMOUNT_HINT = "Reopen Library or run mount in Console.";

    if (CHECK_DOCUMENT_VIDEO) begin : document_video
        reg pixel_clk = 0;
        always #19.841 pixel_clk = ~pixel_clk;

        wire fifo_ready, valid, take, ready, write_enable;
        wire [7:0] data;
        wire [9:0] write_character;
        wire [11:0] address;
        wire [6:0] column;
        wire [4:0] row;
        reg [9:0] x = 0, y = 0;
        wire [7:0] red, green, blue;

        assign console_blocked = !fifo_ready;
        console_async_fifo fifo (
            .write_clk(clk), .read_clk(pixel_clk), .reset(reset),
            .write_data(console_byte), .write_valid(console_write), .write_ready(fifo_ready), .write_empty(),
            .read_data(data), .read_valid(valid), .read_ready(take)
        );
        console_writer writer (
            .clk(pixel_clk), .reset(reset), .screen_ready(ready),
            .character_in(data), .character_valid(valid), .character_ready(take),
            .write_enable(write_enable), .write_address(address), .write_character(write_character),
            .cursor_column(column), .cursor_row(row)
        );
        text_display #(
            .TEXT_R(8'hf2), .TEXT_G(8'hf2), .TEXT_B(8'hf2),
            .BACK_R(8'h00), .BACK_G(8'h00), .BACK_B(8'h00)
        ) display (
            .pixel_clk(pixel_clk), .reset(reset), .x(x), .y(y),
            .video_enable(1'b1), .hsync(1'b1), .vsync(1'b1),
            .write_enable(write_enable), .write_address(address), .write_character(write_character),
            .ready(ready), .red(red), .green(green), .blue(blue),
            .video_enable_out(), .hsync_out(), .vsync_out()
        );

        task automatic check_row(input int physical_row, input string expected_text);
            for (int col = 0; col < 80; ++col) begin
                reg [7:0] expected;
                expected = col >= 2 && col - 2 < expected_text.len() ? expected_text[col - 2] : 8'h20;
                if (display.character_memory.characters[physical_row * 80 + col] !== expected)
                    $fatal(1, "Document screen differs at row %0d, column %0d", physical_row, col);
            end
        endtask

        initial begin
            int fd;
            wait (document_check);
            if (scenario == "removed") begin
                wait (row == 5'd9 && column == 7'd2 && !writer.clearing_row);
                @(negedge pixel_clk);
                check_row(1, "  LASTLIGHT OS / README.TXT    Page 1");
                check_row(5, "[File read failed]");
                check_row(6, REMOUNT_HINT);
                check_row(8, "Esc / Enter back");
                fd = $fopen("../logs/previews/fpga-library-recovery.pgm", "wb");
            end else if (scenario == "catalog") begin
                wait (row == 5'd25 && column == 7'd2 && !writer.clearing_row);
                @(negedge pixel_clk);
                check_row(1, "  LASTLIGHT OS / CALC.TXT    Page 1");
                check_row(4, "CALCULATOR WORKSHOP");
                check_row(19, "FPGA: in Tools, press 1 and enter 1 -6 5. Press 2 and enter");
                check_row(24, "Space/N/Right next | Esc results");
                fd = $fopen("../logs/previews/fpga-library-calc.pgm", "wb");
            end else if (scenario == "filename") begin
                wait (row == 5'd9 && column == 7'd2 && !writer.clearing_row);
                @(negedge pixel_clk);
                check_row(1, "  LASTLIGHT OS / OFFLINE LIBRARY");
                check_row(4, "  Filter: cHeCkSuM.TxT");
                check_row(6, ">1  CHECKSUM.TXT");
                check_row(8, "/ search | Esc exit");
                fd = $fopen("../logs/previews/fpga-library-filename.pgm", "wb");
            end else begin
                wait (row == 5'd27 && column == 7'd2 && !writer.clearing_row);
                @(negedge pixel_clk);
                check_row(1, "  LASTLIGHT OS / PAGE.TXT    Page 1");
                check_row(4, FULL_WIDTH_ROW);
                for (int line = 5; line <= 23; ++line)
                    check_row(line, $sformatf("Line %02d", line - 3));
                check_row(24, "");
                check_row(25, "[End of file]");
                check_row(26, "Esc/Enter results");
                check_row(28, "");
                fd = $fopen("../logs/previews/fpga-document.pgm", "wb");
            end
            if (fd == 0)
                $fatal(1, "Cannot open document snapshot");
            $fwrite(fd, "P5\n640 480\n255\n");
            for (int py = 0; py < 480; ++py) begin
                for (int px = 0; px < 640; ++px) begin
                    x = px[9:0];
                    y = py[9:0];
                    @(negedge pixel_clk);
                    if ((px < 16 || px >= 624 || py < 16 || py >= 464) &&
                        {red, green, blue} !== 24'h0)
                        $fatal(1, "Document pixel in the margin at %0d,%0d", px, py);
                    $fwrite(fd, "%c", red);
                end
            end
            $fclose(fd);
            if (scenario == "removed")
                $display("\nPASS SD removal error and remount instruction reached VRAM");
            else if (scenario == "catalog")
                $display("\nPASS shipped calculator workshop and its navigation reached VRAM");
            else if (scenario == "filename")
                $display("\nPASS complete filename filter and its one result reached VRAM");
            else
                $display("\nPASS SD document reached VRAM with a full 76-column row and visible title and footer");
            document_checked = 1;
        end
    end else begin : serial_only
        assign console_blocked = 1'b0;
    end

    reg [7:0] transcript [0:16383];
    integer received = 0, checked = 0;
    bit init_failure, mount_failure;

    always @(posedge clk) begin
        if (!reset && console_write) begin
            if (received == 16384)
                $fatal(1, "Transcript overflow");
            transcript[received] = console_byte;
            received++;
            $write("%c", console_byte);
        end
    end

    task automatic expect_text(input string message, input bit exact = 0);
        integer i, matched;
        begin
            matched = 0;
            while (!matched) begin
                @(negedge clk);
                while (checked + message.len() <= received && !matched) begin
                    matched = 1;
                    for (i = 0; i < message.len(); i++)
                        if (transcript[checked+i] !== message[i])
                            matched = 0;
                    if (exact && !matched)
                        $fatal(1, "Unexpected output at transcript byte %0d", checked);
                    checked += matched ? message.len() : 1;
                end
            end
        end
    endtask

    task automatic expect_numbered_directory(input int page);
        string footer;
        expect_text($sformatf(">1  DOC%04d.TXT\n", page * 9));
        if (page < 10)
            expect_text($sformatf(" 9  DOC%04d.TXT\n", page * 9 + 8));
        footer = "Up/Down select | Enter/1-9 read\n";
        if (page < 10)
            footer = {footer, "N/Right next | "};
        if (page > 0)
            footer = {footer, "P/Left prev | R first | "};
        expect_text({footer, "/ search | Esc exit\n"}, 1);
    endtask

    task automatic expect_history_page(input int page);
        expect_text($sformatf("HISTORY.TXT    Page %0d\n", page));
        expect_text({$sformatf("PAGE %02d\n", page), {19{"ok\n"}}});
        case (page)
            1: expect_text("Space/N/Right next | Esc results\n", 1);
            10: expect_text("\n[End of file]\nP/Left prev | R first | Esc/Enter results\n", 1);
            default: expect_text("Space/N/Right next | P/Left prev | R first | Esc results\n", 1);
        endcase
    endtask

    task automatic send_uart(input [7:0] data);
        integer i;
        begin
            @(negedge clk);
            uart_rx = 0;
            repeat (234) @(negedge clk);
            for (i = 0; i < 8; i++) begin
                uart_rx = data[i];
                repeat (234) @(negedge clk);
            end
            uart_rx = 1;
            repeat (468) @(negedge clk);
        end
    endtask

    task automatic send_line(input string line);
        for (int i = 0; i < line.len(); ++i)
            send_uart(line[i]);
        send_uart(13);
    endtask

    task automatic filename_filter(input string name);
        send_uart("/");
        expect_text("Filename contains (blank for all)\n> ");
        for (int i = 0; i < name.len(); ++i)
            send_uart(name[i]);
        send_uart(13);
    endtask

    initial begin
        if (!$value$plusargs("scenario=%s", scenario))
            scenario = "good";
        init_failure = scenario == "absent" || scenario == "voltage" ||
                       scenario == "sdsc" || scenario == "ocr_voltage" || scenario == "never_ready";
        mount_failure = scenario == "mount_crc" || scenario == "bad_bpb" ||
                        scenario == "partition_short" || scenario == "bad_fat_index" ||
                        scenario == "partition_wrap";
        repeat (8) @(negedge clk);
        reset = 0;
        expect_text("F2 CONSOLE");
        send_uart(8'h84);
        expect_text("> ");
        send_line("mount");

        if (init_failure) begin
            expect_text("SD INIT FAILED OR UNSUPPORTED CARD");
            if (card.reads != 0 || (scenario == "absent" && card.command_count != 16))
                $fatal(1, "Unexpected reads or retry count after failed initialization");
            if (scenario == "never_ready" && card.polls != 2400)
                $fatal(1, "Expected 2400 bounded initialization polls, got %0d", card.polls);
        end else begin
            if (scenario == "ready_between_polls")
                expect_text("\nSDHC READY\n", 1);
            else
                expect_text("SDHC READY");
            if (mount_failure) begin
                expect_text("FAT32 mount failed");
                if ((scenario == "partition_short" || scenario == "bad_fat_index") && card.read_attempts != 2)
                    $fatal(1, "Invalid BPB expected two sector requests, got %0d", card.read_attempts);
                if (scenario == "partition_wrap" && card.read_attempts != 1)
                    $fatal(1, "Overflowing partition extent issued a partition read");
            end else if (scenario == "slow_init") begin
                expect_text("FAT32 library mounted");
                if (card.polls != 1850)
                    $fatal(1, "ACMD41 retry regression did not exercise the long busy window");
            end else if (scenario == "files") begin
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_uart(27);
                expect_text("F2 CONSOLE");
                send_uart(8'h81);
                expect_text("F2 CONSOLE");
                send_uart(13);
                expect_text("2  SUBDIR/\n");
                expect_text("3  ASSET.BIN\n");
                expect_text("Esc exit\n");
                send_uart("2");
                expect_text(">1  NESTED.TXT\n");
                expect_text("Esc parent\n");
                send_uart(13);
                expect_text("NESTED.TXT    Page 1\n");
                expect_text("[End of file]\n");
                send_uart(27);
                expect_text("Esc parent\n");
                send_uart(27);
                expect_text("2  SUBDIR/\n");
                expect_text("Esc exit\n");
                send_uart(27);
                expect_text("F2 CONSOLE");
                send_uart(8'h84);
            end else if (scenario == "crlf") begin
                int result_end;
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                expect_text("/ search | Esc exit\n");
                filename_filter("readme.txt");
                send_uart(10);
                expect_text("  Filter: readme.txt\n\n>1  README.TXT\n");
                expect_text("Up/Down select | Enter/1-9 read\n/ search | Esc exit\n", 1);
                result_end = checked;
                repeat (135000) @(negedge clk); // 5 ms, ample time for an unintended redraw to start.
                if (received != result_end)
                    $fatal(1, "CRLF search submission opened the result");
                send_uart(13);
                send_uart(10);
                expect_text("README.TXT    Page 1\n");
                expect_text("Space/N/Right next | Esc results\n");
                result_end = checked;
                repeat (135000) @(negedge clk);
                if (received != result_end)
                    $fatal(1, "CRLF document selection advanced past page one");
                send_uart(10); // A separate LF is accepted as Enter.
                expect_text("README.TXT    Page 2\n");
                expect_text("[End of file]\nP/Left prev | R first | Esc/Enter results\n");
                send_uart(27);
                expect_text(">1  README.TXT");
                expect_text("/ search | Esc exit\n");
                send_uart(27);
            end else if (scenario == "field_reference") begin
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                expect_text("/ search | Esc exit\n");
                send_uart("?");
                expect_text("  Filter: FIELDREF.TXT\n\n>1  FIELDREF.TXT\n");
                expect_text("Up/Down select | Enter/1-9 read\n/ search | Esc exit\n", 1);
                send_uart(13);
                expect_text("FIELDREF.TXT    Page 1\n");
                expect_text("LASTLIGHT FIELD REFERENCE");
                send_uart(27);
                expect_text("/ search | Esc exit\n");
                send_uart(27);
            end else if (scenario == "filename") begin
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                expect_text("/ search | Esc exit\n");
                filename_filter(" cHeCkSuM.TxT ");
                expect_text("  Filter: ");
                expect_text("cHeCkSuM.TxT\n\n>1  CHECKSUM.TXT\n", 1);
                expect_text("Up/Down select | Enter/1-9 read\n/ search | Esc exit\n", 1);
                if (CHECK_DOCUMENT_VIDEO) begin
                    document_check = 1;
                    wait (document_checked);
                end
                send_uart(13);
                expect_text("CHECKSUM.TXT    Page 1");
                expect_text("CHECKSUMS AND COPIES");
                send_uart(27);
                expect_text("/ search | Esc exit\n");
                filename_filter("check.txt");
                expect_text("  Filter: check.txt\n\n");
                expect_text("[No matching TXT files]\n/ search | Esc exit\n", 1);
                filename_filter(" check ");
                expect_text("  Filter: check\n\n>1  CHECKSUM.TXT\n");
                expect_text("/ search | Esc exit\n");
                filename_filter(".TXT");
                expect_text(">1  START.TXT");
                expect_text("9  MATH.TXT");
                expect_text("N/Right next | / search | Esc exit\n");
                send_uart(27);
            end else if (scenario == "catalog") begin
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                expect_text(">1  START.TXT");
                expect_text("2  CALC.TXT");
                expect_text("9  MATH.TXT");
                expect_text("N/Right next | / search | Esc exit\n");
                send_uart("n");
                expect_text(">1  RV32I.TXT");
                expect_text("2  SERIAL.TXT");
                expect_text("4  WEATHER.TXT");
                expect_text("N/Right next | P/Left prev | R first | / search | Esc exit\n");
                send_uart("/");
                expect_text("> ");
                send_uart("c"); expect_text("c");
                send_uart("A"); expect_text("A");
                send_uart("l"); expect_text("l");
                send_uart(13);
                expect_text(">1  CALC.TXT\n 2  SCALE.TXT\n");
                expect_text("Up/Down select | Enter/1-9 read\n/ search | Esc exit\n", 1);
                send_uart(13);
                expect_text("CALC.TXT    Page 1\n");
                expect_text("CALCULATOR WORKSHOP");
                expect_text("Space/N/Right next | Esc results\n");
                if (CHECK_DOCUMENT_VIDEO) begin
                    document_check = 1;
                    wait (document_checked);
                end
                send_uart("n");
                expect_text("CALC.TXT    Page 2\n");
                expect_text("CHECK THE TABLE");
                expect_text("   6       5      5    second intersection\n");
                expect_text("On the FPGA, T shows the trace. [ and ] move it by one plot sample.\n");
                expect_text("Space/N/Right next | P/Left prev | R first | Esc results\n");
                send_uart("n");
                expect_text("CALC.TXT    Page 3\n");
                expect_text("EXAMPLE 2  TWO CURVES THAT TOUCH");
                expect_text("[End of file]\nP/Left prev | R first | Esc/Enter results\n");
                send_uart("p");
                expect_text("CALC.TXT    Page 2\n");
                expect_text("CHECK THE TABLE");
                expect_text("Space/N/Right next | P/Left prev | R first | Esc results\n");
                send_uart(27);
                expect_text(">1  CALC.TXT");
                expect_text("Esc exit\n");
                send_uart("/"); expect_text("> ");
                send_uart("s"); expect_text("s");
                send_uart("E"); expect_text("E");
                send_uart("r"); expect_text("r");
                send_uart(13);
                expect_text(">1  SERIAL.TXT\n");
                expect_text("/ search | Esc exit\n");
                send_uart(13);
                expect_text("SERIAL.TXT    Page 1\n");
                expect_text("SERIAL CONSOLE AND INPUT RECOVERY\n");
                expect_text("Space/N/Right next | Esc results\n");
                send_uart("n");
                expect_text("SERIAL.TXT    Page 2\n");
                expect_text("CHECK INPUT RECOVERY\n");
                expect_text("Read \"UART RX dropped\" in System or maintenance status.");
                expect_text("[End of file]\nP/Left prev | R first | Esc/Enter results\n");
                send_uart(27);
                expect_text(">1  SERIAL.TXT");
                expect_text("Esc exit\n");
                filename_filter("rain.txt");
                expect_text(">1  RAIN.TXT");
                send_uart(13);
                expect_text("RAIN GAUGE RECORDS");
                send_uart(8'h81); // Down turns the page while reading.
                expect_text("RAIN.TXT    Page 2");
                send_uart(27);
                expect_text(">1  RAIN.TXT");
                send_uart("q");
            end else if (scenario == "bundle") begin
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                expect_text("1  GRAPH.TXT");
                expect_text("Esc exit\n");
                send_uart("/");
                expect_text("> ");
                send_uart("g"); expect_text("g");
                send_uart("R"); expect_text("R");
                send_uart(13);
                expect_text("1  GRAPH.TXT");
                expect_text("/ search | Esc exit\n");
                send_uart("1");
                expect_text("GRAPH.TXT    Page 1\n");
                expect_text("READING A GRAPH");
                expect_text("On the FPGA, enter 1 0 -4 for Y1 and 0 1 0 for Y2.");
                expect_text("Space/N/Right next | Esc results\n");
                send_uart(" ");
                expect_text("GRAPH.TXT    Page 2\n");
                expect_text("interval per page. Zooming changes the displayed window.");
                expect_text("[End of file]\nP/Left prev | R first | Esc/Enter results\n");
                send_uart(8'h82);
                expect_text("GRAPH.TXT    Page 1\n");
                expect_text("READING A GRAPH");
                expect_text("Space/N/Right next | Esc results\n");
                send_uart(8'h83);
                expect_text("GRAPH.TXT    Page 2\n");
                expect_text("interval per page. Zooming changes the displayed window.");
                expect_text("[End of file]\nP/Left prev | R first | Esc/Enter results\n");
                send_uart("r");
                expect_text("GRAPH.TXT    Page 1\n");
                expect_text("READING A GRAPH");
                expect_text("Space/N/Right next | Esc results\n");
                send_uart(27);
                expect_text("1  GRAPH.TXT");
                expect_text("Esc exit\n");
                send_uart("q");
            end else if (scenario == "nine") begin
                int reads_before_navigation;
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                expect_text(">1  README.TXT");
                expect_text("9  FILE4.TXT\n");
                expect_text("Up/Down select | Enter/1-9 read\n/ search | Esc exit\n", 1);
                reads_before_navigation = card.reads;
                send_uart("n"); // A full last page has nowhere to advance.
                send_uart(8'h80);
                expect_text(">9  FILE4.TXT");
                expect_text("Esc exit\n");
                send_uart(8'h81);
                expect_text(">1  README.TXT");
                expect_text("Esc exit\n");
                send_uart(8'h81);
                expect_text(">2  EMPTY.TXT");
                expect_text("Esc exit\n");
                send_uart(13);
                expect_text("[Empty file]");
                send_uart(13);
                expect_text(">2  EMPTY.TXT");
                expect_text("Esc exit\n");
                if (card.reads != reads_before_navigation)
                    $fatal(1, "Changing focus or opening an empty file reread the directory");
                send_uart("/");
                expect_text("Filename contains (blank for all)\n> ");
                send_uart("Z"); expect_text("Z");
                send_uart(13);
                expect_text("[No matching TXT files]\n");
                expect_text("/ search | Esc exit\n", 1);
                send_uart(27);
            end else if (scenario == "many" || scenario == "fat_boundary") begin
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                for (int page = 0; page <= 10; page++) begin
                    expect_numbered_directory(page);
                    if (page != 10)
                        send_uart("n");
                end
                for (int page = 9; page >= 0; page--) begin
                    send_uart("p");
                    expect_numbered_directory(page);
                end
                send_uart("n");
                expect_numbered_directory(1);
                send_uart("q");
            end else if (scenario == "history") begin
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                expect_text("1  HISTORY.TXT");
                expect_text("Esc exit\n");
                send_uart("1");
                for (int page = 1; page <= 10; page++) begin
                    expect_history_page(page);
                    if (page != 10)
                        send_uart("n");
                end
                for (int page = 9; page >= 1; page--) begin
                    send_uart("p");
                    expect_history_page(page);
                end
                send_uart("n");
                expect_history_page(2);
                send_uart("q");
                expect_text("1  HISTORY.TXT");
                expect_text("Esc exit\n");
                send_uart("q");
            end else if (scenario == "directory_crc") begin
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                expect_text("4  LOOP.TXT\n");
                expect_text("\n[Directory read failed]\n", 1);
                expect_text({REMOUNT_HINT, "\n"}, 1);
                send_uart(13);
            end else if (scenario == "removed" || scenario == "reset") begin
                expect_text("FAT32 library mounted");
                expect_text("> ");
                send_line("library");
                expect_text(">1  README.TXT\n");
                expect_text("Esc exit\n");
                card.scenario = scenario == "removed" ? "absent" : "idle_after_reset";
                send_uart("1");
                expect_text("[File read failed]\n");
                expect_text({REMOUNT_HINT, "\n"}, 1);
                if (CHECK_DOCUMENT_VIDEO && scenario == "removed") begin
                    document_check = 1;
                    wait (document_checked);
                end
                send_uart(13);
                expect_text("> ");
                send_line("status");
                expect_text(scenario == "removed" ? "SD: No readable SDHC card\n" : "SD: FAT32 mounted");
                expect_text("> ");
                card.scenario = "good";
                send_line("mount");
                expect_text("FAT32 library mounted\n");
                expect_text("> ");
                send_line("library");
                expect_text(">1  README.TXT\n");
                expect_text("Esc exit\n");
                send_uart("1");
                expect_text("LINE\nLINE\n");
                expect_text("Space/N/Right next | Esc results\n");
                send_uart("q");
                expect_text("Esc exit\n");
                send_uart("q");
                expect_text("> ");
                send_uart(27);
                expect_text("F2 CONSOLE");
                send_uart(13);
                expect_text(">1  README.TXT\n");
                expect_text("Esc exit\n");
                card.scenario = scenario == "removed" ? "absent" : "idle_after_reset";
                send_uart("1");
                expect_text("[File read failed]\n");
                expect_text({REMOUNT_HINT, "\n"}, 1);
                send_uart(13);
                expect_text("F2 CONSOLE");
                card.scenario = "good";
                if (scenario == "reset")
                    // Same FAT LBA, but the new card has a one-cluster directory.
                    {card.image[2*512 + 11], card.image[2*512 + 10],
                     card.image[2*512 + 9], card.image[2*512 + 8]} = 32'h0fffffff;
                send_uart(13);
                expect_text("FAT32 library mounted\n");
                expect_text(">1  README.TXT\n");
                if (scenario == "reset") begin
                    expect_text(" 4  LOOP.TXT\n");
                    expect_text("Up/Down select | Enter/1-9 read\n/ search | Esc exit\n", 1);
                end else
                    expect_text("Esc exit\n");
                send_uart("q");
                expect_text("F2 CONSOLE");
                send_uart(8'h84);
                expect_text("LASTLIGHT OS / CONSOLE");
            end else begin
                expect_text("FAT32 library mounted");
                if (scenario == "partition_fallback" && (card.read_attempts != 3 || card.reads != 2))
                    $fatal(1, "Mount fallback reread the MBR or failed to probe both entries");
                expect_text("> ");
                send_line("library");
                expect_text(">1  README.TXT\n 2  EMPTY.TXT\n 3  BAD.TXT\n 4  LOOP.TXT\n 5  FILE0.TXT");
                expect_text("9  FILE4.TXT");
                expect_text("N/Right next | / search | Esc exit\n");
                if (scenario == "good" || scenario == "superfloppy" || scenario == "active_fat") begin
                    send_uart("n");
                    expect_text("1  PAGE.TXT");
                    expect_text("P/Left prev | R first | / search | Esc exit\n");
                    send_uart(8'h82);
                    expect_text(">1  README.TXT");
                    expect_text("Esc exit\n");
                    send_uart(8'h83);
                    expect_text(">1  PAGE.TXT");
                    expect_text("Esc exit\n");
                    send_uart("1");
                    expect_text("PAGE.TXT    Page 1\n");
                    // An exact-width CRLF line and a final CRLF on line 20
                    // must produce neither a blank line nor another prompt.
                    expect_text({FULL_WIDTH_ROW, "\n"});
                    for (int line = 2; line <= 20; ++line)
                        expect_text($sformatf("Line %02d\n", line), 1);
                    expect_text("\n[End of file]\nEsc/Enter results\n", 1);
                    if (CHECK_DOCUMENT_VIDEO) begin
                        document_check = 1;
                        wait (document_checked);
                    end
                    send_uart(13);
                    expect_text("Esc exit\n");
                    send_uart("r");
                    expect_text("1  README.TXT");
                    expect_text("Esc exit\n");
                    send_uart("2");
                    expect_text("[Empty file]");
                    send_uart(13);
                    expect_text("Esc exit\n");
                    send_uart("3");
                    expect_text("[File read failed]");
                    send_uart(13);
                    expect_text("Esc exit\n");
                    send_uart("4");
                    expect_text("[File read failed]");
                    send_uart(13);
                    expect_text("Esc exit\n");
                    send_uart("/");
                    expect_text("> ");
                    send_uart("E"); expect_text("E");
                    send_uart("a"); expect_text("a");
                    send_uart("D"); expect_text("D");
                    send_uart(13);
                    expect_text("1  README.TXT");
                    expect_text("Esc exit\n");
                end
                send_uart("1");
                if (scenario == "crc" || scenario == "timeout") begin
                    expect_text("[File read failed]\n");
                    if (scenario == "crc" && card.first_reads != 2)
                        $fatal(1, "Persistent CRC failure did not stop after one retry");
                    if (scenario == "timeout")
                        expect_text({REMOUNT_HINT, "\n"}, 1);
                    send_uart(13);
                end else begin
                    if (scenario == "crc_once") begin
                        expect_text({"README.TXT    Page 1\n  ", {60{"-"}}, "\n\n"});
                        expect_text("LINE\nLINE\n", 1);
                        if (card.first_reads != 2)
                            $fatal(1, "Transient CRC failure did not recover in one retry");
                    end else
                        expect_text("LINE\nLINE");
                    expect_text("Space/N/Right next | Esc results\n");
                    if (scenario == "fat_outside") begin
                        int commands_before_page;
                        commands_before_page = card.read_attempts;
                        send_uart(" ");
                        expect_text("README.TXT    Page 2\n");
                        expect_text("[File read failed]\n");
                        expect_text("\nEsc / Enter back\n", 1);
                        if (card.read_attempts != commands_before_page)
                            $fatal(1, "Invalid FAT link accessed a new sector");
                        send_uart(13);
                    end else begin
                        send_uart(" ");
                        expect_text("start .X");
                        expect_text("CROSSED CLUSTER");
                        expect_text("[End of file]\nP/Left prev | R first | Esc/Enter results\n");
                        send_uart(13);
                        expect_text("Esc exit\n");
                        // Re-open to test early exit from the pager.
                        send_uart("1");
                        expect_text("Space/N/Right next | Esc results\n");
                        send_uart("q");
                        expect_text("1  README.TXT");
                    end
                end
                if (scenario != "timeout") begin
                    expect_text("Esc exit\n");
                    send_uart("q");
                end
            end
        end
        expect_text("> ");
        if (scenario == "many" && card.fat_reads != 1)
            $fatal(1, "Directory browsing fetched %0d copies of its single FAT sector", card.fat_reads);
        send_line("status");
        if (init_failure)
            expect_text("SD: No readable SDHC card");
        else if (mount_failure)
            expect_text("SD: Responding | FAT32 volume unavailable");
        else if (scenario == "directory_crc" || scenario == "timeout")
            expect_text("SD: ");
        else if (scenario == "files")
            expect_text("FAT32 mounted | Root TXT files: 1\n");
        else if (scenario == "many")
            expect_text("FAT32 mounted | Root TXT files: 91\n");
        else
            expect_text("FAT32 mounted");
        if (scenario == "absent") begin
            // Insert the modeled card after a failed mount without restarting
            // the CPU or resetting the SPI peripheral.
            expect_text("> ");
            card.scenario = "good";
            send_line("mount");
            expect_text("SDHC READY");
            expect_text("FAT32 library mounted");
            expect_text("> ");
            send_line("library");
            expect_text("1  README.TXT");
            expect_text("Esc exit\n");
            send_uart("q");
            expect_text("> ");
        end
        if (sd_cs !== 1'b1 || sd_clk !== 1'b0)
            $fatal(1, "Storage peripheral did not return to idle");
        if ($test$plusargs("measure_sd") && card.full_blocks > 0)
            $display("\nMEASURE mean CMD17 block %.3f ms over %0d full blocks (%0d FAT reads)",
                     card.block_elapsed / card.full_blocks / 1_000_000, card.full_blocks,
                     card.fat_reads + card.fat_tail_reads);
        if (scenario == "fat_boundary" && (card.fat_reads < 2 || card.fat_tail_reads == 0))
            $fatal(1, "Directory paging did not load both FAT sectors and return to the first");
        $display("\nPASS SDHC/FAT32 scenario %s (%0d commands, %0d sector requests)",
                 scenario, card.command_count, card.reads);
        $finish;
    end

    initial begin
        #2_500_000_000;
        $fatal(1, "SD integration timeout (scenario %s, checked %0d of %0d bytes)",
               scenario, checked, received);
    end
endmodule
