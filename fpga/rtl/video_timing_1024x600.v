module video_timing_1024x600 (
    input  wire        pixel_clk,
    input  wire        reset,
    output reg  [10:0] x,
    output reg  [9:0]  y,
    output wire        video_enable,
    output wire        hsync,
    output wire        vsync
);
    // 51.3 MHz / (1344 x 636) = 60.02 Hz.
    localparam H_ACTIVE = 1024, H_FRONT = 160, H_SYNC = 20, H_TOTAL = 1344;
    localparam V_ACTIVE = 600, V_FRONT = 12, V_SYNC = 3, V_TOTAL = 636;

    always @(posedge pixel_clk) begin
        if (reset) begin
            x <= 0;
            y <= 0;
        end else if (x == H_TOTAL - 1) begin
            x <= 0;
            y <= y == V_TOTAL - 1 ? 10'd0 : y + 10'd1;
        end else begin
            x <= x + 11'd1;
        end
    end

    assign video_enable = (x < H_ACTIVE) && (y < V_ACTIVE);
    assign hsync = !(x >= H_ACTIVE + H_FRONT && x < H_ACTIVE + H_FRONT + H_SYNC);
    assign vsync = !(y >= V_ACTIVE + V_FRONT && y < V_ACTIVE + V_FRONT + V_SYNC);
endmodule
