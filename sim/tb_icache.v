// =============================================================================
//  tb_icache.v — Testbench for icache (4 KB direct-mapped I-cache)
//
//  Uses a MOCK SDRAM port driven directly from the testbench.
//  Tests:
//    1. cpu_ready=0 during reset
//    2. cpu_ready=0 during valid-bit clear (first 256 cycles after reset)
//    3. FSM leaves RESET state after 256 cycles
//    4. Cold miss triggers sdram_req_valid
//    5. Accept refill, feed 4 words, verify cache now hits
//    6. Same-line different words all hit (word offsets 0-3)
//    7. Conflict miss (same index, different tag) evicts old line
//    8. Evicted address now misses
// =============================================================================
`timescale 1ns/1ps

module tb_icache;

    reg         clk, rst_n;

    // CPU side
    reg  [31:0] cpu_addr;
    wire [31:0] cpu_data;
    wire        cpu_ready;

    // Mock SDRAM side
    wire        sdram_req_valid;
    wire [22:0] sdram_req_addr;
    reg         sdram_req_ready;
    reg  [31:0] sdram_rsp_data;
    reg         sdram_rsp_valid;
    reg         sdram_rsp_last;

    icache uut (
        .clk            (clk),
        .rst_n          (rst_n),
        .cpu_addr       (cpu_addr),
        .cpu_data       (cpu_data),
        .cpu_ready      (cpu_ready),
        .sdram_req_valid(sdram_req_valid),
        .sdram_req_addr (sdram_req_addr),
        .sdram_req_ready(sdram_req_ready),
        .sdram_rsp_data (sdram_rsp_data),
        .sdram_rsp_valid(sdram_rsp_valid),
        .sdram_rsp_last (sdram_rsp_last)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;

    task check(input [511:0] name, input cond);
        begin
            if (cond) begin
                $display("[PASS] %0s", name);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] %0s", name);
                fail_count = fail_count + 1;
            end
        end
    endtask

    // Helper: perform a 4-word burst refill from mock SDRAM
    // Waits for sdram_req_valid, accepts it, feeds 4 words
    task do_refill(
        input [31:0] w0, input [31:0] w1,
        input [31:0] w2, input [31:0] w3
    );
        begin
            // Wait for the cache to assert req_valid
            wait (sdram_req_valid);
            @(posedge clk);
            // Accept request
            sdram_req_ready = 1;
            @(posedge clk);
            sdram_req_ready = 0;

            // Feed 4 words
            sdram_rsp_valid = 1;
            sdram_rsp_data = w0; sdram_rsp_last = 0;
            @(posedge clk);
            sdram_rsp_data = w1;
            @(posedge clk);
            sdram_rsp_data = w2;
            @(posedge clk);
            sdram_rsp_data = w3; sdram_rsp_last = 1;
            @(posedge clk);
            sdram_rsp_valid = 0; sdram_rsp_last = 0;
        end
    endtask

    integer i;

    initial begin
        $dumpfile("tb_icache.vcd");
        $dumpvars(0, tb_icache);

        clk = 0;
        rst_n = 0;
        cpu_addr = 32'h0;
        sdram_req_ready = 0;
        sdram_rsp_data = 0;
        sdram_rsp_valid = 0;
        sdram_rsp_last = 0;

        // =============================================================
        //  Test 1: cpu_ready=0 during reset
        // =============================================================
        $display("\n=== Test 1: cpu_ready=0 during reset ===");
        cpu_addr = 32'h2000_0000;
        @(posedge clk);
        #1;
        check("cpu_ready=0 during reset", cpu_ready == 0);

        // Release reset
        @(posedge clk);
        rst_n = 1;

        // =============================================================
        //  Test 2: cpu_ready=0 during valid-bit clear
        // =============================================================
        $display("\n=== Test 2: cpu_ready=0 during valid-bit clear ===");
        // Check at several points during the 256-cycle clear phase
        repeat (10) @(posedge clk);
        #1;
        check("cpu_ready=0 at cycle ~10 of clear", cpu_ready == 0);

        repeat (100) @(posedge clk);
        #1;
        check("cpu_ready=0 at cycle ~110 of clear", cpu_ready == 0);

        // =============================================================
        //  Test 3: FSM leaves RESET after 256 cycles
        // =============================================================
        $display("\n=== Test 3: FSM leaves RESET after 256 cycles ===");
        // Wait out the rest of the 256 clear cycles (we used ~112 above)
        // reset_cnt runs 0-255 (256 iterations), state transitions on next edge
        repeat (200) @(posedge clk);
        #1;
        // State should be IDLE now. cpu_ready=0 because no valid lines yet
        // but sdram_req_valid should go high if we present an SDRAM address
        // (indicating we're in IDLE detecting a miss, not still in RESET)
        check("FSM left RESET after 256 cycles",
              uut.state != 2'd0);  // S_RESET = 0

        // =============================================================
        //  Test 4: Cold miss triggers sdram_req_valid
        // =============================================================
        $display("\n=== Test 4: Cold miss triggers sdram_req_valid ===");
        cpu_addr = 32'h2000_1234;  // tag=0x20001, idx=0x23, word=1
        #1;
        check("cpu_ready=0 on cold miss", cpu_ready == 0);
        // Wait for the miss to propagate through the FSM
        wait(sdram_req_valid);
        #1;
        check("sdram_req_valid on cold miss", sdram_req_valid == 1);

        // =============================================================
        //  Test 5: Refill and verify hit
        // =============================================================
        $display("\n=== Test 5: Refill and verify hit ===");

        // Use the do_refill task which properly handshakes
        do_refill(32'hAAAA_0000, 32'hBBBB_1111,
                  32'hCCCC_2222, 32'hDDDD_3333);

        // Wait for FSM to return to IDLE and hit to resolve
        @(posedge clk);
        @(posedge clk);
        #1;
        check("cpu_ready=1 after refill", cpu_ready == 1);
        // cpu_addr[3:2] = 1 → word 1 = 0xBBBB_1111
        check("cpu_data = word 1 (0xBBBB1111)",
              cpu_data == 32'hBBBB_1111);

        // =============================================================
        //  Test 6: Same-line different words all hit
        // =============================================================
        $display("\n=== Test 6: Same-line word offsets 0-3 ===");

        // Word 0: addr[3:2]=00
        cpu_addr = 32'h2000_1230;  // same tag/idx, word=0
        @(posedge clk); #1;
        check("Word 0 hits", cpu_ready == 1);
        check("Word 0 = 0xAAAA0000", cpu_data == 32'hAAAA_0000);

        // Word 1: addr[3:2]=01
        cpu_addr = 32'h2000_1234;  // word=1
        @(posedge clk); #1;
        check("Word 1 hits", cpu_ready == 1);
        check("Word 1 = 0xBBBB1111", cpu_data == 32'hBBBB_1111);

        // Word 2: addr[3:2]=10
        cpu_addr = 32'h2000_1238;  // word=2
        @(posedge clk); #1;
        check("Word 2 hits", cpu_ready == 1);
        check("Word 2 = 0xCCCC2222", cpu_data == 32'hCCCC_2222);

        // Word 3: addr[3:2]=11
        cpu_addr = 32'h2000_123C;  // word=3
        @(posedge clk); #1;
        check("Word 3 hits", cpu_ready == 1);
        check("Word 3 = 0xDDDD3333", cpu_data == 32'hDDDD_3333);

        // =============================================================
        //  Test 7: Conflict miss (same index, different tag)
        // =============================================================
        $display("\n=== Test 7: Conflict miss evicts old line ===");

        // Same idx=0x23 but different tag (addr[31:12] differs)
        // Original: 0x2000_1230 → tag=0x20001, idx=0x23
        // Conflict: 0x2001_1230 → tag=0x20011, idx=0x23
        cpu_addr = 32'h2001_1234;
        @(posedge clk);
        #1;
        check("Conflict miss: cpu_ready=0", cpu_ready == 0);

        // Do refill for the new line
        do_refill(32'h1111_AAAA, 32'h2222_BBBB,
                  32'h3333_CCCC, 32'h4444_DDDD);

        // Should hit now
        @(posedge clk);
        #1;
        check("New line hits after refill", cpu_ready == 1);
        check("New word 1 = 0x2222BBBB", cpu_data == 32'h2222_BBBB);

        // =============================================================
        //  Test 8: Evicted address now misses
        // =============================================================
        $display("\n=== Test 8: Evicted address now misses ===");
        cpu_addr = 32'h2000_1234;  // original address
        #1;
        check("Evicted addr misses", cpu_ready == 0);

        // =============================================================
        //  Summary
        // =============================================================
        $display("\n=== I-cache tests: %0d passed, %0d failed ===",
                 pass_count, fail_count);
        if (fail_count == 0)
            $display("ALL ICACHE TESTS PASSED");
        else
            $display("SOME TESTS FAILED");
        $finish;
    end

    // Watchdog
    initial begin
        #500000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
