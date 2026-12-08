module font_rom (
    input  wire [7:0] character,
    input  wire [2:0] pixel_x,
    input  wire [3:0] pixel_y,
    output wire       pixel_on
);

    reg [63:0] glyph;

    // The lowest byte is the glyph's first row.
    always @* begin
        case (character)
            8'h20: glyph = 64'h0000000000000000;
            8'h21: glyph = 64'h00180018183C3C18;
            8'h22: glyph = 64'h0000000000003636;
            8'h23: glyph = 64'h0036367F367F3636;
            8'h24: glyph = 64'h000C1F301E033E0C;
            8'h25: glyph = 64'h0063660C18336300;
            8'h26: glyph = 64'h006E333B6E1C361C;
            8'h27: glyph = 64'h0000000000030606;
            8'h28: glyph = 64'h00180C0606060C18;
            8'h29: glyph = 64'h00060C1818180C06;
            8'h2A: glyph = 64'h0000663CFF3C6600;
            8'h2B: glyph = 64'h00000C0C3F0C0C00;
            8'h2C: glyph = 64'h060C0C0000000000;
            8'h2D: glyph = 64'h000000003F000000;
            8'h2E: glyph = 64'h000C0C0000000000;
            8'h2F: glyph = 64'h000103060C183060;
            8'h30: glyph = 64'h003E676F7B73633E;
            8'h31: glyph = 64'h003F0C0C0C0C0E0C;
            8'h32: glyph = 64'h003F33061C30331E;
            8'h33: glyph = 64'h001E33301C30331E;
            8'h34: glyph = 64'h0078307F33363C38;
            8'h35: glyph = 64'h001E3330301F033F;
            8'h36: glyph = 64'h001E33331F03061C;
            8'h37: glyph = 64'h000C0C0C1830333F;
            8'h38: glyph = 64'h001E33331E33331E;
            8'h39: glyph = 64'h000E18303E33331E;
            8'h3A: glyph = 64'h000C0C00000C0C00;
            8'h3B: glyph = 64'h060C0C00000C0C00;
            8'h3C: glyph = 64'h00180C0603060C18;
            8'h3D: glyph = 64'h00003F00003F0000;
            8'h3E: glyph = 64'h00060C1830180C06;
            8'h3F: glyph = 64'h000C000C1830331E;
            8'h40: glyph = 64'h001E037B7B7B633E;
            8'h41: glyph = 64'h0033333F33331E0C;
            8'h42: glyph = 64'h003F66663E66663F;
            8'h43: glyph = 64'h003C66030303663C;
            8'h44: glyph = 64'h001F36666666361F;
            8'h45: glyph = 64'h007F46161E16467F;
            8'h46: glyph = 64'h000F06161E16467F;
            8'h47: glyph = 64'h007C66730303663C;
            8'h48: glyph = 64'h003333333F333333;
            8'h49: glyph = 64'h001E0C0C0C0C0C1E;
            8'h4A: glyph = 64'h001E333330303078;
            8'h4B: glyph = 64'h006766361E366667;
            8'h4C: glyph = 64'h007F66460606060F;
            8'h4D: glyph = 64'h0063636B7F7F7763;
            8'h4E: glyph = 64'h006363737B6F6763;
            8'h4F: glyph = 64'h001C36636363361C;
            8'h50: glyph = 64'h000F06063E66663F;
            8'h51: glyph = 64'h00381E3B3333331E;
            8'h52: glyph = 64'h006766363E66663F;
            8'h53: glyph = 64'h001E33380E07331E;
            8'h54: glyph = 64'h001E0C0C0C0C2D3F;
            8'h55: glyph = 64'h003F333333333333;
            8'h56: glyph = 64'h000C1E3333333333;
            8'h57: glyph = 64'h0063777F6B636363;
            8'h58: glyph = 64'h0063361C1C366363;
            8'h59: glyph = 64'h001E0C0C1E333333;
            8'h5A: glyph = 64'h007F664C1831637F;
            8'h5B: glyph = 64'h001E06060606061E;
            8'h5C: glyph = 64'h00406030180C0603;
            8'h5D: glyph = 64'h001E18181818181E;
            8'h5E: glyph = 64'h0000000063361C08;
            8'h5F: glyph = 64'hFF00000000000000;
            8'h60: glyph = 64'h0000000000180C0C;
            8'h61: glyph = 64'h006E333E301E0000;
            8'h62: glyph = 64'h003B66663E060607;
            8'h63: glyph = 64'h001E3303331E0000;
            8'h64: glyph = 64'h006E33333E303038;
            8'h65: glyph = 64'h001E033F331E0000;
            8'h66: glyph = 64'h000F06060F06361C;
            8'h67: glyph = 64'h1F303E33336E0000;
            8'h68: glyph = 64'h006766666E360607;
            8'h69: glyph = 64'h001E0C0C0C0E000C;
            8'h6A: glyph = 64'h1E33333030300030;
            8'h6B: glyph = 64'h0067361E36660607;
            8'h6C: glyph = 64'h001E0C0C0C0C0C0E;
            8'h6D: glyph = 64'h00636B7F7F330000;
            8'h6E: glyph = 64'h00333333331F0000;
            8'h6F: glyph = 64'h001E3333331E0000;
            8'h70: glyph = 64'h0F063E66663B0000;
            8'h71: glyph = 64'h78303E33336E0000;
            8'h72: glyph = 64'h000F06666E3B0000;
            8'h73: glyph = 64'h001F301E033E0000;
            8'h74: glyph = 64'h00182C0C0C3E0C08;
            8'h75: glyph = 64'h006E333333330000;
            8'h76: glyph = 64'h000C1E3333330000;
            8'h77: glyph = 64'h00367F7F6B630000;
            8'h78: glyph = 64'h0063361C36630000;
            8'h79: glyph = 64'h1F303E3333330000;
            8'h7A: glyph = 64'h003F260C193F0000;
            8'h7B: glyph = 64'h00380C0C070C0C38;
            8'h7C: glyph = 64'h0018181800181818;
            8'h7D: glyph = 64'h00070C0C380C0C07;
            8'h7E: glyph = 64'h0000000000003B6E;
            default: glyph = 64'h0000000000000000;
        endcase
    end

    wire [5:0] row_offset = {pixel_y[3:1], 3'b000};
    wire [7:0] row_pixels = glyph >> row_offset;

    assign pixel_on = row_pixels[pixel_x];

endmodule