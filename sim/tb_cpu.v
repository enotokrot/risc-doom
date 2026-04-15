// =============================================================================
//  tb_cpu.v — RV32IM CPU integration testbench
//
//  Provides:
//  • Simple flat memory model (16KB ROM + 64KB RAM, byte-addressed)
//  • UART-like output: writes to 0x4000_0000 print to $display
//  • ECALL x10==93 → exit (riscv-tests convention)
//  • Timeout watchdog (100k cycles)
//
//  Load a test program into imem[] via $readmemh.
//  Compile RISC-V programs with the riscv32-unknown-elf toolchain.
//
//  Run:
//    iverilog -g2012 -D SIMULATION -I../rtl/core \
//      ../rtl/core/rv32im_cpu.v ../rtl/core/rv32im_alu.v \
//      ../rtl/core/rv32im_regfile.v ../rtl/core/rv32im_decode.v \
//      ../rtl/core/rv32im_hazard.v \
//      tb_cpu.v -o tb_cpu
//    vvp tb_cpu +PROG=prog.hex
//    gtkwave tb_cpu.vcd
// =============================================================================
`timescale 1ns/1ps
`include "defines.vh"

module tb_cpu;

    // -------------------------------------------------------------------------
    //  Clock + reset
    // -------------------------------------------------------------------------
    reg clk = 0;
    always #10 clk = ~clk;          // 50 MHz

    reg rst_n = 0;
    initial begin
        rst_n = 0;
        repeat(4) @(posedge clk);
        rst_n = 1;
    end

    // -------------------------------------------------------------------------
    //  Memory model: 16KB instruction ROM + 64KB data RAM (word-addressed arrays)
    // -------------------------------------------------------------------------
    reg [31:0] imem [0:4095];       // 16 KB  — instruction ROM
    reg [31:0] dmem [0:16383];      // 64 KB  — data RAM
    reg [255:0] prog_file;

    initial begin : load_program
        integer i;
        // Zero-fill
        for (i = 0; i < 4096;  i = i+1) imem[i] = 32'h0000_0013; // NOP
        for (i = 0; i < 16384; i = i+1) dmem[i] = 32'd0;

        // Load program from hex file if specified
        if ($value$plusargs("PROG=%s", prog_file))
            $readmemh(prog_file, imem);
        else begin
            // Default smoke-test: hand-assembled RV32IM instructions
            //   addi  x1, x0, 10          -> x1 = 10
            imem[0] = 32'h00A0_0093;
            //   addi  x2, x0, 20          -> x2 = 20
            imem[1] = 32'h0140_0113;
            //   add   x3, x1, x2          -> x3 = 30
            imem[2] = 32'h0020_81B3;
            //   mul   x4, x1, x2          -> x4 = 200  (M-extension: funct7=0000001)
            imem[3] = 32'h0220_8233;
            //   addi  x10, x0, 0          -> x10 = 0  (pass code)
            imem[4] = 32'h0000_0513;
            //   addi  x17, x0, 93         -> x17 = 93 (exit syscall)
            imem[5] = 32'h05D0_0893;
            //   ecall
            imem[6] = 32'h0000_0073;
            //   Infinite loop (safety net)
            imem[7] = 32'hFFFF_FE6F; // jal x0, -4
        end
    end

    // -------------------------------------------------------------------------
    //  CPU instance
    // -------------------------------------------------------------------------
    wire [31:0] imem_addr, dmem_addr, dmem_wdata;
    wire [3:0]  dmem_we;
    wire        dmem_re;
    wire [31:0] dbg_pc;
    wire        trap;
    wire        halt;   // pulses when ECALL reaches WB

    // Instruction memory read (async)
    wire [31:0] imem_data = imem[imem_addr[15:2]];

    // Data memory read (async)
    reg  [31:0] dmem_rdata_r;
    wire [31:0] dmem_rdata;

    // MMIO decode
    wire        is_uart  = (dmem_addr == `ADDR_UART);
    wire        is_dmem  = !is_uart;

    assign dmem_rdata = is_dmem ? dmem[dmem_addr[17:2]] : 32'd0;

    rv32im_cpu dut (
        .clk        (clk),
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

    // -------------------------------------------------------------------------
    //  Data memory write (byte-enable)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (|dmem_we && is_dmem) begin
            if (dmem_we[0]) dmem[dmem_addr[17:2]][ 7: 0] <= dmem_wdata[ 7: 0];
            if (dmem_we[1]) dmem[dmem_addr[17:2]][15: 8] <= dmem_wdata[15: 8];
            if (dmem_we[2]) dmem[dmem_addr[17:2]][23:16] <= dmem_wdata[23:16];
            if (dmem_we[3]) dmem[dmem_addr[17:2]][31:24] <= dmem_wdata[31:24];
        end
    end

    // -------------------------------------------------------------------------
    //  UART output at 0x4000_0000 — print character to console
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (|dmem_we && is_uart)
            $write("%c", dmem_wdata[7:0]);
    end

    // -------------------------------------------------------------------------
    //  ECALL handler — fires when ECALL reaches WB stage (halt pulse)
    //  riscv-tests convention: a7(x17)=93 is exit; a0(x10)=0 means PASS.
    // -------------------------------------------------------------------------
    wire [31:0] reg_x3  = dut.u_regfile.regs[3];
    wire [31:0] reg_x4  = dut.u_regfile.regs[4];
    wire [31:0] reg_x10 = dut.u_regfile.regs[10];
    wire [31:0] reg_x17 = dut.u_regfile.regs[17];

    always @(posedge clk) begin
        if (halt) begin
            $display("");
            $display("=== ECALL/HALT at PC=%08h ===", dbg_pc);
            if (reg_x17 == 32'd93) begin   // exit syscall
                if (reg_x10 == 32'd0) begin
                    $display("  RESULT : PASS  (x10=0)");
                    $display("  x3 (add)= %0d  (expected 30)", reg_x3);
                    $display("  x4 (mul)= %0d  (expected 200)", reg_x4);
                end else begin
                    $display("  RESULT : FAIL  (x10=%0d)", reg_x10);
                end
            end else begin
                $display("  ECALL  : syscall x17=%0d", reg_x17);
            end
            $display("");
            $finish;
        end
    end

    // -------------------------------------------------------------------------
    //  Watchdog
    // -------------------------------------------------------------------------
    integer cycle_count = 0;
    always @(posedge clk) begin
        if (rst_n) begin
            cycle_count = cycle_count + 1;
            if (cycle_count >= 100_000) begin
                $display("TIMEOUT at %0d cycles, PC=%08h", cycle_count, dbg_pc);
                $finish;
            end
        end
    end

    // -------------------------------------------------------------------------
    //  VCD dump
    // -------------------------------------------------------------------------
    initial begin
        $dumpfile("tb_cpu.vcd");
        $dumpvars(0, tb_cpu);
    end

    // -------------------------------------------------------------------------
    //  Progress trace (optional — comment out for clean output)
    // -------------------------------------------------------------------------
    // always @(posedge clk)
    //     if (rst_n) $display("PC=%08h instr=%08h", dbg_pc, imem_data);

endmodule
