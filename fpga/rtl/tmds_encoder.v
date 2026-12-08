module tmds_encoder (
    input  wire       pixel_clk,
    input  wire       reset,
    input  wire [7:0] video_data,
    input  wire       video_enable,
    input  wire [1:0] control,
    output reg  [9:0] tmds_data
);

    reg [8:0] qm;
    reg [3:0] ones_data;
    reg [3:0] ones_qm;
    reg signed [5:0] disparity;
    integer i;

    wire signed [5:0] balance =
        $signed({1'b0, ones_qm, 1'b0}) - 6'sd8;

    always @* begin
        ones_data = 4'd0;
        for (i = 0; i < 8; i = i + 1)
            ones_data = ones_data + video_data[i];

        qm[8] = !((ones_data > 4) ||
                  ((ones_data == 4) && (video_data[0] == 0)));
        qm[0] = video_data[0];

        for (i = 1; i < 8; i = i + 1) begin
            if (qm[8])
                qm[i] = qm[i-1] ^ video_data[i];
            else
                qm[i] = ~(qm[i-1] ^ video_data[i]);
        end

        ones_qm = 4'd0;
        for (i = 0; i < 8; i = i + 1)
            ones_qm = ones_qm + qm[i];
    end

    always @(posedge pixel_clk) begin
        if (reset) begin
            disparity <= 6'sd0;
            tmds_data <= 10'b1101010100;
        end else if (!video_enable) begin
            disparity <= 6'sd0;
            case (control)
                2'b00: tmds_data <= 10'b1101010100;
                2'b01: tmds_data <= 10'b0010101011;
                2'b10: tmds_data <= 10'b0101010100;
                2'b11: tmds_data <= 10'b1010101011;
            endcase
        end else if ((disparity == 0) || (ones_qm == 4)) begin
            tmds_data <= {~qm[8], qm[8],
                          qm[8] ? qm[7:0] : ~qm[7:0]};
            disparity <= disparity + (qm[8] ? balance : -balance);
        end else if (((disparity > 0) && (ones_qm > 4)) ||
                     ((disparity < 0) && (ones_qm < 4))) begin
            tmds_data <= {1'b1, qm[8], ~qm[7:0]};
            disparity <= disparity
                       + (qm[8] ? 6'sd2 : 6'sd0)
                       - balance;
        end else begin
            tmds_data <= {1'b0, qm[8], qm[7:0]};
            disparity <= disparity
                       - (qm[8] ? 6'sd0 : 6'sd2)
                       + balance;
        end
    end

endmodule