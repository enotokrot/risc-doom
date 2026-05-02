// =============================================================================
//  tb_top_sdram.v — Full system test: CPU boots from ROM, runs from SDRAM
//
//  Instantiates the complete memory hierarchy (not top.v) to avoid
//  dealing with external SDRAM/VGA pins. CPU executes:
//    1. Boot ROM: LUI x1, 0x20000; JALR x0, x1, 0  → jump to 0x2000_0000
//    2. SDRAM program: compute 42+58=100, then ECALL to halt
//
//  Checks register file values after halt.
// =============================================================================
`include "../rtl/core/defines.vh"
`timescale 1ns/1ps

module tb_top_sdram;

    reg clk, rst_n;
    always #10 clk = ~clk;  // 50 MHz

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
    //  Instruction path: imem_router → bram_rom_4k + icache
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

    bram_rom_4k u_boot_rom (
        .clk   (clk),
        .addr  (rom_addr),
        .rdata (rom_data)
    );

    // icache ↔ arbiter I-port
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
    //  Data path: dmem_router → bram_data_8k + MMIO + arbiter D-port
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
    //  SPI master (directly tested via MMIO from CPU code)
    // =========================================================================
    wire        spi_sclk, spi_mosi, spi_cs_n;
    wire        spi_busy;
    wire [7:0]  spi_rx_data, spi_clkdiv_val;
    wire        spi_cs_n_val;

    wire spi_data_wr = (|mmio_we) && (dmem_addr == `ADDR_SPI_DATA);
    wire spi_div_wr  = (|mmio_we) && (dmem_addr == `ADDR_SPI_CLKDIV);
    wire spi_cs_wr   = (|mmio_we) && (dmem_addr == `ADDR_SPI_CS);

    // Loopback: MOSI → MISO (SPI sends and receives same byte)
    wire spi_miso = spi_mosi;

    spi_master u_spi (
        .clk       (clk),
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

    // =========================================================================
    //  MMIO — UART capture + timer + SPI
    // =========================================================================
    wire uart_write = (|mmio_we) && (dmem_addr == `ADDR_UART);
    reg [31:0] mtime;

    always @(posedge clk or negedge rst_n)
        if (!rst_n) mtime <= 32'd0;
        else        mtime <= mtime + 32'd1;

    always @(posedge clk)
        if (uart_write)
            $display("[UART] %c (0x%02h)", mmio_wdata[7:0], mmio_wdata[7:0]);

    always @(*) begin
        if (dmem_addr == `ADDR_UART)
            mmio_rdata = {31'd0, 1'b1};  // UART always ready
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
    //  Pre-load boot ROM: jump to 0x2000_0000
    //    0x0000_0000: LUI  x1, 0x20000       = 0x200000B7
    //    0x0000_0004: JALR x0, x1, 0          = 0x000080E7
    // =========================================================================
    initial begin
        u_boot_rom.mem[0] = 32'h200000B7;  // LUI x1, 0x20000
        u_boot_rom.mem[1] = 32'h000080E7;  // JALR x0, x1, 0
    end

    // =========================================================================
    //  Pre-load SDRAM model with test program at 0x2000_0000
    //  Bank 0, row 0, col 0+.  Each 32-bit word = 2 halfwords (BL=2).
    //
    //  Phase 1: ALU test (existing)
    //    0x00: ADDI x1, x0, 42          = 0x02A00093
    //    0x04: ADDI x2, x0, 58          = 0x03A00113
    //    0x08: ADD  x3, x1, x2          = 0x002081B3  (x3 = 100)
    //
    //  Phase 2: SPI loopback test (MOSI → MISO wired together)
    //    0x0C: LUI  x20, 0x40000        = 0x40000A37  (MMIO base)
    //    0x10: ADDI x21, x0, 1          = 0x00100A93  (clkdiv = 1)
    //    0x14: SW   x21, 0x48(x20)      = 0x015A2423  (SPI_CLKDIV = 1)
    //    0x18: SW   x0,  0x4C(x20)      = 0x000A2623  (SPI_CS = 0, assert)
    //    0x1C: ADDI x22, x0, 0xA5       = 0x0A500B13  (tx_byte = 0xA5)
    //           Note: 0xA5 = 165, fits in 12-bit signed imm
    //    0x20: SW   x22, 0x40(x20)      = 0x016A2023  (SPI_DATA = 0xA5, start xfer)
    //  poll:
    //    0x24: LW   x23, 0x44(x20)      = 0x044A2B83  (SPI_STATUS)
    //    0x28: ANDI x23, x23, 1          = 0x001BFB93  (isolate busy bit)
    //    0x2C: BNE  x23, x0, poll(-8)   = 0xFE0B9CE3  (loop while busy)
    //    0x30: LW   x11, 0x40(x20)      = 0x040A2583  (x11 = SPI RX data)
    //    0x34: ADDI x24, x0, 1          = 0x00100C13  (cs_deassert = 1)
    //    0x38: SW   x24, 0x4C(x20)      = 0x018A2623  (SPI_CS = 1, deassert)
    //
    //  Phase 3: Exit
    //    0x3C: ADDI x10, x0, 0          = 0x00000513  (PASS code)
    //    0x40: ADDI x17, x0, 93         = 0x05D00893  (exit syscall)
    //    0x44: ECALL                     = 0x00000073
    //    0x48: NOP                       = 0x00000013
    //    0x4C: NOP                       = 0x00000013
    // =========================================================================
    initial begin : load_sdram_prog
        reg [31:0] prog [0:19];
        integer i;

        // Phase 1: ALU
        prog[0]  = 32'h02A00093;  // ADDI x1, x0, 42
        prog[1]  = 32'h03A00113;  // ADDI x2, x0, 58
        prog[2]  = 32'h002081B3;  // ADD  x3, x1, x2

        // Phase 2: SPI loopback test
        prog[3]  = 32'h40000A37;  // LUI  x20, 0x40000
        prog[4]  = 32'h00100A93;  // ADDI x21, x0, 1
        prog[5]  = 32'h055A2423;  // SW   x21, 0x48(x20) — SPI_CLKDIV = 1
        prog[6]  = 32'h040A2623;  // SW   x0,  0x4C(x20) — SPI_CS = 0
        prog[7]  = 32'h0A500B13;  // ADDI x22, x0, 0xA5
        prog[8]  = 32'h056A2023;  // SW   x22, 0x40(x20) — SPI_DATA = 0xA5
        prog[9]  = 32'h044A2B83;  // LW   x23, 0x44(x20) — SPI_STATUS
        prog[10] = 32'h001BFB93;  // ANDI x23, x23, 1
        prog[11] = 32'hFE0B9CE3;  // BNE  x23, x0, -8
        prog[12] = 32'h040A2583;  // LW   x11, 0x40(x20) — x11 = SPI RX
        prog[13] = 32'h00100C13;  // ADDI x24, x0, 1
        prog[14] = 32'h058A2623;  // SW   x24, 0x4C(x20) — SPI_CS = 1

        // Phase 3: exit
        prog[15] = 32'h00000513;  // ADDI x10, x0, 0
        prog[16] = 32'h05D00893;  // ADDI x17, x0, 93
        prog[17] = 32'h00000073;  // ECALL
        prog[18] = 32'h00000013;  // NOP
        prog[19] = 32'h00000013;  // NOP

        // Write into SDRAM model as halfword pairs
        for (i = 0; i < 20; i = i + 1) begin
            u_model.mem[0][i*2]   = prog[i][15:0];
            u_model.mem[0][i*2+1] = prog[i][31:16];
        end
    end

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
    //  Main test
    // =========================================================================
    initial begin
        $dumpfile("tb_top_sdram.vcd");
        $dumpvars(0, tb_top_sdram);

        clk   = 0;
        rst_n = 0;

        // Release reset
        repeat (4) @(posedge clk);
        rst_n = 1;

        $display("\n=== Full System Test: CPU boots from ROM, runs from SDRAM ===");
        $display("Waiting for SDRAM init + cache reset + program execution...");

        // Wait for halt signal (ECALL reaches WB)
        fork
            begin
                wait (halt);
                @(posedge clk);  // let WB complete
            end
            begin
                #10_000_000;  // 10 ms timeout
                $display("\nTIMEOUT: CPU did not halt within 10ms");
                $display("Last PC = 0x%08h", dbg_pc);
                $finish;
            end
        join_any
        disable fork;

        $display("\nCPU halted at PC = 0x%08h", dbg_pc);

        // Check register values via hierarchical access
        // Phase 1: ALU
        check("x1  (42)",  u_cpu.u_regfile.regs[1],  32'd42);
        check("x2  (58)",  u_cpu.u_regfile.regs[2],  32'd58);
        check("x3  (100)", u_cpu.u_regfile.regs[3],  32'd100);
        // Phase 2: SPI loopback (MOSI→MISO, should receive what we sent)
        check("x11 (SPI RX=0xA5)", u_cpu.u_regfile.regs[11], 32'h000000A5);
        // Phase 3: exit
        check("x10 (0)",   u_cpu.u_regfile.regs[10], 32'd0);
        check("x17 (93)",  u_cpu.u_regfile.regs[17], 32'd93);

        $display("\n=== Results: %0d passed, %0d failed ===", pass_count, fail_count);
        if (fail_count == 0)
            $display("ALL FULL-SYSTEM TESTS PASSED\n");
        else
            $display("SOME TESTS FAILED\n");
        $finish;
    end

endmodule
