// =============================================================================
//  tb_arbiter.v — Testbench for sdram_arbiter
//
//  Uses a MOCK controller (register-driven from the testbench).
//  Tests:
//    1. D wins same-cycle priority
//    2. D blocked during I-burst, granted after burst completes
//    3. I-only request and burst completion
// =============================================================================
`timescale 1ns/1ps

module tb_arbiter;

    reg         clk, rst_n;

    // I-cache port
    reg         i_req_valid;
    reg  [22:0] i_req_addr;
    wire        i_req_ready;
    wire [31:0] i_rsp_data;
    wire        i_rsp_valid;
    wire        i_rsp_last;

    // D-side port
    reg         d_req_valid;
    reg         d_req_we;
    reg  [22:0] d_req_addr;
    reg  [31:0] d_req_wdata;
    reg  [3:0]  d_req_be;
    wire        d_req_ready;
    wire [31:0] d_rsp_data;
    wire        d_rsp_valid;

    // Mock controller signals
    reg         ctrl_req_ready;
    reg  [31:0] ctrl_rsp_data;
    reg         ctrl_rsp_valid;
    reg         ctrl_rsp_last;

    wire        ctrl_req_valid;
    wire        ctrl_req_we;
    wire [22:0] ctrl_req_addr;
    wire [31:0] ctrl_req_wdata;
    wire [3:0]  ctrl_req_be;
    wire        ctrl_req_burst;

    sdram_arbiter uut (
        .clk            (clk),
        .rst_n          (rst_n),
        .i_req_valid    (i_req_valid),
        .i_req_addr     (i_req_addr),
        .i_req_ready    (i_req_ready),
        .i_rsp_data     (i_rsp_data),
        .i_rsp_valid    (i_rsp_valid),
        .i_rsp_last     (i_rsp_last),
        .d_req_valid    (d_req_valid),
        .d_req_we       (d_req_we),
        .d_req_addr     (d_req_addr),
        .d_req_wdata    (d_req_wdata),
        .d_req_be       (d_req_be),
        .d_req_ready    (d_req_ready),
        .d_rsp_data     (d_rsp_data),
        .d_rsp_valid    (d_rsp_valid),
        .ctrl_req_valid (ctrl_req_valid),
        .ctrl_req_we    (ctrl_req_we),
        .ctrl_req_addr  (ctrl_req_addr),
        .ctrl_req_wdata (ctrl_req_wdata),
        .ctrl_req_be    (ctrl_req_be),
        .ctrl_req_burst (ctrl_req_burst),
        .ctrl_req_ready (ctrl_req_ready),
        .ctrl_rsp_data  (ctrl_rsp_data),
        .ctrl_rsp_valid (ctrl_rsp_valid),
        .ctrl_rsp_last  (ctrl_rsp_last)
    );

    always #5 clk = ~clk;

    integer pass_count = 0;
    integer fail_count = 0;

    task check(input [255:0] name, input cond);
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

    task clear_all;
        begin
            i_req_valid = 0; i_req_addr = 0;
            d_req_valid = 0; d_req_we = 0; d_req_addr = 0;
            d_req_wdata = 0; d_req_be = 0;
            ctrl_req_ready = 0;
            ctrl_rsp_data = 0; ctrl_rsp_valid = 0; ctrl_rsp_last = 0;
        end
    endtask

    initial begin
        $dumpfile("tb_arbiter.vcd");
        $dumpvars(0, tb_arbiter);
        clk = 0;
        rst_n = 0;
        clear_all;
        @(posedge clk); @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // =============================================================
        //  Test 1: D wins same-cycle
        // =============================================================
        $display("\n=== Test 1: D wins same-cycle ===");
        clear_all;
        // Drive inputs BEFORE the clock edge
        i_req_valid = 1; i_req_addr = 23'h100;
        d_req_valid = 1; d_req_we = 1; d_req_addr = 23'h200;
        d_req_wdata = 32'hDEAD_BEEF; d_req_be = 4'b1111;
        ctrl_req_ready = 1;

        // Combinational outputs should be valid NOW (before next posedge)
        // The grant signals are combinational from state==IDLE && inputs
        #1;
        check("D gets ready",       d_req_ready == 1);
        check("I blocked",          i_req_ready == 0);
        check("ctrl addr = D addr", ctrl_req_addr == 23'h200);
        check("ctrl we = 1",        ctrl_req_we == 1);
        check("ctrl burst = 0",     ctrl_req_burst == 0);
        check("ctrl wdata",         ctrl_req_wdata == 32'hDEAD_BEEF);

        // Now clock edge: state → BUSY_D
        @(posedge clk);
        // Deassert requests, send response
        d_req_valid = 0; i_req_valid = 0;
        ctrl_req_ready = 0;
        ctrl_rsp_valid = 1; ctrl_rsp_data = 32'hCAFE_0001;
        #1;
        check("D rsp valid",  d_rsp_valid == 1);
        check("D rsp data",   d_rsp_data == 32'hCAFE_0001);
        check("I rsp silent", i_rsp_valid == 0);

        // Clean up
        @(posedge clk);
        ctrl_rsp_valid = 0;
        @(posedge clk); // back to IDLE

        // =============================================================
        //  Test 2: D blocked during I-burst, granted after
        // =============================================================
        $display("\n=== Test 2: D blocked during I-burst ===");
        clear_all;

        // I requests alone, controller ready
        i_req_valid = 1; i_req_addr = 23'h300;
        ctrl_req_ready = 1;
        #1;
        check("I gets ready",    i_req_ready == 1);
        check("ctrl burst = 1",  ctrl_req_burst == 1);
        check("ctrl addr = I",   ctrl_req_addr == 23'h300);

        // Clock: state → BUSY_I
        @(posedge clk);
        i_req_valid = 0;
        ctrl_req_ready = 0;

        // Burst word 1 — D arrives mid-burst
        ctrl_rsp_valid = 1; ctrl_rsp_data = 32'hAAAA_0001; ctrl_rsp_last = 0;
        d_req_valid = 1; d_req_we = 0; d_req_addr = 23'h400; d_req_be = 4'b1111;
        #1;
        check("I rsp valid w1",  i_rsp_valid == 1);
        check("I rsp data w1",   i_rsp_data == 32'hAAAA_0001);
        check("I rsp last=0 w1", i_rsp_last == 0);
        check("D blocked w1",    d_req_ready == 0);

        // Burst word 2
        @(posedge clk);
        ctrl_rsp_data = 32'hAAAA_0002;
        #1;
        check("I rsp valid w2", i_rsp_valid == 1);
        check("D still blocked", d_req_ready == 0);

        // Burst word 3
        @(posedge clk);
        ctrl_rsp_data = 32'hAAAA_0003;
        #1;
        check("I rsp valid w3", i_rsp_valid == 1);

        // Burst word 4 (last)
        @(posedge clk);
        ctrl_rsp_data = 32'hAAAA_0004; ctrl_rsp_last = 1;
        #1;
        check("I rsp last=1 w4", i_rsp_last == 1);
        check("I rsp valid w4",  i_rsp_valid == 1);

        // Clock: state → IDLE (because rsp_last was seen)
        @(posedge clk);
        ctrl_rsp_valid = 0; ctrl_rsp_last = 0;
        ctrl_req_ready = 1;
        // Now in IDLE with D still requesting
        #1;
        check("D gets ready after burst", d_req_ready == 1);
        check("ctrl addr = D addr",       ctrl_req_addr == 23'h400);
        check("ctrl burst = 0 for D",     ctrl_req_burst == 0);

        // Complete D transaction
        @(posedge clk);
        d_req_valid = 0;
        ctrl_req_ready = 0;
        ctrl_rsp_valid = 1; ctrl_rsp_data = 32'hBBBB_0001;
        #1;
        check("D rsp valid after burst", d_rsp_valid == 1);
        check("D rsp data",              d_rsp_data == 32'hBBBB_0001);

        @(posedge clk);
        ctrl_rsp_valid = 0;
        @(posedge clk); // back to IDLE

        // =============================================================
        //  Test 3: I-only burst
        // =============================================================
        $display("\n=== Test 3: I-only burst ===");
        clear_all;

        i_req_valid = 1; i_req_addr = 23'h500;
        ctrl_req_ready = 1;
        #1;
        check("I ready (no D)",  i_req_ready == 1);
        check("ctrl burst = 1",  ctrl_req_burst == 1);
        check("ctrl we = 0",     ctrl_req_we == 0);
        check("ctrl be = 1111",  ctrl_req_be == 4'b1111);

        @(posedge clk);
        i_req_valid = 0;
        ctrl_req_ready = 0;

        // 4 burst beats
        ctrl_rsp_valid = 1; ctrl_rsp_data = 32'h1111_1111; ctrl_rsp_last = 0;
        #1;
        check("I rsp valid b1", i_rsp_valid == 1);
        check("D rsp quiet b1", d_rsp_valid == 0);

        @(posedge clk); ctrl_rsp_data = 32'h2222_2222;
        #1;
        check("I rsp valid b2", i_rsp_valid == 1);

        @(posedge clk); ctrl_rsp_data = 32'h3333_3333;
        #1;
        check("I rsp valid b3", i_rsp_valid == 1);

        @(posedge clk); ctrl_rsp_data = 32'h4444_4444; ctrl_rsp_last = 1;
        #1;
        check("I rsp last",     i_rsp_last == 1);
        check("I rsp data b4",  i_rsp_data == 32'h4444_4444);

        @(posedge clk);
        ctrl_rsp_valid = 0; ctrl_rsp_last = 0;
        @(posedge clk);

        // =============================================================
        //  Summary
        // =============================================================
        $display("\n=== Arbiter tests: %0d passed, %0d failed ===",
                 pass_count, fail_count);
        if (fail_count == 0)
            $display("ALL ARBITER TESTS PASSED");
        else
            $display("SOME TESTS FAILED");
        $finish;
    end

    // Watchdog
    initial begin
        #100000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
