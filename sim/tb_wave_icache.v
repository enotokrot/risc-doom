// =============================================================================
//  tb_wave_icache.v — I-cache waveform scenario for GTKWave
//
//  Scenario: simulate what happens when Doom boots and starts running code
//  from SDRAM. Shows cold misses filling the cache, then warm hits as the
//  CPU re-executes the same instructions in a loop.
//
//  Events:
//    1. Cold miss on line 0 (first instruction fetch ever)
//    2. Hit on words 1-3 of line 0 (sequential fetch within cached line)
//    3. Cold miss on line 1 (PC crosses to next cache line)
//    4. Hit on line 1 words 1-3
//    5. "Jump back" — re-fetch line 0 word 0 (simulates a loop branch)
//       This is a HIT — line 0 is still cached from event 1
//    6. Walk through line 0 again — all hits
//    7. Conflict miss — different code at same index evicts line 0
//
//  Run:  make -C sim wave_icache
//  View: /opt/homebrew/bin/gtkwave sim/tb_wave_icache.vcd
// =============================================================================
`timescale 1ns/1ps

module tb_wave_icache;

    reg clk = 0;
    always #10 clk = ~clk;
    reg rst_n = 0;

    reg  [31:0] cpu_addr;
    wire [31:0] cpu_data;
    wire        cpu_ready;

    wire        ic_req_valid;
    wire [22:0] ic_req_addr;
    wire        ic_req_ready;
    wire [31:0] ic_rsp_data;
    wire        ic_rsp_valid;
    wire        ic_rsp_last;

    wire        ctrl_req_valid, ctrl_req_we, ctrl_req_burst;
    wire [22:0] ctrl_req_addr;
    wire [31:0] ctrl_req_wdata;
    wire [3:0]  ctrl_req_be;
    wire        ctrl_req_ready;
    wire [31:0] ctrl_rsp_data;
    wire        ctrl_rsp_valid, ctrl_rsp_last;
    wire        init_done;

    wire sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0] sdram_ba;
    wire [12:0] sdram_addr;
    wire [1:0] sdram_dqm;
    wire [15:0] sdram_dq;

    // ---- I-cache ----
    icache u_icache (
        .clk(clk), .rst_n(rst_n),
        .cpu_addr(cpu_addr), .cpu_data(cpu_data), .cpu_ready(cpu_ready),
        .sdram_req_valid(ic_req_valid), .sdram_req_addr(ic_req_addr),
        .sdram_req_ready(ic_req_ready),
        .sdram_rsp_data(ic_rsp_data), .sdram_rsp_valid(ic_rsp_valid),
        .sdram_rsp_last(ic_rsp_last)
    );

    // ---- Arbiter (D-port tied off) ----
    sdram_arbiter u_arb (
        .clk(clk), .rst_n(rst_n),
        .i_req_valid(ic_req_valid), .i_req_addr(ic_req_addr),
        .i_req_ready(ic_req_ready), .i_rsp_data(ic_rsp_data),
        .i_rsp_valid(ic_rsp_valid), .i_rsp_last(ic_rsp_last),
        .d_req_valid(1'b0), .d_req_we(1'b0), .d_req_addr(23'd0),
        .d_req_wdata(32'd0), .d_req_be(4'd0),
        .d_req_ready(), .d_rsp_data(), .d_rsp_valid(),
        .ctrl_req_valid(ctrl_req_valid), .ctrl_req_we(ctrl_req_we),
        .ctrl_req_addr(ctrl_req_addr), .ctrl_req_wdata(ctrl_req_wdata),
        .ctrl_req_be(ctrl_req_be), .ctrl_req_burst(ctrl_req_burst),
        .ctrl_req_ready(ctrl_req_ready),
        .ctrl_rsp_data(ctrl_rsp_data), .ctrl_rsp_valid(ctrl_rsp_valid),
        .ctrl_rsp_last(ctrl_rsp_last)
    );

    // ---- SDRAM controller ----
    sdram_ctrl u_ctrl (
        .clk(clk), .rst_n(rst_n),
        .req_valid(ctrl_req_valid), .req_we(ctrl_req_we), .req_addr(ctrl_req_addr),
        .req_wdata(ctrl_req_wdata), .req_be(ctrl_req_be), .req_burst(ctrl_req_burst),
        .req_ready(ctrl_req_ready),
        .rsp_data(ctrl_rsp_data), .rsp_valid(ctrl_rsp_valid), .rsp_last(ctrl_rsp_last),
        .init_done(init_done),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n),
        .sdram_ba(sdram_ba), .sdram_addr(sdram_addr),
        .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq)
    );

    // ---- SDRAM model ----
    sdram_model u_model (
        .clk(clk), .cke(sdram_cke),
        .cs_n(sdram_cs_n), .ras_n(sdram_ras_n),
        .cas_n(sdram_cas_n), .we_n(sdram_we_n),
        .ba(sdram_ba), .addr(sdram_addr),
        .dqm(sdram_dqm), .dq(sdram_dq)
    );

    // ---- Decoded signals for GTKWave ----
    reg [79:0] cache_state;
    always @(*) begin
        case (u_icache.state)
            2'd0: cache_state = "RESET     ";
            2'd1: cache_state = "IDLE      ";
            2'd2: cache_state = "MISS_REQ  ";
            2'd3: cache_state = "MISS_FILL ";
            default: cache_state = "???       ";
        endcase
    end

    reg [39:0] hit_miss;
    always @(*) begin
        if (u_icache.state != 2'd1)     hit_miss = "STALL";
        else if (cpu_ready)             hit_miss = "HIT  ";
        else                            hit_miss = "MISS ";
    end

    // Event markers for navigation
    reg ev1_cold_miss0 = 0;
    reg ev2_line0_hits = 0;
    reg ev3_cold_miss1 = 0;
    reg ev4_line1_hits = 0;
    reg ev5_loop_back  = 0;
    reg ev6_line0_rehit = 0;
    reg ev7_conflict   = 0;

    // ---- Pre-load "Doom code" into SDRAM model ----
    // Line 0 (idx=0): 4 instructions at 0x2000_0000
    //   ADDI x1, x0, 10     = 0x00A00093
    //   ADDI x2, x0, 20     = 0x01400113
    //   ADD  x3, x1, x2     = 0x002081B3
    //   BEQ  x0, x0, -16    = 0xFE000CE3  (branch back to word 0 — the loop)
    //
    // Line 1 (idx=1): 4 instructions at 0x2000_0010
    //   LUI  x4, 0xDEADB    = 0xDEADB237
    //   ADDI x4, x4, -273   = 0xEEF20213
    //   SW   x4, 0(x1)      = 0x0040A023
    //   JAL  x0, -16         = 0xFF1FF06F  (jump back — the loop)
    //
    // Line at conflicting index (idx=0 but different tag): 0x2000_1000
    //   MUL  x5, x1, x2     = 0x022082B3
    //   NOP                  = 0x00000013
    //   NOP                  = 0x00000013
    //   NOP                  = 0x00000013
    initial begin
        // Line 0: addr 0x2000_0000 → bank=0, row=0, cols 0-7
        u_model.mem[0][0] = 16'h0093; u_model.mem[0][1] = 16'h00A0;  // ADDI x1,x0,10
        u_model.mem[0][2] = 16'h0113; u_model.mem[0][3] = 16'h0140;  // ADDI x2,x0,20
        u_model.mem[0][4] = 16'h81B3; u_model.mem[0][5] = 16'h0020;  // ADD  x3,x1,x2
        u_model.mem[0][6] = 16'h0CE3; u_model.mem[0][7] = 16'hFE00;  // BEQ  loop

        // Line 1: addr 0x2000_0010 → bank=0, row=0, cols 8-15
        u_model.mem[0][8]  = 16'hB237; u_model.mem[0][9]  = 16'hDEAD; // LUI  x4,0xDEADB
        u_model.mem[0][10] = 16'h0213; u_model.mem[0][11] = 16'hEEF2; // ADDI x4,x4,-273
        u_model.mem[0][12] = 16'hA023; u_model.mem[0][13] = 16'h0040; // SW   x4,0(x1)
        u_model.mem[0][14] = 16'hF06F; u_model.mem[0][15] = 16'hFF1F; // JAL  loop

        // Conflict line: addr 0x2000_1000 → same idx=0, different tag
        // bank=0, row=0, cols 128-135  (0x1000 >> 1 = 0x800 in col space, but
        // actually addr[8:1]=0x00 for this addr so it maps to col 0 in a different row)
        // addr 0x2000_1000: [22:21]=0(bank), [20:9]=2(row), [8:1]=0(col)
        u_model.mem[0][2*256 + 0] = 16'h82B3; u_model.mem[0][2*256 + 1] = 16'h0220; // MUL
        u_model.mem[0][2*256 + 2] = 16'h0013; u_model.mem[0][2*256 + 3] = 16'h0000; // NOP
        u_model.mem[0][2*256 + 4] = 16'h0013; u_model.mem[0][2*256 + 5] = 16'h0000; // NOP
        u_model.mem[0][2*256 + 6] = 16'h0013; u_model.mem[0][2*256 + 7] = 16'h0000; // NOP
    end

    // ---- Main scenario ----
    initial begin
        $dumpfile("tb_wave_icache.vcd");
        $dumpvars(0, tb_wave_icache);

        rst_n = 0;
        cpu_addr = 32'h0000_0000;
        #100;
        rst_n = 1;

        wait(init_done);
        repeat(300) @(posedge clk);  // cache reset (256 cycles)

        // =============================================================
        //  Event 1: Cold miss on line 0 — first instruction fetch
        // =============================================================
        $display("\n--- Event 1: Cold miss on 0x2000_0000 (first fetch ever) ---");
        ev1_cold_miss0 = 1;
        cpu_addr = 32'h2000_0000;
        @(posedge clk); ev1_cold_miss0 = 0;

        // Wait for refill
        while (!cpu_ready) @(posedge clk);
        $display("  HIT: %08h (ADDI x1,x0,10 = 0x00A00093) %s",
                 cpu_data, (cpu_data == 32'h00A00093) ? "OK" : "WRONG");

        // =============================================================
        //  Event 2: Hits on words 1-3 of line 0 (sequential PC walk)
        // =============================================================
        $display("\n--- Event 2: Sequential hits on line 0 ---");
        ev2_line0_hits = 1; @(posedge clk); ev2_line0_hits = 0;

        cpu_addr = 32'h2000_0004;  // word 1: ADDI x2,x0,20
        @(posedge clk); #1;
        $display("  HIT: %08h (ADDI x2,x0,20 = 0x01400113) %s",
                 cpu_data, (cpu_data == 32'h01400113) ? "OK" : "WRONG");

        cpu_addr = 32'h2000_0008;  // word 2: ADD x3,x1,x2
        @(posedge clk); #1;
        $display("  HIT: %08h (ADD x3,x1,x2  = 0x002081B3) %s",
                 cpu_data, (cpu_data == 32'h002081B3) ? "OK" : "WRONG");

        cpu_addr = 32'h2000_000C;  // word 3: BEQ loop
        @(posedge clk); #1;
        $display("  HIT: %08h (BEQ loop      = 0xFE000CE3) %s",
                 cpu_data, (cpu_data == 32'hFE000CE3) ? "OK" : "WRONG");

        // =============================================================
        //  Event 3: Cold miss on line 1 — PC crosses cache line boundary
        // =============================================================
        $display("\n--- Event 3: Cold miss on 0x2000_0010 (new cache line) ---");
        ev3_cold_miss1 = 1;
        cpu_addr = 32'h2000_0010;
        @(posedge clk); ev3_cold_miss1 = 0;

        while (!cpu_ready) @(posedge clk);
        $display("  HIT: %08h (LUI x4,0xDEADB = 0xDEADB237) %s",
                 cpu_data, (cpu_data == 32'hDEADB237) ? "OK" : "WRONG");

        // =============================================================
        //  Event 4: Hits on line 1 words 1-3
        // =============================================================
        $display("\n--- Event 4: Sequential hits on line 1 ---");
        ev4_line1_hits = 1; @(posedge clk); ev4_line1_hits = 0;

        cpu_addr = 32'h2000_0014;
        @(posedge clk); #1;
        $display("  HIT: %08h (ADDI x4,x4,-273) %s",
                 cpu_data, (cpu_data == 32'hEEF20213) ? "OK" : "WRONG");

        cpu_addr = 32'h2000_0018;
        @(posedge clk); #1;
        $display("  HIT: %08h (SW x4,0(x1))", cpu_data);

        cpu_addr = 32'h2000_001C;
        @(posedge clk); #1;
        $display("  HIT: %08h (JAL loop)", cpu_data);

        // =============================================================
        //  Event 5: Loop back — re-fetch line 0 word 0
        //  THIS IS THE KEY MOMENT: line 0 is still cached!
        // =============================================================
        $display("\n--- Event 5: Loop back to 0x2000_0000 (should be HIT!) ---");
        ev5_loop_back = 1;
        cpu_addr = 32'h2000_0000;
        @(posedge clk); #1;
        ev5_loop_back = 0;
        $display("  %s: %08h %s",
                 cpu_ready ? "HIT " : "MISS",
                 cpu_data,
                 (cpu_ready && cpu_data == 32'h00A00093) ? "OK — cache saved ~24 cycles!" : "");

        // =============================================================
        //  Event 6: Walk line 0 again — all hits (simulates loop iteration 2)
        // =============================================================
        $display("\n--- Event 6: Second loop iteration — all hits ---");
        ev6_line0_rehit = 1; @(posedge clk); ev6_line0_rehit = 0;

        cpu_addr = 32'h2000_0004; @(posedge clk); #1;
        $display("  HIT: %08h", cpu_data);
        cpu_addr = 32'h2000_0008; @(posedge clk); #1;
        $display("  HIT: %08h", cpu_data);
        cpu_addr = 32'h2000_000C; @(posedge clk); #1;
        $display("  HIT: %08h", cpu_data);

        repeat(3) @(posedge clk);

        // =============================================================
        //  Event 7: Conflict miss — code at 0x2000_1000 evicts line 0
        //  addr 0x2000_1000 has idx=0 (same as line 0) but tag=0x20001
        // =============================================================
        $display("\n--- Event 7: Conflict miss at 0x2000_1000 (evicts line 0!) ---");
        ev7_conflict = 1;
        cpu_addr = 32'h2000_1000;
        @(posedge clk); ev7_conflict = 0;

        while (!cpu_ready) @(posedge clk);
        $display("  HIT: %08h (MUL x5,x1,x2 = 0x022082B3) %s",
                 cpu_data, (cpu_data == 32'h022082B3) ? "OK" : "WRONG");

        // Line 0 is now evicted — prove it
        cpu_addr = 32'h2000_0000;
        @(posedge clk); #1;
        $display("  Line 0 after conflict: %s (expected MISS — line 0 was evicted)",
                 cpu_ready ? "HIT (BUG!)" : "MISS (correct)");

        repeat(10) @(posedge clk);
        $display("\n--- Done ---");
        $finish;
    end

    initial begin
        #50_000_000;
        $display("TIMEOUT");
        $finish;
    end
endmodule
