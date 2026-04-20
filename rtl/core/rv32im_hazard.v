// =============================================================================
//  rv32im_hazard.v — Hazard detection + data forwarding unit
//
//  Handles three hazard classes:
//
//  1) DATA FORWARDING (EX/MEM → EX,  MEM/WB → EX)
//     Forward ALU/MEM results to EX operand muxes when a subsequent
//     instruction reads a register that hasn't been written back yet.
//
//  2) LOAD-USE STALL (1 cycle bubble)
//     When the instruction in EX is a LOAD and the instruction in ID reads
//     the same destination register, we cannot forward (the data isn't
//     available until the END of MEM), so we stall for one cycle.
//
//  3) BRANCH / JUMP FLUSH (2-cycle penalty, assume-not-taken)
//     Branch/jump resolution happens in EX.  If taken, we flush the two
//     instructions that were fetched speculatively (IF and ID stages).
//     This inserts two NOP bubbles.
//
//  Port naming convention:
//    idex_*   — contents of the ID/EX   pipeline register (instruction in EX)
//    exmem_*  — contents of the EX/MEM  pipeline register (instruction in MEM)
//    memwb_*  — contents of the MEM/WB  pipeline register (instruction in WB)
//    ifid_*   — contents of the IF/ID   pipeline register (instruction in ID)
// =============================================================================
`include "defines.vh"

module rv32im_hazard (
    // ---- Instruction in EX stage (from ID/EX register) -------------------
    input  wire [4:0]  idex_rs1,        // source register 1
    input  wire [4:0]  idex_rs2,        // source register 2
    input  wire [4:0]  idex_rd,         // destination register
    input  wire        idex_mem_read,   // is a LOAD (load-use detection)

    // ---- Instruction in MEM stage (from EX/MEM register) -----------------
    input  wire [4:0]  exmem_rd,
    input  wire        exmem_reg_write,

    // ---- Instruction in WB stage (from MEM/WB register) ------------------
    input  wire [4:0]  memwb_rd,
    input  wire        memwb_reg_write,

    // ---- Instruction in ID stage (from IF/ID register) -------------------
    input  wire [4:0]  ifid_rs1,        // for load-use detection
    input  wire [4:0]  ifid_rs2,

    // ---- Branch/jump resolution (from EX stage) --------------------------
    input  wire        branch_taken,    // conditional branch resolved as taken
    input  wire        jump,            // unconditional JAL or JALR

    // ---- Memory-ready signals (from memory subsystem) --------------------
    input  wire        imem_ready,
    input  wire        dmem_ready,

    // ---- Divider stall (from EX stage) -----------------------------------
    input  wire        div_stall,     // is_div_op && !div_done

    // ---- Forwarding mux selects (to EX operand muxes) --------------------
    //  2'b00 = register-file value from ID/EX
    //  2'b01 = forward from EX/MEM (MEM stage result)
    //  2'b10 = forward from MEM/WB (WB stage result)
    output reg  [1:0]  fwd_a,
    output reg  [1:0]  fwd_b,

    // ---- Pipeline stall / flush signals ----------------------------------
    output wire        stall_pc,        // hold PC register
    output wire        stall_if_id,     // hold IF/ID pipeline register
    output wire        flush_id_ex,     // insert NOP bubble into ID/EX
    output wire        flush_if_id,     // insert NOP bubble into IF/ID (branch)

    // ---- Memory-stall pipeline holds ------------------------------------
    output wire        stall_idex,      // hold ID/EX  register (dmem stall)
    output wire        stall_exmem,     // hold EX/MEM register (dmem stall)
    output wire        stall_memwb      // hold MEM/WB register (dmem stall)
);

    // =========================================================================
    //  1. DATA FORWARDING
    //
    //  Priority: MEM stage (exmem) beats WB stage (memwb) — more recent value.
    //  Only forward when rd != x0 (writes to x0 are discarded anyway).
    // =========================================================================
    always @(*) begin
        // Forward for operand A (rs1)
        if (exmem_reg_write && (exmem_rd != 5'd0) && (exmem_rd == idex_rs1))
            fwd_a = `FWD_MEM;
        else if (memwb_reg_write && (memwb_rd != 5'd0) && (memwb_rd == idex_rs1))
            fwd_a = `FWD_WB;
        else
            fwd_a = `FWD_REGFILE;

        // Forward for operand B (rs2)
        if (exmem_reg_write && (exmem_rd != 5'd0) && (exmem_rd == idex_rs2))
            fwd_b = `FWD_MEM;
        else if (memwb_reg_write && (memwb_rd != 5'd0) && (memwb_rd == idex_rs2))
            fwd_b = `FWD_WB;
        else
            fwd_b = `FWD_REGFILE;
    end

    // =========================================================================
    //  2. LOAD-USE STALL
    //
    //  Detected when:
    //    • The instruction currently in EX is a LOAD (idex_mem_read)
    //    • AND its rd matches rs1 or rs2 of the instruction about to enter EX
    //      (i.e. the instruction currently in ID, living in the IF/ID register)
    //
    //  Response:
    //    • Stall PC   → same address re-presented to IMEM
    //    • Stall IF/ID → same instruction stays in ID
    //    • Flush ID/EX → inject a NOP bubble so EX does nothing this cycle
    // =========================================================================
    wire load_use = idex_mem_read &&
                    (idex_rd != 5'd0) &&
                    ((idex_rd == ifid_rs1) || (idex_rd == ifid_rs2));

    wire imem_stall = !imem_ready;
    wire dmem_stall = !dmem_ready;

    // =========================================================================
    //  3. CONTROL HAZARD FLUSH
    //
    //  On a taken branch or any jump, the two instructions already in flight
    //  (IF → IF/ID,  ID → ID/EX) must be squashed.
    //  flush_if_id clears the IF/ID register (turns fetched instr into NOP).
    //  flush_id_ex clears the ID/EX register (turns decoded instr into NOP).
    // =========================================================================
    wire control_hazard = branch_taken || jump;

    // =========================================================================
    //  Output assignments
    // =========================================================================
    // When imem_stall OR dmem_stall, freeze the ENTIRE pipeline.
    // Rationale: if only IF freezes during imem_stall, later stages drain
    // and branches resolve while IF can't redirect — the branch target is lost.
    // Freezing everything is slightly less efficient (can't drain) but correct.
    wire any_mem_stall = imem_stall || dmem_stall;

    assign stall_pc    =  load_use || any_mem_stall || div_stall;
    assign stall_if_id =  load_use || any_mem_stall || div_stall;
    assign flush_id_ex = (load_use || control_hazard) && !any_mem_stall && !div_stall;
    assign flush_if_id =  control_hazard && !any_mem_stall && !div_stall;

    // Freeze entire pipeline while divider computes.  On the div_done cycle,
    // div_stall de-asserts and the correct result flows through EX/MEM normally.
    assign stall_idex  = any_mem_stall || div_stall;
    assign stall_exmem = any_mem_stall || div_stall;
    assign stall_memwb = any_mem_stall || div_stall;

endmodule
