// =============================================================================
//  tb_routers.v — Unit tests for imem_router and dmem_router
//
//  Mock backends only — no real BRAM/SDRAM.
// =============================================================================
`timescale 1ns/1ps

module tb_routers;

    reg clk = 0;
    always #10 clk = ~clk;
    reg rst_n = 1;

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

    // =========================================================================
    //  imem_router signals
    // =========================================================================
    reg  [31:0] ir_cpu_addr;
    wire [31:0] ir_imem_data;
    wire        ir_imem_ready;
    wire [9:0]  ir_rom_addr;
    reg  [31:0] ir_rom_data;
    wire [31:0] ir_cache_addr;
    reg  [31:0] ir_cache_data;
    reg         ir_cache_ready;

    imem_router u_imem_router (.clk(clk), .rst_n(rst_n),
        .cpu_addr    (ir_cpu_addr),
        .imem_data   (ir_imem_data),
        .imem_ready  (ir_imem_ready),
        .rom_addr    (ir_rom_addr),
        .rom_data    (ir_rom_data),
        .cache_addr  (ir_cache_addr),
        .cache_data  (ir_cache_data),
        .cache_ready (ir_cache_ready)
    );

    // =========================================================================
    //  dmem_router signals
    // =========================================================================
    reg  [31:0] dr_dmem_addr;
    reg  [31:0] dr_dmem_wdata;
    reg  [3:0]  dr_dmem_we;
    reg         dr_dmem_re;
    wire [31:0] dr_dmem_rdata;
    wire        dr_dmem_ready;

    wire [10:0] dr_bram_addr;
    wire [31:0] dr_bram_wdata;
    wire [3:0]  dr_bram_we;
    reg  [31:0] dr_bram_rdata;

    wire        dr_mmio_select;
    wire [31:0] dr_mmio_wdata;
    wire [3:0]  dr_mmio_we;
    reg  [31:0] dr_mmio_rdata;

    wire        dr_sdram_req_valid;
    wire        dr_sdram_req_we;
    wire [22:0] dr_sdram_req_addr;
    wire [31:0] dr_sdram_req_wdata;
    wire [3:0]  dr_sdram_req_be;
    reg         dr_sdram_req_ready;
    reg  [31:0] dr_sdram_rsp_data;
    reg         dr_sdram_rsp_valid;

    dmem_router u_dmem_router (
        .clk             (clk),
        .rst_n           (rst_n),
        .dmem_addr       (dr_dmem_addr),
        .dmem_wdata      (dr_dmem_wdata),
        .dmem_we         (dr_dmem_we),
        .dmem_re         (dr_dmem_re),
        .dmem_rdata      (dr_dmem_rdata),
        .dmem_ready      (dr_dmem_ready),
        .bram_addr       (dr_bram_addr),
        .bram_wdata      (dr_bram_wdata),
        .bram_we         (dr_bram_we),
        .bram_rdata      (dr_bram_rdata),
        .mmio_select     (dr_mmio_select),
        .mmio_wdata      (dr_mmio_wdata),
        .mmio_we         (dr_mmio_we),
        .mmio_rdata      (dr_mmio_rdata),
        .sdram_req_valid (dr_sdram_req_valid),
        .sdram_req_we    (dr_sdram_req_we),
        .sdram_req_addr  (dr_sdram_req_addr),
        .sdram_req_wdata (dr_sdram_req_wdata),
        .sdram_req_be    (dr_sdram_req_be),
        .sdram_req_ready (dr_sdram_req_ready),
        .sdram_rsp_data  (dr_sdram_rsp_data),
        .sdram_rsp_valid (dr_sdram_rsp_valid)
    );

    // =========================================================================
    //  Test sequence
    // =========================================================================
    initial begin
        $dumpfile("tb_routers.vcd");
        $dumpvars(0, tb_routers);

        // Default mock inputs
        ir_cpu_addr    = 32'h0;
        ir_rom_data    = 32'h0;
        ir_cache_data  = 32'h0;
        ir_cache_ready = 0;

        dr_dmem_addr       = 32'h0;
        dr_dmem_wdata      = 32'h0;
        dr_dmem_we         = 4'h0;
        dr_dmem_re         = 0;
        dr_bram_rdata      = 32'h0;
        dr_mmio_rdata      = 32'h0;
        dr_sdram_req_ready = 0;
        dr_sdram_rsp_data  = 32'h0;
        dr_sdram_rsp_valid = 0;

        #10;

        // =============================================================
        //  imem_router tests
        // =============================================================
        $display("\n========== imem_router tests ==========");

        // IR-1: ROM address → imem_ready=1, data from rom_data
        $display("\n--- IR-1: ROM address ---");
        ir_cpu_addr = 32'h0000_0100;
        ir_rom_data = 32'hDEAD_BEEF;
        ir_cache_ready = 0;
        #1;
        check("IR-1: imem_ready=1 for ROM addr", ir_imem_ready == 1);
        check("IR-1: imem_data from rom_data", ir_imem_data == 32'hDEAD_BEEF);

        // IR-2: SDRAM address with cache_ready=0 → imem_ready=0
        $display("\n--- IR-2: SDRAM addr, cache not ready ---");
        ir_cpu_addr = 32'h2000_0000;
        ir_cache_ready = 0;
        #1;
        check("IR-2: imem_ready=0 (cache not ready)", ir_imem_ready == 0);

        // IR-3: SDRAM address with cache_ready=1 → imem_ready=1, cache data
        $display("\n--- IR-3: SDRAM addr, cache ready ---");
        ir_cpu_addr = 32'h2000_0000;
        ir_cache_data = 32'hCAFE_BABE;
        ir_cache_ready = 1;
        #1;
        check("IR-3: imem_ready=1 (cache ready)", ir_imem_ready == 1);
        check("IR-3: imem_data from cache_data", ir_imem_data == 32'hCAFE_BABE);

        // IR-4: rom_addr = cpu_addr[11:2] (word address)
        $display("\n--- IR-4: rom_addr word addressing ---");
        ir_cpu_addr = 32'h0000_0100;  // byte addr 0x100 → word addr 0x40
        #1;
        check("IR-4: rom_addr = cpu_addr[11:2]", ir_rom_addr == 10'h040);
        ir_cpu_addr = 32'h0000_0FFC;  // byte addr 0xFFC → word addr 0x3FF
        #1;
        check("IR-4: rom_addr max = 0x3FF", ir_rom_addr == 10'h3FF);

        // =============================================================
        //  dmem_router tests
        // =============================================================
        $display("\n========== dmem_router tests ==========");

        // DR-1: BRAM read (0x0001_0040) → dmem_ready=1, data from bram_rdata
        $display("\n--- DR-1: BRAM read ---");
        dr_dmem_addr  = 32'h0001_0040;
        dr_dmem_we    = 4'h0;
        dr_dmem_re    = 1;
        dr_bram_rdata = 32'h1234_5678;
        #1;
        check("DR-1: dmem_ready=1 for BRAM read", dr_dmem_ready == 1);
        check("DR-1: dmem_rdata from bram_rdata", dr_dmem_rdata == 32'h1234_5678);
        check("DR-1: bram_we=0 on read", dr_bram_we == 4'h0);

        // DR-2: BRAM write (0x0001_0080, we=F) → bram_we=F, mmio_we=0, sdram_req_valid=0
        $display("\n--- DR-2: BRAM write ---");
        dr_dmem_addr  = 32'h0001_0080;
        dr_dmem_wdata = 32'hAAAA_BBBB;
        dr_dmem_we    = 4'hF;
        dr_dmem_re    = 0;
        #1;
        check("DR-2: bram_we=F on write", dr_bram_we == 4'hF);
        check("DR-2: mmio_we=0", dr_mmio_we == 4'h0);
        check("DR-2: sdram_req_valid=0", dr_sdram_req_valid == 0);
        check("DR-2: bram_wdata matches", dr_bram_wdata == 32'hAAAA_BBBB);

        // DR-3: MMIO read (0x4000_0020) → dmem_ready=1, data from mmio_rdata
        $display("\n--- DR-3: MMIO read ---");
        dr_dmem_addr  = 32'h4000_0020;
        dr_dmem_we    = 4'h0;
        dr_dmem_re    = 1;
        dr_mmio_rdata = 32'hFEED_FACE;
        #1;
        check("DR-3: dmem_ready=1 for MMIO", dr_dmem_ready == 1);
        check("DR-3: dmem_rdata from mmio_rdata", dr_dmem_rdata == 32'hFEED_FACE);
        check("DR-3: mmio_select=1", dr_mmio_select == 1);

        // DR-4: MMIO write (0x4000_0000, we=1) → mmio_we=1, bram_we=0
        $display("\n--- DR-4: MMIO write ---");
        dr_dmem_addr  = 32'h4000_0000;
        dr_dmem_wdata = 32'h0000_00FF;
        dr_dmem_we    = 4'h1;
        dr_dmem_re    = 0;
        #1;
        check("DR-4: mmio_we=1", dr_mmio_we == 4'h1);
        check("DR-4: bram_we=0", dr_bram_we == 4'h0);
        check("DR-4: mmio_select=1", dr_mmio_select == 1);

        // DR-5: SDRAM read (0x2000_1000, re=1) → sdram_req_valid=1, req_we=0
        $display("\n--- DR-5: SDRAM read ---");
        dr_dmem_addr       = 32'h2000_1000;
        dr_dmem_we         = 4'h0;
        dr_dmem_re         = 1;
        dr_sdram_rsp_valid = 0;
        dr_sdram_req_ready = 0;
        #1;
        check("DR-5: sdram_req_valid=1", dr_sdram_req_valid == 1);
        check("DR-5: sdram_req_we=0 (read)", dr_sdram_req_we == 0);
        check("DR-5: dmem_ready=0 before rsp", dr_dmem_ready == 0);
        // FSM needs a clock edge to enter DS_PENDING, then rsp completes it
        @(posedge clk);
        dr_sdram_rsp_valid = 1;
        dr_sdram_rsp_data  = 32'hBEEF_CAFE;
        @(posedge clk); #1;
        check("DR-5: dmem_ready=1 after rsp_valid", dr_dmem_ready == 1);
        check("DR-5: dmem_rdata from sdram", dr_dmem_rdata == 32'hBEEF_CAFE);
        dr_sdram_rsp_valid = 0;
        // Clear the access to reset FSM to IDLE
        dr_dmem_re = 0; @(posedge clk); @(posedge clk);

        // DR-6: SDRAM write (0x2000_2000, we=F) → sdram_req_valid=1, req_we=1
        $display("\n--- DR-6: SDRAM write ---");
        dr_dmem_addr       = 32'h2000_2000;
        dr_dmem_wdata      = 32'h1111_2222;
        dr_dmem_we         = 4'hF;
        dr_dmem_re         = 0;
        dr_sdram_req_ready = 0;
        #1;
        check("DR-6: sdram_req_valid=1", dr_sdram_req_valid == 1);
        check("DR-6: sdram_req_we=1 (write)", dr_sdram_req_we == 1);
        check("DR-6: dmem_ready=0 before req_ready", dr_dmem_ready == 0);
        // FSM needs clock edge, then req_ready completes it
        @(posedge clk);
        dr_sdram_req_ready = 1;
        @(posedge clk); #1;
        check("DR-6: dmem_ready=1 after req_ready", dr_dmem_ready == 1);
        dr_sdram_req_ready = 0;
        dr_dmem_we = 0; @(posedge clk); @(posedge clk);

        // DR-7: No access (re=0, we=0) → dmem_ready=1 regardless
        $display("\n--- DR-7: No access ---");
        dr_dmem_addr = 32'h2000_0000;  // SDRAM address but no access
        dr_dmem_we   = 4'h0;
        dr_dmem_re   = 0;
        #1;
        check("DR-7: dmem_ready=1 with no access (SDRAM addr)", dr_dmem_ready == 1);

        dr_dmem_addr = 32'h0001_0000;
        #1;
        check("DR-7: dmem_ready=1 with no access (BRAM addr)", dr_dmem_ready == 1);

        dr_dmem_addr = 32'h4000_0000;
        #1;
        check("DR-7: dmem_ready=1 with no access (MMIO addr)", dr_dmem_ready == 1);

        // =============================================================
        //  Summary
        // =============================================================
        $display("\n=== Router tests: %0d passed, %0d failed ===",
                 pass_count, fail_count);
        if (fail_count == 0)
            $display("ALL ROUTER TESTS PASSED");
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
