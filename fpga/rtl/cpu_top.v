module cpu_top #(
    parameter integer UART_TX_QUEUE_ADDR_BITS = 0,
    parameter [31:0] BOARD_ID = 0,
    parameter integer CPU_CLOCK_HZ = 27000000,
    parameter [31:0] VIDEO_MODE = 0,
    parameter integer STARTUP_GRAPHICS = 0
) (
    input  wire        clk,
    input  wire        reset,
    output wire [31:0] alu_result_out,

    input  wire        uart_rx_pin,
    output wire        uart_tx_pin,
    input  wire        key_valid,
    input  wire [7:0]  key_byte,
    output wire        key_ready,
    input  wire        console_blocked,
    input  wire [1:0]  peripheral_status,
    output wire        console_write,
    output wire [7:0]  console_byte,

    output wire        sd_cs,
    output wire        sd_clk,
    output wire        sd_mosi,
    input  wire        sd_miso
);

    wire [31:0] pc_current;
    wire [31:0] pc_next;
    wire [31:0] pc_plus4;
    wire [31:0] pc_target;
    wire [31:0] instr;
    wire [15:0] rom_kib;

    wire [31:0] rd1;
    wire [31:0] rd2;
    wire [31:0] imm_ext;
    wire [31:0] alu_a;
    wire [31:0] alu_b;
    wire [31:0] alu_result;
    wire [31:0] read_data;
    wire [31:0] result;

    wire reg_write;
    wire alu_src_a;
    wire alu_src_b;
    wire mem_write;
    wire pc_src;
    wire jalr_en;
    wire zero;
    wire alu_lt;
    wire alu_ltu;

    wire [1:0] result_src;
    wire [3:0] alu_ctrl;

    wire       uart_tx_valid;
    wire       uart_busy;
    wire       transmit_full;
    wire       video_busy;
    wire       serial_start;
    wire [7:0] uart_tx_byte;
    wire [7:0] serial_data;

    // Block RAM needs a clock edge for instruction fetch and for data reads.
    localparam FETCH = 2'd0, EXECUTE = 2'd1, LOAD = 2'd2;
    reg [1:0] state;
    wire execute = !reset && state == EXECUTE;
    wire load_instruction = result_src == 2'b01;
    wire load_request = execute && load_instruction;
    wire register_commit = !reset && reg_write &&
        ((execute && !load_instruction) || state == LOAD);

    always @(posedge clk) begin
        if (reset)
            state <= FETCH;
        else case (state)
            FETCH: state <= EXECUTE;
            EXECUTE: state <= load_instruction ? LOAD : FETCH;
            default: state <= FETCH;
        endcase
    end

    assign pc_plus4 = pc_current + 32'd4;

    assign pc_target =
        jalr_en
            ? (alu_result & ~32'd1)
            : (pc_current + imm_ext);

    assign pc_next = (execute && !load_instruction) || state == LOAD
        ? (execute && pc_src ? pc_target : pc_plus4)
        : pc_current;

    assign alu_a = alu_src_a ? pc_current : rd1;
    assign alu_b = alu_src_b ? imm_ext : rd2;

    assign alu_lt  = ($signed(rd1) < $signed(alu_b));
    assign alu_ltu = (rd1 < alu_b);

    assign alu_result_out = alu_result;

    assign result =
        (result_src == 2'b00) ? alu_result :
        (result_src == 2'b01) ? read_data  :
                               pc_plus4;

    pc u_pc (
        .clk(clk),
        .reset(reset),
        .pc_next(pc_next),
        .pc_current(pc_current)
    );

    imem u_imem (
        .clk(clk),
        .enable(state == FETCH),
        .addr(pc_current),
        .instr(instr), .capacity_kib(rom_kib)
    );

    control u_ctrl (
        .instr(instr),
        .zero(zero),
        .alu_lt(alu_lt),
        .alu_ltu(alu_ltu),
        .reg_write(reg_write),
        .alu_src_a(alu_src_a),
        .alu_src_b(alu_src_b),
        .mem_write(mem_write),
        .result_src(result_src),
        .pc_src(pc_src),
        .jalr_en(jalr_en),
        .alu_ctrl(alu_ctrl),
        .imm_ext(imm_ext)
    );

    regfile u_regfile (
        .clk(clk),
        .we(register_commit),
        .rs1(instr[19:15]),
        .rs2(instr[24:20]),
        .rd(instr[11:7]),
        .wd(result),
        .rd1(rd1),
        .rd2(rd2)
    );

    alu u_alu (
        .a(alu_a),
        .b(alu_b),
        .alu_ctrl(alu_ctrl),
        .result(alu_result),
        .zero(zero)
    );

    wire       rx_strobe;
    wire [7:0] rx_byte;

    assign console_byte = uart_tx_byte;
    // Binary image commands go through the HDMI FIFO and the simulator
    // console. Keep them off UART so a serial terminal still shows text.
    reg [14:0] image_bytes_remaining;
    wire image_start = (uart_tx_byte == 8'h12 || uart_tx_byte == 8'h13) && image_bytes_remaining == 0;
    wire serial_valid = uart_tx_valid && !image_start && image_bytes_remaining == 0;
    always @(posedge clk) begin
        if (reset)
            image_bytes_remaining <= 15'd0;
        else if (uart_tx_valid) begin
            if (image_start)
                image_bytes_remaining <= 15'd18432;
            else if (image_bytes_remaining != 0)
                image_bytes_remaining <= image_bytes_remaining - 15'd1;
        end
    end

    uart_rx #(.CLK_FREQ(CPU_CLOCK_HZ), .COALESCE_CRLF(1)) u_rx (
        .clk(clk),
        .reset(reset),
        .rx_pin(uart_rx_pin),
        .strobe(rx_strobe),
        .data(rx_byte)
    );

    dmem #(.BOARD_ID(BOARD_ID), .CPU_CLOCK_HZ(CPU_CLOCK_HZ),
           .STARTUP_GRAPHICS(STARTUP_GRAPHICS)) u_dmem (
        .rom_kib(rom_kib), .video_mode(VIDEO_MODE), .peripheral_status(peripheral_status),
        .clk(clk),
        .reset(reset),
        .mem_write(execute && mem_write),
        .load_request(load_request),
        .key_valid(key_valid),
        .key_byte(key_byte),
        .key_ready(key_ready),
        .funct3(instr[14:12]),
        .addr(alu_result),
        .write_data(rd2),
        .uart_busy(transmit_full),
        .video_busy(video_busy),
        .rx_strobe(rx_strobe),
        .rx_byte(rx_byte),
        .read_data(read_data),
        .uart_tx_valid(uart_tx_valid),
        .uart_tx_byte(uart_tx_byte),
        .console_write(console_write),
        .sd_cs(sd_cs),
        .sd_clk(sd_clk),
        .sd_mosi(sd_mosi),
        .sd_miso(sd_miso)
    );

    generate
        if (UART_TX_QUEUE_ADDR_BITS > 0) begin : buffered_tx
            assign video_busy = console_blocked;
            uart_tx_queue #(.ADDR_BITS(UART_TX_QUEUE_ADDR_BITS)) queue (
                .clk(clk), .reset(reset),
                .write_valid(serial_valid), .write_data(uart_tx_byte),
                .full(transmit_full), .uart_busy(uart_busy),
                .uart_start(serial_start), .uart_data(serial_data)
            );
        end else begin : direct_tx
            assign video_busy = 1'b0;
            assign transmit_full = uart_busy;
            assign serial_start = serial_valid;
            assign serial_data = uart_tx_byte;
        end
    endgenerate

    uart_tx #(.CLK_FREQ(CPU_CLOCK_HZ)) u_uart (
        .clk(clk),
        .reset(reset),
        .tx_start(serial_start),
        .tx_data(serial_data),
        .tx_pin(uart_tx_pin),
        .busy(uart_busy)
    );

endmodule
