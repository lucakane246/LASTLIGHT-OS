`timescale 1ns/1ps

// Pin-level SPI mode 0. Responses begin after one idle byte; unused sectors
// return address error. No FPGA internals participate in card transactions.
module sdhc_card_model (
    input wire cs, sclk, mosi,
    output wire miso
);
    localparam MBR = 0, BPB = 1, FAT = 2, ROOT = 3, ROOT_TAIL = 4,
               FIRST = 5, LAST = 6, BAD = 7, CYCLIC = 8, PAGE = 9, FAT_TAIL = 10;
    localparam CATALOG_SLOTS = 128;
    reg [7:0] image [0:CATALOG_SLOTS*512-1];
    reg [7:0] request [0:5], response [0:517];
    integer bit_count = 0, request_bytes = 0, command_count = 0;
    integer response_index = 0, response_size = 0;
    integer idle_clocks = 0, polls = 0, reads = 0, read_attempts = 0;
    integer polls_to_ready;
    realtime previous_rise = 0;
    reg [7:0] rx = 0;
    bit idle = 1, app = 0, crc_enabled = 0;
    string scenario;
    integer first_reads = 0;
    integer fat_reads = 0, fat_tail_reads = 0;
    bit block_in_flight = 0;
    realtime block_started, block_elapsed = 0;
    integer full_blocks = 0;

    function automatic bit uses_catalog();
        return scenario == "catalog" || scenario == "filename";
    endfunction

    initial begin
        if (!$value$plusargs("scenario=%s", scenario))
            scenario = "good";
        polls_to_ready = scenario == "never_ready" ? 2401 : scenario == "slow_init" ? 1850 : 3;
        if (scenario == "bundle")
            $readmemh("build/tests/sd_bundle.hex", image, 0, 10*512-1);
        else if (scenario == "field_reference")
            $readmemh("build/tests/sd_field_reference.hex", image, 0, 10*512-1);
        else if (scenario == "history")
            $readmemh("build/tests/sd_history.hex", image, 0, 10*512-1);
        else if (scenario == "many")
            $readmemh("build/tests/sd_many.hex", image, 0, 10*512-1);
        else if (scenario == "files")
            $readmemh("build/tests/sd_files.hex", image, 0, 10*512-1);
        else if (scenario == "fat_boundary")
            $readmemh("build/tests/sd_fat_boundary.hex", image, 0, 11*512-1);
        else if (uses_catalog())
            $readmemh("build/tests/sd_catalog.hex", image);
        else
            $readmemh("build/tests/sd_fixture.hex", image, 0, 10*512-1);
        if (scenario == "nine")
            image[ROOT_TAIL*512 + 5*32] = 0; // End after exactly nine text rows.
        if (scenario == "bad_bpb")
            image[BPB*512 + 13] = 3; // sectors per cluster must be a power of two
        if (scenario == "partition_short")
            image[MBR*512 + 458] = 8'h1c; // Partition is one sector shorter than its BPB.
        if (scenario == "partition_wrap")
            {image[MBR*512 + 457], image[MBR*512 + 456],
             image[MBR*512 + 455], image[MBR*512 + 454]} = 32'hffffff00;
        if (scenario == "partition_fallback") begin
            // Prepend a FAT32 entry whose start is outside the modeled partitions.
            for (int byte_index = 0; byte_index < 16; ++byte_index)
                image[MBR*512 + 462 + byte_index] = image[MBR*512 + 446 + byte_index];
            image[MBR*512 + 454] = 8'hff;
            image[MBR*512 + 455] = 8'h07;
        end
        if (scenario == "bad_fat_index")
            image[BPB*512 + 40] = 8'h81; // Select FAT #1 on a single-FAT volume.
        if (scenario == "fat_outside")
            {image[FAT*512 + 19], image[FAT*512 + 18],
             image[FAT*512 + 17], image[FAT*512 + 16]} = 32'h00010000;
        if (scenario == "active_fat") begin
            image[BPB*512 + 16] = 2; // two FATs, mirroring disabled, use FAT #1
            image[BPB*512 + 40] = 8'h81;
            // Raise the volume and partition sizes by one 520-sector FAT.
            image[BPB*512 + 32] = 8'h25;
            image[BPB*512 + 33] = 8'h04;
            image[MBR*512 + 458] = 8'h25;
            image[MBR*512 + 459] = 8'h04;
        end
    end

    assign miso = cs || response_index < 0 || response_index >= response_size
                  ? 1'b1 : response[response_index][7-bit_count];

    function automatic [6:0] command_crc;
        reg [6:0] crc;
        integer i, b;
        begin
            crc = 0;
            for (i = 0; i < 5; i++)
                for (b = 7; b >= 0; b--)
                    crc = (crc << 1) ^ ((crc[6] ^ request[i][b]) ? 7'h09 : 7'h00);
            command_crc = crc;
        end
    endfunction

    // CCITT long division, independent of the firmware implementation.
    function automatic [15:0] sector_crc(input integer slot);
        reg [16:0] rem;
        integer i, b;
        begin
            rem = 0;
            for (i = 0; i < 512; i++) begin
                rem = rem ^ (17'(image[512*slot+i]) << 8);
                for (b = 0; b < 8; b++) begin
                    rem = rem << 1;
                    if (rem[16])
                        rem = rem ^ 17'h11021;
                end
            end
            sector_crc = rem[15:0];
        end
    endfunction

    task automatic read_block(input [31:0] lba);
        integer slot, i;
        reg [31:0] mapped_lba;
        reg [15:0] crc;
        begin
            // Leave FAT #0 unmapped so selecting it produces an address error.
            mapped_lba = scenario == "active_fat" && lba >= 2600 ? lba - 520 : lba;
            if (scenario == "active_fat" && lba == 2080)
                mapped_lba = 32'hffffffff;
            case (mapped_lba)
                0: slot = scenario == "superfloppy" ? BPB : MBR;
                2048: slot = BPB;
                2080, 32: slot = FAT;
                2081: slot = scenario == "fat_boundary" ? FAT_TAIL : -1;
                2600, 552: slot = ROOT;
                2601, 553: slot = ROOT_TAIL;
                2602, 554: slot = FIRST;
                2607, 559: slot = LAST;
                2603, 555: slot = BAD;
                2604, 556: slot = CYCLIC;
                2605, 557: slot = PAGE;
                2726: slot = scenario == "fat_boundary" ? ROOT_TAIL : -1;
                default: slot = -1;
            endcase
            if (uses_catalog() && mapped_lba >= 2600)
                slot = mapped_lba < 2600 + CATALOG_SLOTS - ROOT ? ROOT + int'(mapped_lba - 2600) : -1;
            if (slot < 0) begin
                response[1] = 8'h20;
            end else begin
                response[1] = 0;
                reads++;
                if (slot == FIRST)
                    first_reads++;
                if (slot == FAT)
                    fat_reads++;
                if (slot == FAT_TAIL)
                    fat_tail_reads++;
                if (slot == BAD && scenario != "many" && scenario != "fat_boundary" &&
                    scenario != "files" && !uses_catalog()) begin
                    response[3] = 8'h08; // SD data error token
                    response_size = 4;
                end else if (scenario == "timeout" && slot == FIRST) begin
                    // Return R1, then withhold the data token.
                    response_size = 2;
                end else begin
                    response[3] = 8'hfe;
                    for (i = 0; i < 512; i++)
                        response[i+4] = image[512*slot+i];
                    crc = sector_crc(slot);
                    if (scenario == "crc_once" && slot == FIRST && first_reads == 1)
                        response[4] ^= 8'h01;
                    if ((scenario == "crc" && slot == FIRST) ||
                        (scenario == "mount_crc" && slot == BPB) ||
                        (scenario == "directory_crc" && slot == ROOT_TAIL))
                        crc ^= 16'h0001;
                    {response[516], response[517]} = crc;
                    response_size = 518;
                    block_started = $realtime;
                    block_in_flight = 1;
                end
            end
        end
    endtask

    task automatic answer;
        reg [31:0] arg;
        reg [5:0] cmd;
        begin
            cmd = request[0][5:0];
            arg = {request[1], request[2], request[3], request[4]};
            command_count++;
            if (request[5] !== {command_crc(), 1'b1})
                $fatal(1, "CMD%0d bad CRC/end bit: %02x", cmd, request[5]);
            response_index = -1; // first response byte starts at next falling edge
            response_size = 2;
            response[0] = 8'hff;
            response[1] = {7'b0, idle};
            response[2] = 8'hff;
            case (cmd)
                0: begin
                    if (idle_clocks < 74 || arg != 0)
                        $fatal(1, "CMD0 before startup clocks or with bad argument");
                    idle = 1;
                    app = 0;
                    polls = 0;
                    response[1] = 1;
                    if (scenario == "absent")
                        response_size = 0;
                end
                8: begin
                    if (!idle || arg != 32'h1aa)
                        $fatal(1, "Incorrect CMD8");
                    response_size = 6;
                    {response[2], response[3], response[4], response[5]} =
                        scenario == "voltage" ? 32'h000001ab : 32'h000001aa;
                end
                59: begin
                    if (!idle || arg != 1)
                        $fatal(1, "Incorrect CMD59");
                    crc_enabled = 1;
                end
                55: begin
                    if (arg != 0)
                        $fatal(1, "Incorrect CMD55");
                    if (scenario == "ready_between_polls" && polls == polls_to_ready - 1) begin
                        idle = 0;
                        response[1] = 0;
                    end
                    app = 1;
                end
                41: begin
                    if (!app || !crc_enabled || arg != 32'h40000000)
                        $fatal(1, "Incorrect ACMD41");
                    app = 0;
                    polls++;
                    idle = polls < polls_to_ready;
                    response[1] = {7'b0, idle};
                end
                58: begin
                    if (idle || arg != 0)
                        $fatal(1, "Incorrect CMD58");
                    response_size = 6;
                    {response[2], response[3], response[4], response[5]} =
                        scenario == "sdsc" ? 32'h80ff8000 :
                        scenario == "ocr_voltage" ? 32'hc0008000 : 32'hc0ff8000;
                end
                17: begin
                    read_attempts++;
                    if (idle || !crc_enabled || polls != polls_to_ready)
                        $fatal(1, "CMD17 before SDHC initialization");
                    if (scenario == "absent")
                        response_size = 0;
                    else if (scenario == "idle_after_reset") begin
                        idle = 1;
                        crc_enabled = 0;
                        polls = 0;
                        response[1] = 1;
                    end else
                        read_block(arg);
                end
                default: $fatal(1, "Unexpected CMD%0d", cmd);
            endcase
        end
    endtask

    always @(posedge sclk) begin : capture_request
        realtime period;
        if (cs) begin
            if (mosi !== 1'b1)
                $fatal(1, "MOSI not high during deselected SPI clocks");
            idle_clocks++;
        end else begin
            rx = {rx[6:0], mosi};
            if (bit_count == 7 && request_bytes < 6 &&
                (request_bytes != 0 || rx[7:6] == 2'b01)) begin
                if (request_bytes == 0) begin
                    period = $realtime - previous_rise;
                    if (rx[5:0] == 17 ? (period < 295 || period > 298) :
                                         (period < 2962 || period > 2964))
                        $fatal(1, "CMD%0d unexpected SPI clock period %0.3f ns", rx[5:0], period);
                end
                request[request_bytes] = rx;
                request_bytes++;
                if (request_bytes == 6)
                    answer();
            end
        end
        previous_rise = $realtime;
    end

    // Only MISO's next-bit index changes on falling edges.
    always @(negedge sclk or posedge cs) begin
        if (cs) begin
            if (block_in_flight) begin
                if (response_index != response_size)
                    $fatal(1, "CMD17 transfer ended at response byte %0d, expected %0d",
                           response_index, response_size);
                block_elapsed += $realtime - block_started;
                full_blocks++;
            end
            block_in_flight = 0;
            bit_count = 0;
            request_bytes = 0;
            response_index = 0;
            response_size = 0;
        end else if (bit_count == 7) begin
            bit_count = 0;
            if (request_bytes == 6)
                response_index++;
        end else begin
            bit_count++;
        end
    end
endmodule
