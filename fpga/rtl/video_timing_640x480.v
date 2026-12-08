module video_timing_640x480 (
    input  wire       pixel_clk,
    input  wire       reset,
    output wire [9:0] x,
    output wire [9:0] y,
    output wire       video_enable,
    output wire       hsync,
    output wire       vsync
);

    // 640 visible pixels + 16 front porch
    // + 96 sync + 48 back porch = 800 total.
    localparam H_ACTIVE = 640;
    localparam H_FRONT  = 16;
    localparam H_SYNC   = 96;
    localparam H_TOTAL  = 800;

    // 480 visible lines + 10 front porch
    // + 2 sync + 33 back porch = 525 total.
    localparam V_ACTIVE = 480;
    localparam V_FRONT  = 10;
    localparam V_SYNC   = 2;
    localparam V_TOTAL  = 525;

    reg [9:0] h_count;
    reg [9:0] v_count;

    always @(posedge pixel_clk) begin
        if (reset) begin
            h_count <= 10'd0;
            v_count <= 10'd0;
        end else if (h_count == H_TOTAL - 1) begin
            h_count <= 10'd0;

            if (v_count == V_TOTAL - 1)
                v_count <= 10'd0;
            else
                v_count <= v_count + 10'd1;
        end else begin
            h_count <= h_count + 10'd1;
        end
    end

    assign x = h_count;
    assign y = v_count;

    assign video_enable =
        (h_count < H_ACTIVE) && (v_count < V_ACTIVE);

    // Both sync pulses are active low.
    assign hsync = !((h_count >= H_ACTIVE + H_FRONT) &&
                     (h_count <  H_ACTIVE + H_FRONT + H_SYNC));

    assign vsync = !((v_count >= V_ACTIVE + V_FRONT) &&
                     (v_count <  V_ACTIVE + V_FRONT + V_SYNC));

endmodule