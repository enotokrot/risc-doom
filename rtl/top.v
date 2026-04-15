// =============================================================================
//  top.v — RV32IM SoC top-level for Cyclone IV EP4CE6E22C8
//
//  Instantiates:
//    • PLL            50 MHz → 100 MHz CPU / 100 MHz SDRAM / 25 MHz pixel
//    • rv32im_cpu     5-stage RV32IM pipeline
//    • bram_dp (×2)   16 KB instruction ROM + 64 KB data BRAM
//    • uart_tx        115200 baud debug/printf output
//    • sdram_ctrl     (stub — next milestone)
//    • vga_ctrl       (stub — next milestone)
//
//  Memory map (defined in defines.vh):
//    0x0000_0000–0x0000_3FFF   16 KB BRAM boot ROM (instructions)
//    0x0001_0000–0x0001_FFFF   64 KB BRAM data RAM (stack + globals)
//    0x2000_0000–0x207F_FFFF    8 MB SDRAM (Doom heap)
//    0x4000_0000               UART TX / STATUS
//    0x4000_0010               GPIO (LEDs)
//    0x4000_0020               Timer (mtime low)
//    0x5000_0000+              VGA frame-buffer (in SDRAM)
//
//  BRAM latency:
//    Both BRAMs have 1-cycle read latency.  The CPU's stall_pc/stall_if_id
//    mechanism handles this naturally — the first fetch after reset is
//    re-presented at the same address because stall is asserted by the
//    hazard unit until the pipeline fills.  No extra wrapper needed.
//
//  *** Pin assignments are in quartus/risc_doom.qsf ***
//  *** Verify against your specific board schematic! ***
// =============================================================================
`include "rtl/core/defines.vh"
`timescale 1ns/1ps

module top (
    // ---- System ----------------------------------------------------------
    input  wire        clk_50,          // 50 MHz board oscillator
    input  wire        rst_btn_n,       // active-low reset button

    // ---- UART ------------------------------------------------------------
    output wire        uart_tx,

    // ---- LEDs (active-low on most EP4CE6 boards) -------------------------
    output wire [3:0]  led,

    // ---- VGA (resistor-ladder DAC) ---------------------------------------
    output wire [2:0]  vga_r,
    output wire [2:0]  vga_g,
    output wire [1:0]  vga_b,
    output wire        vga_hsync,
    output wire        vga_vsync,

    // ---- SDRAM -----------------------------------------------------------
    output wire        sdram_clk,
    output wire        sdram_cke,
    output wire        sdram_cs_n,
    output wire        sdram_ras_n,
    output wire        sdram_cas_n,
    output wire        sdram_we_n,
    output wire [1:0]  sdram_ba,
    output wire [11:0] sdram_addr,
    output wire [1:0]  sdram_dqm,
    inout  wire [15:0] sdram_dq
);

    // =========================================================================
    //  PLL — 50 MHz → 50 MHz CPU (Phase 0) + 100 MHz SDRAM (TODO)
    //  Using Quartus altpll MegaWizard.  Until PLL is configured in Quartus,
    //  this just passes clk_50 through (works at 50 MHz).
    //
    //  To add the real PLL:
    //    1. Open Quartus IP Catalog → altpll
    //    2. Input 50 MHz, Output0 50 MHz / 0°, Output1 100 MHz / -72° (SDRAM)
    //    3. Save as quartus/pll.v and update the instantiation below.
    // =========================================================================
    wire clk_cpu;      // 50 MHz (later: 100 MHz)
    wire clk_sdram;    // phase-shifted copy for SDRAM (same freq for now)
    wire pll_locked;

`ifdef SIMULATION
    // In simulation just use the input clock directly
    assign clk_cpu   = clk_50;
    assign clk_sdram = clk_50;
    assign pll_locked = 1'b1;
`else
    // Synthesis: instantiate Quartus altpll
    // Replace with your generated pll.v module name if different
    pll u_pll (
        .inclk0  (clk_50),
        .c0      (clk_cpu),
        .c1      (clk_sdram),
        .locked  (pll_locked)
    );
