// =============================================================================
//  tb_rv32im_suite.v — Comprehensive RV32IM instruction test suite
//  Tests arithmetic, logic, shifts, compare, branches, jumps, loads/stores,
//  M-extension, and forwarding/hazard corner cases.
// =============================================================================
`timescale 1ns/1ps
`include "defines.vh"

module tb_rv32im_suite;

    // =========================================================================
    //  Clock + reset
    // =========================================================================
    reg clk = 0;  always #10 clk = ~clk;
    reg rst_n = 0;
    initial begin rst_n=0; repeat(5) @(posedge clk); rst_n=1; end

    // =========================================================================
    //  Memory
    // =========================================================================
    reg [31:0] imem [0:8191];
    reg [31:0] dmem [0:4095];
    integer idx;
    initial begin
        for (idx=0;idx<8192;idx=idx+1) imem[idx]=32'h0000_0013;
        for (idx=0;idx<4096;idx=idx+1) dmem[idx]=32'd0;
        build_program;
    end

    wire [31:0] imem_addr, dmem_addr, dmem_wdata;
    wire [3:0]  dmem_we;
    wire        dmem_re, trap, halt;
    wire [31:0] dbg_pc;
    wire [31:0] imem_data = imem[imem_addr[14:2]];
    wire is_uart = (dmem_addr == `ADDR_UART);
    wire [31:0] dmem_rdata = is_uart ? 32'd1 : dmem[dmem_addr[13:2]];

    always @(posedge clk)
        if (|dmem_we && !is_uart) begin
            if (dmem_we[0]) dmem[dmem_addr[13:2]][ 7: 0] <= dmem_wdata[ 7: 0];
            if (dmem_we[1]) dmem[dmem_addr[13:2]][15: 8] <= dmem_wdata[15: 8];
            if (dmem_we[2]) dmem[dmem_addr[13:2]][23:16] <= dmem_wdata[23:16];
            if (dmem_we[3]) dmem[dmem_addr[13:2]][31:24] <= dmem_wdata[31:24];
        end

    rv32im_cpu dut (
        .clk(clk), .rst_n(rst_n),
        .imem_ready(1'b1), .dmem_ready(1'b1),
        .imem_addr(imem_addr), .imem_data(imem_data),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata),
        .dmem_we(dmem_we), .dmem_re(dmem_re), .dmem_rdata(dmem_rdata),
        .dbg_pc(dbg_pc), .trap(trap), .trap_pc(), .halt(halt)
    );

    always @(posedge clk) begin
        if (halt) begin
            #1;
            if (dut.u_regfile.regs[10] == 0)
                $display("=== ALL TESTS PASSED (%0d tests) ===", dut.u_regfile.regs[28]);
            else begin
                $display("=== FAIL test #%0d  expected=0x%08h  got=0x%08h ===",
                    dut.u_regfile.regs[10],
                    dut.u_regfile.regs[29],
                    dut.u_regfile.regs[30]);
            end
            $finish;
        end
    end

    integer cyc = 0;
    always @(posedge clk) begin
        cyc = cyc+1;
        if (cyc > 1_000_000) begin
            $display("TIMEOUT at PC=%08h after %0d cycles", dbg_pc, cyc);
            $finish;
        end
    end

    initial begin $dumpfile("tb_suite.vcd"); $dumpvars(0,tb_rv32im_suite); end

    // =========================================================================
    //  Instruction encoding functions
    // =========================================================================
    function [31:0] R;
        input [6:0] f7; input [4:0] rs2,rs1; input [2:0] f3;
        input [4:0] rd; input [6:0] op;
        R = {f7,rs2,rs1,f3,rd,op};
    endfunction
    function [31:0] I;
        input [11:0] imm12; input [4:0] rs1; input [2:0] f3;
        input [4:0] rd; input [6:0] op;
        I = {imm12,rs1,f3,rd,op};
    endfunction
    function [31:0] S;
        input [11:0] imm; input [4:0] rs2,rs1; input [2:0] f3;
        S = {imm[11:5],rs2,rs1,f3,imm[4:0],7'b010_0011};
    endfunction
    function [31:0] B;
        input signed [12:0] imm; input [4:0] rs2,rs1; input [2:0] f3;
        B = {imm[12],imm[10:5],rs2,rs1,f3,imm[4:1],imm[11],7'b110_0011};
    endfunction
    function [31:0] U;
        input [19:0] imm20; input [4:0] rd; input [6:0] op;
        U = {imm20,rd,op};
    endfunction
    function [31:0] J;
        input signed [20:0] imm; input [4:0] rd;
        J = {imm[20],imm[10:1],imm[11],imm[19:12],rd,7'b110_1111};
    endfunction

    // Opcode + funct constants
    localparam OP=7'h33, OI=7'h13, LD=7'h03, ST=7'h23, BR=7'h63,
               LUI=7'h37, AUIPC=7'h17, JAL=7'h6F, JALR=7'h67, SYS=7'h73;
    localparam ADD=3'h0,SLL=3'h1,SLT=3'h2,SLTU=3'h3,XOR=3'h4,SR=3'h5,OR=3'h6,AND=3'h7;
    localparam BEQ=3'h0,BNE=3'h1,BLT=3'h4,BGE=3'h5,BLTU=3'h6,BGEU=3'h7;
    localparam LB=3'h0,LH=3'h1,LW=3'h2,LBU=3'h4,LHU=3'h5,SB=3'h0,SH=3'h1,SW=3'h2;

    // Register numbers
    localparam
        x0=0,x1=1,x2=2,x3=3,x4=4,x5=5,x6=6,x7=7,
        x8=8,x9=9,x10=10,x11=11,x12=12,x13=13,x14=14,x15=15,
        x16=16,x17=17,x28=28,x29=29,x30=30;

    // =========================================================================
    //  Program builder
    // =========================================================================
    integer pc;           // current word index
    integer tnum;         // current test number
    reg [31:0] tmp32;

    // ---- emit helpers -------------------------------------------------------
    task E; input [31:0] w; begin imem[pc]=w; pc=pc+1; end endtask
    task LI;  // addi rd, x0, imm12
        input [4:0] rd; input signed [11:0] imm;
        begin E(I(imm, x0, ADD, rd, OI)); end
    endtask
    task MV;  // addi rd, rs, 0
        input [4:0] rd,rs;
        begin E(I(12'd0, rs, ADD, rd, OI)); end
    endtask
    task NTEST; // start next test: t3=tnum
        begin tnum=tnum+1; LI(x28, tnum); end
    endtask

    // check: if x30 != x29 → fail (a0=tnum, jump to fail handler at word 2048)
    // Emits: BEQ x30,x29,+12  /  LI a0,tnum  /  JAL x0, fail
    task CHK;
        input dummy;
        reg signed [20:0] joff;
        begin
            E(B(13, x29, x30, BEQ));      // if equal skip fail
            LI(x10, tnum);                  // a0 = failing test#
            joff = (2048 - pc) * 4;
            E(J(joff, x0));                 // jal x0, FAIL
        end
    endtask

    task build_program;
        reg signed [20:0] joff;
        integer auipc_pc, jal_pc, lw_expected;
        begin
            pc=0; tnum=0;

            // sp = 0x0001_E000  (data BRAM mid-point, word-addressable)
            E(U(20'h0001E, x2, LUI));   // lui sp, 0x0001E → 0x0001E000

            // ================================================================
            // G1: Arithmetic
            // ================================================================
            NTEST; // 1: ADD
            LI(x1, 15); LI(x2, 27);
            E(R(7'h00,x2,x1,ADD,x3,OP)); // add x3,x1,x2 = 42
            LI(x29,42); MV(x30,x3); CHK(0);

            NTEST; // 2: SUB
            LI(x1, 100); LI(x2, 37);
            E(R(7'h20,x2,x1,ADD,x3,OP)); // sub x3,x1,x2 = 63
            LI(x29,63); MV(x30,x3); CHK(0);

            NTEST; // 3: ADDI negative
            LI(x1, 50);
            E(I(-10, x1, ADD, x3, OI));  // addi x3,x1,-10 = 40
            LI(x29,40); MV(x30,x3); CHK(0);

            NTEST; // 4: LUI
            E(U(20'hDEAD0, x3, LUI));   // x3 = 0xDEAD0000
            E(U(20'hDEAD0, x29,LUI));
            MV(x30,x3); CHK(0);

            NTEST; // 5: AUIPC — double-auipc trick to avoid needing known PC
            // Emit AUIPC x3 then AUIPC x29 (x29 = x3 + 4). Subtract 4 → x29 = x3.
            E(U(20'd0, x3,  AUIPC));          // x3  = PC_A
            E(U(20'd0, x29, AUIPC));           // x29 = PC_A + 4
            E(I(-4, x29, ADD, x29, OI));       // x29 = PC_A
            MV(x30, x3); CHK(0);               // x30 = x3 = PC_A; compare

            // ================================================================
            // G2: Logic
            // ================================================================
            NTEST; // 6: AND
            LI(x1, 12'hF0); LI(x2, 12'h3C);
            E(R(7'h00,x2,x1,AND,x3,OP)); // 0xF0 & 0x3C = 0x30
            LI(x29,12'h30); MV(x30,x3); CHK(0);

            NTEST; // 7: OR
            LI(x1, 12'hF0); LI(x2, 12'h0F);
            E(R(7'h00,x2,x1,OR,x3,OP));  // 0xFF
            LI(x29,12'hFF); MV(x30,x3); CHK(0);

            NTEST; // 8: XOR
            LI(x1, 12'hFF); LI(x2, 12'hF0);
            E(R(7'h00,x2,x1,XOR,x3,OP)); // 0x0F
            LI(x29,12'h0F); MV(x30,x3); CHK(0);

            NTEST; // 9: ANDI
            LI(x1, 12'hFF);
            E(I(12'h0F, x1, AND, x3, OI));
            LI(x29,12'h0F); MV(x30,x3); CHK(0);

            NTEST; // 10: ORI
            LI(x1, 12'hF0);
            E(I(12'h0F, x1, OR, x3, OI));
            LI(x29,12'hFF); MV(x30,x3); CHK(0);

            NTEST; // 11: XORI
            LI(x1, 12'hAA);
            E(I(12'h55, x1, XOR, x3, OI));
            LI(x29,12'hFF); MV(x30,x3); CHK(0);

            // ================================================================
            // G3: Shifts
            // ================================================================
            NTEST; // 12: SLL
            LI(x1,1); LI(x2,8);
            E(R(7'h00,x2,x1,SLL,x3,OP));
            LI(x29,256); MV(x30,x3); CHK(0);

            NTEST; // 13: SLLI
            LI(x1,1);
            E(I({7'h00,5'd4},x1,SLL,x3,OI));  // slli x3,x1,4
            LI(x29,16); MV(x30,x3); CHK(0);

            NTEST; // 14: SRL
            LI(x1,128); LI(x2,2);
            E(R(7'h00,x2,x1,SR,x3,OP));  // 128>>2=32
            LI(x29,32); MV(x30,x3); CHK(0);

            NTEST; // 15: SRLI
            LI(x1,64);
            E(I({7'h00,5'd3},x1,SR,x3,OI));  // srli x3,x1,3 = 8
            LI(x29,8); MV(x30,x3); CHK(0);

            NTEST; // 16: SRA — shift of negative value
            LI(x1,-4);                              // 0xFFFFFFFC
            LI(x2,1);
            E(R(7'h20,x2,x1,SR,x3,OP));            // sra: 0xFFFFFFFE = -2
            LI(x29,-2); MV(x30,x3); CHK(0);

            NTEST; // 17: SRAI
            LI(x1,-8);
            E(I({7'h20,5'd2},x1,SR,x3,OI));        // srai x3,x1,2 = -2
            LI(x29,-2); MV(x30,x3); CHK(0);

            // ================================================================
            // G4: Compare
            // ================================================================
            NTEST; // 18: SLT signed — negative < positive
            LI(x1,-1); LI(x2,1);
            E(R(7'h00,x2,x1,SLT,x3,OP));
            LI(x29,1); MV(x30,x3); CHK(0);

            NTEST; // 19: SLT not taken
            LI(x1,5); LI(x2,3);
            E(R(7'h00,x2,x1,SLT,x3,OP));  // 5 < 3 = 0
            LI(x29,0); MV(x30,x3); CHK(0);

            NTEST; // 20: SLTU — large unsigned not less than small
            LI(x1,-1);  // 0xFFFFFFFF unsigned
            LI(x2,1);
            E(R(7'h00,x2,x1,SLTU,x3,OP));  // 0xFFFFFFFF <u 1 = 0
            LI(x29,0); MV(x30,x3); CHK(0);

            NTEST; // 21: SLTI
            LI(x1,5);
            E(I(10, x1, SLT, x3, OI));  // 5 < 10 = 1
            LI(x29,1); MV(x30,x3); CHK(0);

            NTEST; // 22: SLTIU
            LI(x1,3);
            E(I(10, x1, SLTU, x3, OI));  // 3 <u 10 = 1
            LI(x29,1); MV(x30,x3); CHK(0);

            // ================================================================
            // G5: Branches
            // ================================================================
            NTEST; // 23: BEQ taken
            LI(x1,7); LI(x2,7);
            E(B(12, x2, x1, BEQ));  // taken → skip li x3,0
            LI(x3,0); E(J(8,x0));   // not-taken path
            LI(x3,1);                // taken lands here
            LI(x29,1); MV(x30,x3); CHK(0);

            NTEST; // 24: BEQ not taken
            LI(x1,1); LI(x2,2);
            E(B(12, x2, x1, BEQ));  // not taken
            LI(x3,1); E(J(8,x0));   // falls through → x3=1
            LI(x3,0);
            LI(x29,1); MV(x30,x3); CHK(0);

            NTEST; // 25: BNE taken
            LI(x1,3); LI(x2,4);
            E(B(12, x2, x1, BNE));
            LI(x3,0); E(J(8,x0));
            LI(x3,1);
            LI(x29,1); MV(x30,x3); CHK(0);

            NTEST; // 26: BLT signed taken
            LI(x1,-5); LI(x2,2);
            E(B(12, x2, x1, BLT));  // -5 < 2 → taken
            LI(x3,0); E(J(8,x0));
            LI(x3,1);
            LI(x29,1); MV(x30,x3); CHK(0);

            NTEST; // 27: BGE taken (equal)
            LI(x1,9); LI(x2,9);
            E(B(12, x2, x1, BGE));  // 9>=9 → taken
            LI(x3,0); E(J(8,x0));
            LI(x3,1);
            LI(x29,1); MV(x30,x3); CHK(0);

            NTEST; // 28: BLTU taken (small unsigned < large)
            LI(x1,2); LI(x2,-1);    // x2=0xFFFFFFFF unsigned
            E(B(12, x2, x1, BLTU)); // 2 <u 0xFFFF = taken
            LI(x3,0); E(J(8,x0));
            LI(x3,1);
            LI(x29,1); MV(x30,x3); CHK(0);

            NTEST; // 29: BGEU not taken
            LI(x1,1); LI(x2,-1);   // 1 >=u 0xFFFFFFFF? No → not taken
            E(B(12, x2, x1, BGEU));
            LI(x3,1); E(J(8,x0));  // falls through
            LI(x3,0);
            LI(x29,1); MV(x30,x3); CHK(0);

            // ================================================================
            // G6: Jumps
            // ================================================================
            NTEST; // 30: JAL — check link register = PC+4
            jal_pc = pc*4;
            E(J(12, x1));           // jal x1, +12  (skips 2 LIs; x1 = jal_pc+4)
            LI(x3,0); LI(x3,0);    // 2 skipped instructions
            // Landing here (jal_pc+12). Compute expected = jal_pc+4 via AUIPC:
            E(U(20'd0, x29, AUIPC));          // x29 = jal_pc+12 (this instr's PC)
            E(I(-12+4, x29, ADD, x29, OI));   // x29 = jal_pc+4
            MV(x30, x1); CHK(0);               // x30 = x1; should match

            NTEST; // 31: JALR — indirect jump through register
            E(U(20'd0, x5, AUIPC));            // x5 = PC of this AUIPC
            // JALR x0, x5, +20 → jump to x5+20; skips 3 LIs, lands on LI(x3,1)
            E(I(20, x5, ADD, x0, JALR));
            LI(x3,0); LI(x3,0); LI(x3,0);    // 3 skipped instructions
            LI(x3,1);                           // landing point
            LI(x29,1); MV(x30,x3); CHK(0);

            // ================================================================
            // G7: Loads + Stores
            // ================================================================
            // Restore x2 as base pointer (clobbered by earlier LI/arithmetic tests)
            // x2 = 0x0001E000
            E(U(20'h0001E, x2, LUI));   // lui x2, 0x0001E → 0x0001E000

            NTEST; // 32: SW + LW round-trip
            LI(x4, -77);
            E(S(12'd0, x4, x2, SW));        // sw x4, 0(sp)
            E(I(12'd0, x2, LW, x3, LD));    // lw x3, 0(sp)
            LI(x29,-77); MV(x30,x3); CHK(0);

            NTEST; // 33: SH + LH (sign-extend)
            LI(x4,-1);
            E(S(12'd4, x4, x2, SH));
            E(I(12'd4, x2, LH, x3, LD));    // lh sign-extends → 0xFFFFFFFF
            LI(x29,-1); MV(x30,x3); CHK(0);

            NTEST; // 34: SB + LB (sign-extend 0x80 → -128)
            LI(x4, 12'h80);
            E(S(12'd8, x4, x2, SB));
            E(I(12'd8, x2, LB, x3, LD));    // lb: 0x80 sign-ext = -128
            LI(x29,-128); MV(x30,x3); CHK(0);

            NTEST; // 35: LBU (zero-extend 0x80 → 128)
            E(I(12'd8, x2, LBU, x3, LD));   // lbu: 0x80 zero-ext = 128
            LI(x29,128); MV(x30,x3); CHK(0);

            NTEST; // 36: LHU (zero-extend 0xFFFF → 65535)
            LI(x4,-1);
            E(S(12'd12, x4, x2, SH));
            E(I(12'd12, x2, LHU, x3, LD));
            // t29 = 0x0000FFFF:  li -1 → 0xFFFFFFFF, slli 16, srli 16
            LI(x29,-1);
            E(I({7'h00,5'd16},x29,SLL,x29,OI));
            E(I({7'h00,5'd16},x29,SR, x29,OI));
            MV(x30,x3); CHK(0);

            // ================================================================
            // G8: M-extension  (funct7=0x01)
            //   funct3: MUL=000 MULH=001 MULHSU=010 MULHU=011
            //           DIV=100 DIVU=101 REM=110   REMU=111
            // ================================================================
            NTEST; // 37: MUL (funct3=000=ADD)
            LI(x1,7); LI(x2,8);
            E(R(7'h01,x2,x1,3'h0,x3,OP));   // mul  x3,x1,x2 = 56
            LI(x29,56); MV(x30,x3); CHK(0);

            NTEST; // 38: MUL negative (funct3=000)
            LI(x1,-3); LI(x2,7);
            E(R(7'h01,x2,x1,3'h0,x3,OP));   // mul  x3 = -21
            LI(x29,-21); MV(x30,x3); CHK(0);

            NTEST; // 39: MULHU (funct3=011=SLTU)
            LI(x1,-1);                        // 0xFFFFFFFF
            E(R(7'h01,x1,x1,3'h3,x3,OP));   // mulhu x3,x1,x1 → 0xFFFFFFFE
            LI(x29,-2); MV(x30,x3); CHK(0);

            NTEST; // 40: DIV (funct3=100=XOR)
            LI(x1,100); LI(x2,7);
            E(R(7'h01,x2,x1,3'h4,x3,OP));   // div  x3,100,7 = 14
            LI(x29,14); MV(x30,x3); CHK(0);

            NTEST; // 41: REM (funct3=110=OR)
            E(R(7'h01,x2,x1,3'h6,x3,OP));   // rem  x3,100,7 = 2
            LI(x29,2); MV(x30,x3); CHK(0);

            NTEST; // 42: DIV by zero → -1 (funct3=100)
            LI(x1,55); LI(x2,0);
            E(R(7'h01,x2,x1,3'h4,x3,OP));   // div  x3,55,0 → -1
            LI(x29,-1); MV(x30,x3); CHK(0);

            NTEST; // 43: REM by zero → dividend (funct3=110)
            E(R(7'h01,x2,x1,3'h6,x3,OP));   // rem  x3,55,0 → 55
            LI(x29,55); MV(x30,x3); CHK(0);

            NTEST; // 44: DIVU (funct3=101=SR)
            LI(x1,-1); LI(x2,2);             // 0xFFFFFFFF /u 2 = 0x7FFFFFFF
            E(R(7'h01,x2,x1,3'h5,x3,OP));   // divu x3,0xFFFFFFFF,2
            LI(x29,-1);
            E(I({7'h00,5'd1},x29,SR,x29,OI)); // srli x29,x29,1 = 0x7FFFFFFF
            MV(x30,x3); CHK(0);

            NTEST; // 45: REMU (funct3=111=AND)
            LI(x1,17); LI(x2,5);
            E(R(7'h01,x2,x1,3'h7,x3,OP));   // remu x3,17,5 = 2
            LI(x29,2); MV(x30,x3); CHK(0);

            // ================================================================
            // G9: Hazard / Forwarding
            // ================================================================
            // Restore x2 base for memory ops (clobbered in M-ext tests)
            E(U(20'h0001E, x2, LUI));

            NTEST; // 46: EX→EX forwarding chain
            LI(x1,1);
            E(I(1,x1,ADD,x2,OI));   // x2=2
            E(I(1,x2,ADD,x3,OI));   // x3=3 (EX→EX forward)
            E(I(1,x3,ADD,x4,OI));   // x4=4 (EX→EX forward)
            LI(x29,4); MV(x30,x4); CHK(0);

            // Restore x2 again after being clobbered above
            E(U(20'h0001E, x2, LUI));

            NTEST; // 47: Load-use stall (MEM→EX)
            LI(x4,77);
            E(S(12'd20, x4, x2, SW));       // sw 77 to mem[x2+20]
            E(I(12'd20, x2, LW, x1, LD));   // lw x1  ← load
            E(I(1, x1, ADD, x3, OI));        // addi x3,x1,1 = 78  (stall inserted)
            LI(x29,78); MV(x30,x3); CHK(0);

            NTEST; // 48: WB→ID write-before-read in regfile
            LI(x1,200);
            E(I(50, x1, ADD, x2, OI));  // x2=250  (WB writes)
            E(I(1,  x2, ADD, x3, OI));  // x3=251  (ID reads x2 same cycle WB writes)
            LI(x29,251); MV(x30,x3); CHK(0);

            // ================================================================
            // EPILOG — exit PASS
            // ================================================================
            LI(x28, tnum);    // t3 = total tests run
            LI(x10, 0);       // a0 = 0 → PASS
            LI(x17, 93);      // a7 = 93 → exit
            E(32'h0000_0073); // ecall

            // ================================================================
            // FAIL handler at word 2048 (byte 0x2000)
            // a0 already set to failing test#
            // ================================================================
            pc = 2048;
            LI(x17, 93);
            E(32'h0000_0073);  // ecall

            $display("[suite] %0d tests assembled (%0d words)", tnum, pc);
        end
    endtask

endmodule
