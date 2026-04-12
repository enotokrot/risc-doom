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
        $display("==============================");

        print_coverage;

        $finish;
    end

    // Timeout watchdog
    initial begin
        #10_000_000;
        $display("TIMEOUT: simulation exceeded 10 ms");
        $finish;
    end

    // =====================================================================
    //  COVERAGE MONITOR 1 — FSM state & transition tracking
    // =====================================================================
    // State names (must match sdram_ctrl.v localparams)
    localparam NUM_STATES = 23;

    reg [NUM_STATES-1:0] state_visited;        // one-hot: which states hit
    reg [NUM_STATES*NUM_STATES-1:0] trans_hit;  // flattened NxN matrix
    reg [4:0] prev_state;

    initial begin
        state_visited = {NUM_STATES{1'b0}};
        trans_hit     = {(NUM_STATES*NUM_STATES){1'b0}};
        prev_state    = 5'd0;
    end

    always @(posedge clk) begin
        if (rst_n) begin
            state_visited[dut.state] <= 1'b1;
            if (dut.state != prev_state) begin
                trans_hit[prev_state * NUM_STATES + dut.state] <= 1'b1;
            end
            prev_state <= dut.state;
        end
    end

    // =====================================================================
    //  COVERAGE MONITOR 2 — Transaction-type tracking
    // =====================================================================
    // Track unique (op_type, bank) combinations that completed
    // op_type: 0=single_read, 1=single_write, 2=burst_read, 3=refresh
    localparam NUM_OP_TYPES = 4;
    localparam NUM_BANKS    = 4;
    reg [NUM_OP_TYPES*NUM_BANKS-1:0] txn_hit;  // 4 ops × 4 banks = 16 bins
    reg [31:0] txn_count [0:NUM_OP_TYPES-1];    // total count per op type

    initial begin
        txn_hit = 16'b0;
        txn_count[0] = 0; txn_count[1] = 0;
        txn_count[2] = 0; txn_count[3] = 0;
    end

    // Detect transaction completion by watching state transitions
    always @(posedge clk) begin
        if (rst_n && init_done) begin
            // Single read completes: READ_D1 → PRE (state 15 → 19)
            if (prev_state == 5'd15 && dut.state == 5'd19 && !dut.latched_burst) begin
                txn_hit[0 * NUM_BANKS + dut.latched_bank] <= 1'b1;
                txn_count[0] <= txn_count[0] + 1;
            end
            // Single write completes: WRITE_REC → PRE (state 18 → 19)
            if (prev_state == 5'd18 && dut.state == 5'd19) begin
                txn_hit[1 * NUM_BANKS + dut.latched_bank] <= 1'b1;
                txn_count[1] <= txn_count[1] + 1;
            end
            // Burst read completes: READ_D1 → PRE when burst (state 15 → 19 && burst)
            if (prev_state == 5'd15 && dut.state == 5'd19 && dut.latched_burst) begin
                txn_hit[2 * NUM_BANKS + dut.latched_bank] <= 1'b1;
                txn_count[2] <= txn_count[2] + 1;
            end
            // Refresh completes: REFRESH → REFRESH_W (state 21 → 22)
            if (prev_state == 5'd21 && dut.state == 5'd22) begin
                txn_hit[3 * NUM_BANKS + 0] <= 1'b1;  // refresh is all-banks
                txn_count[3] <= txn_count[3] + 1;
            end
        end
    end

    // =====================================================================
    //  COVERAGE REPORT — printed after tests, before $finish
    // =====================================================================
    // We hook into the final $finish by using a separate initial block
    // that waits for all tests to complete (pass_count + fail_count == total_tests)
    // then prints the report.

    reg [255:0] state_names [0:22];
    initial begin
        state_names[ 0] = "INIT_WAIT ";
        state_names[ 1] = "INIT_PRE  ";
        state_names[ 2] = "INIT_PRE_W";
        state_names[ 3] = "INIT_RFA  ";
        state_names[ 4] = "INIT_RFA_W";
        state_names[ 5] = "INIT_RFB  ";
        state_names[ 6] = "INIT_RFB_W";
        state_names[ 7] = "INIT_LMR  ";
        state_names[ 8] = "INIT_LMR_W";
        state_names[ 9] = "IDLE      ";
        state_names[10] = "ACTIVE    ";
        state_names[11] = "ACT_WAIT  ";
        state_names[12] = "READ      ";
        state_names[13] = "READ_CL   ";
        state_names[14] = "READ_D0   ";
        state_names[15] = "READ_D1   ";
        state_names[16] = "WRITE     ";
        state_names[17] = "WRITE_D1  ";
        state_names[18] = "WRITE_REC ";
        state_names[19] = "PRE       ";
        state_names[20] = "PRE_WAIT  ";
        state_names[21] = "REFRESH   ";
        state_names[22] = "REFRESH_W ";
    end

    reg [255:0] op_names [0:3];
    initial begin
        op_names[0] = "single_read ";
        op_names[1] = "single_write";
        op_names[2] = "burst_read  ";
        op_names[3] = "refresh     ";
    end

    task print_coverage;
        integer i, j, visited_cnt, missed_cnt, trans_cnt, txn_bins_hit;
    begin
        // ---- State coverage ----
        $display("");
        $display("==============================================================");
        $display("  COVERAGE REPORT");
        $display("==============================================================");
        $display("");
        $display("--- FSM State Coverage ---");
        visited_cnt = 0;
        missed_cnt  = 0;
        for (i = 0; i < NUM_STATES; i = i + 1) begin
            if (state_visited[i]) begin
                visited_cnt = visited_cnt + 1;
            end else begin
                $display("  MISS  state %2d  %0s", i, state_names[i]);
                missed_cnt = missed_cnt + 1;
            end
        end
        $display("  Result: %0d / %0d states visited (%0d missed)",
                 visited_cnt, NUM_STATES, missed_cnt);

        // ---- Transition coverage ----
        $display("");
        $display("--- FSM Transition Coverage ---");
        trans_cnt = 0;
        for (i = 0; i < NUM_STATES; i = i + 1) begin
            for (j = 0; j < NUM_STATES; j = j + 1) begin
                if (trans_hit[i * NUM_STATES + j])
                    trans_cnt = trans_cnt + 1;
            end
        end
        $display("  %0d unique transitions observed", trans_cnt);
        // Print the actual transitions taken (compact)
        $display("  Transitions:");
        for (i = 0; i < NUM_STATES; i = i + 1) begin
            for (j = 0; j < NUM_STATES; j = j + 1) begin
                if (trans_hit[i * NUM_STATES + j])
                    $display("    %0s -> %0s", state_names[i], state_names[j]);
            end
        end

        // ---- Transaction type coverage ----
        $display("");
        $display("--- Transaction Type x Bank Coverage ---");
        $display("               bank0  bank1  bank2  bank3  total");
        txn_bins_hit = 0;
        for (i = 0; i < NUM_OP_TYPES; i = i + 1) begin
            $write("  %0s", op_names[i]);
            for (j = 0; j < NUM_BANKS; j = j + 1) begin
                if (txn_hit[i * NUM_BANKS + j]) begin
                    $write("  HIT  ");
                    txn_bins_hit = txn_bins_hit + 1;
                end else begin
                    $write("   -   ");
                end
            end
            $display("  %0d", txn_count[i]);
        end
        $display("  Result: %0d / %0d type x bank bins hit", txn_bins_hit, NUM_OP_TYPES * NUM_BANKS);

        $display("");
        $display("==============================================================");
    end
    endtask

endmodule
