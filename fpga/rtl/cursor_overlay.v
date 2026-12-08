module cursor_overlay (
    input  wire       pixel_clk,
    input  wire       reset,

    input  wire [9:0] x,
    input  wire [9:0] y,
    input  wire       video_enable,

    input  wire [6:0] cursor_column,
    input  wire [5:0] cursor_row,

    input  wire [7:0] red_in,
    input  wire [7:0] green_in,
    input  wire [7:0] blue_in,

    output wire [7:0] red_out,
    output wire [7:0] green_out,
    output wire [7:0] blue_out
);

    reg [9:0] delayed_x;
    reg [9:0] delayed_y;
    reg [4:0] frame_count;

    always @(posedge pixel_clk) begin
        if (reset) begin
            delayed_x   <= 10'd0;
            delayed_y   <= 10'd0;
            frame_count <= 5'd0;
        end else begin
            // Match the text memory's one-clock read delay.
            delayed_x <= x;
            delayed_y <= y;

            if (x == 10'd0 && y == 10'd0)
                frame_count <= frame_count + 5'd1;
        end
    end

    wire cursor_pixel =
        video_enable &&
        frame_count[4] &&
        (delayed_x[9:3] == cursor_column) &&
        (delayed_y[9:4] == cursor_row) &&
        (delayed_y[3:0] >= 4'd14);

    assign red_out   = cursor_pixel ? 8'hF2 : red_in;
    assign green_out = cursor_pixel ? 8'hF2 : green_in;
    assign blue_out  = cursor_pixel ? 8'hF2 : blue_in;

endmodule