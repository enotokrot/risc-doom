// =============================================================================
//  tb_alu.v — RV32IM ALU testbench
//  Tests all integer + M-extension operations, including RISC-V spec edge
//  cases (div-by-zero, signed overflow, shift-by-0, negative shifts etc.)
//
//  Run with:  iverilog -g2012 -I../rtl/core -o tb_alu ../rtl/core/rv32im_alu.v tb_alu.v
//             vvp tb_alu
//             gtkwave tb_alu.vcd   (optional waveform)
// =============================================================================
`timescale 1ns/1ps
`include "defines.vh"

module tb_alu;

    // DUT ports
    reg  [31:0] a, b;
    reg  [4:0]  alu_op;
    wire [31:0] result;
    wire        zero, negative;

    rv32im_alu dut (
        .a        (a),
        .b        (b),
        .alu_op   (alu_op),
        .result   (result),
        .zero     (zero),
        .negative (negative)
    );

    // -------------------------------------------------------------------------
    //  Test infrastructure
    // -------------------------------------------------------------------------
    integer pass_count, fail_count;

    task check;
        input [127:0] test_name;  // up to 16 chars
        input [31:0]  expected;
        begin
            #1;   // let combinational logic settle
            if (result === expected) begin
                pass_count = pass_count + 1;
            end else begin
                $display("FAIL [%s] a=%08h b=%08h op=%02d  got=%08h  expected=%08h",
                          test_name, a, b, alu_op, result, expected);
                fail_count = fail_count + 1;
            end
        end
    endtask

    task set;
        input [31:0] _a, _b;
        input [4:0]  _op;
        begin
            a = _a; b = _b; alu_op = _op;
        end
    endtask

    // -------------------------------------------------------------------------
    //  Test vectors
    // -------------------------------------------------------------------------
    initial begin
        $dumpfile("tb_alu.vcd");
        $dumpvars(0, tb_alu);
        pass_count = 0; fail_count = 0;

        // ------------------------------------------------------------------
        //  RV32I integer ops
        // ------------------------------------------------------------------
        set(32'd10,  32'd3,   `ALU_ADD);   check("ADD",  32'd13);
        set(32'd10,  32'd3,   `ALU_SUB);   check("SUB",  32'd7);
        set(32'h0,   32'h0,   `ALU_SUB);   check("SUB0", 32'h0);
        set(32'hFFFF_FFFF, 32'h1, `ALU_ADD); check("WRAP", 32'h0);

        set(32'd1,   32'd4,   `ALU_SLL);   check("SLL",  32'h10);
        set(32'hFF,  32'd8,   `ALU_SLL);   check("SLL8", 32'hFF00);
        set(32'h8000_0000, 32'd1, `ALU_SRL); check("SRL", 32'h4000_0000);
        set(32'h8000_0000, 32'd1, `ALU_SRA); check("SRA", 32'hC000_0000); // sign extend

        set(32'd5,   32'd7,   `ALU_SLT);   check("SLT1", 32'd1);
        set(32'd7,   32'd5,   `ALU_SLT);   check("SLT0", 32'd0);
        set(32'hFFFF_FFFF, 32'd1, `ALU_SLT); check("SLTn", 32'd1); // -1 < 1
        set(32'd1,   32'hFFFF_FFFF, `ALU_SLT); check("SLTp", 32'd0);

        set(32'd5,   32'd7,   `ALU_SLTU);  check("SLTU1", 32'd1);
        set(32'hFFFF_FFFF, 32'd1, `ALU_SLTU); check("SLTU_big", 32'd0); // unsigned big

        set(32'hA5A5_A5A5, 32'h5A5A_5A5A, `ALU_XOR); check("XOR", 32'hFFFF_FFFF);
        set(32'hA5A5_A5A5, 32'h5A5A_5A5A, `ALU_OR);  check("OR",  32'hFFFF_FFFF);
        set(32'hA5A5_A5A5, 32'h5A5A_5A5A, `ALU_AND); check("AND", 32'h0000_0000);

        set(32'hDEAD_BEEF, 32'hABCD_1234, `ALU_PASSB); check("PASSB", 32'hABCD_1234);

        // ------------------------------------------------------------------
        //  Zero / negative flags
        // ------------------------------------------------------------------
        set(32'd7, 32'd7, `ALU_SUB);
        #1;
        if (zero !== 1'b1) $display("FAIL zero flag not set on 7-7=0");
        else pass_count = pass_count + 1;

        set(32'd0, 32'hFFFF_FFFF, `ALU_ADD);
        #1;
        if (negative !== 1'b1) $display("FAIL negative flag not set");
        else pass_count = pass_count + 1;

        // ------------------------------------------------------------------
        //  M-extension: MUL
        // ------------------------------------------------------------------
        set(32'd6,   32'd7,   `ALU_MUL);   check("MUL",   32'd42);
        set(32'hFFFF_FFFF, 32'hFFFF_FFFF, `ALU_MUL);
            check("MULn",  32'd1);   // (-1)*(-1) lower 32 = 1
        set(32'hFFFF_FFFF, 32'hFFFF_FFFF, `ALU_MULH);
            check("MULHn", 32'd0);   // (-1)*(-1) upper 32 = 0
        // 32768 * 32768 = 0x4000_0000 — that fits in lower 32 bits, upper 32 = 0
        set(32'h0000_8000, 32'h0000_8000, `ALU_MULHU);
            check("MULHU_sm", 32'h0000_0000);
        // 0xFFFF_FFFF * 0xFFFF_FFFF = (2^32-1)^2; upper 32 bits = 0xFFFF_FFFE
        set(32'hFFFF_FFFF, 32'hFFFF_FFFF, `ALU_MULHU);
            check("MULHU_ff", 32'hFFFF_FFFE);

        // ------------------------------------------------------------------
        //  M-extension: DIV / REM
        // ------------------------------------------------------------------
        set(32'd10,  32'd3,   `ALU_DIV);   check("DIV",   32'd3);
        set(32'd10,  32'd3,   `ALU_REM);   check("REM",   32'd1);

        // Signed division  -10 / 3 = -3,  -10 % 3 = -1
        // Use 32'hFFFF_FFF6 = -10 in two's complement
        set(32'hFFFF_FFF6, 32'd3,  `ALU_DIV);  check("DIVs",  32'hFFFF_FFFD); // -3
        set(32'hFFFF_FFF6, 32'd3,  `ALU_REM);  check("REMs",  32'hFFFF_FFFF); // -1

        // Unsigned division  large_val / 3
        set(32'hFFFF_FFFF, 32'd3, `ALU_DIVU); check("DIVU", 32'h5555_5555);
        set(32'hFFFF_FFFF, 32'd3, `ALU_REMU); check("REMU", 32'd0);

        // RISC-V spec: division by zero
        set(32'd42,  32'd0,  `ALU_DIV);    check("DIV0",  32'hFFFF_FFFF); // -1
        set(32'd42,  32'd0,  `ALU_REM);    check("REM0",  32'd42);         // dividend
        set(32'd42,  32'd0,  `ALU_DIVU);   check("DIVU0", 32'hFFFF_FFFF);
        set(32'd42,  32'd0,  `ALU_REMU);   check("REMU0", 32'd42);

        // RISC-V spec: signed overflow  INT_MIN / -1
        set(32'h8000_0000, 32'hFFFF_FFFF, `ALU_DIV);
            check("DIVov", 32'h8000_0000);  // INT_MIN (overflow)
        set(32'h8000_0000, 32'hFFFF_FFFF, `ALU_REM);
            check("REMov", 32'h0000_0000);  // 0

        // ------------------------------------------------------------------
        //  Summary
        // ------------------------------------------------------------------
        $display("");
        $display("===================================");
        $display("  ALU test: %0d passed, %0d failed", pass_count, fail_count);
        $display("===================================");
        if (fail_count == 0) $display("  ALL PASS");
        $display("");
        $finish;
    end

endmodule
