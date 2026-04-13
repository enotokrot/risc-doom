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
        $dumpfile("tb_sdram_model.vcd");
        $dumpvars(0, tb_sdram_model);
    end

    // -------------------------------------------------------------------------
    //  DQ drive register (directly drives the inout via a pulldown)
    // -------------------------------------------------------------------------
    reg [15:0] dq_drive = 16'hzzzz;
    assign dq = dq_drive;

    // -------------------------------------------------------------------------
    //  NOP helper — assert CS=0 with RAS/CAS/WE all high
    // -------------------------------------------------------------------------
    task drive_nop;
        begin
            cs_n  = 0;
            ras_n = 1;
            cas_n = 1;
            we_n  = 1;
            ba    = 0;
            addr  = 0;
            dq_drive = 16'hzzzz;
        end
    endtask

    // -------------------------------------------------------------------------
    //  ACTIVE command helper
    // -------------------------------------------------------------------------
    task act(input [1:0] bank, input [11:0] row);
        begin
            @(negedge clk);    // setup on falling edge
            cs_n  = 0;
            ras_n = 0;
            cas_n = 1;
            we_n  = 1;
            ba    = bank;
            addr  = {1'b0, row};
            @(posedge clk);
            drive_nop;
        end
    endtask

    // -------------------------------------------------------------------------
    //  PRECHARGE command helper
    // -------------------------------------------------------------------------
    task pre(input [1:0] bank, input allbanks);
        begin
            @(negedge clk);    // setup on falling edge
            cs_n  = 0;
            ras_n = 0;
            cas_n = 1;
            we_n  = 0;
            ba    = bank;
            addr  = allbanks ? 13'h400 : 13'h000;  // A10 = allbanks
            @(posedge clk);
            drive_nop;
        end
    endtask

    // -------------------------------------------------------------------------
    //  WRITE command helper — drives DQ on the same cycle
    // -------------------------------------------------------------------------
    task write_word(input [1:0] bank, input [7:0] col, input [15:0] data);
        begin
            @(negedge clk);    // setup data on falling edge, stable for next rising
            cs_n  = 0;
            ras_n = 1;
            cas_n = 0;
            we_n  = 0;
            ba    = bank;
            addr  = {2'b00, 1'b0, 2'b00, col};  // A10=0, col in [7:0]
            dqm   = 2'b00;    // both bytes enabled
            dq_drive = data;
            @(posedge clk);
            #1;                // hold DQ past posedge for model to sample
            dq_drive = 16'hzzzz;
            drive_nop;
        end
    endtask

    // -------------------------------------------------------------------------
    //  READ command helper
    // -------------------------------------------------------------------------
    task read_word_cmd(input [1:0] bank, input [7:0] col);
        begin
            @(negedge clk);    // setup on falling edge
            cs_n  = 0;
            ras_n = 1;
            cas_n = 0;
            we_n  = 1;
            ba    = bank;
            addr  = {2'b00, 1'b0, 2'b00, col};  // A10=0, col in [7:0]
            @(posedge clk);
            drive_nop;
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

        // --- Test 1: NOP-only -----------------------------------------------
        pass_count = pass_count + 1;
        $display("OK   NOP-only sequence (100 cyc), no assertion");

        // --- Test 2: ACT / PRE bank state tracking --------------------------
        act(2'd0, 12'd5);      // ACTIVE bank 0, row 5
        @(posedge clk);        // wait for state to update
        if (dut.bank_active[0] == 1) begin
            pass_count = pass_count + 1;
            $display("OK   bank_active[0] = 1 after ACT");
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL bank_active[0] = %0d, expected 1", dut.bank_active[0]);
        end

        // Satisfy tRAS (3 cycles) — we already consumed 1 from act + 1 wait
        @(posedge clk);
        @(posedge clk);

        pre(2'd0, 1'b0);       // PRECHARGE bank 0
        @(posedge clk);        // wait for state to update
        if (dut.bank_active[0] == 0) begin
            pass_count = pass_count + 1;
            $display("OK   bank_active[0] = 0 after PRE");
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL bank_active[0] = %0d, expected 0", dut.bank_active[0]);
        end

        // --- Test 3: write/read roundtrip -----------------------------------
        // Wait tRP
        @(posedge clk);

        // ACT bank 0, row 10
        act(2'd0, 12'd10);
        // Wait tRCD (1 cycle — the act task already consumed 1 posedge)
        // act task does @posedge then NOP, so 1 cycle has passed. That satisfies tRCD=1.

        // WRITE 0xCAFE to col 5
        write_word(2'd0, 8'd5, 16'hCAFE);

        // Wait for write to complete (tDPL=2 satisfied by waiting)
        @(posedge clk);
        @(posedge clk);

        // Satisfy tRAS: act consumed 1, write consumed 1, 2 waits = 4 total >= 3
        pre(2'd0, 1'b0);

        // Wait tRP (1 cycle)
        @(posedge clk);

        // Re-open same row to read back
        act(2'd0, 12'd10);

        // Read col 5 (tRCD=1 satisfied by act's posedge)
        read_word_cmd(2'd0, 8'd5);

        // Wait CL=2 cycles for data to appear on DQ
        @(posedge clk);  // CL beat 1
        @(posedge clk);  // CL beat 2 — dq_out_en set via NBA
        @(negedge clk);  // sample after NBA resolves

        if (dq === 16'hCAFE) begin
            pass_count = pass_count + 1;
            $display("OK   write/read CAFE roundtrip");
        end else begin
            fail_count = fail_count + 1;
            $display("FAIL write/read roundtrip: got %04h, expected CAFE", dq);
        end

        // Clean up: satisfy tRAS then precharge
        @(posedge clk);
        @(posedge clk);
        pre(2'd0, 1'b0);
        @(posedge clk);

        // --- Summary (before violation test) --------------------------------
        $display("--------------------------------------------------");
        if (fail_count == 0)
            $display("=== %0d/%0d tests passed (pre-violation) ===", pass_count, pass_count);
        else
            $display("*** %0d PASSED, %0d FAILED ***", pass_count, fail_count);

        // --- Deliberate timing violation test --------------------------------
        // ACT bank 0 row 1, then PRE after only 1 cycle (needs 3 for tRAS).
        $display("");
        $display("--- Deliberate tRAS violation test (expect FATAL below) ---");

        // ACT bank 0, row 1
        act(2'd0, 12'd1);
        // Only 1 cycle elapsed (from act's posedge). tRAS requires 3.
        // PRE immediately — should trigger tRAS FATAL
        pre(2'd0, 1'b0);

        // If we reach here, the model failed to detect the violation
        #100;
        $display("FAIL: timing violation was NOT detected!");
        fail_count = fail_count + 1;
        $finish;
    end

endmodule
