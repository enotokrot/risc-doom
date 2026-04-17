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

    imem_router u_imem_router (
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
    //  MMIO — simple UART capture + timer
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
    //  0x2000_0000: ADDI x1, x0, 42       = 0x02A00093
    //  0x2000_0004: ADDI x2, x0, 58       = 0x03A00113
    //  0x2000_0008: ADD  x3, x1, x2       = 0x002081B3  (x3 = 100)
    //  0x2000_000C: ADDI x10, x0, 0       = 0x00000513  (PASS code)
    //  0x2000_0010: ADDI x17, x0, 93      = 0x05D00893  (exit syscall)
    //  0x2000_0014: ECALL                  = 0x00000073
    //  0x2000_0018: NOP (padding)          = 0x00000013
    //  0x2000_001C: NOP (padding)          = 0x00000013
    // =========================================================================
    initial begin
        // Cache line 0 (4 words at col 0,1,2,3 — each word is 2 halfwords)
        // Word 0: ADDI x1, x0, 42
        u_model.mem[0][0] = 16'h0093;  u_model.mem[0][1] = 16'h02A0;
        // Word 1: ADDI x2, x0, 58
        u_model.mem[0][2] = 16'h0113;  u_model.mem[0][3] = 16'h03A0;
        // Word 2: ADD x3, x1, x2
        u_model.mem[0][4] = 16'h81B3;  u_model.mem[0][5] = 16'h0020;
        // Word 3: ADDI x10, x0, 0
        u_model.mem[0][6] = 16'h0513;  u_model.mem[0][7] = 16'h0000;

        // Cache line 1 (4 words at col 8,9,10,11)
        // Word 4: ADDI x17, x0, 93
        u_model.mem[0][8]  = 16'h0893;  u_model.mem[0][9]  = 16'h05D0;
        // Word 5: ECALL
        u_model.mem[0][10] = 16'h0073;  u_model.mem[0][11] = 16'h0000;
        // Word 6: NOP
        u_model.mem[0][12] = 16'h0013;  u_model.mem[0][13] = 16'h0000;
        // Word 7: NOP
        u_model.mem[0][14] = 16'h0013;  u_model.mem[0][15] = 16'h0000;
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
        check("x1  (42)",  u_cpu.u_regfile.regs[1],  32'd42);
        check("x2  (58)",  u_cpu.u_regfile.regs[2],  32'd58);
        check("x3  (100)", u_cpu.u_regfile.regs[3],  32'd100);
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
