// A synchronous RAM absorbs bursts from the shared serial/video console.
// A one-byte prefetch register holds data stable through a busy UART frame.
module uart_tx_queue #(
    parameter integer ADDR_BITS = 11
) (
    input  wire       clk,
    input  wire       reset,
    input  wire       write_valid,
    input  wire [7:0] write_data,
    output wire       full,
    input  wire       uart_busy,
    output wire       uart_start,
    output reg  [7:0] uart_data
);
    reg [7:0] memory [0:(1 << ADDR_BITS)-1];
    reg [ADDR_BITS:0] write_pointer, read_pointer;
    reg prefetched;

    wire [ADDR_BITS-1:0] write_address = write_pointer[ADDR_BITS-1:0];
    wire [ADDR_BITS-1:0] read_address = read_pointer[ADDR_BITS-1:0];
    wire push = !reset && write_valid && !full;
    wire fetch = !reset && !prefetched && write_pointer != read_pointer;

    assign full = write_address == read_address &&
                  write_pointer[ADDR_BITS] != read_pointer[ADDR_BITS];
    assign uart_start = !reset && prefetched && !uart_busy;

    always @(posedge clk) begin
        if (push)
            memory[write_address] <= write_data;
        if (fetch)
            uart_data <= memory[read_address];
    end

    always @(posedge clk) begin
        if (reset) begin
            write_pointer <= 0;
            read_pointer <= 0;
            prefetched <= 0;
        end else begin
            if (push)
                write_pointer <= write_pointer + 1'b1;
            if (fetch)
                read_pointer <= read_pointer + 1'b1;
            if (fetch || uart_start)
                prefetched <= fetch;
        end
    end
endmodule
