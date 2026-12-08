module text_display #(
    parameter integer WIDE = 0,
    parameter [7:0] TEXT_R = 8'hF5,
    parameter [7:0] TEXT_G = 8'hEE,
    parameter [7:0] TEXT_B = 8'hA0,
    parameter [7:0] BACK_R = 8'h18,
    parameter [7:0] BACK_G = 8'h55,
    parameter [7:0] BACK_B = 8'hC8
) (
    input  wire        pixel_clk,
    input  wire        reset,

    input  wire [10:0] x,
    input  wire [9:0]  y,
    input  wire        video_enable,
    input  wire        hsync,
    input  wire        vsync,

    input  wire        write_enable,
    input  wire [12:0] write_address,
    input  wire [9:0]  write_character,
    output wire        ready,

    output wire [7:0]  red,
    output wire [7:0]  green,
    output wire [7:0]  blue,
    output reg         video_enable_out,
    output reg         hsync_out,
    output reg         vsync_out
);

    wire [12:0] character_address;
    wire [2:0]  pixel_x;
    wire [3:0]  pixel_y;
    wire [9:0]  character;
    wire        font_pixel;

    reg [2:0] pixel_x_delayed;
    reg [3:0] pixel_y_delayed;

    text_address #(.WIDE(WIDE)) address_generator (
        .x(x),
        .y(y),
        .character_address(character_address),
        .pixel_in_character_x(pixel_x),
        .pixel_in_character_y(pixel_y)
    );

    text_vram #(.WIDE(WIDE)) character_memory (
        .clk(pixel_clk),
        .reset(reset),
        .write_enable(write_enable),
        .write_address(write_address),
        .write_character(write_character),
        .read_address(character_address),
        .read_character(character),
        .ready(ready)
    );

    // Character memory takes one clock to return a character.
    // Delay the pixel position and video signals by that same clock.
    always @(posedge pixel_clk) begin
        if (reset) begin
            pixel_x_delayed <= 3'd0;
            pixel_y_delayed <= 4'd0;
            video_enable_out <= 1'b0;
            hsync_out <= 1'b1;
            vsync_out <= 1'b1;
        end else begin
            pixel_x_delayed <= pixel_x;
            pixel_y_delayed <= pixel_y;
            video_enable_out <= video_enable;
            hsync_out <= hsync;
            vsync_out <= vsync;
        end
    end

    generate
        if (WIDE) begin : native_face
            font_native character_font (
                .character(character[7:0]), .pixel_x(pixel_x_delayed),
                .pixel_y(pixel_y_delayed), .pixel_on(font_pixel)
            );
        end else begin : legacy_face
            font_rom character_font (
                .character(character[7:0]), .pixel_x(pixel_x_delayed),
                .pixel_y(pixel_y_delayed), .pixel_on(font_pixel)
            );
        end
    endgenerate

    wire text_pixel = ready && font_pixel;

    assign red =
        !video_enable_out ? 8'h00 :
        character[9] ? (text_pixel ? 8'h19 : 8'hf2) :
        text_pixel ? TEXT_R : character[8] ? 8'h19 : BACK_R;

    assign green =
        !video_enable_out ? 8'h00 :
        character[9] ? (text_pixel ? 8'h19 : 8'hf2) :
        text_pixel ? TEXT_G : character[8] ? 8'h19 : BACK_G;

    assign blue =
        !video_enable_out ? 8'h00 :
        character[9] ? (text_pixel ? 8'h19 : 8'hf2) :
        text_pixel ? TEXT_B : character[8] ? 8'h19 : BACK_B;

endmodule