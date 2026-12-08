module text_vram #(parameter integer WIDE = 0) (
    input  wire        clk,
    input  wire        reset,

    input  wire        write_enable,
    input  wire [12:0] write_address,
    input  wire [9:0]  write_character,

    input  wire [12:0] read_address,
    output wire [9:0]  read_character,
    output wire        ready
);

    localparam [12:0] WORDS = WIDE ? 13'd4864 : 13'd2400;
    // Printable ASCII uses seven bits. The wide layout packs two styles
    // with each glyph in the native nine-bit block RAM width.
    localparam RECORD_BITS = WIDE ? 9 : 10;
    reg [RECORD_BITS-1:0] characters [0:WORDS-1];
    reg [RECORD_BITS-1:0] selected;
    wire [RECORD_BITS-1:0] packed_character = WIDE
        ? {write_character[9:8], write_character[6:0]} : write_character;
    assign read_character = WIDE ? {selected[8:7], 1'b0, selected[6:0]} : selected;

    reg [12:0] clear_address;
    reg        clearing;

    assign ready = !clearing && !reset;

    always @(posedge clk) begin
        if (reset) begin
            clear_address  <= 13'd0;
            clearing       <= 1'b1;
            selected <= 10'h020;
        end else begin
            if (clearing) begin
                characters[clear_address] <= 10'h020;

                if (clear_address == WORDS - 13'd1)
                    clearing <= 1'b0;
                else
                    clear_address <= clear_address + 13'd1;
            end else if (write_enable && write_address < WORDS) begin
                characters[write_address] <= packed_character;
            end

            if (clearing)
                selected <= 10'h020;
            else if (read_address < WORDS)
                selected <= characters[read_address];
            else
                selected <= 10'h020;
        end
    end

endmodule