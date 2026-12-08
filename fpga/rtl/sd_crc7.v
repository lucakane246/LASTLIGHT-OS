module sd_crc7 (
    input  wire [39:0] command_header,
    output wire [7:0]  crc_byte
);

    reg [6:0] crc;
    reg       feedback;
    integer   bit_number;

    always @* begin
        crc = 7'd0;
        feedback = 1'b0;

        // Process the command byte and four argument bytes,
        // most significant bit first.
        for (bit_number = 39;
             bit_number >= 0;
             bit_number = bit_number - 1) begin

            feedback = command_header[bit_number] ^ crc[6];
            crc = {crc[5:0], 1'b0};

            if (feedback)
                crc = crc ^ 7'h09;
        end
    end

    assign crc_byte = {crc, 1'b1};

endmodule