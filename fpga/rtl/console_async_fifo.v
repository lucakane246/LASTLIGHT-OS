module console_async_fifo (
    input  wire       write_clk,
    input  wire       read_clk,
    input  wire       reset,

    input  wire [7:0] write_data,
    input  wire       write_valid,
    output wire       write_ready,
    output wire       write_empty,

    output wire [7:0] read_data,
    output wire       read_valid,
    input  wire       read_ready
);

    // 32 characters, with one extra pointer bit for wrap detection.
    reg [7:0] memory [0:31];

    reg [5:0] write_binary, write_gray;
    reg [5:0] read_binary, read_gray;

    (* async_reg = "true" *) reg [5:0] read_gray_sync1, read_gray_sync2;
    (* async_reg = "true" *) reg [5:0] write_gray_sync1, write_gray_sync2;

    reg full;
    reg empty;

    wire write_reset, read_reset;
    reset_release write_domain_reset (
        .clk(write_clk), .async_reset(reset), .reset(write_reset)
    );
    reset_release read_domain_reset (
        .clk(read_clk), .async_reset(reset), .reset(read_reset)
    );

    wire do_write = write_valid && write_ready;
    wire do_read  = read_ready && read_valid;

    wire [5:0] next_write_binary = write_binary + do_write;
    wire [5:0] next_read_binary  = read_binary + do_read;

    wire [5:0] next_write_gray =
        (next_write_binary >> 1) ^ next_write_binary;

    wire [5:0] next_read_gray =
        (next_read_binary >> 1) ^ next_read_binary;

    wire next_full =
        next_write_gray ==
        {~read_gray_sync2[5:4], read_gray_sync2[3:0]};

    wire next_empty =
        next_read_gray == write_gray_sync2;

    assign write_ready = !full && !write_reset;
    assign write_empty = !write_reset && (write_gray == read_gray_sync2);
    assign read_valid  = !empty && !read_reset;
    assign read_data   = memory[read_binary[4:0]];

    always @(posedge write_clk)
        if (do_write)
            memory[write_binary[4:0]] <= write_data;

    always @(posedge write_clk or posedge write_reset) begin
        if (write_reset) begin
            write_binary    <= 6'd0;
            write_gray      <= 6'd0;
            read_gray_sync1 <= 6'd0;
            read_gray_sync2 <= 6'd0;
            full            <= 1'b0;
        end else begin
            read_gray_sync1 <= read_gray;
            read_gray_sync2 <= read_gray_sync1;

            write_binary <= next_write_binary;
            write_gray   <= next_write_gray;
            full         <= next_full;
        end
    end

    always @(posedge read_clk or posedge read_reset) begin
        if (read_reset) begin
            read_binary     <= 6'd0;
            read_gray       <= 6'd0;
            write_gray_sync1 <= 6'd0;
            write_gray_sync2 <= 6'd0;
            empty           <= 1'b1;
        end else begin
            write_gray_sync1 <= write_gray;
            write_gray_sync2 <= write_gray_sync1;

            read_binary <= next_read_binary;
            read_gray   <= next_read_gray;
            empty       <= next_empty;
        end
    end

endmodule
