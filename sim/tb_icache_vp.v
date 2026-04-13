// =============================================================================
//  tb_icache_vp.v — I-Cache Verification Plan tests
//
//  Closes gaps G1-G11 from icache-verification.html
//  Uses mock SDRAM port (direct drive) for fast, deterministic testing.
// =============================================================================
`timescale 1ns/1ps

module tb_icache_vp;

    reg clk = 0;
    always #10 clk = ~clk;
    reg rst_n = 0;

    reg  [31:0] cpu_addr = 32'h2000_0000;
    wire [31:0] cpu_data;
    wire        cpu_ready;

    wire        sdram_req_valid;
    wire [22:0] sdram_req_addr;
    reg         sdram_req_ready = 0;
    reg  [31:0] sdram_rsp_data  = 0;
    reg         sdram_rsp_valid = 0;
    reg         sdram_rsp_last  = 0;

    icache dut (
        .clk(clk), .rst_n(rst_n),
        .cpu_addr(cpu_addr), .cpu_data(cpu_data), .cpu_ready(cpu_ready),
        .sdram_req_valid(sdram_req_valid), .sdram_req_addr(sdram_req_addr),
        .sdram_req_ready(sdram_req_ready),
        .sdram_rsp_data(sdram_rsp_data), .sdram_rsp_valid(sdram_rsp_valid),
        .sdram_rsp_last(sdram_rsp_last)
    );

    integer pass_count = 0, fail_count = 0;

    task check(input [255:0] name, input cond);
    begin
        if (cond) begin $display("  PASS: %0s", name); pass_count = pass_count + 1; end
        else      begin $display("  FAIL: %0s", name); fail_count = fail_count + 1; end
    end
    endtask

    // Helper: do a full refill with 4 known words
    task do_refill(input [31:0] w0, input [31:0] w1, input [31:0] w2, input [31:0] w3);
    begin
        wait(sdram_req_valid);
        @(posedge clk);
        sdram_req_ready = 1;
        @(posedge clk);
        sdram_req_ready = 0;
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

    // Helper: wait for cache to be ready after reset
    task wait_cache_ready;
    begin
        rst_n = 0;
        cpu_addr = 32'h0000_0000; // non-SDRAM to avoid triggering miss
        repeat(4) @(posedge clk);
        rst_n = 1;
        repeat(260) @(posedge clk); // wait past 256-cycle reset
    end
    endtask

    // Helper: build SDRAM address from tag, idx, word
    function [31:0] make_sdram_addr(input [19:0] tag, input [7:0] idx, input [1:0] word);
        make_sdram_addr = {tag, idx, word, 2'b00};
    endfunction

    initial begin
        $dumpfile("tb_icache_vp.vcd");
        $dumpvars(0, tb_icache_vp);

        // =====================================================================
        //  VP-2 H-4/H-5/H-6: Non-SDRAM address rejection (G2)
        // =====================================================================
        $display("\n=== VP-2: Non-SDRAM address rejection (G2) ===");
        wait_cache_ready;

        cpu_addr = 32'h0000_0100;   // boot ROM
        @(posedge clk); #1;
        check("H-4 boot ROM: cpu_ready=0", cpu_ready == 0);
        check("H-4 boot ROM: no miss", sdram_req_valid == 0);

        cpu_addr = 32'h4000_0000;   // MMIO
        @(posedge clk); #1;
        check("H-5 MMIO: cpu_ready=0", cpu_ready == 0);
        check("H-5 MMIO: no miss", sdram_req_valid == 0);

        cpu_addr = 32'h1000_0000;   // unmapped
        @(posedge clk); #1;
        check("H-6 unmapped: cpu_ready=0", cpu_ready == 0);
        check("H-6 unmapped: no miss", sdram_req_valid == 0);

        cpu_addr = 32'h3000_0000;   // above SDRAM
        @(posedge clk); #1;
        check("A-5 above SDRAM: cpu_ready=0", cpu_ready == 0);

        cpu_addr = 32'h1FFF_FFF0;   // just below SDRAM
        @(posedge clk); #1;
        check("A-4 below SDRAM: cpu_ready=0", cpu_ready == 0);

        // =====================================================================
        //  VP-5 A-2: Boundary index 255 (G3)
        // =====================================================================
        $display("\n=== VP-5: Boundary index 255 (G3) ===");
        wait_cache_ready;

        // idx=255: addr[11:4] = 0xFF → addr = 0x2000_0FF0 (tag=0x20000, idx=0xFF, word=0)
        cpu_addr = 32'h2000_0FF0;
        @(posedge clk); #1;
        check("A-2 idx=255: miss", cpu_ready == 0);
        do_refill(32'hFF00_0000, 32'hFF00_0001, 32'hFF00_0002, 32'hFF00_0003);
        @(posedge clk); @(posedge clk); #1;
        check("A-2 idx=255: hit after refill", cpu_ready == 1);
        check("A-2 idx=255: correct data", cpu_data == 32'hFF00_0000);

        // Also test word 3 at idx=255
        cpu_addr = 32'h2000_0FFC;
        @(posedge clk); #1;
        check("A-2 idx=255 word3: hit", cpu_ready == 1);
        check("A-2 idx=255 word3: data", cpu_data == 32'hFF00_0003);

        // =====================================================================
        //  VP-2 H-2/H-3: Word offsets on multiple indices (G8)
        // =====================================================================
        $display("\n=== VP-2: Word offsets on multiple indices (G8) ===");
        // idx=0 already testable (from 0x2000_0000), fill it
        cpu_addr = 32'h2000_0000;
        @(posedge clk);
        do_refill(32'hAA00_0000, 32'hAA00_0001, 32'hAA00_0002, 32'hAA00_0003);
        @(posedge clk); @(posedge clk); #1;

        // Test all 4 words on idx=0
        cpu_addr = 32'h2000_0000; @(posedge clk); #1;
        check("idx0 word0", cpu_data == 32'hAA00_0000);
        cpu_addr = 32'h2000_0004; @(posedge clk); #1;
        check("idx0 word1", cpu_data == 32'hAA00_0001);
        cpu_addr = 32'h2000_0008; @(posedge clk); #1;
        check("idx0 word2", cpu_data == 32'hAA00_0002);
        cpu_addr = 32'h2000_000C; @(posedge clk); #1;
        check("idx0 word3", cpu_data == 32'hAA00_0003);

        // Test all 4 words on idx=128 (addr = 0x2000_0800)
        cpu_addr = 32'h2000_0800;
        @(posedge clk);
        do_refill(32'hBB00_0000, 32'hBB00_0001, 32'hBB00_0002, 32'hBB00_0003);
        @(posedge clk); @(posedge clk); #1;

        cpu_addr = 32'h2000_0800; @(posedge clk); #1;
        check("idx128 word0", cpu_data == 32'hBB00_0000);
        cpu_addr = 32'h2000_080C; @(posedge clk); #1;
        check("idx128 word3", cpu_data == 32'hBB00_0003);

        // =====================================================================
        //  VP-3 M-3: Back-to-back misses (G4)
        // =====================================================================
        $display("\n=== VP-3: Back-to-back misses (G4) ===");
        wait_cache_ready;

        // Miss 1: idx=10
        cpu_addr = 32'h2000_00A0;
        @(posedge clk);
        do_refill(32'h1111_0000, 32'h1111_0001, 32'h1111_0002, 32'h1111_0003);
        @(posedge clk); @(posedge clk); #1;
        check("b2b miss1: hit", cpu_ready == 1);
        check("b2b miss1: data", cpu_data == 32'h1111_0000);

        // Miss 2: idx=20, immediately after
        cpu_addr = 32'h2000_0140;
        @(posedge clk); #1;
        check("b2b miss2: cpu_ready=0", cpu_ready == 0);
        do_refill(32'h2222_0000, 32'h2222_0001, 32'h2222_0002, 32'h2222_0003);
        @(posedge clk); @(posedge clk); #1;
        check("b2b miss2: hit", cpu_ready == 1);
        check("b2b miss2: data", cpu_data == 32'h2222_0000);

        // Verify miss1 still cached
        cpu_addr = 32'h2000_00A0;
        @(posedge clk); #1;
        check("b2b miss1 still cached", cpu_ready == 1);
        check("b2b miss1 still correct", cpu_data == 32'h1111_0000);

        // =====================================================================
        //  VP-3 M-5: Tag value verification (G7)
        // =====================================================================
        $display("\n=== VP-3: Tag value verification (G7) ===");
        // After filling idx=10 with addr 0x2000_00A0, tag should be 0x20000
        check("M-5 tag[10] = 0x20000", dut.tag_ram[10] == 20'h20000);
        check("M-5 valid[10] = 1", dut.valid[10] == 1'b1);

        // =====================================================================
        //  VP-6 RF-2: Arbiter delays req_ready (G5)
        // =====================================================================
        $display("\n=== VP-6: Delayed req_ready (G5) ===");
        wait_cache_ready;

        cpu_addr = 32'h2000_0500;
        @(posedge clk);  // miss detected, enters MISS_REQ

        // Hold req_ready=0 for 15 cycles, verify req_valid stays high
        begin : arb_delay
            integer d;
            reg req_stable;
            req_stable = 1;
            for (d = 0; d < 15; d = d + 1) begin
                @(posedge clk);
                if (!sdram_req_valid) req_stable = 0;
            end
            check("RF-2 req_valid held 15 cycles", req_stable);
        end

        // Now grant
        do_refill(32'hDEAD_0000, 32'hDEAD_0001, 32'hDEAD_0002, 32'hDEAD_0003);
        @(posedge clk); @(posedge clk); #1;
        check("RF-2 hit after delayed refill", cpu_ready == 1);
        check("RF-2 data correct", cpu_data == 32'hDEAD_0000);

        // =====================================================================
        //  VP-6 RF-3: Gaps in rsp_valid (G6)
        // =====================================================================
        $display("\n=== VP-6: Gaps in rsp_valid (G6) ===");
        wait_cache_ready;

        cpu_addr = 32'h2000_0600;
        @(posedge clk);
        wait(sdram_req_valid);
        @(posedge clk);
        sdram_req_ready = 1;
        @(posedge clk);
        sdram_req_ready = 0;

        // Word 0
        sdram_rsp_valid = 1; sdram_rsp_data = 32'hAAAA_0000; sdram_rsp_last = 0;
        @(posedge clk);
        // Drop rsp_valid for 5 cycles (gap — simulates refresh)
        sdram_rsp_valid = 0;
        repeat(5) @(posedge clk);
        // Word 1
        sdram_rsp_valid = 1; sdram_rsp_data = 32'hAAAA_0001;
        @(posedge clk);
        // Word 2 (immediate)
        sdram_rsp_data = 32'hAAAA_0002;
        @(posedge clk);
        // Another gap
        sdram_rsp_valid = 0;
        repeat(3) @(posedge clk);
        // Word 3 (last)
        sdram_rsp_valid = 1; sdram_rsp_data = 32'hAAAA_0003; sdram_rsp_last = 1;
        @(posedge clk);
        sdram_rsp_valid = 0; sdram_rsp_last = 0;

        @(posedge clk); @(posedge clk); #1;
        check("RF-3 hit after gapped refill", cpu_ready == 1);
        check("RF-3 word0", cpu_data == 32'hAAAA_0000);
        cpu_addr = 32'h2000_0604; @(posedge clk); #1;
        check("RF-3 word1", cpu_data == 32'hAAAA_0001);
        cpu_addr = 32'h2000_0608; @(posedge clk); #1;
        check("RF-3 word2", cpu_data == 32'hAAAA_0002);
        cpu_addr = 32'h2000_060C; @(posedge clk); #1;
        check("RF-3 word3", cpu_data == 32'hAAAA_0003);

        // =====================================================================
        //  VP-1 RS-4: Reset during MISS_FILL (G1)
        // =====================================================================
        $display("\n=== VP-1: Reset during MISS_FILL (G1) ===");
        // Start fresh
        rst_n = 0;
        cpu_addr = 32'h0000_0000;
        repeat(4) @(posedge clk);
        rst_n = 1;
        repeat(260) @(posedge clk);

        // Trigger a miss
        cpu_addr = 32'h2000_0700;
        @(posedge clk);
        wait(sdram_req_valid);
        @(posedge clk);
        sdram_req_ready = 1;
        @(posedge clk);
        sdram_req_ready = 0;

        // Feed 2 of 4 words
        sdram_rsp_valid = 1; sdram_rsp_data = 32'hBAD0_0000; sdram_rsp_last = 0;
        @(posedge clk);
        sdram_rsp_data = 32'hBAD0_0001;
        @(posedge clk);
        sdram_rsp_valid = 0;

        // RESET mid-fill!
        rst_n = 0;
        repeat(4) @(posedge clk);
        rst_n = 1;
        repeat(260) @(posedge clk);

        // Now access the same address — must MISS (valid should be cleared)
        cpu_addr = 32'h2000_0700;
        @(posedge clk); @(posedge clk); #1;
        check("RS-4 reset mid-fill: cpu_ready=0 (not stale hit)", cpu_ready == 0);
        // Verify valid bit is cleared
        // idx for 0x2000_0700: addr[11:4] = 0x70
        check("RS-4 valid[0x70] = 0 after reset", dut.valid[8'h70] == 1'b0);

        // =====================================================================
        //  VP-1 RS-5: Reset clears previously cached line
        // =====================================================================
        $display("\n=== VP-1: Reset clears cached line (RS-5) ===");
        // Fill a line first
        do_refill(32'hCC00_0000, 32'hCC00_0001, 32'hCC00_0002, 32'hCC00_0003);
        @(posedge clk); @(posedge clk); #1;
        check("RS-5 pre-reset: hit", cpu_ready == 1);

        // Reset
        rst_n = 0;
        cpu_addr = 32'h0000_0000;
        repeat(4) @(posedge clk);
        rst_n = 1;
        repeat(260) @(posedge clk);

        // Access same address — must miss
        cpu_addr = 32'h2000_0700;
        @(posedge clk); @(posedge clk); #1;
        check("RS-5 post-reset: miss (valid cleared)", cpu_ready == 0);

        // =====================================================================
        //  VP-4 C-4: Adjacent indices don't interfere
        // =====================================================================
        $display("\n=== VP-4: Adjacent indices (C-4) ===");
        wait_cache_ready;

        // Fill idx=10
        cpu_addr = 32'h2000_00A0;
        @(posedge clk);
        do_refill(32'h10_100000, 32'h10_100001, 32'h10_100002, 32'h10_100003);
        @(posedge clk); @(posedge clk);

        // Fill idx=11
        cpu_addr = 32'h2000_00B0;
        @(posedge clk);
        do_refill(32'h11_110000, 32'h11_110001, 32'h11_110002, 32'h11_110003);
        @(posedge clk); @(posedge clk); #1;

        // Verify idx=10 still correct
        cpu_addr = 32'h2000_00A0; @(posedge clk); #1;
        check("C-4 idx10 still cached", cpu_ready == 1);
        check("C-4 idx10 correct data", cpu_data == 32'h10_100000);

        // Verify idx=11
        cpu_addr = 32'h2000_00B0; @(posedge clk); #1;
        check("C-4 idx11 cached", cpu_ready == 1);
        check("C-4 idx11 correct data", cpu_data == 32'h11_110000);

        // =====================================================================
        //  VP-8 S-5: Tight loop simulation
        // =====================================================================
        $display("\n=== VP-8: Tight loop (S-5) ===");
        wait_cache_ready;

        // 8-instruction loop in 2 cache lines
        // Line A: idx=0, words 0-3
        // Line B: idx=1, words 0-3
        begin : tight_loop
            integer iter, miss_count, hit_count;
            miss_count = 0;
            hit_count = 0;

            for (iter = 0; iter < 50; iter = iter + 1) begin : loop_body
                integer w;
                for (w = 0; w < 8; w = w + 1) begin
                    cpu_addr = 32'h2000_0000 + (w * 4);
                    @(posedge clk); #1;
                    if (cpu_ready) begin
                        hit_count = hit_count + 1;
                    end else begin
                        miss_count = miss_count + 1;
                        // Feed refill
                        do_refill(
                            32'hE000_0000 + (w/4)*4,
                            32'hE000_0001 + (w/4)*4,
                            32'hE000_0002 + (w/4)*4,
                            32'hE000_0003 + (w/4)*4
                        );
                        @(posedge clk); @(posedge clk);
                    end
                end
            end

            $display("  Loop: %0d hits, %0d misses (expect 2 cold misses)", hit_count, miss_count);
            check("S-5 cold misses = 2", miss_count == 2);
            check("S-5 hits = 398", hit_count == 398);
        end

        // =====================================================================
        //  VP-9: Miss latency measurement
        // =====================================================================
        $display("\n=== VP-9: Miss latency (G10) ===");
        wait_cache_ready;
        begin : latency_meas
            integer lat_start, lat_end, lat;
            cpu_addr = 32'h2000_2000;
            @(posedge clk);
            lat_start = $time;

            do_refill(32'hDA7A_0000, 32'hDA7A_0001, 32'hDA7A_0002, 32'hDA7A_0003);
            @(posedge clk); @(posedge clk);
            lat_end = $time;
            lat = (lat_end - lat_start) / 20;
            $display("  Miss latency (mock): %0d cycles", lat);
            check("miss latency < 20 cycles (mock)", lat < 20);
        end

        // =====================================================================
        //  Summary
        // =====================================================================
        $display("\n==============================================================");
        $display("  I-CACHE VERIFICATION PLAN RESULTS");
        $display("  %0d / %0d tests passed", pass_count, pass_count + fail_count);
        if (fail_count > 0)
            $display("  *** %0d FAILURES ***", fail_count);
        else
            $display("  ALL VP TESTS PASSED");
        $display("==============================================================\n");
        $finish;
    end

    initial begin
        #50_000_000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
