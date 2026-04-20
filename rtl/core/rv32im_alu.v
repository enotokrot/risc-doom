// =============================================================================
//  rv32im_alu.v — RV32IM Arithmetic-Logic Unit
//
//  Combinational for all integer and multiply operations.
//  DIV / REM use Verilog behavioural operators (simulation-correct).
//  *** Replace with rv32im_divider.v (multi-cycle) before FPGA synthesis ***
//  to avoid a massive combinational divide tree hitting timing closure.
//
//  Multiply maps to Cyclone IV DSP blocks (4× 18-bit multipliers → 32×32).
// =============================================================================
`include "defines.vh"

module rv32im_alu (
    // Operands (after forwarding muxes in EX stage)
    input  wire [31:0] a,          // rs1 or PC  (AUIPC / JAL)
    input  wire [31:0] b,          // rs2 or sign-extended immediate

    // Operation
    input  wire [4:0]  alu_op,

    // Results
    output reg  [31:0] result,
    output wire        zero,       // result == 0  (for BEQ / BNE shortcuts)
    output wire        negative    // result[31]   (for BLT / BGE shortcuts)
);

    // -------------------------------------------------------------------------
    //  Signed views of operands (prevents ternary operator from widening
    //  to unsigned when mixed with unsigned constants).
    // -------------------------------------------------------------------------
    wire signed [31:0] sa = a;
    wire signed [31:0] sb = b;

    // -------------------------------------------------------------------------
    //  Multiply — 1 cycle, inferred to DSP blocks by Quartus
    //  Separate wires for each variant so synthesis can share/optimise.
    // -------------------------------------------------------------------------
    wire signed [63:0] mul_ss = sa * sb;              // MUL / MULH  (signed × signed)
    wire signed [63:0] mul_su = sa * $signed({1'b0, b}); // MULHSU (signed × unsigned)
    wire        [63:0] mul_uu = a  * b;               // MULHU        (unsigned × unsigned)

    // -------------------------------------------------------------------------
    //  Division — stub for synthesis (combinational / and % are too large)
    //  The rv32im_divider.v module provides a 32-cycle iterative divider
    //  that will be integrated into the pipeline in a future update.
    //  For now, DIV/REM return 0 in synthesis to avoid the huge LUT tree.
    // -------------------------------------------------------------------------
`ifdef SIMULATION
    wire        div_by_zero     = (b == 32'd0);
    wire        signed_overflow = (a == 32'h8000_0000) && (b == 32'hFFFF_FFFF);
    wire signed [31:0] sdiv_result = signed_overflow  ? 32'sh8000_0000 :
                                     div_by_zero      ? -32'sh1         :
                                                        sa / sb;
    wire        [31:0] udiv_result = div_by_zero ? 32'hFFFF_FFFF : a / b;
    wire signed [31:0] srem_result = signed_overflow  ? 32'sh0 :
                                     div_by_zero      ? sa     :
                                                        sa % sb;
    wire        [31:0] urem_result = div_by_zero ? a : a % b;
`else
    // Synthesis stub — returns 0 until iterative divider is integrated
    wire signed [31:0] sdiv_result = 32'd0;
    wire        [31:0] udiv_result = 32'd0;
    wire signed [31:0] srem_result = 32'd0;
    wire        [31:0] urem_result = 32'd0;
`endif

    // -------------------------------------------------------------------------
    //  Main result mux
    // -------------------------------------------------------------------------
    always @(*) begin
        case (alu_op)
            `ALU_ADD:     result = a + b;
            `ALU_SUB:     result = a - b;
            `ALU_SLL:     result = a << b[4:0];
            `ALU_SLT:     result = ($signed(a) < $signed(b)) ? 32'd1 : 32'd0;
            `ALU_SLTU:    result = (a < b)                   ? 32'd1 : 32'd0;
            `ALU_XOR:     result = a ^ b;
            `ALU_SRL:     result = a >> b[4:0];
            `ALU_SRA:     result = $signed(a) >>> b[4:0];
            `ALU_OR:      result = a | b;
            `ALU_AND:     result = a & b;
            // M-extension
            `ALU_MUL:     result = mul_ss[31:0];
            `ALU_MULH:    result = mul_ss[63:32];
            `ALU_MULHSU:  result = mul_su[63:32];
            `ALU_MULHU:   result = mul_uu[63:32];
            `ALU_DIV:     result = sdiv_result;
            `ALU_DIVU:    result = udiv_result;
            `ALU_REM:     result = srem_result;
            `ALU_REMU:    result = urem_result;
            // Pass-through (LUI)
            `ALU_PASSB:   result = b;
            default:      result = 32'hDEAD_BEEF;  // catch unhandled ops in sim
        endcase
    end

    assign zero     = (result == 32'd0);
    assign negative =  result[31];

endmodule
