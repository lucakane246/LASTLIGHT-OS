module imem (
    input  wire        clk,
    input  wire        enable,
    input  wire [31:0] addr,
    output wire [31:0] instr,
    output wire [15:0] capacity_kib
);
    // Independent 8 KiB banks infer the Gowin 2048x9 block RAM mode.
    localparam BANK_WORDS = 2048;
    assign capacity_kib = 6 * BANK_WORDS * 4 / 1024;
    reg [31:0] rom [0:BANK_WORDS-1];
    reg [31:0] rom_upper [0:BANK_WORDS-1];
    reg [31:0] rom_extra [0:BANK_WORDS-1];
    reg [31:0] rom_top [0:BANK_WORDS-1];
    reg [31:0] rom_fifth [0:BANK_WORDS-1];
    reg [31:0] rom_sixth [0:BANK_WORDS-1];
    (* keep *) reg [31:0] lower_word, upper_word, extra_word, top_word, fifth_word, sixth_word;
    reg [2:0] bank;

    initial begin
        $readmemh("program.hex", rom);
        $readmemh("build/program_upper.hex", rom_upper);
        $readmemh("build/program_extra.hex", rom_extra);
        $readmemh("build/program_top.hex", rom_top);
        $readmemh("build/program_fifth.hex", rom_fifth);
        $readmemh("build/program_sixth.hex", rom_sixth);
    end

    always @(posedge clk)
        if (enable) begin
            bank <= addr[15:13];
            case (addr[15:13])
                0: lower_word <= rom[addr[12:2]];
                1: upper_word <= rom_upper[addr[12:2]];
                2: extra_word <= rom_extra[addr[12:2]];
                3: top_word <= rom_top[addr[12:2]];
                4: fifth_word <= rom_fifth[addr[12:2]];
                5: sixth_word <= rom_sixth[addr[12:2]];
            endcase
        end

    assign instr = bank[2] ? (bank[1] ? 32'h13 : bank[0] ? sixth_word : fifth_word)
                           : bank[1] ? (bank[0] ? top_word : extra_word)
                                     : (bank[0] ? upper_word : lower_word);
endmodule
