module image_framebuffer #(parameter integer WIDE = 0) (
    input  wire clk,
    input  wire reset,
    input  wire visible,
    input  wire write_enable,
    input  wire [14:0] write_address,
    input  wire [7:0] write_data,
    input  wire [10:0] x,
    input  wire [9:0] y,
    output reg image_pixel,
    output wire [7:0] gray
);
    // The same pixels appear at 2x on a test raster or 3x on the
    // 1024 x 600 output. One row has 144 bytes of two packed pixels.
    localparam X0 = WIDE ? 80 : 32, Y0 = 112;
    localparam SCALE = WIDE ? 3 : 2;
    reg [7:0] samples [0:18431];
    wire in_window = x >= X0 && x < X0 + 288*SCALE && y >= Y0 && y < Y0 + 128*SCALE;
    wire [14:0] address;
    wire odd_pixel;
    generate
        if (WIDE) begin : wide_scaler
            reg [8:0] source_column;
            reg [1:0] column_phase, line_phase;
            reg [14:0] line_start;

            // Count repeats at the scanout rate. The RAM address path
            // then needs an addition, rather than two divide-by-three paths.
            always @(posedge clk) begin
                if (reset || x < X0) begin
                    source_column <= 0;
                    column_phase <= 0;
                end else if (x < X0 + 288*SCALE) begin
                    if (column_phase == 2) begin
                        source_column <= source_column + 9'd1;
                        column_phase <= 0;
                    end else begin
                        column_phase <= column_phase + 2'd1;
                    end
                end
                if (reset) begin
                    line_phase <= 0;
                    line_start <= 0;
                end else if (x == 0) begin
                    if (y <= Y0) begin
                        line_phase <= 0;
                        line_start <= 0;
                    end else if (line_phase == 2) begin
                        line_phase <= 0;
                        line_start <= line_start + 15'd144;
                    end else begin
                        line_phase <= line_phase + 2'd1;
                    end
                end
            end
            assign address = line_start + {7'd0, source_column[8:1]};
            assign odd_pixel = source_column[0];
        end else begin : compact_scaler
            wire [9:0] offset_x = x[9:0] - 10'd32;
            wire [9:0] offset_y = y - 10'd112;
            wire [14:0] row = {8'd0, offset_y[7:1]};
            assign address = (row << 7) + (row << 4) + {7'd0, offset_x[9:2]};
            assign odd_pixel = offset_x[1];
        end
    endgenerate
    reg [7:0] packed_pixels;
    reg second_pixel;
    wire [3:0] shade = second_pixel ? packed_pixels[3:0] : packed_pixels[7:4];
    assign gray = {shade, shade};

    always @(posedge clk) begin
        if (write_enable)
            samples[write_address] <= write_data;
        if (in_window)
            packed_pixels <= samples[address];
        second_pixel <= odd_pixel;
        image_pixel <= !reset && visible && in_window;
    end
endmodule
