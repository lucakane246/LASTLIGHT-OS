module uart_rx #(
    parameter CLK_FREQ  = 27000000,
    parameter BAUD_RATE = 115200,
    parameter COALESCE_CRLF = 0
) (
    input  wire       clk,
    input  wire       reset,
    input  wire       rx_pin,
    output reg        strobe,
    output reg  [7:0] data
);

    localparam integer DIV = CLK_FREQ / BAUD_RATE;
    localparam integer CRLF_CYCLES = CLK_FREQ / 500;
    localparam integer COUNT_BITS = COALESCE_CRLF && CRLF_CYCLES > 65535
                                    ? $clog2(CRLF_CYCLES + 1) : 16;
    localparam integer START_BITS = $clog2(DIV / 2 + 2);
    localparam integer QUALIFIED_TO_STOP = 9 * DIV;

    // The sampling counter tracks the CRLF window while the receiver is idle.
    reg [COUNT_BITS-1:0] count;
    reg [START_BITS-1:0] start_count;
    reg [3:0] bitno;
    reg [1:0] sync;
    reg       active;
    reg       wait_for_mark;
    reg       pending_lf;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            sync <= 2'b11;
            count <= 0;
            start_count <= 0;
            bitno <= 4'd0;
            active <= 1'b0;
            wait_for_mark <= 1'b0;
            pending_lf <= 1'b0;
            strobe <= 1'b0;
            data <= 8'd0;
        end else begin
            sync <= {sync[0], rx_pin};
            strobe <= 1'b0;
            if (count != 0)
                count <= count - 1'b1;

            if (wait_for_mark) begin
                // A continuous break must not be interpreted as another start.
                if (sync[1])
                    wait_for_mark <= 1'b0;
            end else if (!active) begin
                if (start_count != 0) begin
                    start_count <= start_count - 1'b1;
                    if (start_count == 1 && !sync[1]) begin
                        // Qualify a start before taking over the CRLF countdown.
                        pending_lf <= COALESCE_CRLF && count > QUALIFIED_TO_STOP;
                        active <= 1'b1;
                        bitno <= 4'd0;
                        count <= DIV - 1;
                    end
                end else if (!sync[1]) begin
                    start_count <= DIV / 2;
                end
            end else if (count == 0) begin
                if (bitno < 8) begin
                    data[bitno[2:0]] <= sync[1];
                    bitno <= bitno + 4'd1;
                    count <= DIV - 1;
                end else begin
                    if (sync[1]) begin
                        strobe <= !pending_lf || data != 8'h0a;
                        if (COALESCE_CRLF && data == 8'h0d)
                            count <= CRLF_CYCLES[COUNT_BITS-1:0];
                    end else begin
                        wait_for_mark <= 1'b1;
                    end
                    active <= 1'b0;
                end
            end
        end
    end

endmodule
