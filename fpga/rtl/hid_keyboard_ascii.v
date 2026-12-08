module hid_keyboard_ascii #(
    parameter integer CLOCKS_PER_MS = 60000,
    parameter integer REPEAT_DELAY_MS = 400,
    parameter integer REPEAT_INTERVAL_MS = 100
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        report_valid,
    input  wire        is_keyboard,
    input  wire [7:0]  modifiers,
    input  wire [47:0] keys,
    output reg         character_valid,
    output reg  [7:0]  character,
    output wire        repeat_valid,
    output reg  [7:0]  repeat_character
);
    reg [47:0] held_keys, pending_keys, report_keys;
    reg [7:0] key;
    reg [2:0] keys_left;
    reg shift, control, caps_lock;
    wire already_held = key == held_keys[7:0]   || key == held_keys[15:8] ||
                        key == held_keys[23:16] || key == held_keys[31:24] ||
                        key == held_keys[39:32] || key == held_keys[47:40];
    function error_code;
        input [7:0] usage;
        begin
            error_code = usage >= 1 && usage <= 3;
        end
    endfunction
    wire rollover = error_code(keys[7:0])   || error_code(keys[15:8]) ||
                    error_code(keys[23:16]) || error_code(keys[31:24]) ||
                    error_code(keys[39:32]) || error_code(keys[47:40]);

    function [7:0] arrow_byte;
        input [7:0] usage;
        begin
            case (usage)
                8'h4f: arrow_byte = 8'h83; // Right
                8'h50: arrow_byte = 8'h82; // Left
                8'h51: arrow_byte = 8'h81; // Down
                8'h52: arrow_byte = 8'h80; // Up
                default: arrow_byte = 8'd0;
            endcase
        end
    endfunction

    wire [5:0] occupied = {keys[47:40] != 0, keys[39:32] != 0, keys[31:24] != 0,
                           keys[23:16] != 0, keys[15:8] != 0, keys[7:0] != 0};
    reg single_key;
    always @* begin
        case (occupied)
            6'b000001, 6'b000010, 6'b000100,
            6'b001000, 6'b010000, 6'b100000: single_key = 1'b1;
            default: single_key = 1'b0;
        endcase
    end
    wire [7:0] single_usage = keys[47:40] | keys[39:32] | keys[31:24] |
                              keys[23:16] | keys[15:8] | keys[7:0];
    wire [7:0] repeat_candidate = single_key && modifiers == 0 ? arrow_byte(single_usage) : 8'd0;

    localparam integer CLOCK_WIDTH = CLOCKS_PER_MS > 1 ? $clog2(CLOCKS_PER_MS) : 1;
    localparam integer LONGEST_WAIT = REPEAT_DELAY_MS > REPEAT_INTERVAL_MS
                                     ? REPEAT_DELAY_MS : REPEAT_INTERVAL_MS;
    localparam integer DELAY_WIDTH = $clog2(LONGEST_WAIT + 1);
    localparam integer LAST_CLOCK = CLOCKS_PER_MS - 1;
    reg [CLOCK_WIDTH-1:0] clocks;
    reg [DELAY_WIDTH-1:0] milliseconds;
    reg repeat_pulse;

    // Defer a due repeat while a new report is being checked. A release
    // clears it, and an identical refresh lets it through on the idle cycle.
    assign repeat_valid = repeat_pulse && !reset && is_keyboard && !report_valid;

    always @(posedge clk) begin
        repeat_pulse <= 1'b0;
        if (reset || !is_keyboard) begin
            repeat_character <= 8'd0;
            clocks <= 0;
            milliseconds <= 0;
        end else if (report_valid && repeat_candidate != repeat_character) begin
            repeat_character <= repeat_candidate;
            clocks <= 0;
            milliseconds <= REPEAT_DELAY_MS[DELAY_WIDTH-1:0];
        end else if (repeat_character != 0) begin
            if (repeat_pulse && report_valid)
                repeat_pulse <= 1'b1;
            if (clocks == LAST_CLOCK[CLOCK_WIDTH-1:0]) begin
                clocks <= 0;
                if (milliseconds == 1) begin
                    repeat_pulse <= 1'b1;
                    milliseconds <= REPEAT_INTERVAL_MS[DELAY_WIDTH-1:0];
                end else begin
                    milliseconds <= milliseconds - 1'b1;
                end
            end else begin
                clocks <= clocks + 1'b1;
            end
        end
    end

    function [7:0] to_ascii;
        input [7:0] usage;
        input shifted;
        input caps;
        input ctrl;
        begin
            if (ctrl && usage >= 8'h04 && usage <= 8'h1d) begin
                to_ascii = usage - 8'h03;
            end else if (usage >= 8'h04 && usage <= 8'h1d) begin
                to_ascii = ((shifted ^ caps) ? "A" : "a") + (usage - 8'h04);
            end else case (usage)
                8'h1e: to_ascii = shifted ? "!" : "1";
                8'h1f: to_ascii = shifted ? "@" : "2";
                8'h20: to_ascii = shifted ? "#" : "3";
                8'h21: to_ascii = shifted ? "$" : "4";
                8'h22: to_ascii = shifted ? "%" : "5";
                8'h23: to_ascii = shifted ? "^" : "6";
                8'h24: to_ascii = shifted ? "&" : "7";
                8'h25: to_ascii = shifted ? "*" : "8";
                8'h26: to_ascii = shifted ? "(" : "9";
                8'h27: to_ascii = shifted ? ")" : "0";
                8'h28, 8'h58: to_ascii = 8'h0d;
                8'h29: to_ascii = shifted ? 8'h89 : 8'h1b;
                8'h2a: to_ascii = 8'h08;
                8'h2b: to_ascii = 8'h09;
                8'h2c: to_ascii = " ";
                8'h2d: to_ascii = shifted ? "_" : "-";
                8'h2e: to_ascii = shifted ? "+" : "=";
                8'h2f: to_ascii = shifted ? "{" : "[";
                8'h30: to_ascii = shifted ? "}" : "]";
                8'h31: to_ascii = shifted ? "|" : 8'h5c;
                8'h33: to_ascii = shifted ? ":" : ";";
                8'h34: to_ascii = shifted ? 8'h22 : "'";
                8'h35: to_ascii = shifted ? "~" : "`";
                8'h36: to_ascii = shifted ? "<" : ",";
                8'h37: to_ascii = shifted ? ">" : ".";
                8'h38: to_ascii = shifted ? "?" : "/";
                8'h4f, 8'h50, 8'h51, 8'h52: to_ascii = arrow_byte(usage);
                8'h3b: to_ascii = 8'h84; // F2
                8'h4a: to_ascii = 8'h85; // Home
                8'h4d: to_ascii = 8'h86; // End
                8'h4b: to_ascii = 8'h87; // Page Up
                8'h4e: to_ascii = 8'h88; // Page Down
                8'h4c: to_ascii = 8'h7f; // Delete
                8'h57: to_ascii = "+";
                8'h56: to_ascii = "-";
                default: to_ascii = 8'd0;
            endcase
        end
    endfunction

    wire [7:0] translated = to_ascii(key, shift, caps_lock, control);

    always @(posedge clk) begin
        character_valid <= 1'b0;
        if (reset || (report_valid && !is_keyboard)) begin
            held_keys <= 48'd0;
            report_keys <= 48'd0;
            pending_keys <= 48'd0;
            keys_left <= 3'd0;
            shift <= 1'b0;
            control <= 1'b0;
            caps_lock <= 1'b0;
            key <= 8'd0;
            character <= 8'd0;
        end else if (keys_left != 0) begin
            if (!already_held) begin
                if (key == 8'h39)
                    caps_lock <= !caps_lock;
                else if (translated != 0) begin
                    character <= translated;
                    character_valid <= 1'b1;
                end
            end
            key <= pending_keys[15:8];
            pending_keys <= {8'd0, pending_keys[47:8]};
            // Keep the preceding report intact until all slots are compared.
            if (keys_left == 3'd1)
                held_keys <= report_keys;
            keys_left <= keys_left - 3'd1;
        end else if (report_valid && !rollover) begin
            pending_keys <= keys;
            report_keys <= keys;
            key <= keys[7:0];
            shift <= modifiers[1] || modifiers[5];
            control <= modifiers[0] || modifiers[4];
            keys_left <= 3'd6;
        end
    end

endmodule
