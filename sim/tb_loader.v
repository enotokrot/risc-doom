// =============================================================================
//  tb_loader.v — Bootloader simulation test
//
//  Feeds a 6-instruction program over simulated UART RX to the bootloader
//  running from boot ROM, which stores it into SDRAM, then jumps to it.
//
//  Full hierarchy: CPU + routers + BRAM + icache + arbiter + sdram_ctrl
//                  + sdram_model + uart_tx + uart_rx
// =============================================================================
`include "../rtl/core/defines.vh"
`timescale 1ns/1ps

module tb_loader;

    reg clk, rst_n;
    always #10 clk = ~clk;  // 50 MHz

    // =========================================================================
    //  UART RX serial line (directly to uart_rx module)
    // =========================================================================
    reg uart_rxd_reg;
    wire uart_txd;

    // =========================================================================
    //  CPU signals
    // =========================================================================
    wire [31:0] imem_addr, imem_data;
    wire        imem_ready;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    wire [3:0]  dmem_we;
    wire        dmem_re, dmem_ready;
    wire [31:0] dbg_pc;
    wire        trap, halt;

    rv32im_cpu u_cpu (
        .clk        (clk),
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
    //  Instruction path: imem_router -> bram_rom_4k + icache
    // =========================================================================
    wire [9:0]  rom_addr;
    wire [31:0] rom_data;
    wire [31:0] cache_addr, cache_data;
    wire        cache_ready;

    imem_router u_imem_router (.clk(clk), .rst_n(rst_n),
        .cpu_addr    (imem_addr),
        .imem_data   (imem_data),
        .imem_ready  (imem_ready),
        .rom_addr    (rom_addr),
        .rom_data    (rom_data),
        .cache_addr  (cache_addr),
        .cache_data  (cache_data),
        .cache_ready (cache_ready)
    );

    // Combinational ROM (no 1-cycle latency) for correct pipeline operation.
    // bram_rom_4k has a registered output which interacts badly with load-use
    // stalls — the stall skips an instruction. Use combinational read here.
    reg [31:0] boot_mem [0:1023];
    initial begin : init_boot_mem
        integer i;
        for (i = 0; i < 1024; i = i + 1) boot_mem[i] = 32'h0000_0013;  // NOP
        $readmemh("../sw/loader/boot.hex", boot_mem);
    end
    assign rom_data = boot_mem[rom_addr];

    // icache <-> arbiter I-port
    wire        ic_req_valid;
    wire [22:0] ic_req_addr;
    wire        ic_req_ready;
    wire [31:0] ic_rsp_data;
    wire        ic_rsp_valid, ic_rsp_last;

    icache u_icache (
        .clk             (clk),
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
    //  Data path: dmem_router -> bram_data_8k + MMIO + arbiter D-port
    // =========================================================================
    wire [10:0] bram_addr;
    wire [31:0] bram_wdata, bram_rdata;
    wire [3:0]  bram_we;
    wire        mmio_select;
    wire [31:0] mmio_wdata;
    wire [3:0]  mmio_we;
    reg  [31:0] mmio_rdata;
    wire        d_req_valid, d_req_we;
    wire [22:0] d_req_addr;
    wire [31:0] d_req_wdata;
    wire [3:0]  d_req_be;
    wire        d_req_ready;
    wire [31:0] d_rsp_data;
    wire        d_rsp_valid;

    dmem_router u_dmem_router (
        .clk             (clk),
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
        .clk     (clk),
        .a_addr  (11'd0),
        .a_rdata (),
        .b_addr  (bram_addr),
        .b_we    (bram_we),
        .b_wdata (bram_wdata),
        .b_rdata (bram_rdata)
    );

    // =========================================================================
    //  SDRAM arbiter + controller + model
    // =========================================================================
    wire        ctrl_req_valid, ctrl_req_we, ctrl_req_burst;
    wire [22:0] ctrl_req_addr;
    wire [31:0] ctrl_req_wdata;
    wire [3:0]  ctrl_req_be;
    wire        ctrl_req_ready;
    wire [31:0] ctrl_rsp_data;
    wire        ctrl_rsp_valid, ctrl_rsp_last;
    wire        init_done;

    sdram_arbiter u_arbiter (
        .clk            (clk),
        .rst_n          (rst_n),
        .i_req_valid    (ic_req_valid),
        .i_req_addr     (ic_req_addr),
        .i_req_ready    (ic_req_ready),
        .i_rsp_data     (ic_rsp_data),
        .i_rsp_valid    (ic_rsp_valid),
        .i_rsp_last     (ic_rsp_last),
        .d_req_valid    (d_req_valid),
        .d_req_we       (d_req_we),
        .d_req_addr     (d_req_addr),
        .d_req_wdata    (d_req_wdata),
        .d_req_be       (d_req_be),
        .d_req_ready    (d_req_ready),
        .d_rsp_data     (d_rsp_data),
        .d_rsp_valid    (d_rsp_valid),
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

    wire        sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0]  sdram_ba, sdram_dqm;
    wire [12:0] sdram_addr;
    wire [15:0] sdram_dq;

    sdram_ctrl u_ctrl (
        .clk          (clk),
        .rst_n        (rst_n),
        .req_valid    (ctrl_req_valid),
        .req_we       (ctrl_req_we),
        .req_addr     (ctrl_req_addr),
        .req_wdata    (ctrl_req_wdata),
        .req_be       (ctrl_req_be),
        .req_burst    (ctrl_req_burst),
        .req_ready    (ctrl_req_ready),
        .rsp_data     (ctrl_rsp_data),
        .rsp_valid    (ctrl_rsp_valid),
        .rsp_last     (ctrl_rsp_last),
        .init_done    (init_done),
        .sdram_cke    (sdram_cke),
        .sdram_cs_n   (sdram_cs_n),
        .sdram_ras_n  (sdram_ras_n),
        .sdram_cas_n  (sdram_cas_n),
        .sdram_we_n   (sdram_we_n),
        .sdram_ba     (sdram_ba),
        .sdram_addr   (sdram_addr),
        .sdram_dqm    (sdram_dqm),
        .sdram_dq     (sdram_dq)
    );

    sdram_model u_model (
        .clk   (clk),
        .cke   (sdram_cke),
        .cs_n  (sdram_cs_n),
        .ras_n (sdram_ras_n),
        .cas_n (sdram_cas_n),
        .we_n  (sdram_we_n),
        .ba    (sdram_ba),
        .addr  (sdram_addr),
        .dqm   (sdram_dqm),
        .dq    (sdram_dq)
    );

    // =========================================================================
    //  MMIO — UART TX + UART RX + Timer
    // =========================================================================

    // ---- UART TX --------------------------------------------------------
    wire uart_ready;
    wire uart_write = (|mmio_we) && (dmem_addr == `ADDR_UART);

    uart_tx #(
        .CLK_HZ (50_000_000),
        .BAUD   (115_200)
    ) u_uart_tx (
        .clk   (clk),
        .rst_n (rst_n),
        .din   (mmio_wdata[7:0]),
        .valid (uart_write),
        .ready (uart_ready),
        .tx    (uart_txd)
    );

    // ---- UART RX --------------------------------------------------------
    wire [7:0] uart_rx_data;
    wire       uart_rx_valid;
    wire       uart_rx_clear;

    assign uart_rx_clear = dmem_re && (dmem_addr == `ADDR_UART_RX);

    uart_rx #(
        .CLK_HZ (50_000_000),
        .BAUD   (115_200)
    ) u_uart_rx (
        .clk   (clk),
        .rst_n (rst_n),
        .rx    (uart_rxd_reg),
        .dout  (uart_rx_data),
        .valid (uart_rx_valid),
        .clear (uart_rx_clear)
    );

    // ---- Timer ----------------------------------------------------------
    reg [31:0] mtime;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) mtime <= 32'd0;
        else        mtime <= mtime + 32'd1;

    // ---- UART TX capture (display characters) ---------------------------
    always @(posedge clk)
        if (uart_write)
            $write("%c", mmio_wdata[7:0]);

    // ---- MMIO read mux -------------------------------------------------
    always @(*) begin
        if (dmem_addr == `ADDR_UART)
            mmio_rdata = {31'd0, uart_ready};
        else if (dmem_addr == `ADDR_UART_RX)
            mmio_rdata = {23'd0, uart_rx_valid, uart_rx_data};
        else if (dmem_addr == `ADDR_TIMER)
            mmio_rdata = mtime;
        else
            mmio_rdata = 32'd0;
    end

    // =========================================================================
    //  Serial byte sender — 115200 baud, 8-N-1
    // =========================================================================
    localparam CLKS_PER_BIT = 50_000_000 / 115_200;  // 434

    task send_byte(input [7:0] data);
        integer i;
    begin
        uart_rxd_reg = 0;                          // start bit
        repeat(CLKS_PER_BIT) @(posedge clk);
        for (i = 0; i < 8; i = i + 1) begin
            uart_rxd_reg = data[i];                // LSB first
            repeat(CLKS_PER_BIT) @(posedge clk);
        end
        uart_rxd_reg = 1;                          // stop bit
        repeat(CLKS_PER_BIT) @(posedge clk);
        repeat(CLKS_PER_BIT/2) @(posedge clk);    // small gap between bytes
    end
    endtask

    task send_word(input [31:0] word);
    begin
        send_byte(word[7:0]);
        send_byte(word[15:8]);
        send_byte(word[23:16]);
        send_byte(word[31:24]);
    end
    endtask

    // =========================================================================
    //  Test infrastructure
    // =========================================================================
    integer pass_count = 0;
    integer fail_count = 0;

    task check(input [511:0] name, input [31:0] actual, input [31:0] expected);
        begin
            if (actual === expected) begin
                $display("[PASS] %0s = %0d (0x%08h)", name, actual, actual);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] %0s = %0d (0x%08h), expected %0d (0x%08h)",
                         name, actual, actual, expected, expected);
                fail_count = fail_count + 1;
            end
        end
    endtask

    // =========================================================================
    //  UART TX capture — decode serial output for verification
    // =========================================================================
    reg prev_uart_rx_valid;
    always @(posedge clk) begin
        prev_uart_rx_valid <= uart_rx_valid;
        if (uart_rx_valid && !prev_uart_rx_valid)
            $display("[UART RX] byte 0x%02h received", uart_rx_data);
    end

    // =========================================================================
    //  Main test
    // =========================================================================
    initial begin
        $dumpfile("tb_loader.vcd");
        $dumpvars(0, tb_loader);

        clk        = 0;
        rst_n      = 0;
        uart_rxd_reg = 1;  // idle high

        // Release reset
        repeat (4) @(posedge clk);
        rst_n = 1;

        $display("\n=== Bootloader Test: send program over UART, run from SDRAM ===");

        // Wait for SDRAM init + bootloader banner ("RD\n")
        // At 50 MHz, SDRAM init takes ~10K cycles, bootloader banner ~50K cycles
        $display("Waiting for bootloader to reach wait_magic state...");
        repeat (60_000) @(posedge clk);

        // ---- Send magic byte 0xAA ----
        $display("Sending magic byte 0xAA...");
        send_byte(8'hAA);

        // ---- Send 4-byte length (little-endian): 24 bytes = 0x00000018 ----
        $display("Sending length: 24 bytes (6 instructions)...");
        send_word(32'h00000018);

        // ---- Send 6 instructions (little-endian bytes) ----
        $display("Sending program...");
        send_word(32'h02A00093);  // ADDI x1, x0, 42
        send_word(32'h03A00113);  // ADDI x2, x0, 58
        send_word(32'h002081B3);  // ADD  x3, x1, x2
        send_word(32'h00000513);  // ADDI x10, x0, 0  (PASS)
        send_word(32'h05D00893);  // ADDI x17, x0, 93 (exit)
        send_word(32'h00000073);  // ECALL

        $display("Transfer complete. Waiting for CPU to execute loaded program...");

        // Wait for halt signal (ECALL reaches WB)
        fork
            begin
                wait (halt);
                @(posedge clk);  // let WB complete
            end
            begin
                #20_000_000;  // 20 ms timeout (generous for UART + SDRAM)
                $display("\nTIMEOUT: CPU did not halt within 40ms");
                $display("Last PC = 0x%08h", dbg_pc);
                $finish;
            end
        join_any
        disable fork;

        $display("\nCPU halted at PC = 0x%08h", dbg_pc);

        // Check register values via hierarchical access
        check("x1  (42)",  u_cpu.u_regfile.regs[1],  32'd42);
        check("x2  (58)",  u_cpu.u_regfile.regs[2],  32'd58);
        check("x3  (100)", u_cpu.u_regfile.regs[3],  32'd100);
        check("x10 (0)",   u_cpu.u_regfile.regs[10], 32'd0);
        check("x17 (93)",  u_cpu.u_regfile.regs[17], 32'd93);

        $display("\n=== Results: %0d passed, %0d failed ===", pass_count, fail_count);
        if (fail_count == 0)
            $display("ALL BOOTLOADER TESTS PASSED\n");
        else
            $display("SOME TESTS FAILED\n");
        $finish;
    end

endmodule
