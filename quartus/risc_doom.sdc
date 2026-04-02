# =============================================================================
#  risc_doom.sdc — Timing constraints for EP4CE6E22C8 @ 50 MHz
#  Target: 50 MHz system clock → 20 ns period
#  Note: RV32IM 5-stage pipeline should close timing at 50 MHz on Cyclone IV.
#        Pushing to 100 MHz is possible but requires careful pipeline balancing
#        and may need SDRAM PLL phase adjustment.
# =============================================================================

# Primary 50 MHz clock from oscillator
create_clock -name clk_50 -period 20.000 [get_ports {clk_50}]

# SDRAM clock (same PLL output, phase-shifted ~-3ns for board trace delay)
# Adjust phase in PLL MegaWizard to match your board
create_generated_clock -name sdram_clk \
    -source [get_ports {clk_50}]      \
    -phase 0                           \
    [get_ports {sdram_clk}]

# ---- Input / Output delays (conservative for 50 MHz) --------------------
# Adjust based on actual board measurements

# SDRAM data input (CAS latency 2, tAC = 5.5 ns for -7 speed grade)
set_input_delay  -clock sdram_clk -max  7.0 [get_ports {sdram_dq[*]}]
set_input_delay  -clock sdram_clk -min  2.0 [get_ports {sdram_dq[*]}]

# SDRAM data output (tSS = 1.5 ns before rising SDRAM clock edge)
set_output_delay -clock sdram_clk -max  1.5 [get_ports {sdram_dq[*]}]
set_output_delay -clock sdram_clk -min -1.0 [get_ports {sdram_dq[*]}]

# SDRAM control outputs
set_output_delay -clock sdram_clk -max  1.5 [get_ports {sdram_addr[*] sdram_ba[*]
                                                          sdram_ras_n sdram_cas_n sdram_we_n
                                                          sdram_cs_n sdram_cke sdram_dqm[*]}]
set_output_delay -clock sdram_clk -min -1.0 [get_ports {sdram_addr[*] sdram_ba[*]
                                                          sdram_ras_n sdram_cas_n sdram_we_n
                                                          sdram_cs_n sdram_cke sdram_dqm[*]}]

# UART output (slow, no timing constraint needed)
set_false_path -to [get_ports {uart_tx}]

# VGA outputs (pixel clock domain — will add VGA clock when implemented)
set_false_path -to [get_ports {vga_*}]

# LEDs / GPIO
set_false_path -to   [get_ports {led[*]}]
set_false_path -from [get_ports {rst_btn_n}]
