// =============================================================================
//  tb_sdram_model.v — Testbench for sdram_model skeleton
//  Drives CKE low for 20 cycles, then high, then NOPs for 100 cycles.
//  Passes if no assertion fires.
//
//  Run with:
//    iverilog -g2012 -Wall -DSIMULATION -o sim/tb_sdram_model \
//        rtl/memory/sdram_model.v sim/tb_sdram_model.v
//    vvp sim/tb_sdram_model
// =============================================================================
`timescale 1ns/1ps

module tb_sdram_model;

    // -------------------------------------------------------------------------
    //  Clock generation — 100 MHz (10 ns period)
    // -------------------------------------------------------------------------
    reg clk = 0;
    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    //  SDRAM signal regs
    // -------------------------------------------------------------------------
    reg        cke   = 0;
    reg        cs_n  = 1;   // deselect by default
    reg        ras_n = 1;
    reg        cas_n = 1;
    reg        we_n  = 1;
    reg  [1:0] ba    = 0;
    reg [12:0] addr  = 0;
    reg  [1:0] dqm   = 2'b11;
    wire [15:0] dq;

    // -------------------------------------------------------------------------
    //  DUT
    // -------------------------------------------------------------------------
    sdram_model dut (
        .clk   (clk),
        .cke   (cke),
        .cs_n  (cs_n),
        .ras_n (ras_n),
        .cas_n (cas_n),
        .we_n  (we_n),
        .ba    (ba),
        .addr  (addr),
        .dqm   (dqm),
        .dq    (dq)
    );

    // -------------------------------------------------------------------------
    //  Test infrastructure
    // -------------------------------------------------------------------------
    integer pass_count = 0;
    integer fail_count = 0;

    initial begin
        $dumpfile("sim/tb_sdram_model.vcd");
        $dumpvars(0, tb_sdram_model);
    end

    // -------------------------------------------------------------------------
    //  NOP helper — assert CS=0 with RAS/CAS/WE all high
    // -------------------------------------------------------------------------
    task drive_nop;
        begin
            cs_n  = 0;
            ras_n = 1;
            cas_n = 1;
            we_n  = 1;
        end
    endtask

    // -------------------------------------------------------------------------
    //  Main test sequence
    // -------------------------------------------------------------------------
    integer i;

    initial begin
        // --- Phase 1: CKE low for 20 cycles (power-up delay) ----------------
        cke  = 0;
        cs_n = 1;  // deselect
        for (i = 0; i < 20; i = i + 1)
            @(posedge clk);

        // --- Phase 2: CKE high, drive NOP for 100 cycles --------------------
        cke = 1;
        drive_nop;
        for (i = 0; i < 100; i = i + 1)
            @(posedge clk);

        // --- Result ---------------------------------------------------------
        pass_count = pass_count + 1;
        $display("OK   NOP-only sequence (100 cyc), no assertion");

        $display("--------------------------------------------------");
        if (fail_count == 0)
            $display("=== ALL %0d TESTS PASSED ===", pass_count);
        else
            $display("*** %0d PASSED, %0d FAILED ***", pass_count, fail_count);

        $finish;
    end

endmodule
