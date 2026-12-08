module control (
    input  wire [31:0] instr,
    input  wire        zero,
    input  wire        alu_lt,
    input  wire        alu_ltu,

    output reg         reg_write,
    output reg         alu_src_a,
    output reg         alu_src_b,
    output reg         mem_write,
    output reg  [1:0]  result_src,
    output wire        pc_src,
    output reg         jalr_en,
    output reg  [3:0]  alu_ctrl,
    output reg  [31:0] imm_ext
);

    wire [6:0] opcode = instr[6:0];
    wire [2:0] funct3 = instr[14:12];
    wire       bit30  = instr[30];
    wire       sign   = instr[31];

    reg branch;
    reg jump;
    reg take_branch;

    always @* begin
        case (opcode)
            7'b0010011,
            7'b0000011,
            7'b1100111:
                imm_ext = {{20{sign}}, instr[31:20]};

            7'b0100011:
                imm_ext = {{20{sign}}, instr[31:25], instr[11:7]};

            7'b1100011:
                imm_ext = {
                    {19{sign}}, sign, instr[7],
                    instr[30:25], instr[11:8], 1'b0
                };

            7'b0110111,
            7'b0010111:
                imm_ext = {instr[31:12], 12'b0};

            7'b1101111:
                imm_ext = {
                    {11{sign}}, sign, instr[19:12],
                    instr[20], instr[30:21], 1'b0
                };

            default:
                imm_ext = 32'd0;
        endcase
    end

    always @* begin
        reg_write  = 1'b0;
        alu_src_a  = 1'b0;
        alu_src_b  = 1'b0;
        mem_write  = 1'b0;
        result_src = 2'b00;
        branch     = 1'b0;
        jump       = 1'b0;
        jalr_en    = 1'b0;
        alu_ctrl   = 4'b0010;

        case (opcode)
            7'b0110011: begin
                reg_write = 1'b1;
                case (funct3)
                    3'b000: alu_ctrl = bit30 ? 4'b0110 : 4'b0010;
                    3'b001: alu_ctrl = 4'b0011;
                    3'b010: alu_ctrl = 4'b1000;
                    3'b011: alu_ctrl = 4'b1001;
                    3'b100: alu_ctrl = 4'b0100;
                    3'b101: alu_ctrl = bit30 ? 4'b0111 : 4'b0101;
                    3'b110: alu_ctrl = 4'b0001;
                    3'b111: alu_ctrl = 4'b0000;
                endcase
            end

            7'b0010011: begin
                reg_write = 1'b1;
                alu_src_b = 1'b1;
                case (funct3)
                    3'b000: alu_ctrl = 4'b0010;
                    3'b001: alu_ctrl = 4'b0011;
                    3'b010: alu_ctrl = 4'b1000;
                    3'b011: alu_ctrl = 4'b1001;
                    3'b100: alu_ctrl = 4'b0100;
                    3'b101: alu_ctrl = bit30 ? 4'b0111 : 4'b0101;
                    3'b110: alu_ctrl = 4'b0001;
                    3'b111: alu_ctrl = 4'b0000;
                endcase
            end

            7'b0000011: begin
                reg_write  = 1'b1;
                alu_src_b  = 1'b1;
                result_src = 2'b01;
            end

            7'b0100011: begin
                alu_src_b = 1'b1;
                mem_write = 1'b1;
            end

            7'b1100011: begin
                branch   = 1'b1;
                alu_ctrl = 4'b0110;
            end

            7'b1101111: begin
                reg_write  = 1'b1;
                jump       = 1'b1;
                result_src = 2'b10;
            end

            7'b1100111: begin
                reg_write  = 1'b1;
                jump       = 1'b1;
                jalr_en    = 1'b1;
                alu_src_b  = 1'b1;
                result_src = 2'b10;
            end

            7'b0110111: begin
                reg_write = 1'b1;
                alu_src_b = 1'b1;
                alu_ctrl  = 4'b1010;
            end

            7'b0010111: begin
                reg_write = 1'b1;
                alu_src_a = 1'b1;
                alu_src_b = 1'b1;
            end
        endcase
    end

    always @* begin
        case (funct3)
            3'b000: take_branch = zero;
            3'b001: take_branch = !zero;
            3'b100: take_branch = alu_lt;
            3'b101: take_branch = !alu_lt;
            3'b110: take_branch = alu_ltu;
            3'b111: take_branch = !alu_ltu;
            default: take_branch = 1'b0;
        endcase
    end

    assign pc_src = (branch && take_branch) || jump;

endmodule