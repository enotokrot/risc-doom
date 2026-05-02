`timescale 1ns/1ps
// =============================================================================
//  spi_master.v — Minimal SPI master for SD card (Mode 0, MSB-first)
//
//  Register interface (directly wired from top.v MMIO):
//    - wr_en:     CPU writes SPI_DATA → loads TX byte, starts 8-bit transfer
//    - rd_data:   last received byte (valid after busy deasserts)
//    - busy:      1 while transfer in progress
//    - clkdiv:    SPI clock = clk / (2 * (clkdiv + 1))
//    - cs_n_reg:  software-controlled chip select (active low)
//
//  SPI Mode 0: CPOL=0 CPHA=0 — SCLK idles low, data sampled on rising edge.
// =============================================================================

module spi_master (
    input  wire        clk,
    input  wire        rst_n,

    // CPU register interface
    input  wire [7:0]  wr_data,
    input  wire        wr_en,        // write to SPI_DATA — starts transfer
    input  wire        div_wr_en,    // write to SPI_CLKDIV
    input  wire        cs_wr_en,     // write to SPI_CS
    output wire [7:0]  rd_data,      // last received byte
    output wire        busy,
    output wire [7:0]  clkdiv,
    output wire        cs_n_reg,

    // SPI pins
    output wire        spi_sclk,
    output wire        spi_mosi,
    input  wire        spi_miso,
    output wire        spi_cs_n
);

    // ---- Registers ----------------------------------------------------------
    reg [7:0]  clkdiv_reg;
    reg        cs_reg;        // 1 = deasserted (default), 0 = asserted
    reg [7:0]  shift_reg;
    reg [7:0]  rx_reg;        // captured at end of transfer
    reg [2:0]  bit_cnt;
    reg        active;        // 1 = transfer in progress
    reg [7:0]  div_cnt;       // clock divider counter
    reg        sclk_reg;      // internal SCLK state

    // ---- MISO double-sync (metastability protection) ------------------------
    reg miso_s1, miso_s2;
    always @(posedge clk) begin
        miso_s1 <= spi_miso;
        miso_s2 <= miso_s1;
    end

    // ---- Clock divider register ---------------------------------------------
    always @(posedge clk or negedge rst_n)
        if (!rst_n)          clkdiv_reg <= 8'd62;   // ~397 kHz default (SD init)
        else if (div_wr_en)  clkdiv_reg <= wr_data;

    // ---- CS register --------------------------------------------------------
    always @(posedge clk or negedge rst_n)
        if (!rst_n)         cs_reg <= 1'b1;          // deasserted
        else if (cs_wr_en)  cs_reg <= wr_data[0];

    // ---- SPI transfer FSM ---------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            active    <= 1'b0;
            sclk_reg  <= 1'b0;
            shift_reg <= 8'hFF;
            rx_reg    <= 8'h00;
            bit_cnt   <= 3'd0;
            div_cnt   <= 8'd0;
        end else if (!active) begin
            // IDLE
            sclk_reg <= 1'b0;
            div_cnt  <= 8'd0;
            if (wr_en) begin
                shift_reg <= wr_data;
                bit_cnt   <= 3'd7;
                active    <= 1'b1;
            end
        end else begin
            // SHIFTING — generate SCLK edges via divider
            if (div_cnt == clkdiv_reg) begin
                div_cnt <= 8'd0;
                if (!sclk_reg) begin
                    // Rising edge: sample MISO into shift register
                    sclk_reg  <= 1'b1;
                    shift_reg <= {shift_reg[6:0], miso_s2};
                end else begin
                    // Falling edge: decrement bit counter or finish
                    sclk_reg <= 1'b0;
                    if (bit_cnt == 3'd0) begin
                        // Transfer complete — shift_reg already has RX data
                        active <= 1'b0;
                        rx_reg <= shift_reg;
                    end else begin
                        bit_cnt <= bit_cnt - 3'd1;
                    end
                end
            end else begin
                div_cnt <= div_cnt + 8'd1;
            end
        end
    end

    // ---- Output assignments -------------------------------------------------
    assign busy     = active;
    assign rd_data  = rx_reg;
    assign clkdiv   = clkdiv_reg;
    assign cs_n_reg = cs_reg;
    assign spi_sclk = sclk_reg;
    assign spi_mosi = shift_reg[7];
    assign spi_cs_n = cs_reg;

endmodule
