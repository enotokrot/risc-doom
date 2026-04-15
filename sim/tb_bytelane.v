// =============================================================================
//  tb_bytelane.v — Test sub-word loads at every byte offset
//
//  Stores 0xDEADBEEF at 0x10000, then loads each byte and halfword
//  from offsets 0–3, verifying correct lane selection and sign/zero extension.
//
//  Memory layout (little-endian):
//    addr+0 = 0xEF   addr+1 = 0xBE   addr+2 = 0xAD   addr+3 = 0xDE
//    word   = 0xDEADBEEF
// =============================================================================
`timescale 1ns/1ps
`include "defines.vh"

module tb_bytelane;

    reg clk = 0;
    always #10 clk = ~clk;

    reg rst_n = 0;
    initial begin
        rst_n = 0;
        repeat(4) @(posedge clk);
        rst_n = 1;
    end

    // Memory model (same as tb_cpu.v)
    reg [31:0] imem [0:4095];
    reg [31:0] dmem [0:16383];

    initial begin : load_program
        integer i;
        for (i = 0; i < 4096;  i = i+1) imem[i] = 32'h0000_0013; // NOP
        for (i = 0; i < 16384; i = i+1) dmem[i] = 32'd0;

        // --- Program ---
        // x1 = base address 0x10000
        // x2 = 0xDEADBEEF
        // SW x2, 0(x1)          → store word
        // Then load each byte/half at offsets 0–3 into x3–x14

        // ADDI x1, x0, 0x100    → x1 = 0x00000100 (base address in dmem range)
        imem[0]  = 32'h10000_093;
        // LUI x2, 0xDEADB       → x2 = 0xDEADB000
        imem[1]  = 32'hDEADB_137;
        // ADDI x2, x2, -273     → x2[11:0] = 0xEEF  (0xDEADB000 + 0xFFFFFEEF = 0xDEADAEEF... )
        // Actually: we need 0xDEADBEEF. 0xBEEF = -16657 signed 12-bit won't fit.
        // Use: LUI 0xDEADC (rounds up because 0xBEEF has bit 11 set), ADDI -0x111
        // 0xDEADC000 + (-0x4111) ... let me just use ORI approach.
        // Simpler: LUI x2, 0xDEADB; ORI won't work (12-bit).
        // Use two steps: LUI + ADDI with sign-extension compensation.
        // 0xDEADBEEF: upper 20 = 0xDEADC (because 0xEEF sign-extends to 0xFFFFFEEF, so +1 to upper)
        // Wait: 0xBEEF. bit11 = 1, so LUI needs 0xDEADC, ADDI needs 0xBEEF - 0x1000 = -0x111 = 0xEEF
        // 0xDEADC000 + 0xFFFFFEEF = 0xDEADBEEF ✓
        // LUI x2, 0xDEADC
        imem[1]  = 32'hDEADC_137;
        // ADDI x2, x2, 0xEEF  (sign-extended: -273 = 0xFFFFFEEF)
        imem[2]  = 32'hEEF10_113;  // imm=0xEEF, rs1=x2, funct3=000, rd=x2
        // SW x2, 0(x1)
        imem[3]  = 32'h0020A_023;   // imm=0, rs2=x2, rs1=x1, funct3=010 (SW), opcode=STORE

        // --- Byte loads (LB = signed, LBU = unsigned) ---
        // LBU x3, 0(x1)   → expect 0x000000EF
        imem[4]  = 32'h0000C_183;  // imm=0, rs1=x1, funct3=100(LBU), rd=x3
        // LBU x4, 1(x1)   → expect 0x000000BE
        imem[5]  = 32'h0010C_203;  // imm=1, rs1=x1, funct3=100(LBU), rd=x4
        // LBU x5, 2(x1)   → expect 0x000000AD
        imem[6]  = 32'h0020C_283;  // imm=2, rs1=x1, funct3=100(LBU), rd=x5
        // LBU x6, 3(x1)   → expect 0x000000DE
        imem[7]  = 32'h0030C_303;  // imm=3, rs1=x1, funct3=100(LBU), rd=x6

        // LB x7, 0(x1)    → expect 0xFFFFFFEF (sign-extended)
        imem[8]  = 32'h00008_383;  // imm=0, rs1=x1, funct3=000(LB), rd=x7
        // LB x8, 1(x1)    → expect 0xFFFFFFBE (sign-extended)
        imem[9]  = 32'h00108_403;  // imm=1, rs1=x1, funct3=000(LB), rd=x8
        // LB x9, 2(x1)    → expect 0xFFFFFFAD (sign-extended)
        imem[10] = 32'h00208_483;  // imm=2, rs1=x1, funct3=000(LB), rd=x9
        // LB x16, 3(x1)   → expect 0xFFFFFFDE (sign-extended)
        imem[11] = 32'h00308_803;  // imm=3, rs1=x1, funct3=000(LB), rd=x16

        // --- Halfword loads ---
        // LHU x11, 0(x1)  → expect 0x0000BEEF
        imem[12] = 32'h0000D_583;  // imm=0, rs1=x1, funct3=101(LHU), rd=x11
        // LHU x12, 2(x1)  → expect 0x0000DEAD
        imem[13] = 32'h0020D_603;  // imm=2, rs1=x1, funct3=101(LHU), rd=x12

        // LH x13, 0(x1)   → expect 0xFFFFBEEF (sign-extended)
        imem[14] = 32'h00009_683;  // imm=0, rs1=x1, funct3=001(LH), rd=x13
        // LH x14, 2(x1)   → expect 0xFFFFDEAD (sign-extended)
        imem[15] = 32'h00209_703;  // imm=2, rs1=x1, funct3=001(LH), rd=x14

        // LW x15, 0(x1)   → expect 0xDEADBEEF (full word, sanity check)
        imem[16] = 32'h0000A_783;  // imm=0, rs1=x1, funct3=010(LW), rd=x15

        // --- Exit ---
        // ADDI x17, x0, 93
        imem[17] = 32'h05D00_893;
        // ADDI x10, x0, 0  (PASS)
        imem[18] = 32'h00000_513;
        // ECALL
        imem[19] = 32'h00000_073;
    end

    // CPU instance
    wire [31:0] imem_addr, dmem_addr, dmem_wdata;
    wire [3:0]  dmem_we;
    wire        dmem_re;
    wire [31:0] dbg_pc;
    wire        trap, halt;

    wire [31:0] imem_data = imem[imem_addr[15:2]];
    wire [31:0] dmem_rdata = dmem[dmem_addr[17:2]];

    rv32im_cpu dut (
        .clk(clk), .rst_n(rst_n),
        .imem_ready(1'b1), .dmem_ready(1'b1),
        .imem_addr(imem_addr), .imem_data(imem_data),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_we(dmem_we), .dmem_re(dmem_re), .dmem_rdata(dmem_rdata),
        .dbg_pc(dbg_pc), .trap(trap), .trap_pc(), .halt(halt)
    );

    // Data memory write (byte-enable)
    always @(posedge clk) begin
        if (|dmem_we) begin
            if (dmem_we[0]) dmem[dmem_addr[17:2]][ 7: 0] <= dmem_wdata[ 7: 0];
            if (dmem_we[1]) dmem[dmem_addr[17:2]][15: 8] <= dmem_wdata[15: 8];
            if (dmem_we[2]) dmem[dmem_addr[17:2]][23:16] <= dmem_wdata[23:16];
            if (dmem_we[3]) dmem[dmem_addr[17:2]][31:24] <= dmem_wdata[31:24];
        end
    end

    // Register probes
    wire [31:0] r_x1  = dut.u_regfile.regs[1];
    wire [31:0] r_x2  = dut.u_regfile.regs[2];
    wire [31:0] r_x3  = dut.u_regfile.regs[3];
    wire [31:0] r_x4  = dut.u_regfile.regs[4];
    wire [31:0] r_x5  = dut.u_regfile.regs[5];
    wire [31:0] r_x6  = dut.u_regfile.regs[6];
    wire [31:0] r_x7  = dut.u_regfile.regs[7];
    wire [31:0] r_x8  = dut.u_regfile.regs[8];
    wire [31:0] r_x9  = dut.u_regfile.regs[9];
    wire [31:0] r_x10 = dut.u_regfile.regs[10];
    wire [31:0] r_x11 = dut.u_regfile.regs[11];
    wire [31:0] r_x12 = dut.u_regfile.regs[12];
    wire [31:0] r_x13 = dut.u_regfile.regs[13];
    wire [31:0] r_x14 = dut.u_regfile.regs[14];
    wire [31:0] r_x15 = dut.u_regfile.regs[15];
    wire [31:0] r_x16 = dut.u_regfile.regs[16];

    integer fail_count = 0;

    task check(input [127:0] name, input [31:0] got, input [31:0] expected);
        if (got !== expected) begin
            $display("  FAIL %-10s: got %08h, expected %08h", name, got, expected);
            fail_count = fail_count + 1;
        end else
            $display("  OK   %-10s: %08h", name, got);
    endtask

    always @(posedge clk) begin
        if (halt) begin
            $display("");
            $display("=== Byte-lane load test results ===");
            $display("  x2 (stored word) = %08h", r_x2);
            $display("");

            check("LBU +0", r_x3,  32'h0000_00EF);
            check("LBU +1", r_x4,  32'h0000_00BE);
            check("LBU +2", r_x5,  32'h0000_00AD);
            check("LBU +3", r_x6,  32'h0000_00DE);

            check("LB  +0", r_x7,  32'hFFFF_FFEF);
            check("LB  +1", r_x8,  32'hFFFF_FFBE);
            check("LB  +2", r_x9,  32'hFFFF_FFAD);
            check("LB  +3", r_x16, 32'hFFFF_FFDE);

            check("LHU +0", r_x11, 32'h0000_BEEF);
            check("LHU +2", r_x12, 32'h0000_DEAD);

            check("LH  +0", r_x13, 32'hFFFF_BEEF);
            check("LH  +2", r_x14, 32'hFFFF_DEAD);

            check("LW  +0", r_x15, 32'hDEAD_BEEF);

            $display("");
            if (fail_count == 0)
                $display("=== ALL 13 BYTE-LANE TESTS PASSED ===");
            else
                $display("=== %0d TESTS FAILED ===", fail_count);
            $display("");
            $finish;
        end
    end

    integer cycle_count = 0;
    always @(posedge clk) begin
        if (rst_n) begin
            cycle_count = cycle_count + 1;
            if (cycle_count >= 10_000) begin
                $display("TIMEOUT at %0d cycles", cycle_count);
                $finish;
            end
        end
    end

    initial begin
        $dumpfile("tb_bytelane.vcd");
        $dumpvars(0, tb_bytelane);
    end

endmodule
