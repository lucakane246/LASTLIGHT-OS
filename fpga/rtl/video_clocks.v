module video_clocks (
    input  wire clock_27mhz,
    input  wire reset,
    output wire pixel_clk,
    output wire pixel_clk_5x,
    output wire locked
);

    // 27 MHz × (18 + 1) / (1 + 1) = 256.5 MHz.
    // The PLL's internal VCO runs at 256.5 × 4 = 1026 MHz.
    rPLL #(
        .FCLKIN("27"),
        .IDIV_SEL(1),
        .FBDIV_SEL(18),
        .ODIV_SEL(4),
        .DEVICE("GW2AR-18C")
    ) video_pll (
        .CLKIN(clock_27mhz),
        .CLKFB(1'b0),
        .RESET(reset),
        .RESET_P(1'b0),
        .FBDSEL(6'b000000),
        .IDSEL(6'b000000),
        .ODSEL(6'b000000),
        .DUTYDA(4'b0000),
        .PSDA(4'b0000),
        .FDLY(4'b0000),
        .CLKOUT(pixel_clk_5x),
        .CLKOUTP(),
        .CLKOUTD(),
        .CLKOUTD3(),
        .LOCK(locked)
    );

    // 256.5 MHz / 5 = 51.3 MHz pixel clock.
    CLKDIV #(
        .DIV_MODE("5"),
        .GSREN("false")
    ) pixel_clock_divider (
        .HCLKIN(pixel_clk_5x),
        .RESETN(locked),
        .CALIB(1'b0),
        .CLKOUT(pixel_clk)
    );

endmodule