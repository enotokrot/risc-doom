// =============================================================================
//  pll.v — PLL wrapper for Cyclone IV EP4CE6
//
//  Input:  50 MHz (inclk0)
//  Output: c0 = 50 MHz (0 deg)    — CPU clock
//          c1 = 50 MHz (-75 deg)  — SDRAM clock (shifted for hold time)
//          c2 = 25 MHz (0 deg)    — VGA pixel clock
//          locked                 — PLL locked indicator
// =============================================================================

module pll (
    input  wire inclk0,
    output wire c0,
    output wire c1,
    output wire c2,
    output wire locked
);

altpll #(
    .bandwidth_type          ("AUTO"),
    .clk0_divide_by          (1),
    .clk0_duty_cycle         (50),
    .clk0_multiply_by        (1),
    .clk0_phase_shift        ("0"),
    .clk1_divide_by          (1),
    .clk1_duty_cycle         (50),
    .clk1_multiply_by        (1),
    .clk1_phase_shift        ("-3000"),     // -3 ns = ~54 deg at 50 MHz
    .clk2_divide_by          (2),
    .clk2_duty_cycle         (50),
    .clk2_multiply_by        (1),
    .clk2_phase_shift        ("0"),
    .compensate_clock        ("CLK0"),
    .inclk0_input_frequency  (20000),       // 20000 ps = 50 MHz
    .intended_device_family  ("Cyclone IV E"),
    .lpm_hint                ("CBX_MODULE_PREFIX=pll"),
    .lpm_type                ("altpll"),
    .operation_mode          ("NORMAL"),
    .pll_type                ("AUTO"),
    .port_activeclock        ("PORT_UNUSED"),
    .port_areset             ("PORT_UNUSED"),
    .port_clkbad0            ("PORT_UNUSED"),
    .port_clkbad1            ("PORT_UNUSED"),
    .port_clkloss            ("PORT_UNUSED"),
    .port_clkswitch          ("PORT_UNUSED"),
    .port_configupdate       ("PORT_UNUSED"),
    .port_fbin               ("PORT_UNUSED"),
    .port_inclk0             ("PORT_USED"),
    .port_inclk1             ("PORT_UNUSED"),
    .port_locked             ("PORT_USED"),
    .port_pfdena             ("PORT_UNUSED"),
    .port_phasecounterselect ("PORT_UNUSED"),
    .port_phasedone          ("PORT_UNUSED"),
    .port_phasestep          ("PORT_UNUSED"),
    .port_phaseupdown        ("PORT_UNUSED"),
    .port_pllena             ("PORT_UNUSED"),
    .port_scanaclr           ("PORT_UNUSED"),
    .port_scanclk            ("PORT_UNUSED"),
    .port_scanclkena         ("PORT_UNUSED"),
    .port_scandata           ("PORT_UNUSED"),
    .port_scandataout        ("PORT_UNUSED"),
    .port_scandone           ("PORT_UNUSED"),
    .port_scanread           ("PORT_UNUSED"),
    .port_scanwrite          ("PORT_UNUSED"),
    .port_clk0               ("PORT_USED"),
    .port_clk1               ("PORT_USED"),
    .port_clk2               ("PORT_USED"),
    .port_clk3               ("PORT_UNUSED"),
    .port_clk4               ("PORT_UNUSED"),
    .port_clk5               ("PORT_UNUSED"),
    .self_reset_on_loss_lock ("OFF"),
    .width_clock             (5)
) u_altpll (
    .inclk  ({1'b0, inclk0}),
    .clk    ({2'b0, c2, c1, c0}),
    .locked (locked),
    .activeclock (),
    .areset      (1'b0),
    .clkbad      (),
    .clkena      ({6{1'b1}}),
    .clkloss     (),
    .clkswitch   (1'b0),
    .configupdate(1'b0),
    .enable0     (),
    .enable1     (),
    .extclk      (),
    .extclkena   ({4{1'b1}}),
    .fbin        (1'b1),
    .fbmimicbidir(),
    .fbout       (),
    .pfdena      (1'b1),
    .phasecounterselect({4{1'b1}}),
    .phasedone   (),
    .phasestep   (1'b1),
    .phaseupdown (1'b1),
    .pllena      (1'b1),
    .scanaclr    (1'b0),
    .scanclk     (1'b0),
    .scanclkena  (1'b1),
    .scandata    (1'b0),
    .scandataout (),
    .scandone    (),
    .scanread    (1'b0),
    .scanwrite   (1'b0),
    .sclkout0    (),
    .sclkout1    (),
    .vcoithout   ()
);

endmodule
