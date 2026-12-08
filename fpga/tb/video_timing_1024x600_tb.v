`timescale 1ns/1ps

module video_timing_1024x600_tb;
    reg clk = 0, reset = 1;
    always #9.7465885 clk = ~clk;
    wire [10:0] x;
    wire [9:0] y;
    wire active, hs, vs;
    video_timing_1024x600 timing (
        .pixel_clk(clk), .reset(reset), .x(x), .y(y),
        .video_enable(active), .hsync(hs), .vsync(vs)
    );

    integer px, line, visible = 0;
    initial begin
        repeat (2) @(negedge clk);
        reset = 0;
        for (line = 0; line < 636; line = line + 1)
            for (px = 0; px < 1344; px = px + 1) begin
                if (x != px || y != line)
                    $fatal(1, "Unexpected raster position %0d,%0d", x, y);
                if (active !== (px < 1024 && line < 600))
                    $fatal(1, "Active video mismatch at %0d,%0d", x, y);
                if (hs !== !(px >= 1184 && px < 1204) || vs !== !(line >= 612 && line < 615))
                    $fatal(1, "Sync mismatch at %0d,%0d", x, y);
                visible = visible + active;
                @(negedge clk);
            end
        if (visible != 614400 || x || y)
            $fatal(1, "Frame did not wrap at the expected dimensions");
        $display("PASS 1024x600 active raster, porches, sync and 636-line frame wrap");
        $finish;
    end
    initial #18000000 $fatal(1, "Native video timing test timed out");
endmodule
