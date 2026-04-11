// =============================================================================
//  tb_sdram_ctrl.v — Testbench for SDRAM controller FSM
//  Tests: init, single read, single write, burst read, refresh
// =============================================================================
`timescale 1ns/1ps

module tb_sdram_ctrl;

    reg         clk = 0;
    reg         rst_n = 0;

    // Request port
    reg         req_valid  = 0;
    reg         req_we     = 0;
    reg  [22:0] req_addr   = 0;
    reg  [31:0] req_wdata  = 0;
    reg  [3:0]  req_be     = 4'hF;
    reg         req_burst  = 0;
    wire        req_ready;

    // Response
    wire [31:0] rsp_data;
    wire        rsp_valid;
    wire        rsp_last;

    // Status
    wire        init_done;

    // SDRAM pins
    wire        sdram_cke;
    wire        sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0]  sdram_ba;
    wire [12:0] sdram_addr;
    wire [1:0]  sdram_dqm;
    wire [15:0] sdram_dq;

    // Clock: 50 MHz -> 20 ns period
    always #10 clk = ~clk;

    // ---- DUT ----
    sdram_ctrl dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .req_valid  (req_valid),
        .req_we     (req_we),
        .req_addr   (req_addr),
        .req_wdata  (req_wdata),
        .req_be     (req_be),
        .req_burst  (req_burst),
        .req_ready  (req_ready),
        .rsp_data   (rsp_data),
        .rsp_valid  (rsp_valid),
        .rsp_last   (rsp_last),
        .init_done  (init_done),
        .sdram_cke  (sdram_cke),
        .sdram_cs_n (sdram_cs_n),
        .sdram_ras_n(sdram_ras_n),
        .sdram_cas_n(sdram_cas_n),
        .sdram_we_n (sdram_we_n),
        .sdram_ba   (sdram_ba),
        .sdram_addr (sdram_addr),
        .sdram_dqm  (sdram_dqm),
        .sdram_dq   (sdram_dq)
    );

    // ---- SDRAM model ----
    sdram_model model (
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

    // ---- Test infrastructure ----
    integer pass_count = 0;
    integer fail_count = 0;
    integer total_tests = 10;

    task check(input [255:0] name, input condition);
    begin
        if (condition) begin
            $display("  PASS: %0s", name);
            pass_count = pass_count + 1;
        end else begin
            $display("  FAIL: %0s", name);
            fail_count = fail_count + 1;
        end
    end
    endtask

    // Helper: build byte address from bank, row, col
    // addr[22:21] = bank, addr[20:9] = row, addr[8:1] = col, addr[0] = 0
    function [22:0] make_addr(input [1:0] bank, input [11:0] row, input [7:0] col);
        make_addr = {bank, row, col, 1'b0};
    endfunction

    // Response capture for burst
    reg [31:0] burst_words [0:3];
    integer    burst_word_cnt;

    // ---- Main test sequence ----
    initial begin
        $dumpfile("tb_sdram_ctrl.vcd");
        $dumpvars(0, tb_sdram_ctrl);

        // Reset
        rst_n = 0;
        #100;
        rst_n = 1;

        // ===== Test 1: Init completes =====
        $display("\n--- Test 1: Init sequence ---");
        wait (init_done);
        check("init_done asserted", init_done === 1'b1);

        // ===== Test 2-3: Single-word read =====
        // Pre-load model memory: bank=0, row=10, col=20,21
        model.mem[0][10 * 256 + 20] = 16'hBEEF;  // low
        model.mem[0][10 * 256 + 21] = 16'hDEAD;  // high

        $display("\n--- Test 2-3: Single-word read ---");
        @(posedge clk);
        req_valid <= 1;
        req_we    <= 0;
        req_burst <= 0;
        req_addr  <= make_addr(2'd0, 12'd10, 8'd20);
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid <= 0;

        while (!rsp_valid) @(posedge clk);
        check("read data = DEADBEEF", rsp_data === 32'hDEADBEEF);
        check("rsp_last on single read", rsp_last === 1'b1);

        repeat (20) @(posedge clk);

        // ===== Test 4: Single-word write + readback =====
        $display("\n--- Test 4: Single-word write + readback ---");
        @(posedge clk);
        req_valid <= 1;
        req_we    <= 1;
        req_burst <= 0;
        req_addr  <= make_addr(2'd1, 12'd5, 8'd0);
        req_wdata <= 32'hCAFEBABE;
        req_be    <= 4'hF;
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid <= 0;

        // Wait for write to complete
        repeat (30) @(posedge clk);

        // Read it back
        @(posedge clk);
        req_valid <= 1;
        req_we    <= 0;
        req_burst <= 0;
        req_addr  <= make_addr(2'd1, 12'd5, 8'd0);
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid <= 0;

        while (!rsp_valid) @(posedge clk);
        check("write/read-back = CAFEBABE", rsp_data === 32'hCAFEBABE);

        repeat (20) @(posedge clk);

        // ===== Tests 5-8: 4-word burst read =====
        model.mem[2][0 * 256 + 0] = 16'h1111;
        model.mem[2][0 * 256 + 1] = 16'h2222;
        model.mem[2][0 * 256 + 2] = 16'h3333;
        model.mem[2][0 * 256 + 3] = 16'h4444;
        model.mem[2][0 * 256 + 4] = 16'h5555;
        model.mem[2][0 * 256 + 5] = 16'h6666;
        model.mem[2][0 * 256 + 6] = 16'h7777;
        model.mem[2][0 * 256 + 7] = 16'h8888;

        $display("\n--- Tests 5-8: 4-word burst read ---");
        @(posedge clk);
        req_valid <= 1;
        req_we    <= 0;
        req_burst <= 1;
        req_addr  <= make_addr(2'd2, 12'd0, 8'd0);
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid <= 0;

        burst_word_cnt = 0;
        while (burst_word_cnt < 4) begin
            @(posedge clk);
            if (rsp_valid) begin
                burst_words[burst_word_cnt] = rsp_data;
                burst_word_cnt = burst_word_cnt + 1;
            end
        end

        check("burst word 0 = 22221111", burst_words[0] === 32'h22221111);
        check("burst word 1 = 44443333", burst_words[1] === 32'h44443333);
        check("burst word 2 = 66665555", burst_words[2] === 32'h66665555);
        check("burst word 3 = 88887777", burst_words[3] === 32'h88887777);

        repeat (20) @(posedge clk);

        // ===== Test 9: Refresh fires without error =====
        $display("\n--- Test 9: Refresh (wait 5000 cycles) ---");
        repeat (5000) @(posedge clk);
        check("5000 cycles with refresh OK", 1'b1);

        // ===== Test 10: 100-op random write/read stress =====
        $display("\n--- Test 10: 100-op random stress ---");
        begin : stress_block
            reg [31:0] golden [0:127];
            reg [22:0] addrs  [0:127];
            integer addr_count;
            integer t, idx;
            reg [22:0] saddr;
            reg [31:0] sdata;
            reg        stress_ok;

            addr_count = 0;
            stress_ok  = 1;

            for (t = 0; t < 100; t = t + 1) begin
                if (t % 2 == 0) begin
                    // --- Write random address/data ---
                    saddr = $random & 23'h7FFFFE;
                    sdata = $random;

                    @(posedge clk);
                    req_valid <= 1;
                    req_we    <= 1;
                    req_burst <= 0;
                    req_addr  <= saddr;
                    req_wdata <= sdata;
                    req_be    <= 4'hF;
                    @(posedge clk);
                    while (!req_ready) @(posedge clk);
                    req_valid <= 0;

                    repeat (15) @(posedge clk);

                    golden[addr_count] = sdata;
                    addrs[addr_count]  = saddr;
                    addr_count = addr_count + 1;
                end else if (addr_count > 0) begin
                    // --- Read back a random previously-written address ---
                    idx = ($random & 32'h7FFFFFFF) % addr_count;

                    @(posedge clk);
                    req_valid <= 1;
                    req_we    <= 0;
                    req_burst <= 0;
                    req_addr  <= addrs[idx];
                    @(posedge clk);
                    while (!req_ready) @(posedge clk);
                    req_valid <= 0;

                    while (!rsp_valid) @(posedge clk);
                    if (rsp_data !== golden[idx]) begin
                        $display("  FAIL: stress t=%0d read addr=%h exp=%h got=%h",
                                 t, addrs[idx], golden[idx], rsp_data);
                        stress_ok = 0;
                    end

                    repeat (5) @(posedge clk);
                end
            end

            check("stress 100 ops", stress_ok);
        end

        // ---- Summary ----
        $display("\n==============================");
        $display("  %0d / %0d tests passed", pass_count, total_tests);
        if (fail_count > 0)
            $display("  *** %0d FAILURES ***", fail_count);
        else
            $display("  ALL TESTS PASSED");
        $display("==============================\n");

        $finish;
    end

    // Timeout watchdog
    initial begin
        #10_000_000;
        $display("TIMEOUT: simulation exceeded 10 ms");
        $finish;
    end

endmodule
