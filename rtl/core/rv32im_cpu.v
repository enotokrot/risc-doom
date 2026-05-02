// =============================================================================
//  rv32im_cpu.v — 5-stage in-order RV32IM pipeline
//
//  Stages:   IF → ID → EX → MEM → WB
//  Features: full data forwarding, load-use stall, branch/jump flush (2 cyc)
//            complete RV32IM instruction set (including M-extension)
//
//  External memory interface is asynchronous (combinational read).
//  For BRAM synthesis, add a registered-address wrapper and accept the 1-cycle
//  read-latency at the IF stage (or use Quartus MegaWizard altsyncram in
//  "read during write: use new data" mode with OREG = 0).
//
//  Memory map is enforced in top.v, not here — the CPU just drives addresses.
// =============================================================================
`include "defines.vh"
`timescale 1ns/1ps

module rv32im_cpu (
    input  wire        clk,
    input  wire        rst_n,

    // ---- Memory-ready signals (from memory subsystem) --------------------
    input  wire        imem_ready,
    input  wire        dmem_ready,

    // ---- Instruction memory (async / combinational read) -----------------
    output wire [31:0] imem_addr,      // byte address (PC)
    input  wire [31:0] imem_data,      // instruction word

    // ---- Data memory (byte-enable write, combinational read) -------------
    output wire [31:0] dmem_addr,      // byte address
    output wire [31:0] dmem_wdata,     // write data (pre-shifted to word lanes)
    output wire [3:0]  dmem_we,        // byte-enable (1 = write that byte)
    output wire        dmem_re,        // read enable
    input  wire [31:0] dmem_rdata,     // read data (raw 32-bit word)

    // ---- Debug / trap interface ------------------------------------------
    output wire [31:0] dbg_pc,         // current IF stage PC
    output wire        trap,           // ECALL / EBREAK / illegal opcode
    output wire [31:0] trap_pc,        // PC of trapping instruction
    output wire        halt            // ECALL reached WB (riscv-tests exit)
);

    // =========================================================================
    //  IF STAGE — Instruction Fetch
    // =========================================================================

    reg  [31:0] pc;

    // Next-PC logic resolved in EX (see EX stage below)
    wire [31:0] pc_branch_target;   // from EX
    wire        pc_redirect;        // branch taken or jump

    wire haz_stall_pc, haz_stall_if_id;
    wire haz_flush_if_id, haz_flush_id_ex;
    wire stall_idex, stall_exmem, stall_memwb;

    // Fetch-halt override (driven below, after id_ecall / id_illegal exist)
    //
    // Only stall_pc is overridden here — IF/ID and ID/EX flushes are NOT
    // forced by fetch_halted.  Rationale: after ECALL/illegal has moved
    // past IF/ID into ID/EX, freezing PC is sufficient to prevent further
    // commits.  The imem_router returns a hard-coded NOP for unmapped
    // fetches, so any stray speculative fetches become architecturally
    // inert NOPs that flow harmlessly through the pipeline while the
    // trigger instruction drains to WB.
    wire fetch_halted;
    wire stall_pc    = haz_stall_pc    || fetch_halted;
    wire stall_if_id = haz_stall_if_id;
    wire flush_if_id = haz_flush_if_id;
    wire flush_id_ex = haz_flush_id_ex;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            pc <= `RESET_ADDR;
        else if (!stall_pc)
            pc <= pc_redirect ? pc_branch_target : pc + 32'd4;
    end

    assign imem_addr = pc;
    assign dbg_pc    = pc;

    // ---- IF/ID pipeline register -----------------------------------------
    reg [31:0] ifid_pc;
    reg [31:0] ifid_instr;
    reg        ifid_valid;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ifid_pc    <= 32'h0;
            ifid_instr <= 32'h0000_0013;
            ifid_valid <= 1'b0;
        end else if (flush_if_id) begin
            ifid_pc    <= 32'h0;
            ifid_instr <= 32'h0000_0013;
            ifid_valid <= 1'b0;
        end else if (!stall_if_id) begin
            ifid_pc    <= pc;
            ifid_instr <= imem_data;
            ifid_valid <= 1'b1;
        end
    end

    // =========================================================================
    //  ID STAGE — Instruction Decode + Register File Read
    // =========================================================================

    // Decoder outputs (combinational from IF/ID register)
    wire [4:0]  id_rs1_addr, id_rs2_addr, id_rd_addr;
    wire [31:0] id_imm;
    wire [4:0]  id_alu_op;
    wire        id_alu_src_a, id_alu_src_b;
    wire        id_mem_read, id_mem_write;
    wire [2:0]  id_mem_funct3;
    wire        id_reg_write;
    wire [1:0]  id_result_src;
    wire        id_branch, id_jump, id_is_jalr;
    wire        id_ecall;
    wire        id_illegal;

    rv32im_decode u_decode (
        .instr       (ifid_instr),
        .rs1_addr    (id_rs1_addr),
        .rs2_addr    (id_rs2_addr),
        .rd_addr     (id_rd_addr),
        .imm         (id_imm),
        .alu_op      (id_alu_op),
        .alu_src_a   (id_alu_src_a),
        .alu_src_b   (id_alu_src_b),
        .mem_read    (id_mem_read),
        .mem_write   (id_mem_write),
        .mem_funct3  (id_mem_funct3),
        .reg_write   (id_reg_write),
        .result_src  (id_result_src),
        .branch      (id_branch),
        .jump        (id_jump),
        .is_jalr     (id_is_jalr),
        .ecall       (id_ecall),
        .illegal     (id_illegal)
    );

    // Register file read (write-back happens at top of WB stage below)
    wire [31:0] id_rs1_data, id_rs2_data;

    // wb_ wires forward-declared here; driven at WB stage
    wire [4:0]  wb_rd_addr;
    wire [31:0] wb_rd_data;
    wire        wb_reg_write;

    rv32im_regfile u_regfile (
        .clk      (clk),
        .rs1_addr (id_rs1_addr),
        .rs1_data (id_rs1_data),
        .rs2_addr (id_rs2_addr),
        .rs2_data (id_rs2_data),
        .rd_addr  (wb_rd_addr),
        .rd_data  (wb_rd_data),
        .rd_we    (wb_reg_write)
    );

    // ---- ID/EX pipeline register -----------------------------------------
    reg [31:0] idex_pc;
    reg [31:0] idex_rs1_data, idex_rs2_data;
    reg [4:0]  idex_rs1_addr, idex_rs2_addr, idex_rd_addr;
    reg [31:0] idex_imm;
    reg [4:0]  idex_alu_op;
    reg        idex_alu_src_a, idex_alu_src_b;
    reg        idex_mem_read, idex_mem_write;
    reg [2:0]  idex_mem_funct3;
    reg        idex_reg_write;
    reg [1:0]  idex_result_src;
    reg        idex_branch, idex_jump, idex_is_jalr;
    reg        idex_ecall;

    // NOP bubble values (ADDI x0,x0,0 decoded)
    localparam NOP_ALU_OP    = `ALU_ADD;
    localparam NOP_REG_WRITE = 1'b0;
    localparam NOP_MEM_READ  = 1'b0;
    localparam NOP_MEM_WRITE = 1'b0;
    localparam NOP_BRANCH    = 1'b0;
    localparam NOP_JUMP      = 1'b0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            idex_pc          <= 32'd0;
            idex_rs1_data    <= 32'd0;
            idex_rs2_data    <= 32'd0;
            idex_rs1_addr    <= 5'd0;
            idex_rs2_addr    <= 5'd0;
            idex_rd_addr     <= 5'd0;
            idex_imm         <= 32'd0;
            idex_alu_op      <= NOP_ALU_OP;
            idex_alu_src_a   <= `SRCA_RS1;
            idex_alu_src_b   <= 1'b0;
            idex_mem_read    <= NOP_MEM_READ;
            idex_mem_write   <= NOP_MEM_WRITE;
            idex_mem_funct3  <= 3'd0;
            idex_reg_write   <= NOP_REG_WRITE;
            idex_result_src  <= `RES_ALU;
            idex_branch      <= NOP_BRANCH;
            idex_jump        <= NOP_JUMP;
            idex_is_jalr     <= 1'b0;
            idex_ecall       <= 1'b0;
        end else if (flush_id_ex) begin
            idex_pc          <= 32'd0;
            idex_rs1_data    <= 32'd0;
            idex_rs2_data    <= 32'd0;
            idex_rs1_addr    <= 5'd0;
            idex_rs2_addr    <= 5'd0;
            idex_rd_addr     <= 5'd0;
            idex_imm         <= 32'd0;
            idex_alu_op      <= NOP_ALU_OP;
            idex_alu_src_a   <= `SRCA_RS1;
            idex_alu_src_b   <= 1'b0;
            idex_mem_read    <= NOP_MEM_READ;
            idex_mem_write   <= NOP_MEM_WRITE;
            idex_mem_funct3  <= 3'd0;
            idex_reg_write   <= NOP_REG_WRITE;
            idex_result_src  <= `RES_ALU;
            idex_branch      <= NOP_BRANCH;
            idex_jump        <= NOP_JUMP;
            idex_is_jalr     <= 1'b0;
            idex_ecall       <= 1'b0;
        end else if (!stall_idex) begin
            idex_pc          <= ifid_pc;
            idex_rs1_data    <= id_rs1_data;
            idex_rs2_data    <= id_rs2_data;
            idex_rs1_addr    <= id_rs1_addr;
            idex_rs2_addr    <= id_rs2_addr;
            idex_rd_addr     <= id_rd_addr;
            idex_imm         <= id_imm;
            idex_alu_op      <= id_alu_op;
            idex_alu_src_a   <= id_alu_src_a;
            idex_alu_src_b   <= id_alu_src_b;
            idex_mem_read    <= id_mem_read;
            idex_mem_write   <= id_mem_write;
            idex_mem_funct3  <= id_mem_funct3;
            idex_reg_write   <= id_reg_write;
            idex_result_src  <= id_result_src;
            idex_branch      <= id_branch;
            idex_jump        <= id_jump;
            idex_is_jalr     <= id_is_jalr;
            idex_ecall       <= id_ecall;
        end
        // implicit else: hold current values (stall)
    end

    // =========================================================================
    //  EX STAGE — Execute
    // =========================================================================

    // ---- Forwarding mux selects ------------------------------------------
    wire [1:0] fwd_a, fwd_b;

    // Forward-declared MEM and WB signals for hazard / forwarding use
    wire [4:0]  exmem_rd_addr;
    wire        exmem_reg_write;
    wire [31:0] exmem_alu_result;
    // wb_rd_data and wb_reg_write already forward-declared above

    // ---- Hazard unit -------------------------------------------------------
    // ex_branch_taken, div_stall are resolved in EX stage below;
    // declared here to avoid implicit-wire warnings from forward references.
    wire ex_branch_taken;
    wire div_stall;

    rv32im_hazard u_hazard (
        // EX stage instruction
        .idex_rs1      (idex_rs1_addr),
        .idex_rs2      (idex_rs2_addr),
        .idex_rd       (idex_rd_addr),
        .idex_mem_read (idex_mem_read),
        // MEM stage
        .exmem_rd      (exmem_rd_addr),
        .exmem_reg_write(exmem_reg_write),
        // WB stage
        .memwb_rd      (wb_rd_addr),
        .memwb_reg_write(wb_reg_write),
        // ID stage (load-use)
        .ifid_rs1      (id_rs1_addr),
        .ifid_rs2      (id_rs2_addr),
        // Control hazard inputs resolved below
        .branch_taken  (ex_branch_taken),
        .jump          (idex_jump),
        // Memory-ready
        .imem_ready    (imem_ready),
        .dmem_ready    (dmem_ready),
        // Divider stall
        .div_stall     (div_stall),
        // Forwarding outputs
        .fwd_a         (fwd_a),
        .fwd_b         (fwd_b),
        // Pipeline controls
        .stall_pc      (haz_stall_pc),
        .stall_if_id   (haz_stall_if_id),
        .flush_id_ex   (haz_flush_id_ex),
        .flush_if_id   (haz_flush_if_id),
        .stall_idex    (stall_idex),
        .stall_exmem   (stall_exmem),
        .stall_memwb   (stall_memwb)
    );

    // =========================================================================
    //  FETCH HALT — freeze PC after ECALL / illegal instruction
    //
    //  Without this, the CPU keeps fetching for ~4 cycles after ECALL enters
    //  IF/ID (halt only fires when ECALL reaches WB).  PC walks past the end
    //  of loaded code into unmapped or uninitialized memory, polluting
    //  waveforms and risking undefined behaviour on silicon.
    //
    //  Latched on the clock edge right after the trigger instruction has
    //  actually advanced from IF/ID to ID/EX (!stall_if_id && !flush_id_ex),
    //  so memory stalls / branch flushes don't prematurely arm the halt.
    //  Once latched, fetch_halted drives stall_pc high and PC freezes at
    //  (trigger_pc + 8) — the two in-flight speculative fetches complete
    //  harmlessly (imem_router returns NOP for unmapped addresses), and the
    //  trigger drains through EX/MEM → WB where halt fires.
    // =========================================================================
    reg fetch_halted_r;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            fetch_halted_r <= 1'b0;
        else if ((id_ecall || id_illegal)
                 && ifid_valid
                 && !haz_stall_if_id
                 && !haz_flush_id_ex)
            fetch_halted_r <= 1'b1;
    end
    assign fetch_halted = fetch_halted_r;

    // =========================================================================
    //  TRAP — latched on illegal instruction detection in ID
    //
    //  Captures the PC of the first illegal instruction seen. Stays high
    //  until reset. Lets testbenches and debuggers observe decoder faults.
    // =========================================================================
    reg        trap_r;
    reg [31:0] trap_pc_r;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            trap_r    <= 1'b0;
            trap_pc_r <= 32'h0;
        end else if (id_illegal
                     && ifid_valid
                     && !haz_stall_if_id
                     && !haz_flush_id_ex
                     && !trap_r) begin
            trap_r    <= 1'b1;
            trap_pc_r <= ifid_pc;
        end
    end

    // ---- Operand A (rs1 or PC) with forwarding ---------------------------
    wire [31:0] rs1_fwd = (fwd_a == `FWD_MEM) ? exmem_alu_result :
                          (fwd_a == `FWD_WB)  ? wb_rd_data       :
                                                 idex_rs1_data;

    wire [31:0] rs2_fwd = (fwd_b == `FWD_MEM) ? exmem_alu_result :
                          (fwd_b == `FWD_WB)  ? wb_rd_data       :
                                                 idex_rs2_data;

    wire [31:0] alu_a = idex_alu_src_a ? idex_pc : rs1_fwd;
    wire [31:0] alu_b = idex_alu_src_b ? idex_imm : rs2_fwd;

    // ---- ALU instantiation -----------------------------------------------
    wire [31:0] ex_alu_result;
    wire        ex_zero, ex_negative;

    rv32im_alu u_alu (
        .a        (alu_a),
        .b        (alu_b),
        .alu_op   (idex_alu_op),
        .result   (ex_alu_result),
        .zero     (ex_zero),
        .negative (ex_negative)
    );

    // ---- Iterative divider (replaces combinational / and %) --------------
    wire is_div_op = (idex_alu_op == `ALU_DIV)  || (idex_alu_op == `ALU_DIVU) ||
                     (idex_alu_op == `ALU_REM)  || (idex_alu_op == `ALU_REMU);
    wire div_is_signed = (idex_alu_op == `ALU_DIV) || (idex_alu_op == `ALU_REM);
    wire div_is_rem    = (idex_alu_op == `ALU_REM) || (idex_alu_op == `ALU_REMU);

    // Start divider on first cycle of a div op.
    // Don't re-start if already busy, and don't re-trigger on the done cycle.
    wire div_busy;
    wire div_done;
    wire div_start = is_div_op && !div_busy && !div_done;

    wire [31:0] div_result;

    rv32im_divider u_divider (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (div_start),
        .dividend (rs1_fwd),
        .divisor  (rs2_fwd),
        .is_signed(div_is_signed),
        .is_rem   (div_is_rem),
        .result   (div_result),
        .done     (div_done),
        .busy     (div_busy)
    );

    // Stall the pipeline while a div op is in EX and hasn't completed yet.
    // On the div_done cycle, div_stall de-asserts and the result flows through.
    assign div_stall = is_div_op && !div_done;

    // When div_done pulses, use div_result instead of alu_result
    wire [31:0] ex_result = div_done ? div_result : ex_alu_result;

    // ---- Branch condition evaluation -------------------------------------
    reg ex_branch_cond;
    always @(*) begin
        case (idex_mem_funct3)   // funct3 encodes branch type
            `F3_BEQ:  ex_branch_cond = (rs1_fwd == rs2_fwd);
            `F3_BNE:  ex_branch_cond = (rs1_fwd != rs2_fwd);
            `F3_BLT:  ex_branch_cond = ($signed(rs1_fwd) <  $signed(rs2_fwd));
            `F3_BGE:  ex_branch_cond = ($signed(rs1_fwd) >= $signed(rs2_fwd));
            `F3_BLTU: ex_branch_cond = (rs1_fwd <  rs2_fwd);
            `F3_BGEU: ex_branch_cond = (rs1_fwd >= rs2_fwd);
            default:  ex_branch_cond = 1'b0;
        endcase
    end

    assign ex_branch_taken = idex_branch && ex_branch_cond;

    // ---- Branch / jump target --------------------------------------------
    // Branch: PC + imm_b
    // JAL:    PC + imm_j
    // JALR:   (rs1 + imm_i) & ~1
    wire [31:0] branch_target = idex_pc  + idex_imm;         // branch / JAL
    wire [31:0] jalr_target   = (rs1_fwd + idex_imm) & ~32'd1; // JALR

    assign pc_redirect        = ex_branch_taken || idex_jump;
    assign pc_branch_target   = idex_is_jalr ? jalr_target : branch_target;

    // PC+4 stored for JAL/JALR link
    wire [31:0] ex_pc_plus4 = idex_pc + 32'd4;

    // ---- EX/MEM pipeline register ----------------------------------------
    reg [31:0] exmem_alu_result_r;
    reg [31:0] exmem_rs2_data;
    reg [4:0]  exmem_rd_addr_r;
    reg        exmem_reg_write_r;
    reg [1:0]  exmem_result_src;
    reg        exmem_mem_read;
    reg        exmem_mem_write;
    reg [2:0]  exmem_mem_funct3;
    reg [31:0] exmem_pc_plus4;
    reg        exmem_ecall;

    // Tie wires to registered versions
    assign exmem_alu_result = exmem_alu_result_r;
    assign exmem_rd_addr    = exmem_rd_addr_r;
    assign exmem_reg_write  = exmem_reg_write_r;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            exmem_alu_result_r <= 32'd0;
            exmem_rs2_data     <= 32'd0;
            exmem_rd_addr_r    <= 5'd0;
            exmem_reg_write_r  <= 1'b0;
            exmem_result_src   <= `RES_ALU;
            exmem_mem_read     <= 1'b0;
            exmem_mem_write    <= 1'b0;
            exmem_mem_funct3   <= 3'd0;
            exmem_pc_plus4     <= 32'd0;
            exmem_ecall        <= 1'b0;
        end else if (!stall_exmem) begin
            exmem_alu_result_r <= ex_result;
            exmem_rs2_data     <= rs2_fwd;       // forwarded value for stores
            exmem_rd_addr_r    <= idex_rd_addr;
            exmem_reg_write_r  <= idex_reg_write;
            exmem_result_src   <= idex_result_src;
            exmem_mem_read     <= idex_mem_read;
            exmem_mem_write    <= idex_mem_write;
            exmem_mem_funct3   <= idex_mem_funct3;
            exmem_pc_plus4     <= ex_pc_plus4;
            exmem_ecall        <= idex_ecall;
        end
    end

    // =========================================================================
    //  MEM STAGE — Data Memory Access
    // =========================================================================

    // ---- Write data and byte-enable generation ---------------------------
    // Store: shift data to the appropriate byte lane based on address[1:0]
    reg [31:0] mem_wdata;
    reg [3:0]  mem_we;

    always @(*) begin
        mem_wdata = 32'd0;
        mem_we    = 4'b0000;
        if (exmem_mem_write) begin
            case (exmem_mem_funct3)
                `F3_SB: begin
                    mem_wdata = {4{exmem_rs2_data[7:0]}};
                    mem_we    = 4'b0001 << exmem_alu_result[1:0];
                end
                `F3_SH: begin
                    mem_wdata = {2{exmem_rs2_data[15:0]}};
                    mem_we    = (exmem_alu_result[1]) ? 4'b1100 : 4'b0011;
                end
                `F3_SW: begin
                    mem_wdata = exmem_rs2_data;
                    mem_we    = 4'b1111;
                end
                default: begin
                    mem_wdata = 32'd0;
                    mem_we    = 4'b0000;
                end
            endcase
        end
    end

    assign dmem_addr  = exmem_alu_result;   // byte address from ALU
    assign dmem_wdata = mem_wdata;
    assign dmem_we    = mem_we;
    assign dmem_re    = exmem_mem_read;

    // ---- Read data sign / zero extension ---------------------------------
    // dmem_rdata is a raw 32-bit word; shift to the correct byte lane first,
    // then sign/zero-extend to 32 bits.
    reg [31:0] mem_rdata_ext;
    wire [31:0] dmem_rdata_shifted = dmem_rdata >> (exmem_alu_result[1:0] * 8);

    always @(*) begin
        case (exmem_mem_funct3)
            `F3_LB:  mem_rdata_ext = {{24{dmem_rdata_shifted[7]}},  dmem_rdata_shifted[7:0]};
            `F3_LH:  mem_rdata_ext = {{16{dmem_rdata_shifted[15]}}, dmem_rdata_shifted[15:0]};
            `F3_LW:  mem_rdata_ext = dmem_rdata;
            `F3_LBU: mem_rdata_ext = {24'd0, dmem_rdata_shifted[7:0]};
            `F3_LHU: mem_rdata_ext = {16'd0, dmem_rdata_shifted[15:0]};
            default: mem_rdata_ext = dmem_rdata;
        endcase
    end

    // ---- MEM/WB pipeline register ----------------------------------------
    reg [31:0] memwb_alu_result;
    reg [31:0] memwb_mem_rdata;
    reg [4:0]  memwb_rd_addr_r;
    reg        memwb_reg_write_r;
    reg [1:0]  memwb_result_src;
    reg [31:0] memwb_pc_plus4;
    reg        memwb_ecall;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            memwb_alu_result  <= 32'd0;
            memwb_mem_rdata   <= 32'd0;
            memwb_rd_addr_r   <= 5'd0;
            memwb_reg_write_r <= 1'b0;
            memwb_result_src  <= `RES_ALU;
            memwb_pc_plus4    <= 32'd0;
            memwb_ecall       <= 1'b0;
        end else if (!stall_memwb) begin
            memwb_alu_result  <= exmem_alu_result;
            memwb_mem_rdata   <= mem_rdata_ext;
            memwb_rd_addr_r   <= exmem_rd_addr;
            memwb_reg_write_r <= exmem_reg_write;
            memwb_result_src  <= exmem_result_src;
            memwb_pc_plus4    <= exmem_pc_plus4;
            memwb_ecall       <= exmem_ecall;
        end
    end

    // =========================================================================
    //  WB STAGE — Write Back
    // =========================================================================

    assign wb_rd_addr   = memwb_rd_addr_r;
    assign wb_reg_write = memwb_reg_write_r;

    // Result mux
    assign wb_rd_data = (memwb_result_src == `RES_MEM) ? memwb_mem_rdata :
                        (memwb_result_src == `RES_PC4) ? memwb_pc_plus4  :
                                                          memwb_alu_result;

    // =========================================================================
    //  TRAP / HALT
    //  halt pulses for one cycle when ECALL reaches the WB stage.
    //  trap is reserved for illegal opcodes / CSR faults (future work).
    // =========================================================================
    assign halt     = memwb_ecall;
    assign trap     = trap_r;        // pulses high on first illegal instruction
    assign trap_pc  = trap_pc_r;     // PC of first illegal instruction

endmodule
