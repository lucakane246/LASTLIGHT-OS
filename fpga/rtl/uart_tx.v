module uart_tx #(
    parameter CLK_FREQ  = 27000000,
    parameter BAUD_RATE = 115200
) (
    input  wire       clk,
    input  wire       reset,
    input  wire       tx_start,
    input  wire [7:0] tx_data,
    output reg        tx_pin,
    output wire       busy
);

    localparam integer CLKS_PER_BIT = CLK_FREQ / BAUD_RATE;

    reg [15:0] clock_count;
    reg [3:0]  bit_index;
    reg [9:0]  shift_register;
    reg        active;

    assign busy = active;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            active         <= 1'b0;
            tx_pin         <= 1'b1;
            clock_count    <= 16'd0;
            bit_index      <= 4'd0;
            shift_register <= 10'h3FF;
        end else if (!active) begin
            tx_pin <= 1'b1;

            if (tx_start) begin
                active         <= 1'b1;
                shift_register <= {1'b1, tx_data, 1'b0};
                clock_count    <= 16'd0;
                bit_index      <= 4'd0;
            end
        end else begin
            tx_pin <= shift_register[0];

            if (clock_count < CLKS_PER_BIT - 1) begin
                clock_count <= clock_count + 16'd1;
            end else begin
                clock_count    <= 16'd0;
                shift_register <= {1'b1, shift_register[9:1]};

                if (bit_index == 4'd9)
                    active <= 1'b0;
                else
                    bit_index <= bit_index + 4'd1;
            end
        end
    end

endmodule