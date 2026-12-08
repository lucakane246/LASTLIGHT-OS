// Single directly attached boot-layout keyboard. The PCB provides host pull-downs.
module usb_keyboard #(
    parameter integer REPEAT_DELAY_MS = 400
) (
    input  wire       usb_clk,
    input  wire       cpu_clk,
    input  wire       reset,
    inout  wire       usb_dp,
    inout  wire       usb_dm,
    output wire       keyboard_present,
    output wire       key_valid,
    output wire [7:0] key_byte,
    input  wire       key_ready
);
    wire usb_reset;
    reset_release usb_domain_reset (
        .clk(usb_clk), .async_reset(reset), .reset(usb_reset)
    );

    wire dp_out, dm_out, drive_bus;
    reg [2:0] bus_meta, bus_sync;
    reg [8:0] idle_low_clocks;
    reg disconnected;
    wire host_reset = usb_reset || disconnected;
    wire host_driving = drive_bus && !host_reset;
    assign usb_dp = host_driving ? dp_out : 1'bz;
    assign usb_dm = host_driving ? dm_out : 1'bz;

    // On a directly attached port, a sustained SE0 with the host released
    // indicates removal. 512 samples at 60 MHz outlast an end-of-packet.
    always @(posedge usb_clk) begin
        if (usb_reset) begin
            bus_meta <= 0;
            bus_sync <= 0;
            idle_low_clocks <= 0;
            disconnected <= 1'b1;
        end else begin
            bus_meta <= {host_driving, usb_dp, usb_dm};
            bus_sync <= bus_meta;
            if (host_driving || bus_sync[2]) begin
                idle_low_clocks <= 0;
            end else if (|bus_sync[1:0]) begin
                idle_low_clocks <= 0;
                disconnected <= 1'b0;
            end else if (!disconnected) begin
                if (&idle_low_clocks)
                    disconnected <= 1'b1;
                else
                    idle_low_clocks <= idle_low_clocks + 1'b1;
            end
        end
    end

    wire [1:0] device_type;
    assign keyboard_present = !host_reset && device_type == 2'd1;
    wire report_valid;
    wire [7:0] modifiers;
    wire [47:0] keys;
    wire [9:0] rom_addr;
    wire [3:0] rom_data;
    wire rom_enable;
    usb_hid_host #(.FULL_SPEED(1), .MOUSE_SUPPORT(0), .GAME_SUPPORT(0)) host (
        .clk(usb_clk), .reset(host_reset), .cs(1'b1),
        .usb_dm_i(usb_dm), .usb_dp_i(usb_dp), .usb_dm_o(dm_out), .usb_dp_o(dp_out),
        .usb_oe(drive_bus), .typ(device_type), .full_report(report_valid),
        .key_modifiers(modifiers),
        .key_0(keys[7:0]), .key_1(keys[15:8]), .key_2(keys[23:16]),
        .key_3(keys[31:24]), .key_4(keys[39:32]), .key_5(keys[47:40]),
        .rom_addr(rom_addr), .rom_dout(rom_data), .rom_en(rom_enable)
    );

    // Load the vendored microcode from the project root.
    reg [3:0] rom [0:1023];
    reg [3:0] rom_word;
    initial $readmemh("third_party/usb_hid_host/rom/usb_hid_host_rom.mem", rom);
    always @(posedge usb_clk)
        if (rom_enable)
            rom_word <= rom[rom_addr];
    assign rom_data = rom_word;

    wire ascii_valid, repeat_valid, fifo_empty;
    wire [7:0] ascii_byte, repeat_byte;
    hid_keyboard_ascii #(.REPEAT_DELAY_MS(REPEAT_DELAY_MS)) decoder (
        .clk(usb_clk), .reset(host_reset), .report_valid(report_valid),
        // The host's registered type drops on connection error.
        .is_keyboard(device_type == 2'd1), .modifiers(modifiers), .keys(keys),
        .character_valid(ascii_valid), .character(ascii_byte),
        .repeat_valid(repeat_valid), .repeat_character(repeat_byte)
    );

    // Real keypresses take priority. Repeats only enter an empty queue,
    // so a slow redraw or SD read cannot build up delayed navigation.
    console_async_fifo keyboard_fifo (
        .write_clk(usb_clk), .read_clk(cpu_clk), .reset(reset),
        .write_data(ascii_valid ? ascii_byte : repeat_byte),
        .write_valid(ascii_valid || (repeat_valid && fifo_empty)),
        .write_ready(), .write_empty(fifo_empty),
        .read_data(key_byte), .read_valid(key_valid), .read_ready(key_ready)
    );
endmodule
