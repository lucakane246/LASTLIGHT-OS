module usb_clock (
    input  wire clock_27mhz,
    input  wire reset,
    output wire clock_60mhz,
    output wire locked
);
    // PFD 27/3 = 9 MHz, VCO 720 MHz, CLKOUTD3 = 180/3 = 60 MHz.
    rPLL #(
        .FCLKIN("27"),
        .IDIV_SEL(2),
        .FBDIV_SEL(19),
        .ODIV_SEL(4),
        .DEVICE("GW2AR-18C")
    ) pll (
        .CLKIN(clock_27mhz), .CLKFB(1'b0), .RESET(reset), .RESET_P(1'b0),
        .FBDSEL(6'b0), .IDSEL(6'b0), .ODSEL(6'b0),
        .DUTYDA(4'b0), .PSDA(4'b0), .FDLY(4'b0),
        .CLKOUT(), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(clock_60mhz), .LOCK(locked)
    );
endmodule
