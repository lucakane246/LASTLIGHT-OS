module spi_byte_master (
    input  wire       clk,
    input  wire       reset,
    input  wire       start,
    input  wire [7:0] transmit_data,
    input  wire [7:0] clock_divider,

    output reg  [7:0] receive_data,
    output reg        busy,
    output reg        done,

    output reg        spi_clk,
    output reg        spi_mosi,
    input  wire       spi_miso
);

    reg [7:0] divider_latched;
    reg [7:0] tick_count;
    reg [7:0] transmit_shift;
    reg [7:0] receive_shift;
    reg [2:0] bit_index;

    wire [7:0] divider_value =
        (clock_divider == 8'd0) ? 8'd1 : clock_divider;

    always @(posedge clk) begin
        if (reset) begin
            receive_data    <= 8'd0;
            busy            <= 1'b0;
            done            <= 1'b0;
            spi_clk         <= 1'b0;
            spi_mosi        <= 1'b1;
            divider_latched <= 8'd40;
            tick_count      <= 8'd0;
            transmit_shift  <= 8'd0;
            receive_shift   <= 8'd0;
            bit_index       <= 3'd0;
        end else begin
            done <= 1'b0;

            if (!busy) begin
                spi_clk <= 1'b0;

                if (start) begin
                    busy            <= 1'b1;
                    divider_latched <= divider_value;
                    tick_count      <= divider_value - 8'd1;
                    transmit_shift  <= transmit_data;
                    receive_shift   <= 8'd0;
                    bit_index       <= 3'd7;
                    spi_mosi        <= transmit_data[7];
                end
            end else if (tick_count != 0) begin
                tick_count <= tick_count - 8'd1;
            end else begin
                tick_count <= divider_latched - 8'd1;

                if (!spi_clk) begin
                    // Rising SPI edge: sample the card's data.
                    spi_clk       <= 1'b1;
                    receive_shift <= {receive_shift[6:0], spi_miso};
                end else begin
                    // Falling SPI edge: prepare the next output bit.
                    spi_clk <= 1'b0;

                    if (bit_index == 0) begin
                        receive_data <= receive_shift;
                        spi_mosi     <= 1'b1;
                        busy         <= 1'b0;
                        done         <= 1'b1;
                    end else begin
                        bit_index      <= bit_index - 3'd1;
                        transmit_shift <= {transmit_shift[6:0], 1'b1};
                        spi_mosi       <= transmit_shift[6];
                    end
                end
            end
        end
    end

endmodule