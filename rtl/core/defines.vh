`ifndef DEFINES_VH
`define DEFINES_VH
// =============================================================================
//  defines.vh — RV32IM global constants
//  All opcodes, funct3/7, ALU ops, pipeline control encodings.
// =============================================================================

// ---------------------------------------------------------------------------
//  RV32IM Opcode map (instr[6:0])
// ---------------------------------------------------------------------------
`define OPCODE_LOAD      7'b0000011   // LB LH LW LBU LHU
`define OPCODE_MISC_MEM  7'b0001111   // FENCE (treat as NOP)
`define OPCODE_OP_IMM    7'b0010011   // ADDI SLTI SLTIU XORI ORI ANDI SLLI SRLI SRAI
`define OPCODE_AUIPC     7'b0010111   // AUIPC
`define OPCODE_STORE     7'b0100011   // SB SH SW
`define OPCODE_OP        7'b0110011   // ADD SUB SLL SLT SLTU XOR SRL SRA OR AND | M-ext
`define OPCODE_LUI       7'b0110111   // LUI
`define OPCODE_BRANCH    7'b1100011   // BEQ BNE BLT BGE BLTU BGEU
`define OPCODE_JALR      7'b1100111   // JALR
`define OPCODE_JAL       7'b1101111   // JAL
`define OPCODE_SYSTEM    7'b1110011   // ECALL EBREAK CSR*

// ---------------------------------------------------------------------------
//  funct3 — Branch
// ---------------------------------------------------------------------------
`define F3_BEQ    3'b000
`define F3_BNE    3'b001
`define F3_BLT    3'b100
`define F3_BGE    3'b101
`define F3_BLTU   3'b110
`define F3_BGEU   3'b111

// ---------------------------------------------------------------------------
//  funct3 — Load / Store (size + signedness)
// ---------------------------------------------------------------------------
`define F3_LB     3'b000
`define F3_LH     3'b001
`define F3_LW     3'b010
`define F3_LBU    3'b100
`define F3_LHU    3'b101
`define F3_SB     3'b000
`define F3_SH     3'b001
`define F3_SW     3'b010

// ---------------------------------------------------------------------------
//  funct3 — Integer ALU ops (shared OP / OP-IMM)
// ---------------------------------------------------------------------------
`define F3_ADD_SUB  3'b000
`define F3_SLL      3'b001
`define F3_SLT      3'b010
`define F3_SLTU     3'b011
`define F3_XOR      3'b100
`define F3_SRL_SRA  3'b101
`define F3_OR       3'b110
`define F3_AND      3'b111

// ---------------------------------------------------------------------------
//  funct3 — M extension (funct7 = 7'b0000001)
// ---------------------------------------------------------------------------
`define F3_MUL      3'b000
`define F3_MULH     3'b001
`define F3_MULHSU   3'b010
`define F3_MULHU    3'b011
`define F3_DIV      3'b100
`define F3_DIVU     3'b101
`define F3_REM      3'b110
`define F3_REMU     3'b111

// ---------------------------------------------------------------------------
//  ALU operation encoding  [4:0]
// ---------------------------------------------------------------------------
`define ALU_ADD     5'd0
`define ALU_SUB     5'd1
`define ALU_SLL     5'd2
`define ALU_SLT     5'd3
`define ALU_SLTU    5'd4
`define ALU_XOR     5'd5
`define ALU_SRL     5'd6
`define ALU_SRA     5'd7
`define ALU_OR      5'd8
`define ALU_AND     5'd9
// M-extension
`define ALU_MUL     5'd10
`define ALU_MULH    5'd11
`define ALU_MULHSU  5'd12
`define ALU_MULHU   5'd13
`define ALU_DIV     5'd14
`define ALU_DIVU    5'd15
`define ALU_REM     5'd16
`define ALU_REMU    5'd17
// Miscellaneous pass-throughs
`define ALU_PASSB   5'd18   // LUI  : result = B (upper imm)
`define ALU_NOP     5'd31   // safe no-op default

// ---------------------------------------------------------------------------
//  ALU operand-A source  (EX stage mux)
// ---------------------------------------------------------------------------
`define SRCA_RS1    1'b0    // normal register value
`define SRCA_PC     1'b1    // PC (for AUIPC)

// ---------------------------------------------------------------------------
//  Result-source select  (WB stage mux)
// ---------------------------------------------------------------------------
`define RES_ALU     2'b00   // ALU result
`define RES_MEM     2'b01   // Data memory read
`define RES_PC4     2'b10   // PC+4  (JAL / JALR link register)

// ---------------------------------------------------------------------------
//  Forwarding select  (EX operand muxes)
// ---------------------------------------------------------------------------
`define FWD_REGFILE 2'b00   // ID/EX register-file value
`define FWD_MEM     2'b01   // forward from EX/MEM result
`define FWD_WB      2'b10   // forward from MEM/WB result

// ---------------------------------------------------------------------------
//  Memory map
// ---------------------------------------------------------------------------
`define ADDR_ROM_BASE   32'h0000_0000
`define ADDR_ROM_END    32'h0000_0FFF   // 4 KB boot ROM (bram_rom_4k)
`define ADDR_BRAM_BASE  32'h0001_0000
`define ADDR_BRAM_END   32'h0001_1FFF   // 8 KB data BRAM (bram_data_8k)
`define ADDR_SDRAM_BASE 32'h2000_0000
`define ADDR_SDRAM_END  32'h207F_FFFF   // 8 MB SDRAM  (Doom heap)
`define ADDR_UART       32'h4000_0000   // UART TX / STATUS
`define ADDR_UART_RX    32'h4000_0004   // UART RX (read: {valid, data})
`define ADDR_GPIO       32'h4000_0010
`define ADDR_TIMER      32'h4000_0020
`define ADDR_VGA_PAL    32'h4000_0030   // VGA palette write
`define ADDR_SPI_DATA   32'h4000_0040   // SPI TX (write) / RX (read)
`define ADDR_SPI_STATUS 32'h4000_0044   // SPI status (bit 0 = busy)
`define ADDR_SPI_CLKDIV 32'h4000_0048   // SPI clock divider
`define ADDR_SPI_CS     32'h4000_004C   // SPI chip-select control
`define ADDR_VGA_FB     32'h5000_0000   // VGA frame-buffer in SDRAM

// ---------------------------------------------------------------------------
//  Reset / boot vector
// ---------------------------------------------------------------------------
`define RESET_ADDR      32'h0000_0000

`endif  // DEFINES_VH
