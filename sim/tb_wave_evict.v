// =============================================================================
//  tb_wave_evict.v — Simplest cache fill → evict → refill waveform
//
//  3 events, very short, easy to follow in GTKWave:
//
//  Event 1: Fetch 0x2000_0000 — cold miss, line fills with AAAA data
//           After fill: cpu_ready=1, cpu_data=AAAA_0000
//
//  Event 2: Fetch 0x2000_1000 — CONFLICT miss (same idx=0, different tag)
//           Cache EVICTS the AAAA line, fills with BBBB data
//           After fill: cpu_ready=1, cpu_data=BBBB_0000
//
//  Event 3: Fetch 0x2000_0000 again — MISS! The AAAA data is gone.
//           Cache refills from SDRAM again.
//
//  Key signals to watch:
//    cache_state  — IDLE / MISS_REQ / MISS_FILL
//    hit_miss     — HIT / MISS / STALL
//    cpu_addr     — the address being fetched
//    cpu_data     — the instruction returned
//    cpu_ready    — 1 = data valid
//    tag_at_idx0  — what tag is stored at cache index 0 (changes on eviction!)
//    valid_idx0   — valid bit for index 0
//    data_word0   — first word of data at index 0 (changes on refill!)
//
//  Run:  cd sim && /opt/homebrew/bin/gtkwave tb_wave_evict.vcd
// =============================================================================
`timescale 1ns/1ps

module tb_wave_evict;

    reg clk = 0;
    always #10 clk = ~clk;
    reg rst_n = 0;

    reg  [31:0] cpu_addr;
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

    // ---- Signals for GTKWave visibility ----

    // Cache state decoded
    reg [79:0] cache_state;
    always @(*) begin
        case (dut.state)
            2'd0: cache_state = "RESET     ";
            2'd1: cache_state = "IDLE      ";
            2'd2: cache_state = "MISS_REQ  ";
            2'd3: cache_state = "MISS_FILL ";
            default: cache_state = "???       ";
        endcase
    end

    // Hit/miss decoded
    reg [39:0] hit_miss;
    always @(*) begin
        if (dut.state != 2'd1)     hit_miss = "STALL";
        else if (cpu_ready)        hit_miss = "HIT  ";
        else                       hit_miss = "MISS ";
    end

    // Internal cache state at index 0 — exposed for waveform
    wire [19:0] tag_at_idx0  = dut.tag_ram[0];     // what tag is stored
    wire        valid_idx0   = dut.valid[0];        // is the line valid?
    wire [31:0] data_word0   = dut.data_ram[0];     // first word of the line
    wire [31:0] data_word1   = dut.data_ram[1];     // second word
    wire [31:0] data_word2   = dut.data_ram[2];     // third word
    wire [31:0] data_word3   = dut.data_ram[3];     // fourth word

    // Event markers
    reg ev1_fill = 0;
    reg ev2_evict = 0;
    reg ev3_refetch = 0;

    // Refill helper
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

    initial begin
        $dumpfile("tb_wave_evict.vcd");
        $dumpvars(0, tb_wave_evict);

        rst_n = 0;
        cpu_addr = 32'h0000_0000;
        #100;
        rst_n = 1;
        repeat(260) @(posedge clk);  // wait for cache reset

        // =============================================================
        //  Event 1: Fill index 0 with "AAAA" data
        //
        //  addr = 0x2000_0000 → tag = 0x20000, idx = 0
        //  Before: valid_idx0 = 0, tag = xxx, data = xxx
        //  After:  valid_idx0 = 1, tag = 0x20000, data = AAAA_xxxx
        // =============================================================
        $display("\n--- Event 1: Fill idx 0 (addr 0x2000_0000) ---");
        ev1_fill = 1;
        cpu_addr = 32'h2000_0000;
        @(posedge clk);
        ev1_fill = 0;

        $display("  Before fill: valid=%b tag=%05h data=%08h",
                 valid_idx0, tag_at_idx0, data_word0);

        do_refill(32'hAAAA_0000, 32'hAAAA_1111, 32'hAAAA_2222, 32'hAAAA_3333);
        @(posedge clk); @(posedge clk);

        $display("  After fill:  valid=%b tag=%05h data=%08h",
                 valid_idx0, tag_at_idx0, data_word0);
        $display("  cpu_ready=%b cpu_data=%08h", cpu_ready, cpu_data);

        // Let it sit for a few cycles so you can see the hit in the waveform
        repeat(5) @(posedge clk);

        // =============================================================
        //  Event 2: Evict! Fetch 0x2000_1000 — same idx=0, tag=0x20001
        //
        //  This address has idx=0 (same slot!) but tag=0x20001 (different)
        //  The cache OVERWRITES the AAAA line with BBBB data
        //
        //  Watch in GTKWave:
        //    tag_at_idx0 changes from 0x20000 → 0x20001
        //    data_word0  changes from AAAA_0000 → BBBB_0000
        //    The old AAAA data is gone forever (no write-back!)
        // =============================================================
        $display("\n--- Event 2: Evict! Fetch 0x2000_1000 (same idx, different tag) ---");
        ev2_evict = 1;
        cpu_addr = 32'h2000_1000;
        @(posedge clk);
        ev2_evict = 0;

        $display("  Miss detected — old line being evicted");
        $display("  BEFORE refill: tag=%05h data=%08h (still AAAA — not yet overwritten)",
                 tag_at_idx0, data_word0);

        do_refill(32'hBBBB_0000, 32'hBBBB_1111, 32'hBBBB_2222, 32'hBBBB_3333);
        @(posedge clk); @(posedge clk);

        $display("  AFTER refill:  tag=%05h data=%08h (now BBBB — AAAA is gone!)",
                 tag_at_idx0, data_word0);
        $display("  cpu_ready=%b cpu_data=%08h", cpu_ready, cpu_data);

        repeat(5) @(posedge clk);

        // =============================================================
        //  Event 3: Try to fetch 0x2000_0000 again — MISS!
        //
        //  The AAAA data was evicted in event 2.
        //  The cache must re-fetch it from SDRAM.
        //  Watch: tag_at_idx0 changes back from 0x20001 → 0x20000
        // =============================================================
        $display("\n--- Event 3: Re-fetch 0x2000_0000 — MISS (was evicted!) ---");
        ev3_refetch = 1;
        cpu_addr = 32'h2000_0000;
        @(posedge clk); #1;
        ev3_refetch = 0;

        $display("  cpu_ready=%b (MISS — AAAA data is gone, must re-fetch)", cpu_ready);

        do_refill(32'hAAAA_0000, 32'hAAAA_1111, 32'hAAAA_2222, 32'hAAAA_3333);
        @(posedge clk); @(posedge clk);

        $display("  After re-fetch: tag=%05h data=%08h cpu_ready=%b",
                 tag_at_idx0, data_word0, cpu_ready);

        repeat(5) @(posedge clk);
        $display("\n--- Done ---");
        $finish;
    end

    initial begin
        #1_000_000;
        $display("TIMEOUT");
        $finish;
    end
endmodule
