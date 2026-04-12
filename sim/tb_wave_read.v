// =============================================================================
//  tb_wave_read.v — Focused single-read waveform for GTKWave inspection
//
//  Performs ONE single-word read after init completes.
//  Produces a clean, short VCD you can zoom into and see every signal.
//
//  Run:   make -C sim wave_read
//  View:  gtkwave sim/tb_wave_read.vcd
// =============================================================================
`timescale 1ns/1ps

module tb_wave_read;

    reg         clk = 0;
    reg         rst_n = 0;
    always #10 clk = ~clk;   // 50 MHz

    // ---- Request port ----
    reg         req_valid  = 0;
    reg         req_we     = 0;
    reg  [22:0] req_addr   = 0;
    reg  [31:0] req_wdata  = 0;
    reg  [3:0]  req_be     = 4'hF;
    reg         req_burst  = 0;
    wire        req_ready;

    // ---- Response port ----
    wire [31:0] rsp_data;
    wire        rsp_valid;
    wire        rsp_last;
    wire        init_done;

    // ---- SDRAM physical pins ----
    wire        sdram_cke;
    wire        sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0]  sdram_ba;
    wire [12:0] sdram_addr;
    wire [1:0]  sdram_dqm;
    wire [15:0] sdram_dq;

    // ---- DUT: controller ----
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

    // ---- Model: fake chip ----
    sdram_model chip (
        .clk(clk), .cke(sdram_cke),
        .cs_n(sdram_cs_n), .ras_n(sdram_ras_n),
        .cas_n(sdram_cas_n), .we_n(sdram_we_n),
        .ba(sdram_ba), .addr(sdram_addr),
        .dqm(sdram_dqm), .dq(sdram_dq)
    );

    // ---- Decoded command for the waveform viewer ----
    // Makes it easy to read commands in GTKWave without memorising 4-bit codes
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

    // ---- Decoded FSM state for the waveform viewer ----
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

    // ---- Pre-load known data into the model ----
    // bank=0, row=42, col=10 → byte address = {2'b00, 12'd42, 8'd10, 1'b0} = 23'h5414
    // Store 0xDEADBEEF as two 16-bit halves:
    //   col 10 = 0xBEEF (low halfword)
    //   col 11 = 0xDEAD (high halfword)
    initial begin
        chip.mem[0][42 * 256 + 10] = 16'hBEEF;
        chip.mem[0][42 * 256 + 11] = 16'hDEAD;
    end

    // ---- Test sequence ----
    initial begin
        $dumpfile("tb_wave_read.vcd");
        $dumpvars(0, tb_wave_read);

        // Reset
        rst_n = 0;
        #100;
        rst_n = 1;

        // Wait for init to complete
        wait (init_done);
        $display("init_done at %0t", $time);

        // Let the bus settle for a few cycles
        repeat (5) @(posedge clk);

        // ========================================================
        //  THE READ — this is what you want to look at in GTKWave
        // ========================================================
        $display("--- Starting read at %0t ---", $time);

        @(posedge clk);
        req_valid <= 1;
        req_we    <= 0;
        req_burst <= 0;
        req_addr  <= 23'h5414;   // bank=0, row=42, col=10

        // Wait for handshake
        @(posedge clk);
        while (!req_ready) @(posedge clk);
        req_valid <= 0;

        // Wait for response
        while (!rsp_valid) @(posedge clk);
        $display("--- Read complete at %0t ---", $time);
        $display("    rsp_data = %08h (expected DEADBEEF)", rsp_data);
        $display("    rsp_last = %0b", rsp_last);

        if (rsp_data === 32'hDEADBEEF)
            $display("    PASS");
        else
            $display("    FAIL");

        // Let it return to IDLE so the waveform shows the full cycle
        repeat (10) @(posedge clk);

        $display("--- Done ---");
        $finish;
    end

    // Timeout
    initial begin
        #1_000_000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
