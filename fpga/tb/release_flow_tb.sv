`timescale 1ns/1ps
module release_flow_tb;
    reg clk = 0, reset = 1, valid = 0;
    reg [7:0] keycode = 0;
    wire ready, writing;
    wire [7:0] ch;
    always #18.519 clk = ~clk;
    cpu_top dut(.clk(clk), .reset(reset), .uart_rx_pin(1'b1),
        .key_valid(valid), .key_byte(keycode), .key_ready(ready),
        .sd_miso(1'b1), .console_blocked(1'b0), .console_write(writing), .console_byte(ch));

    string transcript = "";
    integer checked = 0;
    localparam string FULL_NOTE = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-!";
    always @(posedge clk)
        if (!reset && writing) begin
            transcript = {transcript, string'(ch)};
            $write("%c", ch);
        end

    task automatic expect_text(input string value);
        while (1) begin
            @(negedge clk);
            while (checked + value.len() <= transcript.len()) begin
                if (transcript.substr(checked, checked + value.len() - 1) == value) begin
                    checked += value.len();
                    return;
                end
                checked++;
            end
        end
    endtask

    task automatic press(input [7:0] k);
        @(negedge clk);
        keycode = k;
        valid = 1;
        do @(posedge clk); while (!ready);
        @(negedge clk);
        valid = 0;
    endtask

    task automatic type_line(input string value);
        for (int i = 0; i < value.len(); i++)
            press(value[i]);
        press(13);
    endtask

    initial begin
        repeat (8) @(negedge clk);
        reset = 0;
        repeat (10000) @(negedge clk); // Send F2 during the startup input drain.
        press(8'h84);
        expect_text({8'h0c, "  LASTLIGHT OS / DIRECTORY"});
        expect_text({8'h0f, "  LIBRARY"});
        press(8'h81); expect_text({8'h0f, "  FILES"});
        press(8'h81); expect_text({8'h0f, "  NOTES"});
        press(8'h80); expect_text({8'h0f, "  FILES"});
        press(8'h80); expect_text({8'h0f, "  LIBRARY"});
        press(8'h80); expect_text({8'h0f, "  SYSTEM"});
        press(13); expect_text("Memory: 48 KiB ROM | 16 KiB RAM");
        expect_text("SD: No readable SDHC card");
        expect_text("UART RX dropped: 0");
        expect_text("R refresh");
        press("r"); expect_text("R refresh");
        press(27); expect_text({8'h0f, "  SYSTEM"});
        press(8'h80); expect_text({8'h0f, "  NOTES"});
        press(13); expect_text("[No note]");
        press("e"); expect_text("64 chars");
        press("A"); press("x"); press(8); press("B"); press(13);
        expect_text("[Note saved in RAM]");
        press(13); expect_text("AB");
        press("e"); press("Z"); press(27); expect_text("[Cancelled]");
        press(13); expect_text("AB");
        press("e"); press(13); expect_text("[Note cleared]");
        press(13); expect_text("[No note]");
        press("e"); expect_text("64 chars");
        // A full buffer ignores extra input, then backspace makes room again.
        for (int i = 0; i < FULL_NOTE.len() - 1; i++)
            press(FULL_NOTE[i]);
        press("?"); press("X"); press(127); press("!");
        press(13);
        expect_text({FULL_NOTE.substr(0, 62), "?", 8'h08, " ", 8'h08, "!\n[Note saved in RAM]"});
        press(13);
        expect_text({"FIELD NOTE / RAM ONLY\n", FULL_NOTE, "\ne replace | q back"});
        press("q");
        press(8'h80); expect_text({8'h0f, "  FILES"});
        press(13); expect_text("SD INIT FAILED OR UNSUPPORTED CARD");
        press(27); expect_text({8'h0f, "  FILES"});
        press(8'h84); expect_text("LASTLIGHT OS / CONSOLE");
        expect_text("ll:/> ");
        type_line("help"); expect_text("ls | cd DIR");
        type_line("calc 2 ^ 8"); expect_text("256");
        expect_text("ll:/> ");
        press(27); expect_text({8'h0f, "  FILES"});

        @(negedge clk); reset = 1;
        repeat (8) @(negedge clk);
        reset = 0;
        expect_text({8'h0c, "  LASTLIGHT OS / DIRECTORY"});
        expect_text({8'h0f, "  LIBRARY"});
        press(8'h81); expect_text({8'h0f, "  FILES"});
        press(8'h81); expect_text({8'h0f, "  NOTES"});
        press(13); expect_text("FIELD NOTE / RAM ONLY\n[No note]");
        $display("\nPASS RV32I startup input, directory, hardware and SD status, volatile note, and direct console");
        $finish;
    end

    initial #11_000_000_000 $fatal(1, "Release flow timed out");
endmodule
