// =============================================================================
//  top.v — RV32IM SoC top-level for Cyclone IV EP4CE6E22C8
//
//  Full memory hierarchy:
//    CPU.imem → imem_router → bram_rom_4k (boot ROM)
//                            → icache → arbiter I-port ──┐
//                                                        ├──→ sdram_ctrl → SDRAM
//    CPU.dmem → dmem_router → bram_data_8k (stack)       │
//                            → MMIO (UART/GPIO/Timer)    │
//                            → arbiter D-port ───────────┘
//
//  Memory map (defined in defines.vh):
//    0x0000_0000–0x0000_0FFF    4 KB BRAM boot ROM (instructions)
//    0x0001_0000–0x0001_1FFF    8 KB BRAM data RAM (stack + globals)
//    0x2000_0000–0x207F_FFFF    8 MB SDRAM (Doom heap)
//    0x4000_0000               UART TX / STATUS
//    0x4000_0010               GPIO (LEDs)
//    0x4000_0020               Timer (mtime low)
//    0x5000_0000+              VGA frame-buffer (in SDRAM)
//
//  *** Pin assignments are in quartus/risc_doom.qsf ***
// =============================================================================
`include "defines.vh"
`timescale 1ns/1ps

module top (
    // ---- System ----------------------------------------------------------
    input  wire        clk_50,          // 50 MHz board oscillator
    input  wire        rst_btn_n,       // active-low reset button

    // ---- UART ------------------------------------------------------------
    input  wire        uart_rxd,         // serial receive line (active-low idle-high)
    output wire        uart_tx,

    // ---- LEDs (active-low on most EP4CE6 boards) -------------------------
    output wire [3:0]  led,

    // ---- VGA (resistor-ladder DAC) ---------------------------------------
    output wire [2:0]  vga_r,
    output wire [2:0]  vga_g,
    output wire [1:0]  vga_b,
    output wire        vga_hsync,
    output wire        vga_vsync,

    // ---- SPI (SD card) ---------------------------------------------------
    output wire        spi_sclk,
    output wire        spi_mosi,
    input  wire        spi_miso,
    output wire        spi_cs_n,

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
    //  PLL — 50 MHz → 50 MHz CPU (Phase 0) + SDRAM clock
    // =========================================================================
    wire clk_cpu;
    wire clk_sdram;
    wire pll_locked;

`ifdef SIMULATION
    assign clk_cpu   = clk_50;
    assign clk_sdram = clk_50;
    reg clk_pixel_r = 0;
    always @(posedge clk_50) clk_pixel_r <= ~clk_pixel_r;  // 50/2 = 25 MHz
    wire clk_pixel;
    assign clk_pixel = clk_pixel_r;
    assign pll_locked = 1'b1;
`else
    wire clk_pixel;
    pll u_pll (
        .inclk0  (clk_50),
        .c0      (clk_cpu),
        .c1      (clk_sdram),
        .c2      (clk_pixel),
        .locked  (pll_locked)
    );
`endif

    // =========================================================================
    //  Reset synchroniser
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
    wire        imem_ready;
    wire [31:0] dmem_addr;
    wire [31:0] dmem_wdata;
    wire [3:0]  dmem_we;
    wire        dmem_re;
    wire [31:0] dmem_rdata;
    wire        dmem_ready;
    wire [31:0] dbg_pc;
    wire        trap, halt;

    rv32im_cpu u_cpu (
        .clk        (clk_cpu),
        .rst_n      (rst_n),
        .imem_ready (imem_ready),
        .dmem_ready (dmem_ready),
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
    //  Instruction path: imem_router → bram_rom_4k + icache
    // =========================================================================

    // imem_router ↔ bram_rom_4k wires
    wire [9:0]  rom_addr;
    wire [31:0] rom_data;

    // imem_router ↔ icache wires
    wire [31:0] cache_addr;
    wire [31:0] cache_data;
    wire        cache_ready;

    imem_router u_imem_router (
        .clk         (clk_cpu),
        .rst_n       (rst_n),
        .cpu_addr    (imem_addr),
        .imem_data   (imem_data),
        .imem_ready  (imem_ready),
        .rom_addr    (rom_addr),
        .rom_data    (rom_data),
        .cache_addr  (cache_addr),
        .cache_data  (cache_data),
        .cache_ready (cache_ready)
    );

    bram_rom_4k #(
        .INIT_FILE ("led_test.mif")
    ) u_boot_rom (
        .clk   (clk_cpu),
        .addr  (rom_addr),
        .rdata (rom_data)
    );

    // =========================================================================
    //  icache ↔ arbiter I-port wires
    // =========================================================================
    wire        ic_req_valid;
    wire [22:0] ic_req_addr;
    wire        ic_req_ready;
    wire [31:0] ic_rsp_data;
    wire        ic_rsp_valid;
    wire        ic_rsp_last;

    icache u_icache (
        .clk             (clk_cpu),
        .rst_n           (rst_n),
        .cpu_addr        (cache_addr),
        .cpu_data        (cache_data),
        .cpu_ready       (cache_ready),
        .sdram_req_valid (ic_req_valid),
        .sdram_req_addr  (ic_req_addr),
        .sdram_req_ready (ic_req_ready),
        .sdram_rsp_data  (ic_rsp_data),
        .sdram_rsp_valid (ic_rsp_valid),
        .sdram_rsp_last  (ic_rsp_last)
    );

    // =========================================================================
    //  Data path: dmem_router → bram_data_8k + MMIO + arbiter D-port
    // =========================================================================

    // dmem_router ↔ bram_data_8k wires
    wire [10:0] bram_addr;
    wire [31:0] bram_wdata;
    wire [3:0]  bram_we;
    wire [31:0] bram_rdata;

    // dmem_router ↔ MMIO wires
    wire        mmio_select;
    wire [31:0] mmio_wdata;
    wire [3:0]  mmio_we;
    reg  [31:0] mmio_rdata;

    // dmem_router ↔ arbiter D-port wires
    wire        d_req_valid;
    wire        d_req_we;
    wire [22:0] d_req_addr;
    wire [31:0] d_req_wdata;
    wire [3:0]  d_req_be;
    wire        d_req_ready;
    wire [31:0] d_rsp_data;
    wire        d_rsp_valid;

    dmem_router u_dmem_router (
        .clk             (clk_cpu),
        .rst_n           (rst_n),
        .dmem_addr       (dmem_addr),
        .dmem_wdata      (dmem_wdata),
        .dmem_we         (dmem_we),
        .dmem_re         (dmem_re),
        .dmem_rdata      (dmem_rdata),
        .dmem_ready      (dmem_ready),
        .bram_addr       (bram_addr),
        .bram_wdata      (bram_wdata),
        .bram_we         (bram_we),
        .bram_rdata      (bram_rdata),
        .mmio_select     (mmio_select),
        .mmio_wdata      (mmio_wdata),
        .mmio_we         (mmio_we),
        .mmio_rdata      (mmio_rdata),
        .sdram_req_valid (d_req_valid),
        .sdram_req_we    (d_req_we),
        .sdram_req_addr  (d_req_addr),
        .sdram_req_wdata (d_req_wdata),
        .sdram_req_be    (d_req_be),
        .sdram_req_ready (d_req_ready),
        .sdram_rsp_data  (d_rsp_data),
        .sdram_rsp_valid (d_rsp_valid)
    );

    bram_data_8k u_data_bram (
        .clk     (clk_cpu),
        .a_addr  (11'd0),
        .a_rdata (),
        .b_addr  (bram_addr),
        .b_we    (bram_we),
        .b_wdata (bram_wdata),
        .b_rdata (bram_rdata)
    );

    // =========================================================================
    //  SDRAM arbiter — merges I-cache and D-side requests
    // =========================================================================
    wire        ctrl_req_valid;
    wire        ctrl_req_we;
    wire [22:0] ctrl_req_addr;
    wire [31:0] ctrl_req_wdata;
    wire [3:0]  ctrl_req_be;
    wire        ctrl_req_burst;
    wire        ctrl_req_ready;
    wire [31:0] ctrl_rsp_data;
    wire        ctrl_rsp_valid;
    wire        ctrl_rsp_last;

    sdram_arbiter u_arbiter (
        .clk            (clk_cpu),
        .rst_n          (rst_n),
        // I-cache port
        .i_req_valid    (ic_req_valid),
        .i_req_addr     (ic_req_addr),
        .i_req_ready    (ic_req_ready),
        .i_rsp_data     (ic_rsp_data),
        .i_rsp_valid    (ic_rsp_valid),
        .i_rsp_last     (ic_rsp_last),
        // D-side port
        .d_req_valid    (d_req_valid),
        .d_req_we       (d_req_we),
        .d_req_addr     (d_req_addr),
        .d_req_wdata    (d_req_wdata),
        .d_req_be       (d_req_be),
        .d_req_ready    (d_req_ready),
        .d_rsp_data     (d_rsp_data),
        .d_rsp_valid    (d_rsp_valid),
        // Downstream to SDRAM controller
        .ctrl_req_valid (ctrl_req_valid),
        .ctrl_req_we    (ctrl_req_we),
        .ctrl_req_addr  (ctrl_req_addr),
        .ctrl_req_wdata (ctrl_req_wdata),
        .ctrl_req_be    (ctrl_req_be),
        .ctrl_req_burst (ctrl_req_burst),
        .ctrl_req_ready (ctrl_req_ready),
        .ctrl_rsp_data  (ctrl_rsp_data),
        .ctrl_rsp_valid (ctrl_rsp_valid),
        .ctrl_rsp_last  (ctrl_rsp_last)
    );

    // =========================================================================
    //  SDRAM controller + physical pin wiring
    // =========================================================================
    wire        sdram_cke_w;
    wire        sdram_cs_n_w;
    wire        sdram_ras_n_w;
    wire        sdram_cas_n_w;
    wire        sdram_we_n_w;
    wire [1:0]  sdram_ba_w;
    wire [12:0] sdram_addr_w;
    wire [1:0]  sdram_dqm_w;
    wire        init_done;

    sdram_ctrl u_sdram_ctrl (
        .clk           (clk_cpu),
        .rst_n         (rst_n),
        .req_valid     (ctrl_req_valid),
        .req_we        (ctrl_req_we),
        .req_addr      (ctrl_req_addr),
        .req_wdata     (ctrl_req_wdata),
        .req_be        (ctrl_req_be),
        .req_burst     (ctrl_req_burst),
        .req_ready     (ctrl_req_ready),
        .rsp_data      (ctrl_rsp_data),
        .rsp_valid     (ctrl_rsp_valid),
        .rsp_last      (ctrl_rsp_last),
        .init_done     (init_done),
        .sdram_cke     (sdram_cke_w),
        .sdram_cs_n    (sdram_cs_n_w),
        .sdram_ras_n   (sdram_ras_n_w),
        .sdram_cas_n   (sdram_cas_n_w),
        .sdram_we_n    (sdram_we_n_w),
        .sdram_ba      (sdram_ba_w),
        .sdram_addr    (sdram_addr_w),
        .sdram_dqm     (sdram_dqm_w),
        .sdram_dq      (sdram_dq)
    );

    // SDRAM physical pin assignments
    assign sdram_clk   = clk_sdram;
    assign sdram_cke   = sdram_cke_w;
    assign sdram_cs_n  = sdram_cs_n_w;
    assign sdram_ras_n = sdram_ras_n_w;
    assign sdram_cas_n = sdram_cas_n_w;
    assign sdram_we_n  = sdram_we_n_w;
    assign sdram_ba    = sdram_ba_w;
    assign sdram_addr  = sdram_addr_w[11:0];
    assign sdram_dqm   = sdram_dqm_w;

    // =========================================================================
    //  MMIO — UART, GPIO, Timer
    //  dmem_router asserts mmio_select for 0x4000_xxxx range.
    //  Sub-decode by dmem_addr happens here in top.v.
    // =========================================================================

    // ---- UART TX --------------------------------------------------------
    wire uart_ready;
    wire uart_write = (|mmio_we) && (dmem_addr == `ADDR_UART);

    uart_tx #(
        .CLK_HZ (50_000_000),
        .BAUD   (115_200)
    ) u_uart (
        .clk   (clk_cpu),
        .rst_n (rst_n),
        .din   (mmio_wdata[7:0]),
        .valid (uart_write),
        .ready (uart_ready),
        .tx    (uart_tx)
    );

    // ---- UART RX --------------------------------------------------------
    wire [7:0] phys_uart_rx_data;
    wire       phys_uart_rx_valid;
    wire       uart_rx_clear;

    assign uart_rx_clear = dmem_re && (dmem_addr == `ADDR_UART_RX);

    uart_rx #(
        .CLK_HZ (50_000_000),
        .BAUD   (115_200)
    ) u_uart_rx (
        .clk   (clk_cpu),
        .rst_n (rst_n),
        .rx    (uart_rxd),
        .dout  (phys_uart_rx_data),
        .valid (phys_uart_rx_valid),
        .clear (uart_rx_clear)
    );

    // ---- JTAG Bridge (Virtual JTAG → byte stream) -----------------------
    wire [7:0] jtag_rx_data;
    wire       jtag_rx_valid;
    wire       jtag_loading;
    wire       jtag_done;

`ifndef SIMULATION
    jtag_bridge u_jtag (
        .clk       (clk_cpu),
        .rst_n     (rst_n),
        .out_byte  (jtag_rx_data),
        .out_valid (jtag_rx_valid),
        .out_ready (1'b1),
        .loading   (jtag_loading),
        .done      (jtag_done)
    );
`else
    assign jtag_rx_data  = 8'd0;
    assign jtag_rx_valid = 1'b0;
    assign jtag_loading  = 1'b0;
    assign jtag_done     = 1'b0;
`endif

    // Mux: JTAG bytes override physical UART (JTAG has priority)
    wire [7:0] uart_rx_data  = jtag_rx_valid ? jtag_rx_data  : phys_uart_rx_data;
    wire       uart_rx_valid = jtag_rx_valid ? 1'b1          : phys_uart_rx_valid;

    // ---- GPIO (LEDs) ---------------------------------------------------
    wire gpio_write = (|mmio_we) && (dmem_addr == `ADDR_GPIO);
    reg  [3:0] gpio_out;

    always @(posedge clk_cpu or negedge rst_n)
        if (!rst_n)          gpio_out <= 4'hF;    // all LEDs off (active low)
        else if (gpio_write) gpio_out <= mmio_wdata[3:0];

    // LED[3] = hardware heartbeat (~1 Hz, proves clock works)
    // LED[2] = CPU alive (active-low: ON when CPU exits reset and PC advances)
    // LED[1] = SDRAM init done
    // LED[0] = GPIO from CPU
    reg [24:0] heartbeat_cnt;
    always @(posedge clk_cpu or negedge rst_n)
        if (!rst_n) heartbeat_cnt <= 25'd0;
        else        heartbeat_cnt <= heartbeat_cnt + 25'd1;

    // CPU alive: goes low (LED ON) when PC is no longer at reset address
    reg cpu_alive;
    always @(posedge clk_cpu or negedge rst_n)
        if (!rst_n) cpu_alive <= 1'b1;  // LED off
        else if (dbg_pc != `RESET_ADDR) cpu_alive <= 1'b0;  // LED on

    // All 4 LEDs = GPIO (CPU controls them directly)
    assign led = gpio_out;

    // ---- Timer — millisecond counter for I_GetTime() --------------------
    // Prescaler: 50 MHz / 50000 = 1 kHz tick → mtime counts milliseconds
    reg [31:0] mtime;
    reg [15:0] mtime_prescaler;
    localparam MTIME_PRESCALE = 16'd49999;  // 50000 - 1

    always @(posedge clk_cpu or negedge rst_n) begin
        if (!rst_n) begin
            mtime          <= 32'd0;
            mtime_prescaler <= 16'd0;
        end else begin
            if (mtime_prescaler == MTIME_PRESCALE) begin
                mtime_prescaler <= 16'd0;
                mtime           <= mtime + 32'd1;
            end else begin
                mtime_prescaler <= mtime_prescaler + 16'd1;
            end
        end
    end

    // ---- SPI master (SD card) -------------------------------------------
    wire        spi_busy;
    wire [7:0]  spi_rx_data;
    wire [7:0]  spi_clkdiv_val;
    wire        spi_cs_n_val;

    wire spi_data_wr = (|mmio_we) && (dmem_addr == `ADDR_SPI_DATA);
    wire spi_div_wr  = (|mmio_we) && (dmem_addr == `ADDR_SPI_CLKDIV);
    wire spi_cs_wr   = (|mmio_we) && (dmem_addr == `ADDR_SPI_CS);

    spi_master u_spi (
        .clk       (clk_cpu),
        .rst_n     (rst_n),
        .wr_data   (mmio_wdata[7:0]),
        .wr_en     (spi_data_wr),
        .div_wr_en (spi_div_wr),
        .cs_wr_en  (spi_cs_wr),
        .rd_data   (spi_rx_data),
        .busy      (spi_busy),
        .clkdiv    (spi_clkdiv_val),
        .cs_n_reg  (spi_cs_n_val),
        .spi_sclk  (spi_sclk),
        .spi_mosi  (spi_mosi),
        .spi_miso  (spi_miso),
        .spi_cs_n  (spi_cs_n)
    );

    // ---- MMIO read mux -------------------------------------------------
    always @(*) begin
        if (dmem_addr == `ADDR_UART)
            mmio_rdata = {31'd0, uart_ready};
        else if (dmem_addr == `ADDR_UART_RX)
            mmio_rdata = {23'd0, uart_rx_valid, uart_rx_data};
        else if (dmem_addr == `ADDR_GPIO)
            mmio_rdata = {28'd0, gpio_out};
        else if (dmem_addr == `ADDR_TIMER)
            mmio_rdata = mtime;
        else if (dmem_addr == `ADDR_SPI_DATA)
            mmio_rdata = {24'd0, spi_rx_data};
        else if (dmem_addr == `ADDR_SPI_STATUS)
            mmio_rdata = {31'd0, spi_busy};
        else if (dmem_addr == `ADDR_SPI_CLKDIV)
            mmio_rdata = {24'd0, spi_clkdiv_val};
        else if (dmem_addr == `ADDR_SPI_CS)
            mmio_rdata = {31'd0, spi_cs_n_val};
        else
            mmio_rdata = 32'd0;
    end

    // =========================================================================
    //  VGA controller
    // =========================================================================
    // Framebuffer: 1 KB test BRAM (wraps every 1 KB).
    // Future: read from SDRAM via DMA during hblank.
    reg [7:0] vga_fb_ram [0:1023];
    wire [16:0] vga_fb_addr;
    wire [7:0]  vga_fb_data;

    assign vga_fb_data = vga_fb_ram[vga_fb_addr[9:0]];  // wraps every 1 KB

    // Palette write from CPU via MMIO at 0x4000_0030
    // CPU writes {pal_addr[7:0], pal_data[7:0]} as a halfword
    wire vga_pal_we = (|mmio_we) && (dmem_addr == `ADDR_VGA_PAL);

    vga_ctrl u_vga (
        .clk_pixel (clk_pixel),
        .rst_n     (rst_n),
        .vga_r     (vga_r),
        .vga_g     (vga_g),
        .vga_b     (vga_b),
        .vga_hsync (vga_hsync),
        .vga_vsync (vga_vsync),
        .fb_addr   (vga_fb_addr),
        .fb_data   (vga_fb_data),
        .pal_we    (vga_pal_we),
        .pal_addr  (mmio_wdata[15:8]),
        .pal_wdata (mmio_wdata[7:0])
    );

endmodule

// =============================================================================
//  Simulation-only PLL stub
// =============================================================================
`ifdef SIMULATION
module pll (
    input  wire inclk0,
    output wire c0,
    output wire c1,
    output wire c2,
    output wire locked
);
    assign c0     = inclk0;
    assign c1     = inclk0;
    assign c2     = inclk0;
    assign locked = 1'b1;
endmodule
`endif