`endif

    // =========================================================================
    //  Reset synchroniser — double-flop the async reset button into each domain
    // =========================================================================
    reg [1:0] rst_sync;
    always @(posedge clk_cpu or negedge rst_btn_n)
        if (!rst_btn_n) rst_sync <= 2'b00;
        else            rst_sync <= {rst_sync[0], 1'b1};

    wire rst_n = rst_sync[1] & pll_locked;

    // =========================================================================
    //  CPU
    // =========================================================================
    wire [31:0] imem_addr;
    wire [31:0] imem_data;
    wire [31:0] dmem_addr;
    wire [31:0] dmem_wdata;
    wire [3:0]  dmem_we;
    wire        dmem_re;
    reg  [31:0] dmem_rdata;
    wire [31:0] dbg_pc;
    wire        trap, halt;

    rv32im_cpu u_cpu (
        .clk        (clk_cpu),
        .rst_n      (rst_n),
        .imem_ready (1'b1),
        .dmem_ready (1'b1),
        .imem_addr  (imem_addr),
        .imem_data  (imem_data),
        .dmem_addr  (dmem_addr),
        .dmem_wdata (dmem_wdata),
        .dmem_we    (dmem_we),
        .dmem_re    (dmem_re),
        .dmem_rdata (dmem_rdata),
        .dbg_pc     (dbg_pc),
        .trap       (trap),
        .trap_pc    (),
        .halt       (halt)
    );

    // =========================================================================
    //  Instruction BRAM — 16 KB (4K × 32-bit words)
    //  Mapped at 0x0000_0000.  Word address = byte_addr[15:2].
    // =========================================================================
    wire imem_en = (imem_addr[31:16] == 16'h0000);   // ROM region

    wire [31:0] imem_bram_out;

    bram_dp #(
        .ADDR_WIDTH (12),       // 4096 words = 16 KB
        .INIT_FILE  ("boot.hex")
    ) u_imem (
        .clk_a  (clk_cpu),
        .en_a   (imem_en),
        .addr_a (imem_addr[13:2]),
        .dout_a (imem_bram_out),

        // Port B unused for instruction memory (read-only from CPU side)
        // but wired to data bus so a debugger / loader can write via MMIO
        .clk_b  (clk_cpu),
        .en_b   (1'b0),
        .we_b   (4'b0),
        .addr_b (12'd0),
        .din_b  (32'd0),
        .dout_b ()
    );

    assign imem_data = imem_bram_out;   // 1-cycle latency matched by pipeline

    // =========================================================================
    //  Data BRAM — 64 KB (16K × 32-bit words)
    //  Mapped at 0x0001_0000.  Word address = byte_addr[17:2].
    // =========================================================================
    wire dmem_bram_sel = (dmem_addr[31:18] == 14'h0000) &&
                         (dmem_addr[17:16]  == 2'b01);   // 0x0001_0000–0x0001_FFFF

    wire [31:0] dmem_bram_out;

    bram_dp #(
        .ADDR_WIDTH (14),       // 16384 words = 64 KB
        .INIT_FILE  ("")
    ) u_dmem (
        .clk_a  (clk_cpu),
        .en_a   (1'b0),         // port A unused (data access is all via port B)
        .addr_a (14'd0),
        .dout_a (),

        .clk_b  (clk_cpu),
        .en_b   (dmem_bram_sel),
        .we_b   (dmem_we & {4{dmem_bram_sel}}),
        .addr_b (dmem_addr[15:2]),
        .din_b  (dmem_wdata),
        .dout_b (dmem_bram_out)
    );

    // =========================================================================
    //  MMIO — UART, GPIO, Timer
    // =========================================================================

    // ---- UART -----------------------------------------------------------
    wire uart_sel    = (dmem_addr == `ADDR_UART);
    wire uart_write  = uart_sel && (|dmem_we);
    wire uart_ready;

    uart_tx #(
        .CLK_HZ (50_000_000),
        .BAUD   (115_200)
    ) u_uart (
        .clk   (clk_cpu),
        .rst_n (rst_n),
        .din   (dmem_wdata[7:0]),
        .valid (uart_write),
        .ready (uart_ready),
        .tx    (uart_tx)
    );

    // ---- GPIO (LEDs) ---------------------------------------------------
    wire gpio_sel   = (dmem_addr == `ADDR_GPIO);
    wire gpio_write = gpio_sel && (|dmem_we);
    reg  [3:0] gpio_out;

    always @(posedge clk_cpu or negedge rst_n)
        if (!rst_n)       gpio_out <= 4'hF;    // all LEDs off (active low)
        else if (gpio_write) gpio_out <= dmem_wdata[3:0];

    assign led = gpio_out;

    // ---- Timer — read mtime (low 32 bits) ------------------------------
    wire timer_sel = (dmem_addr == `ADDR_TIMER);
    reg  [31:0] mtime;
    always @(posedge clk_cpu or negedge rst_n)
        if (!rst_n) mtime <= 32'd0;
        else        mtime <= mtime + 32'd1;

    // =========================================================================
    //  SDRAM controller placeholder
    //  Full controller (next milestone) will handle 8 MB for Doom heap.
    // =========================================================================
    wire sdram_sel = (dmem_addr >= `ADDR_SDRAM_BASE) &&
                     (dmem_addr <= `ADDR_SDRAM_END);

    // Tie off SDRAM outputs until controller is implemented
    assign sdram_clk   = clk_sdram;
    assign sdram_cke   = 1'b1;
    assign sdram_cs_n  = 1'b1;     // deselected
    assign sdram_ras_n = 1'b1;
    assign sdram_cas_n = 1'b1;
    assign sdram_we_n  = 1'b1;
    assign sdram_ba    = 2'b00;
    assign sdram_addr  = 12'd0;
    assign sdram_dqm   = 2'b11;
    assign sdram_dq    = 16'hZZZZ;

    // =========================================================================
    //  Data read-back mux
    // =========================================================================
    always @(*) begin
        casez (1'b1)
            dmem_bram_sel: dmem_rdata = dmem_bram_out;
            uart_sel:      dmem_rdata = {31'd0, uart_ready};
            gpio_sel:      dmem_rdata = {28'd0, gpio_out};
            timer_sel:     dmem_rdata = mtime;
            sdram_sel:     dmem_rdata = 32'hDEAD_BEEF; // placeholder
            default:       dmem_rdata = 32'h0000_0000;
        endcase
    end

    // =========================================================================
    //  VGA — stub (next milestone)
    // =========================================================================
    assign vga_r     = 3'b0;
    assign vga_g     = 3'b0;
    assign vga_b     = 2'b0;
    assign vga_hsync = 1'b1;
    assign vga_vsync = 1'b1;

endmodule

// =============================================================================
//  Simulation-only PLL stub (removes need for altpll during iverilog runs)
// =============================================================================
`ifdef SIMULATION
module pll (
    input  wire inclk0,
    output wire c0,
    output wire c1,
    output wire locked
);
    assign c0     = inclk0;
    assign c1     = inclk0;
    assign locked = 1'b1;
endmodule
`endif
