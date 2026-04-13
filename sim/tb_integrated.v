// =============================================================================
//  tb_integrated.v — Full-path integration test
//
//  Wires: icache → sdram_arbiter → sdram_ctrl → sdram_model
//  D-port tied off. Pre-loads instructions into SDRAM model memory,
//  then verifies reads through the full stack.
// =============================================================================
`timescale 1ns/1ps

module tb_integrated;

    reg clk, rst_n;
    always #10 clk = ~clk;  // 50 MHz

    // =========================================================================
    //  CPU-side signals (driven by testbench)
    // =========================================================================
    reg  [31:0] cpu_addr;
    wire [31:0] cpu_data;
    wire        cpu_ready;

    // =========================================================================
    //  icache ↔ arbiter I-port wires
    // =========================================================================
    wire        ic_req_valid;
    wire [22:0] ic_req_addr;
    wire        ic_req_ready;
    wire [31:0] ic_rsp_data;
    wire        ic_rsp_valid;
    wire        ic_rsp_last;

    // =========================================================================
    //  arbiter ↔ controller wires
    // =========================================================================
    wire        ctrl_req_valid;
    wire        ctrl_req_we;
    wire [22:0] ctrl_req_addr;
    wire [31:0] ctrl_req_wdata;
    wire [3:0]  ctrl_req_be;
    wire        ctrl_req_burst;
    wire        ctrl_req_ready;
    wire [31:0] ctrl_rsp_data;
    wire        ctrl_rsp_valid;
    wire        ctrl_rsp_last;
    wire        init_done;

    // =========================================================================
    //  controller ↔ model SDRAM pin wires
    // =========================================================================
    wire        sdram_cke;
    wire        sdram_cs_n;
    wire        sdram_ras_n;
    wire        sdram_cas_n;
    wire        sdram_we_n;
    wire [1:0]  sdram_ba;
    wire [12:0] sdram_addr;
    wire [1:0]  sdram_dqm;
    wire [15:0] sdram_dq;

    // =========================================================================
    //  Instantiations
    // =========================================================================
    icache u_icache (
        .clk             (clk),
        .rst_n           (rst_n),
        .cpu_addr        (cpu_addr),
        .cpu_data        (cpu_data),
        .cpu_ready       (cpu_ready),
        .sdram_req_valid (ic_req_valid),
        .sdram_req_addr  (ic_req_addr),
        .sdram_req_ready (ic_req_ready),
        .sdram_rsp_data  (ic_rsp_data),
        .sdram_rsp_valid (ic_rsp_valid),
        .sdram_rsp_last  (ic_rsp_last)
    );

    sdram_arbiter u_arbiter (
        .clk            (clk),
        .rst_n          (rst_n),
        // I-port (from cache)
        .i_req_valid    (ic_req_valid),
        .i_req_addr     (ic_req_addr),
        .i_req_ready    (ic_req_ready),
        .i_rsp_data     (ic_rsp_data),
        .i_rsp_valid    (ic_rsp_valid),
        .i_rsp_last     (ic_rsp_last),
        // D-port (tied off)
        .d_req_valid    (1'b0),
        .d_req_we       (1'b0),
        .d_req_addr     (23'b0),
        .d_req_wdata    (32'b0),
        .d_req_be       (4'b0),
        .d_req_ready    (),
        .d_rsp_data     (),
        .d_rsp_valid    (),
        // Downstream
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

    sdram_ctrl u_ctrl (
        .clk          (clk),
        .rst_n        (rst_n),
        .req_valid    (ctrl_req_valid),
        .req_we       (ctrl_req_we),
        .req_addr     (ctrl_req_addr),
        .req_wdata    (ctrl_req_wdata),
        .req_be       (ctrl_req_be),
        .req_burst    (ctrl_req_burst),
        .req_ready    (ctrl_req_ready),
        .rsp_data     (ctrl_rsp_data),
        .rsp_valid    (ctrl_rsp_valid),
        .rsp_last     (ctrl_rsp_last),
        .init_done    (init_done),
        .sdram_cke    (sdram_cke),
        .sdram_cs_n   (sdram_cs_n),
        .sdram_ras_n  (sdram_ras_n),
        .sdram_cas_n  (sdram_cas_n),
        .sdram_we_n   (sdram_we_n),
        .sdram_ba     (sdram_ba),
        .sdram_addr   (sdram_addr),
        .sdram_dqm    (sdram_dqm),
        .sdram_dq     (sdram_dq)
    );

    sdram_model u_model (
        .clk   (clk),
        .cke   (sdram_cke),
        .cs_n  (sdram_cs_n),
        .ras_n (sdram_ras_n),
        .cas_n (sdram_cas_n),
        .we_n  (sdram_we_n),
        .ba    (sdram_ba),
        .addr  (sdram_addr),
        .dqm   (sdram_dqm),
        .dq    (sdram_dq)
    );

    // =========================================================================
    //  Test infrastructure
    // =========================================================================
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

    // Wait for cpu_ready with timeout (max_cycles)
    task wait_ready(input integer max_cycles, output integer latency);
        integer i;
        begin
            latency = 0;
            for (i = 0; i < max_cycles; i = i + 1) begin
                @(posedge clk);
                #1;
                latency = latency + 1;
                if (cpu_ready) begin
                    i = max_cycles; // break
                end
            end
        end
    endtask

    integer lat;

    // =========================================================================
    //  Pre-load SDRAM model memory
    // =========================================================================
    initial begin
        // Word 0: ADDI x1, x0, 10 = 0x00A00093
        u_model.mem[0][0] = 16'h0093; u_model.mem[0][1] = 16'h00A0;
        // Word 1: ADDI x2, x0, 20 = 0x01400113
        u_model.mem[0][2] = 16'h0113; u_model.mem[0][3] = 16'h0140;
        // Word 2: ADD x3, x1, x2 = 0x002081B3
        u_model.mem[0][4] = 16'h81B3; u_model.mem[0][5] = 16'h0020;
        // Word 3: NOP = 0x00000013
        u_model.mem[0][6] = 16'h0013; u_model.mem[0][7] = 16'h0000;
        // Line 2 (idx=1):
        // Word 4: LUI x4, 0xDEADB = 0xDEADB237
        u_model.mem[0][8] = 16'hB237; u_model.mem[0][9] = 16'hDEAD;
        // Words 5-7: NOPs
        u_model.mem[0][10] = 16'h0013; u_model.mem[0][11] = 16'h0000;
        u_model.mem[0][12] = 16'h0013; u_model.mem[0][13] = 16'h0000;
        u_model.mem[0][14] = 16'h0013; u_model.mem[0][15] = 16'h0000;
    end

    // =========================================================================
    //  Main test sequence
    // =========================================================================
    initial begin
        $dumpfile("tb_integrated.vcd");
        $dumpvars(0, tb_integrated);

        clk = 0;
        rst_n = 0;
        cpu_addr = 32'h0;

        // Release reset
        repeat (4) @(posedge clk);
        rst_n = 1;

        // Wait for SDRAM init_done
        $display("\n--- Waiting for SDRAM init_done ---");
        wait (init_done);
        $display("init_done asserted at %0t", $time);

        // Wait 300 more cycles for cache reset (256 valid-bit clears + margin)
        repeat (300) @(posedge clk);

        // =============================================================
        //  Test 1: Cold miss on first instruction
        // =============================================================
        $display("\n=== Test 1: Cold miss at 0x2000_0000 ===");
        cpu_addr = 32'h2000_0000;
        @(posedge clk); #1;
        check("T1: cpu_ready=0 on cold miss", cpu_ready == 0);

        wait_ready(500, lat);
        check("T1: cpu_ready=1 after refill", cpu_ready == 1);
        check("T1: data = ADDI x1,x0,10 (0x00A00093)", cpu_data == 32'h00A0_0093);
        $display("  Cold miss latency: %0d cycles", lat);

        // =============================================================
        //  Test 2: Same-line hit (word 1)
        // =============================================================
        $display("\n=== Test 2: Same-line hit at 0x2000_0004 ===");
        cpu_addr = 32'h2000_0004;
        @(posedge clk); #1;
        check("T2: cpu_ready=1 (hit)", cpu_ready == 1);
        check("T2: data = ADDI x2,x0,20 (0x01400113)", cpu_data == 32'h0140_0113);

        // =============================================================
        //  Test 3: Different cache line → miss
        // =============================================================
        $display("\n=== Test 3: Different line at 0x2000_0010 ===");
        cpu_addr = 32'h2000_0010;
        @(posedge clk); #1;
        check("T3: cpu_ready=0 on miss", cpu_ready == 0);

        wait_ready(500, lat);
        check("T3: cpu_ready=1 after refill", cpu_ready == 1);
        check("T3: data = LUI x4,0xDEADB (0xDEADB237)", cpu_data == 32'hDEAD_B237);
        $display("  Miss latency: %0d cycles", lat);

        // =============================================================
        //  Test 4: First line still cached (different index)
        // =============================================================
        $display("\n=== Test 4: First line still cached at 0x2000_0000 ===");
        cpu_addr = 32'h2000_0000;
        @(posedge clk); #1;
        check("T4: cpu_ready=1 (still cached)", cpu_ready == 1);
        check("T4: data = 0x00A00093", cpu_data == 32'h00A0_0093);

        // Also check word 2 of first line
        cpu_addr = 32'h2000_0008;
        @(posedge clk); #1;
        check("T4: word 2 hit", cpu_ready == 1);
        check("T4: data = ADD x3,x1,x2 (0x002081B3)", cpu_data == 32'h0020_81B3);

        // =============================================================
        //  Summary
        // =============================================================
        $display("\n=== Integrated tests: %0d passed, %0d failed ===",
                 pass_count, fail_count);
        if (fail_count == 0)
            $display("ALL INTEGRATED TESTS PASSED");
        else
            $display("SOME TESTS FAILED");
        $finish;
    end

    // Watchdog: 50ms timeout
    initial begin
        #50_000_000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
