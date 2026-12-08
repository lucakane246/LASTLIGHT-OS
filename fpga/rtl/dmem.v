module dmem #(
    parameter [31:0] BOARD_ID = 0,
    parameter [31:0] CPU_CLOCK_HZ = 27000000,
    parameter integer STARTUP_GRAPHICS = 0
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        mem_write,
    input  wire        load_request,
    input  wire [2:0]  funct3,
    input  wire [31:0] addr,
    input  wire [31:0] write_data,

    input  wire        uart_busy,
    input  wire        video_busy,
    input  wire        rx_strobe,
    input  wire [7:0]  rx_byte,
    input  wire        key_valid,
    input  wire [7:0]  key_byte,
    output wire        key_ready,
    input  wire [15:0] rom_kib,
    input  wire [31:0] video_mode,
    input  wire [1:0]  peripheral_status,

    output reg  [31:0] read_data,
    output wire        uart_tx_valid,
    output wire [7:0]  uart_tx_byte,
    output wire        console_write,

    output wire        sd_cs,
    output wire        sd_clk,
    output wire        sd_mosi,
    input  wire        sd_miso
);
    // 16 KiB at 0x00010000. Four byte lanes infer block RAM write enables.
    localparam BANK_WORDS = 2048;
    localparam [15:0] RAM_KIB = 2 * BANK_WORDS * 4 / 1024;
    reg [31:0] ram [0:BANK_WORDS-1];
    reg [31:0] ram_upper [0:BANK_WORDS-1];
    wire [31:0] cycle_count;
    generate
        if (STARTUP_GRAPHICS != 0) begin : startup_timer
            reg [31:0] cycles;
            always @(posedge clk)
                if (reset)
                    cycles <= 0;
                else
                    cycles <= cycles + 1'b1;
            assign cycle_count = cycles;
        end else begin : timer_disabled
            assign cycle_count = 0;
        end
    endgenerate
    initial begin
        $readmemh("build/program_data.hex", ram);
        $readmemh("build/program_data_upper.hex", ram_upper);
    end
    (* keep *) reg [31:0] ram_word, ram_upper_word;
    reg reading_ram_upper;
    reg [31:0] io_word;
    reg reading_ram;
    reg [1:0] read_offset;
    reg [2:0] load_kind;

    // A short burst can arrive while firmware is redrawing or polling SD.
    reg [7:0] rx_fifo [0:15];
    reg [7:0] rx_dropped;
    reg [4:0] rx_write_pointer, rx_read_pointer;
    wire [3:0] rx_write_address = rx_write_pointer[3:0];
    wire [3:0] rx_read_address = rx_read_pointer[3:0];
    wire rx_empty = rx_write_pointer == rx_read_pointer;
    wire rx_full = rx_write_address == rx_read_address && !rx_empty;

    wire is_tx        = addr == 32'h10000000;
    wire is_status    = addr == 32'h10000004;
    wire is_rx_status = addr == 32'h10000008;
    wire is_rx_data   = addr == 32'h1000000C;
    wire is_key_status = addr == 32'h10000010;
    wire is_key_data   = addr == 32'h10000014;
    wire is_rx_dropped = addr == 32'h10000018;
    wire is_ram        = addr[31:14] == (32'h00010000 >> 14);
    wire is_soc        = addr[31:5] == (32'h10000200 >> 5);
    reg [31:0] soc_word;
    always @* begin
        case (addr[4:2])
            0: soc_word = 32'h4c4c0001; // LASTLIGHT hardware descriptor v1
            1: soc_word = BOARD_ID;
            2: soc_word = CPU_CLOCK_HZ;
            3: soc_word = {rom_kib, RAM_KIB};
            4: soc_word = video_mode;
            5: soc_word = {29'd0, STARTUP_GRAPHICS != 0, peripheral_status};
            6: soc_word = cycle_count;
            default: soc_word = 0;
        endcase
    end

    wire is_sd         = addr[31:5] == (32'h10000100 >> 5);
    wire rx_pop = load_request && is_rx_data && !rx_empty;
    wire rx_push = rx_strobe && (!rx_full || rx_pop);

    wire [10:0] word_index = addr[12:2];
    wire [1:0] byte_offset = addr[1:0];
    wire [3:0] byte_mask = funct3 == 3'b000 ? (4'b0001 << byte_offset)
                         : funct3 == 3'b001 ? (byte_offset[1] ? 4'b1100 : 4'b0011)
                         : funct3 == 3'b010 ? 4'b1111 : 4'b0000;
    wire [31:0] store_word = funct3 == 3'b000 ? {4{write_data[7:0]}}
                           : funct3 == 3'b001 ? {2{write_data[15:0]}}
                           : write_data;

    assign uart_tx_valid = mem_write && is_tx && !uart_busy;
    assign console_write = uart_tx_valid;
    assign uart_tx_byte  = write_data[7:0];
    assign key_ready = load_request && is_key_data && key_valid;

    wire [31:0] sd_read_data;
    sd_spi_peripheral sd_controller (
        .clk(clk),
        .reset(reset),
        .write_enable(mem_write && is_sd),
        .register_address(addr[4:0]),
        .write_data(write_data[7:0]),
        .read_data(sd_read_data),
        .sd_cs(sd_cs),
        .sd_clk(sd_clk),
        .sd_mosi(sd_mosi),
        .sd_miso(sd_miso)
    );

    always @(posedge clk) begin
        if (reset) begin
            rx_write_pointer <= 0;
            rx_read_pointer <= 0;
            rx_dropped <= 0;
        end else begin
            if (rx_push)
                rx_write_pointer <= rx_write_pointer + 1'b1;
            if (rx_pop)
                rx_read_pointer <= rx_read_pointer + 1'b1;
            if (rx_strobe && !rx_push && rx_dropped != 8'hff)
                rx_dropped <= rx_dropped + 1'b1;
        end
    end

    always @(posedge clk)
        if (!reset && rx_push)
            rx_fifo[rx_write_address] <= rx_byte;

    always @(posedge clk) begin
        if (load_request) begin
            reading_ram <= is_ram;
            reading_ram_upper <= addr[13];
            read_offset <= is_ram ? byte_offset : 2'd0;
            load_kind <= funct3;
            case (1'b1)
                is_soc:        io_word <= soc_word;
                is_sd:         io_word <= sd_read_data;
                is_status:     io_word <= {31'd0, uart_busy || video_busy};
                is_rx_status:  io_word <= {31'd0, !rx_empty};
                is_rx_data:    io_word <= {24'd0, rx_empty ? 8'd0 : rx_fifo[rx_read_address]};
                is_rx_dropped: io_word <= {24'd0, rx_dropped};
                is_key_status: io_word <= {31'd0, key_valid};
                is_key_data:   io_word <= {24'd0, key_valid ? key_byte : 8'd0};
                default:       io_word <= 32'd0;
            endcase
        end
    end

    always @(posedge clk)
        if (load_request && is_ram) begin
            if (addr[13])
                ram_upper_word <= ram_upper[word_index];
            else
                ram_word <= ram[word_index];
        end

    genvar lane;
    generate
        for (lane = 0; lane < 4; lane = lane + 1) begin : byte_lane
            always @(posedge clk)
                if (mem_write && is_ram && byte_mask[lane]) begin
                    if (addr[13])
                        ram_upper[word_index][lane*8 +: 8] <= store_word[lane*8 +: 8];
                    else
                        ram[word_index][lane*8 +: 8] <= store_word[lane*8 +: 8];
                end
        end
    endgenerate

    wire [31:0] word_value = reading_ram ? (reading_ram_upper ? ram_upper_word : ram_word) : io_word;
    wire [31:0] shifted = word_value >> {read_offset, 3'b000};
    always @* begin
        case (load_kind)
            3'b000: read_data = {{24{shifted[7]}}, shifted[7:0]};
            3'b001: read_data = {{16{shifted[15]}}, shifted[15:0]};
            3'b100: read_data = {24'd0, shifted[7:0]};
            3'b101: read_data = {16'd0, shifted[15:0]};
            default: read_data = shifted;
        endcase
    end
endmodule
