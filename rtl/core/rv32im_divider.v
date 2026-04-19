// =============================================================================
//  rv32im_divider.v — 32-cycle iterative divider for RV32IM
//
//  Non-restoring division algorithm.  Handles all four division instructions
//  (DIV, DIVU, REM, REMU) including RISC-V spec edge cases:
//    - DIV(x, 0)  → -1              REM(x, 0)  → x
//    - DIVU(x, 0) → 0xFFFF_FFFF     REMU(x, 0) → x
//    - DIV(INT_MIN, -1) → INT_MIN   REM(INT_MIN, -1) → 0
//
//  Interface:  pulse `start` to begin, wait for `done` (1-cycle pulse).
//  `busy` is high from start until done.  Result is valid on the done cycle.
//
//  Latency: 1 cycle for edge cases, 33 cycles for normal division.
// =============================================================================

module rv32im_divider (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        start,      // pulse to begin division
    input  wire [31:0] dividend,   // rs1
    input  wire [31:0] divisor,    // rs2
    input  wire        is_signed,  // 1 for DIV/REM, 0 for DIVU/REMU
    input  wire        is_rem,     // 1 for REM/REMU, 0 for DIV/DIVU
    output reg  [31:0] result,
    output reg         done,       // 1-cycle pulse when result ready
    output wire        busy        // 1 while computing
);

    // -------------------------------------------------------------------------
    //  State machine
    // -------------------------------------------------------------------------
    localparam S_IDLE    = 2'd0;
    localparam S_COMPUTE = 2'd1;
    localparam S_DONE    = 2'd2;

    reg [1:0]  state;
    reg [5:0]  count;          // iteration counter (0..31)

    // -------------------------------------------------------------------------
    //  Working registers
    // -------------------------------------------------------------------------
    reg [31:0] quo;            // quotient accumulator
    reg [32:0] acc;            // accumulator / partial remainder (33 bits for sign)
    reg [31:0] dvsr;           // absolute value of divisor
    reg [31:0] dvnd;           // absolute value of dividend (shifted out)

    // Sign bookkeeping
    reg        negate_quo;     // negate quotient at end
    reg        negate_rem;     // negate remainder at end
    reg        latch_is_rem;   // latched is_rem

    assign busy = (state != S_IDLE);

    // -------------------------------------------------------------------------
    //  Edge-case detection (checked on start)
    // -------------------------------------------------------------------------
    wire div_by_zero     = (divisor == 32'd0);
    wire signed_overflow = is_signed &&
                           (dividend == 32'h8000_0000) &&
                           (divisor  == 32'hFFFF_FFFF);

    // -------------------------------------------------------------------------
    //  Main FSM
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            done       <= 1'b0;
            result     <= 32'd0;
            count      <= 6'd0;
            quo        <= 32'd0;
            acc        <= 33'd0;
            dvsr       <= 32'd0;
            dvnd       <= 32'd0;
            negate_quo <= 1'b0;
            negate_rem <= 1'b0;
            latch_is_rem <= 1'b0;
        end else begin
            done <= 1'b0;  // default: clear done pulse

            case (state)
                // =============================================================
                S_IDLE: begin
                    if (start) begin
                        latch_is_rem <= is_rem;

                        // --- Edge cases: resolve in 1 cycle ---
                        if (div_by_zero) begin
                            result <= is_rem ? dividend : 32'hFFFF_FFFF;
                            done   <= 1'b1;
                            // stay IDLE
                        end else if (signed_overflow) begin
                            result <= is_rem ? 32'd0 : 32'h8000_0000;
                            done   <= 1'b1;
                        end else begin
                            // --- Normal path: set up for 32-cycle iteration ---
                            // Compute absolute values for signed ops
                            if (is_signed && dividend[31])
                                dvnd <= ~dividend + 1'b1;
                            else
                                dvnd <= dividend;

                            if (is_signed && divisor[31])
                                dvsr <= ~divisor + 1'b1;
                            else
                                dvsr <= divisor;

                            // Sign of results
                            negate_quo <= is_signed && (dividend[31] ^ divisor[31]);
                            negate_rem <= is_signed && dividend[31];

                            acc   <= 33'd0;
                            quo   <= 32'd0;
                            count <= 6'd0;
                            state <= S_COMPUTE;
                        end
                    end
                end

                // =============================================================
                S_COMPUTE: begin
                    // Non-restoring division step:
                    //   1. Shift acc left, bring in next dividend bit
                    //   2. Trial subtract divisor
                    //   3. If result >= 0: quotient bit = 1, keep subtracted value
                    //      else:           quotient bit = 0, restore (add back)
                    //
                    // We implement restoring division for simplicity (equivalent
                    // result, slightly simpler final correction).

                    // Shift accumulator left by 1 and bring in MSB of dvnd
                    // acc is 33 bits to hold the subtraction result sign
                    begin : compute_block
                        reg [32:0] acc_next;
                        reg [32:0] trial;

                        acc_next = {acc[31:0], dvnd[31]};
                        trial    = acc_next - {1'b0, dvsr};

                        if (!trial[32]) begin
                            // trial >= 0: divisor fits
                            acc <= trial;
                            quo <= {quo[30:0], 1'b1};
                        end else begin
                            // trial < 0: restore
                            acc <= acc_next;
                            quo <= {quo[30:0], 1'b0};
                        end

                        dvnd <= {dvnd[30:0], 1'b0};  // shift dividend left
                    end

                    if (count == 6'd31) begin
                        state <= S_DONE;
                    end
                    count <= count + 1'b1;
                end

                // =============================================================
                S_DONE: begin
                    // Apply sign correction and select quotient or remainder
                    if (latch_is_rem) begin
                        result <= negate_rem ? (~acc[31:0] + 1'b1) : acc[31:0];
                    end else begin
                        result <= negate_quo ? (~quo + 1'b1) : quo;
                    end
                    done  <= 1'b1;
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
