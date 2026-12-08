module console_writer #(parameter integer WIDE = 0) (
    input  wire        clk,
    input  wire        reset,
    input  wire        screen_ready,

    input  wire [7:0]  character_in,
    input  wire        character_valid,
    output wire        character_ready,

    output wire        write_enable,
    output wire [12:0] write_address,
    output wire [9:0]  write_character,

    output reg  [6:0]  cursor_column,
    output reg  [5:0]  cursor_row,

    output reg         image_visible,
    output wire        image_write,
    output reg  [14:0] image_address,
    output wire [7:0]  image_data
);

    // Wide mode leaves 80 px side gutters around the console.
    localparam [6:0] LEFT = WIDE ? 7'd10 : 7'd2;
    localparam [6:0] RIGHT = WIDE ? 7'd117 : 7'd77;
    localparam [6:0] FILL_RIGHT = RIGHT - 7'd2;
    localparam [5:0] TOP = 6'd1, BOTTOM = WIDE ? 6'd36 : 6'd28;

    reg clearing_row, clearing_screen, wrap_pending, filling_line;
    reg [6:0] clear_column;
    reg [1:0] style;
    reg image_loading;
    localparam [14:0] LAST_IMAGE_BYTE = 15'd18431; // 288 x 128, two 4-bit pixels per byte

    wire writer_ready = screen_ready && !clearing_row && !filling_line && !reset;
    wire printable = character_in >= 8'h20 && character_in <= 8'h7e;
    wire wrapping = writer_ready && character_valid && printable && wrap_pending && !image_loading;
    wire accepted = character_valid && character_ready;
    assign image_write = accepted && image_loading;
    assign image_data = character_in;
    wire erase = character_in == 8'h08 && (cursor_column != LEFT || wrap_pending);
    wire [6:0] erase_column = wrap_pending ? cursor_column : cursor_column - 7'd1;
    wire [5:0] next_row = cursor_row == BOTTOM ? TOP : cursor_row + 6'd1;

    function [12:0] screen_address;
        input [5:0] row;
        input [6:0] column;
        begin
            if (WIDE)
                screen_address = {row, column};
            else
                screen_address = ({7'd0, row} << 6) + ({7'd0, row} << 4) + {6'd0, column};
        end
    endfunction

    // A pending wrap takes effect on the next printable character. Leave
    // it in the FIFO until the new row is clear. LF needs only one advance.
    assign character_ready = writer_ready && !wrapping;
    assign write_enable = screen_ready && !reset && (clearing_row || filling_line ||
                                                     (accepted && !image_loading && (printable || erase)));
    assign write_address = screen_address(cursor_row,
                       (clearing_row || filling_line) ? clear_column : erase ? erase_column : cursor_column);
    assign write_character = {clearing_row ? 2'd0 : style,
                              clearing_row || filling_line || erase ? 8'h20 : character_in};

    always @(posedge clk) begin
        if (reset) begin
            style <= 2'd0;
            image_visible <= 1'b0;
            image_loading <= 1'b0;
            image_address <= 15'd0;
            cursor_column <= LEFT;
            cursor_row <= TOP;
            clear_column <= LEFT;
            clearing_row <= 1'b0;
            filling_line <= 1'b0;
            clearing_screen <= 1'b0;
            wrap_pending <= 1'b0;
        end else if (clearing_row && screen_ready) begin
            if (clear_column == RIGHT) begin
                clear_column <= LEFT;
                if (clearing_screen && cursor_row != BOTTOM) begin
                    cursor_row <= next_row;
                end else begin
                    clearing_row <= 1'b0;
                    if (clearing_screen)
                        cursor_row <= TOP;
                    clearing_screen <= 1'b0;
                end
            end else begin
                clear_column <= clear_column + 7'd1;
            end
        end else if (filling_line && screen_ready) begin
            if (clear_column == FILL_RIGHT)
                filling_line <= 1'b0;
            else
                clear_column <= clear_column + 7'd1;
        end else if (image_loading) begin
            if (accepted) begin
                if (image_address == LAST_IMAGE_BYTE) begin
                    image_loading <= 1'b0;
                    image_visible <= 1'b1;
                end else begin
                    image_address <= image_address + 15'd1;
                end
            end
        end else if (wrapping || (accepted && character_in == 8'h0a)) begin
            cursor_column <= LEFT;
            cursor_row <= next_row;
            clear_column <= LEFT;
            clearing_row <= 1'b1;
            wrap_pending <= 1'b0;
        end else if (accepted) begin
            if (character_in == 8'h0c) begin
                image_visible <= 1'b0;
                style <= 2'd0;
                cursor_row <= TOP;
                cursor_column <= LEFT;
                clear_column <= LEFT;
                clearing_row <= 1'b1;
                clearing_screen <= 1'b1;
                wrap_pending <= 1'b0;
            end else if (character_in == 8'h0d) begin
                cursor_column <= LEFT;
                wrap_pending <= 1'b0;
            end else if (character_in == 8'h0e) begin
                style <= 2'd1;
            end else if (character_in == 8'h0f) begin
                style <= 2'd2;
            end else if (character_in == 8'h10) begin
                style <= 2'd0;
            end else if (character_in == 8'h11 && cursor_column <= FILL_RIGHT) begin
                // Paint the remaining cells on the row without sending padding over UART.
                clear_column <= cursor_column;
                filling_line <= 1'b1;
            end else if ((character_in == 8'h12 || character_in == 8'h13)) begin
                image_address <= 15'd0;
                if (character_in == 8'h12)
                    image_visible <= 1'b0;
                image_loading <= 1'b1;
            end else if (erase) begin
                cursor_column <= erase_column;
                wrap_pending <= 1'b0;
            end else if (printable) begin
                if (cursor_column == RIGHT)
                    wrap_pending <= 1'b1;
                else
                    cursor_column <= cursor_column + 7'd1;
            end
        end
    end
endmodule
