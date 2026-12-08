module sd_spi_peripheral (
    input  wire        clk,
    input  wire        reset,

    input  wire        write_enable,
    input  wire [4:0]  register_address,
    input  wire [7:0]  write_data,
    output reg  [31:0] read_data,

    output reg         sd_cs,
    output wire        sd_clk,
    output wire        sd_mosi,
    input  wire        sd_miso
);

    reg [7:0] clock_divider;
    reg [7:0] transmit_byte;
    reg       start_transfer;
    reg       pending;
    reg       result_valid;

    wire [7:0] received_byte;
    wire       spi_busy;
    wire       spi_done;

    spi_byte_master byte_engine (
        .clk(clk),
        .reset(reset),
        .start(start_transfer),
        .transmit_data(transmit_byte),
        .clock_divider(clock_divider),
        .receive_data(received_byte),
        .busy(spi_busy),
        .done(spi_done),
        .spi_clk(sd_clk),
        .spi_mosi(sd_mosi),
        .spi_miso(sd_miso)
    );

    always @(posedge clk) begin
        if (reset) begin
            sd_cs          <= 1'b1;
            clock_divider  <= 8'd40;
            transmit_byte  <= 8'hFF;
            start_transfer <= 1'b0;
            pending        <= 1'b0;
            result_valid   <= 1'b0;
        end else begin
            start_transfer <= 1'b0;

            if (spi_done) begin
                pending      <= 1'b0;
                result_valid <= 1'b1;
            end

            if (write_enable) begin
                case (register_address)
                    5'h00: begin
                        if (!pending && !spi_busy) begin
                            transmit_byte  <= write_data;
                            start_transfer <= 1'b1;
                            pending        <= 1'b1;
                            result_valid   <= 1'b0;
                        end
                    end

                    5'h0C: clock_divider <= write_data;
                    5'h10: sd_cs <= write_data[0];

                    default: ;
                endcase
            end
        end
    end

    always @* begin
        case (register_address)
            5'h00: read_data = {24'd0, received_byte};
            5'h04: read_data = {
                30'd0,
                result_valid,
                (pending || spi_busy)
            };
            5'h08: read_data = {24'd0, received_byte};
            5'h0C: read_data = {24'd0, clock_divider};
            5'h10: read_data = {31'd0, sd_cs};
            default: read_data = 32'd0;
        endcase
    end

endmodule