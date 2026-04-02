// =============================================================================
//  rv32im_decode.v — Full RV32IM combinational instruction decoder
//
//  Input : 32-bit instruction word
//  Output: all control signals consumed by the ID/EX pipeline register.
//
//  Covers: R / I / S / B / U / J  types, M-extension, SYSTEM (ECALL/EBREAK).
//  FENCE treated as NOP (correct for single-core).
// =============================================================================
`include "defines.vh"

module rv32im_decode (
    input  wire [31:0] instr,

    // Register addresses
    output wire [4:0]  rs1_addr,
    output wire [4:0]  rs2_addr,
    output wire [4:0]  rd_addr,

    // Sign-extended immediate
    output reg  [31:0] imm,

    // ALU control
    output reg  [4:0]  alu_op,
    output wire        alu_src_a,    // 0 = rs1,  1 = PC  (AUIPC)
    output wire        alu_src_b,    // 0 = rs2,  1 = imm

    // Memory
    output wire        mem_read,     // load instruction
    output wire        mem_write,    // store instruction
    output wire [2:0]  mem_funct3,   // size + sign (passes funct3 through)

    // Write-back
    output wire        reg_write,
    output wire [1:0]  result_src,   // RES_ALU / RES_MEM / RES_PC4

    // Control flow
    output wire        branch,       // conditional branch
    output wire        jump,         // JAL or JALR (unconditional)
    output wire        is_jalr,      // disambiguate JALR from JAL

    // Exception
    output wire        ecall,        // ECALL instruction
    output wire        illegal       // unrecognised opcode
);

    // -------------------------------------------------------------------------
    //  Field extraction
    // -------------------------------------------------------------------------
    wire [6:0] opcode  = instr[6:0];
    wire [2:0] funct3  = instr[14:12];
    wire [6:0] funct7  = instr[31:25];
    wire       f7b5    = instr[30];   // funct7[5] — distinguishes SUB/SRA from ADD/SRL
    wire       mext    = (funct7 == 7'b000_0001);   // M-extension marker

    assign rs1_addr   = instr[19:15];
    assign rs2_addr   = instr[24:20];
    assign rd_addr    = instr[11:7];
    assign mem_funct3 = funct3;

    // -------------------------------------------------------------------------
    //  Immediate generation — all five types + zero-extended (SYSTEM CSR zimm)
    // -------------------------------------------------------------------------
    wire [31:0] imm_i = {{20{instr[31]}}, instr[31:20]};
    wire [31:0] imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
    wire [31:0] imm_b = {{19{instr[31]}}, instr[31], instr[7],
                          instr[30:25], instr[11:8], 1'b0};
    wire [31:0] imm_u = {instr[31:12], 12'b0};
    wire [31:0] imm_j = {{11{instr[31]}}, instr[31], instr[19:12],
                          instr[20], instr[30:21], 1'b0};

    always @(*) begin
        case (opcode)
            `OPCODE_LOAD,
            `OPCODE_OP_IMM,
            `OPCODE_JALR,
            `OPCODE_SYSTEM:   imm = imm_i;
            `OPCODE_STORE:    imm = imm_s;
            `OPCODE_BRANCH:   imm = imm_b;
            `OPCODE_LUI,
            `OPCODE_AUIPC:    imm = imm_u;
            `OPCODE_JAL:      imm = imm_j;
            default:          imm = 32'd0;
        endcase
    end

    // -------------------------------------------------------------------------
    //  ALU operand-A source
    //  AUIPC adds PC + upper-immediate, so we feed the PC into A.
    // -------------------------------------------------------------------------
    assign alu_src_a = (opcode == `OPCODE_AUIPC) ? `SRCA_PC : `SRCA_RS1;

    // -------------------------------------------------------------------------
    //  ALU operand-B source
    //  R-type uses rs2; everything else uses the decoded immediate.
    // -------------------------------------------------------------------------
    assign alu_src_b = (opcode == `OPCODE_OP) ? 1'b0 : 1'b1;

    // -------------------------------------------------------------------------
    //  ALU operation decode
    // -------------------------------------------------------------------------
    always @(*) begin
        alu_op = `ALU_ADD;   // safe default (also correct for LOAD/STORE/JALR)
        case (opcode)
            `OPCODE_LUI:   alu_op = `ALU_PASSB;
            `OPCODE_AUIPC: alu_op = `ALU_ADD;   // PC + imm_u

            `OPCODE_OP_IMM: begin
                case (funct3)
                    `F3_ADD_SUB: alu_op = `ALU_ADD;             // ADDI
                    `F3_SLL:     alu_op = `ALU_SLL;
                    `F3_SLT:     alu_op = `ALU_SLT;
                    `F3_SLTU:    alu_op = `ALU_SLTU;
                    `F3_XOR:     alu_op = `ALU_XOR;
                    `F3_SRL_SRA: alu_op = f7b5 ? `ALU_SRA : `ALU_SRL;
                    `F3_OR:      alu_op = `ALU_OR;
                    `F3_AND:     alu_op = `ALU_AND;
                    default:     alu_op = `ALU_ADD;
                endcase
            end

            `OPCODE_OP: begin
                if (mext) begin
                    // RV32M
                    case (funct3)
                        `F3_MUL:    alu_op = `ALU_MUL;
                        `F3_MULH:   alu_op = `ALU_MULH;
                        `F3_MULHSU: alu_op = `ALU_MULHSU;
                        `F3_MULHU:  alu_op = `ALU_MULHU;
                        `F3_DIV:    alu_op = `ALU_DIV;
                        `F3_DIVU:   alu_op = `ALU_DIVU;
                        `F3_REM:    alu_op = `ALU_REM;
                        `F3_REMU:   alu_op = `ALU_REMU;
                        default:    alu_op = `ALU_ADD;
                    endcase
                end else begin
                    // RV32I
                    case (funct3)
                        `F3_ADD_SUB: alu_op = f7b5 ? `ALU_SUB : `ALU_ADD;
                        `F3_SLL:     alu_op = `ALU_SLL;
                        `F3_SLT:     alu_op = `ALU_SLT;
                        `F3_SLTU:    alu_op = `ALU_SLTU;
                        `F3_XOR:     alu_op = `ALU_XOR;
                        `F3_SRL_SRA: alu_op = f7b5 ? `ALU_SRA : `ALU_SRL;
                        `F3_OR:      alu_op = `ALU_OR;
                        `F3_AND:     alu_op = `ALU_AND;
                        default:     alu_op = `ALU_ADD;
                    endcase
                end
            end

            // LOAD / STORE / JALR / BRANCH / JAL: all use ADD (rs1+imm or PC+imm)
            default: alu_op = `ALU_ADD;
        endcase
    end

    // -------------------------------------------------------------------------
    //  Control signals
    // -------------------------------------------------------------------------
    assign mem_read  = (opcode == `OPCODE_LOAD);
    assign mem_write = (opcode == `OPCODE_STORE);

    assign reg_write = (opcode == `OPCODE_OP)     ||
                       (opcode == `OPCODE_OP_IMM) ||
                       (opcode == `OPCODE_LOAD)   ||
                       (opcode == `OPCODE_LUI)    ||
                       (opcode == `OPCODE_AUIPC)  ||
                       (opcode == `OPCODE_JAL)    ||
                       (opcode == `OPCODE_JALR);

    assign result_src = (opcode == `OPCODE_LOAD)             ? `RES_MEM :
                        (opcode == `OPCODE_JAL ||
                         opcode == `OPCODE_JALR)              ? `RES_PC4 :
                                                                `RES_ALU;

    assign branch  = (opcode == `OPCODE_BRANCH);
    assign jump    = (opcode == `OPCODE_JAL) || (opcode == `OPCODE_JALR);
    assign is_jalr = (opcode == `OPCODE_JALR);

    // ECALL: SYSTEM opcode, funct12=0 (instr[31:20]=0), rs1=0, rd=0
    assign ecall = (opcode == `OPCODE_SYSTEM) && (instr[31:20] == 12'b0);

    // Anything we don't recognise is illegal
    assign illegal = ~(opcode == `OPCODE_LOAD     ||
                       opcode == `OPCODE_STORE    ||
                       opcode == `OPCODE_OP       ||
                       opcode == `OPCODE_OP_IMM   ||
                       opcode == `OPCODE_BRANCH   ||
                       opcode == `OPCODE_JAL      ||
                       opcode == `OPCODE_JALR     ||
                       opcode == `OPCODE_LUI      ||
                       opcode == `OPCODE_AUIPC    ||
                       opcode == `OPCODE_SYSTEM   ||
                       opcode == `OPCODE_MISC_MEM);

endmodule
