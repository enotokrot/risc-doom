// =============================================================================
//  tb_wave_scenario.v — Multi-read + refresh waveform scenario
//
//  Scenario:
//    1. Read 0xAAAA1111 from bank 0, row 10, col 0
//    2. Read 0xBBBB2222 from bank 0, row 10, col 2  (same row — no re-activate)
//       ^^^ actually close-page, so it WILL re-activate. That's the point —
//       you'll see the PRECHARGE + ACTIVE overhead even for same-row access.
//    3. Read 0xCCCC3333 from bank 1, row 20, col 4  (different bank)
//    4. Force a refresh by waiting until the refresh counter fires
//    5. Read 0xDDDD4444 from bank 2, row 30, col 6  (after the refresh)
//
//  What to look for in GTKWave:
//    - The ACTIVE/READ/PRE pattern repeats 3 times (reads 1-3)
//    - Between read 3 and read 5, you'll see REFRESH → REFRESH_W → IDLE
//    - sdram_ba changes: 00, 00, 01, xx(refresh), 10
//    - sdram_addr alternates between row (during ACTIVE) and col (during READ)
//    - sdram_dq shows the data beats (2 × 16-bit per read)
//    - rsp_valid pulses exactly once per read
//
//  Run:   cd sim && make wave_scenario
//  View:  /opt/homebrew/bin/gtkwave tb_wave_scenario.vcd
// =============================================================================
`timescale 1ns/1ps

module tb_wave_scenario;

    reg         clk = 0;
    reg         rst_n = 0;
    always #10 clk = ~clk;

    reg         req_valid  = 0;
    reg         req_we     = 0;
    reg  [22:0] req_addr   = 0;
    reg  [31:0] req_wdata  = 0;
    reg  [3:0]  req_be     = 4'hF;
    reg         req_burst  = 0;
    wire        req_ready;
    wire [31:0] rsp_data;
    wire        rsp_valid;
    wire        rsp_last;
    wire        init_done;

    wire        sdram_cke;
    wire        sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0]  sdram_ba;
    wire [12:0] sdram_addr;
    wire [1:0]  sdram_dqm;
    wire [15:0] sdram_dq;

    sdram_ctrl dut (
        .clk(clk), .rst_n(rst_n),
        .req_valid(req_valid), .req_we(req_we), .req_addr(req_addr),
        .req_wdata(req_wdata), .req_be(req_be), .req_burst(req_burst),
        .req_ready(req_ready),
        .rsp_data(rsp_data), .rsp_valid(rsp_valid), .rsp_last(rsp_last),
        .init_done(init_done),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n),
        .sdram_we_n(sdram_we_n),
        .sdram_ba(sdram_ba), .sdram_addr(sdram_addr),
        .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq)
    );

    sdram_model chip (
        .clk(clk), .cke(sdram_cke),
        .cs_n(sdram_cs_n), .ras_n(sdram_ras_n),
        .cas_n(sdram_cas_n), .we_n(sdram_we_n),
        .ba(sdram_ba), .addr(sdram_addr),
        .dqm(sdram_dqm), .dq(sdram_dq)
    );

    // ---- Decoded signals for GTKWave readability ----
    reg [63:0] cmd_name;
    wire [3:0] cmd = {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n};
    always @(*) begin
        case (cmd)
            4'b0111: cmd_name = "NOP     ";
            4'b0011: cmd_name = "ACTIVE  ";
            4'b0101: cmd_name = "READ    ";
            4'b0100: cmd_name = "WRITE   ";
            4'b0010: cmd_name = "PRE     ";
            4'b0001: cmd_name = "REFRESH ";
            4'b0000: cmd_name = "LMR     ";
            4'b0110: cmd_name = "BST     ";
            default: cmd_name = "DESEL   ";
        endcase
    end

    reg [79:0] state_name;
    always @(*) begin
        case (dut.state)
            5'd0:  state_name = "INIT_WAIT ";
            5'd1:  state_name = "INIT_PRE  ";
            5'd2:  state_name = "INIT_PRE_W";
            5'd3:  state_name = "INIT_RFA  ";
            5'd4:  state_name = "INIT_RFA_W";
            5'd5:  state_name = "INIT_RFB  ";
            5'd6:  state_name = "INIT_RFB_W";
            5'd7:  state_name = "INIT_LMR  ";
            5'd8:  state_name = "INIT_LMR_W";
            5'd9:  state_name = "IDLE      ";
            5'd10: state_name = "ACTIVE    ";
            5'd11: state_name = "ACT_WAIT  ";
            5'd12: state_name = "READ      ";
            5'd13: state_name = "READ_CL   ";
            5'd14: state_name = "READ_D0   ";
            5'd15: state_name = "READ_D1   ";
            5'd16: state_name = "WRITE     ";
            5'd17: state_name = "WRITE_D1  ";
            5'd18: state_name = "WRITE_REC ";
            5'd19: state_name = "PRE       ";
            5'd20: state_name = "PRE_WAIT  ";
            5'd21: state_name = "REFRESH   ";
            5'd22: state_name = "REFRESH_W ";
            default: state_name = "???       ";
        endcase
    end

    // ---- Event markers: these go 0→1 exactly when each phase starts ----
    // Makes it trivial to find each event in GTKWave
    reg read1_start = 0, read2_start = 0, read3_start = 0;
    reg refresh_start = 0;
    reg read4_start = 0;

    // ---- Pre-load data into the model ----
    // Read 1: bank=0, row=10, col=0  → 0xAAAA1111
    // Read 2: bank=0, row=10, col=2  → 0xBBBB2222
    // Read 3: bank=1, row=20, col=4  → 0xCCCC3333
    // Read 4: bank=2, row=30, col=6  → 0xDDDD4444
    initial begin
        // Read 1
        chip.mem[0][10 * 256 + 0] = 16'h1111;  // lo
        chip.mem[0][10 * 256 + 1] = 16'hAAAA;  // hi
        // Read 2
        chip.mem[0][10 * 256 + 2] = 16'h2222;  // lo
        chip.mem[0][10 * 256 + 3] = 16'hBBBB;  // hi
        // Read 3
        chip.mem[1][20 * 256 + 4] = 16'h3333;  // lo
        chip.mem[1][20 * 256 + 5] = 16'hCCCC;  // hi
        // Read 4
        chip.mem[2][30 * 256 + 6] = 16'h4444;  // lo
        chip.mem[2][30 * 256 + 7] = 16'hDDDD;  // hi
    end

    // Helper: build byte address from bank, row, col
    function [22:0] make_addr(input [1:0] bank, input [11:0] row, input [7:0] col);
        make_addr = {bank, row, col, 1'b0};
    endfunction

    // Helper task: issue a read and wait for response
    task do_read(input [22:0] addr, input [31:0] expected, input [63:0] label);
    begin
        @(posedge clk);
        req_valid <= 1;
        req_we    <= 0;
        req_burst <= 0;
        req_addr  <= addr;
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid <= 0;
        while (!rsp_valid) @(posedge clk);
        if (rsp_data === expected)
            $display("  PASS %0s: %08h", label, rsp_data);
        else
            $display("  FAIL %0s: got %08h expected %08h", label, rsp_data, expected);
        // Wait for controller to return to IDLE
        repeat(5) @(posedge clk);
    end
    endtask

    // ---- Main scenario ----
    initial begin
        $dumpfile("tb_wave_scenario.vcd");
        $dumpvars(0, tb_wave_scenario);

        rst_n = 0;
        #100;
        rst_n = 1;

        wait(init_done);
        $display("init_done at %0t", $time);
        repeat(3) @(posedge clk);

        // ===== READ 1: bank 0, row 10, col 0 → 0xAAAA1111 =====
        $display("\n--- Read 1: bank0/row10/col0 ---");
        read1_start = 1; @(posedge clk); read1_start = 0;
        do_read(make_addr(2'd0, 12'd10, 8'd0), 32'hAAAA1111, "read1");

        // ===== READ 2: bank 0, row 10, col 2 → 0xBBBB2222 =====
        // Same bank, same row — but close-page means full ACTIVE/PRE cycle again
        $display("\n--- Read 2: bank0/row10/col2 (same row!) ---");
        read2_start = 1; @(posedge clk); read2_start = 0;
        do_read(make_addr(2'd0, 12'd10, 8'd2), 32'hBBBB2222, "read2");

        // ===== READ 3: bank 1, row 20, col 4 → 0xCCCC3333 =====
        // Different bank — watch sdram_ba change from 00 to 01
        $display("\n--- Read 3: bank1/row20/col4 (different bank) ---");
        read3_start = 1; @(posedge clk); read3_start = 0;
        do_read(make_addr(2'd1, 12'd20, 8'd4), 32'hCCCC3333, "read3");

        // ===== REFRESH: wait for it to fire naturally =====
        // The refresh counter fires every 780 cycles after init.
        // We've used ~40 cycles for 3 reads. Wait for the rest.
        $display("\n--- Waiting for refresh... ---");
        refresh_start = 1; @(posedge clk); refresh_start = 0;
        // Wait until we see the controller enter REFRESH state
        while (dut.state != 5'd21) @(posedge clk);
        $display("  Refresh started at %0t", $time);
        // Wait until it returns to IDLE
        while (dut.state != 5'd9) @(posedge clk);
        $display("  Refresh complete, back to IDLE at %0t", $time);
        repeat(3) @(posedge clk);

        // ===== READ 4: bank 2, row 30, col 6 → 0xDDDD4444 =====
        // First read after the refresh — proves refresh didn't break anything
        $display("\n--- Read 4: bank2/row30/col6 (after refresh) ---");
        read4_start = 1; @(posedge clk); read4_start = 0;
        do_read(make_addr(2'd2, 12'd30, 8'd6), 32'hDDDD4444, "read4");

        $display("\n--- All done ---");
        repeat(5) @(posedge clk);
        $finish;
    end

    initial begin
        #5_000_000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
