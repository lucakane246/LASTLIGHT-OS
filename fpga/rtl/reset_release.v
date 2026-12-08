// Assert immediately even with a stopped clock, release on domain clock edges.
module reset_release (
    input  wire clk,
    input  wire async_reset,
    output wire reset
);
    (* async_reg = "true" *) reg [1:0] stages = 2'b11;
    always @(posedge clk or posedge async_reset) begin
        if (async_reset)
            stages <= 2'b11;
        else
            stages <= {stages[0], 1'b0};
    end
    assign reset = stages[1];
endmodule
