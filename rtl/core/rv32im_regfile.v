// =============================================================================
//  rv32im_regfile.v — 32 × 32-bit register file
//
//  • Two asynchronous read ports  (rs1, rs2)
//  • One synchronous write port   (rd, write-back)
//  • x0 is hard-wired to 0 — writes to x0 are silently ignored
//
//  Synthesis: Quartus infers this as logic fabric (small enough for 6K LE).
//  If LE pressure is high, switch to altsyncram with MLAB mode.
// =============================================================================

module rv32im_regfile (
    input  wire        clk,

    // Read port A (rs1)
    input  wire [4:0]  rs1_addr,
    output wire [31:0] rs1_data,

    // Read port B (rs2)
    input  wire [4:0]  rs2_addr,
    output wire [31:0] rs2_data,

    // Write port (WB stage)
    input  wire [4:0]  rd_addr,
    input  wire [31:0] rd_data,
    input  wire        rd_we
);

    reg [31:0] regs [1:31];   // x1..x31; x0 is constant 0

    // -------------------------------------------------------------------------
    //  Synchronous write — x0 writes ignored
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rd_we && rd_addr != 5'd0)
            regs[rd_addr] <= rd_data;
    end

    // -------------------------------------------------------------------------
    //  Asynchronous read — x0 always returns 0.
    //  Write-before-read forwarding: if WB is writing to the same register
    //  that ID is reading in the same clock cycle, return the write data
    //  directly.  This eliminates the "WB→ID same-cycle" hazard without
    //  needing an extra forwarding mux in the EX stage.
    // -------------------------------------------------------------------------
    assign rs1_data = (rs1_addr == 5'd0)            ? 32'd0   :
                      (rd_we && rd_addr == rs1_addr) ? rd_data :
                      regs[rs1_addr];

    assign rs2_data = (rs2_addr == 5'd0)            ? 32'd0   :
                      (rd_we && rd_addr == rs2_addr) ? rd_data :
                      regs[rs2_addr];

    // -------------------------------------------------------------------------
    //  Simulation: dump register state on ECALL (x17 = syscall number)
    //  This is a pure $display hook — synthesises away cleanly.
    // -------------------------------------------------------------------------
    `ifdef SIMULATION
    integer i;
    task dump_regs;
        begin
            $display("--- Register file dump ---");
            for (i = 0; i < 32; i = i + 1)
                $display("  x%02d = 0x%08h", i, (i==0) ? 32'd0 : regs[i]);
        end
    endtask
    `endif

endmodule
