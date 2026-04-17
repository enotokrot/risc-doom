// =============================================================================
//  tb_doom.v — Doom-like workload test
//
//  Runs a mini column renderer through the full RTL:
//    - 10 columns × 32 rows = 320 pixels
//    - Reads texture bytes from SDRAM (0x2002_0000)
//    - MUL × brightness, shift right (fixed-point)
//    - Writes pixel bytes to framebuffer in SDRAM (0x2001_0000)
//    - Computes checksum, verifies against expected
//
//  Exercises: I-cache (code loops), SDRAM D-reads (textures),
//  SDRAM D-writes (framebuffer SB), BRAM stack (function calls),
//  MUL instruction, branches, pipeline stalls.
//
//  Run: make -C sim doom
// =============================================================================
`timescale 1ns/1ps
`include "defines.vh"

module tb_doom;

    reg clk = 0;
    always #10 clk = ~clk;   // 50 MHz
    reg rst_n = 0;

    // CPU signals
    wire [31:0] imem_addr, imem_data;
    wire        imem_ready;
    wire [31:0] dmem_addr, dmem_wdata;
    wire [3:0]  dmem_we;
    wire        dmem_re;
    wire [31:0] dmem_rdata;
    wire        dmem_ready;
    wire [31:0] dbg_pc;
    wire        trap, halt;

    // Router ↔ ROM
    wire [9:0]  rom_addr;
    wire [31:0] rom_data;

    // Router ↔ I-cache
    wire [31:0] cache_addr, cache_data;
    wire        cache_ready;

    // I-cache ↔ arbiter
    wire        ic_req_valid;
    wire [22:0] ic_req_addr;
    wire        ic_req_ready;
    wire [31:0] ic_rsp_data;
    wire        ic_rsp_valid, ic_rsp_last;

    // D-side ↔ arbiter
    wire        d_req_valid, d_req_we;
    wire [22:0] d_req_addr;
    wire [31:0] d_req_wdata;
    wire [3:0]  d_req_be;
    wire        d_req_ready;
    wire [31:0] d_rsp_data;
    wire        d_rsp_valid;

    // Arbiter ↔ controller
    wire        ctrl_req_valid, ctrl_req_we, ctrl_req_burst;
    wire [22:0] ctrl_req_addr;
    wire [31:0] ctrl_req_wdata;
    wire [3:0]  ctrl_req_be;
    wire        ctrl_req_ready;
    wire [31:0] ctrl_rsp_data;
    wire        ctrl_rsp_valid, ctrl_rsp_last;
    wire        init_done;

    // SDRAM pins
    wire sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0] sdram_ba;
    wire [12:0] sdram_addr;
    wire [1:0] sdram_dqm;
    wire [15:0] sdram_dq;

    // BRAM signals
    wire [10:0] bram_addr;
    wire [31:0] bram_wdata, bram_rdata;
    wire [3:0]  bram_we;

    // MMIO signals
    wire        mmio_select;
    wire [31:0] mmio_wdata;
    wire [3:0]  mmio_we;
    reg  [31:0] mmio_rdata;
    reg  [31:0] mtime = 0;

    // ---- CPU ----
    rv32im_cpu u_cpu (
        .clk(clk), .rst_n(rst_n),
        .imem_addr(imem_addr), .imem_data(imem_data), .imem_ready(imem_ready),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_we(dmem_we),
        .dmem_re(dmem_re), .dmem_rdata(dmem_rdata), .dmem_ready(dmem_ready),
        .dbg_pc(dbg_pc), .trap(trap), .trap_pc(), .halt(halt)
    );

    // ---- Instruction path ----
    imem_router u_imem_router (
        .cpu_addr(imem_addr), .imem_data(imem_data), .imem_ready(imem_ready),
        .rom_addr(rom_addr), .rom_data(rom_data),
        .cache_addr(cache_addr), .cache_data(cache_data), .cache_ready(cache_ready)
    );

    // Boot ROM — combinational read (like tb_loader)
    reg [31:0] boot_rom [0:1023];
    assign rom_data = boot_rom[rom_addr];
    initial begin : init_rom
        integer i;
        for (i = 0; i < 1024; i = i + 1) boot_rom[i] = 32'h0000_0013;
        // Jump to SDRAM: LUI x1, 0x20000; JALR x0, x1, 0
        boot_rom[0] = 32'h200000B7;  // LUI x1, 0x20000
        boot_rom[1] = 32'h00008067;  // JALR x0, x1, 0
    end

    icache u_icache (
        .clk(clk), .rst_n(rst_n),
        .cpu_addr(cache_addr), .cpu_data(cache_data), .cpu_ready(cache_ready),
        .sdram_req_valid(ic_req_valid), .sdram_req_addr(ic_req_addr),
        .sdram_req_ready(ic_req_ready),
        .sdram_rsp_data(ic_rsp_data), .sdram_rsp_valid(ic_rsp_valid),
        .sdram_rsp_last(ic_rsp_last)
    );

    // ---- Data path ----
    dmem_router u_dmem_router (
        .clk(clk), .rst_n(rst_n),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_we(dmem_we),
        .dmem_re(dmem_re), .dmem_rdata(dmem_rdata), .dmem_ready(dmem_ready),
        .bram_addr(bram_addr), .bram_wdata(bram_wdata), .bram_we(bram_we),
        .bram_rdata(bram_rdata),
        .mmio_select(mmio_select), .mmio_wdata(mmio_wdata), .mmio_we(mmio_we),
        .mmio_rdata(mmio_rdata),
        .sdram_req_valid(d_req_valid), .sdram_req_we(d_req_we),
        .sdram_req_addr(d_req_addr), .sdram_req_wdata(d_req_wdata),
        .sdram_req_be(d_req_be), .sdram_req_ready(d_req_ready),
        .sdram_rsp_data(d_rsp_data), .sdram_rsp_valid(d_rsp_valid)
    );

    bram_data_8k u_bram (
        .clk(clk),
        .a_addr(11'd0), .a_rdata(),
        .b_addr(bram_addr), .b_we(bram_we), .b_wdata(bram_wdata), .b_rdata(bram_rdata)
    );

    // MMIO: just timer for now
    always @(*) begin
        mmio_rdata = 32'd0;
        if (dmem_addr == 32'h4000_0020) mmio_rdata = mtime;
    end
    always @(posedge clk) mtime <= mtime + 1;

    // UART capture
    always @(posedge clk) begin
        if (|mmio_we && dmem_addr == 32'h4000_0000)
            $write("%c", mmio_wdata[7:0]);
    end

    // ---- SDRAM path ----
    sdram_arbiter u_arb (
        .clk(clk), .rst_n(rst_n),
        .i_req_valid(ic_req_valid), .i_req_addr(ic_req_addr),
        .i_req_ready(ic_req_ready), .i_rsp_data(ic_rsp_data),
        .i_rsp_valid(ic_rsp_valid), .i_rsp_last(ic_rsp_last),
        .d_req_valid(d_req_valid), .d_req_we(d_req_we),
        .d_req_addr(d_req_addr), .d_req_wdata(d_req_wdata),
        .d_req_be(d_req_be), .d_req_ready(d_req_ready),
        .d_rsp_data(d_rsp_data), .d_rsp_valid(d_rsp_valid),
        .ctrl_req_valid(ctrl_req_valid), .ctrl_req_we(ctrl_req_we),
        .ctrl_req_addr(ctrl_req_addr), .ctrl_req_wdata(ctrl_req_wdata),
        .ctrl_req_be(ctrl_req_be), .ctrl_req_burst(ctrl_req_burst),
        .ctrl_req_ready(ctrl_req_ready),
        .ctrl_rsp_data(ctrl_rsp_data), .ctrl_rsp_valid(ctrl_rsp_valid),
        .ctrl_rsp_last(ctrl_rsp_last)
    );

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

    sdram_model u_model (
        .clk(clk), .cke(sdram_cke),
        .cs_n(sdram_cs_n), .ras_n(sdram_ras_n),
        .cas_n(sdram_cas_n), .we_n(sdram_we_n),
        .ba(sdram_ba), .addr(sdram_addr),
        .dqm(sdram_dqm), .dq(sdram_dq)
    );

    // ---- Performance counters ----
    integer cycle_count = 0;
    integer icache_misses = 0;
    integer dside_stalls = 0;
    reg     was_imem_ready = 1;
    reg     was_dmem_ready = 1;

    always @(posedge clk) begin
        if (rst_n && init_done) begin
            cycle_count = cycle_count + 1;
            if (!imem_ready && was_imem_ready) icache_misses = icache_misses + 1;
            if (!dmem_ready && was_dmem_ready) dside_stalls = dside_stalls + 1;
            was_imem_ready = imem_ready;
            was_dmem_ready = dmem_ready;
        end
    end

    // ---- Pre-load program into SDRAM ----
    // Program at 0x2000_0000 (bank=0, row=0, col=0+)
    initial begin : load_prog
        integer i;
        reg [31:0] prog_mem [0:255];
        // Load hex file
        for (i = 0; i < 256; i = i + 1) prog_mem[i] = 32'h0000_0013;
        $readmemh("doom_test_prog.hex", prog_mem);
        // Write into SDRAM model as halfword pairs
        for (i = 0; i < 256; i = i + 1) begin
            u_model.mem[0][i*2]   = prog_mem[i][15:0];
            u_model.mem[0][i*2+1] = prog_mem[i][31:16];
        end
    end

    // ---- Pre-load texture data into SDRAM ----
    initial begin
        `include "doom_test_texture.vh"
    end

    // ---- Main test ----
    initial begin
        $dumpfile("tb_doom.vcd");
        $dumpvars(0, tb_doom);

        rst_n = 0;
        #100;
        rst_n = 1;

        wait(init_done);
        $display("");
        $display("=== Doom-like Workload Test ===");
        $display("  10 columns x 32 rows = 320 pixels");
        $display("  Texture read (SDRAM) → MUL brightness → Framebuffer write (SDRAM)");
        $display("  Function calls via BRAM stack");
        $display("  Waiting for CPU to complete...");
        $display("");

        // Trace for debugging: print column progress
        fork
            begin
                repeat(500000) @(posedge clk);
                $display("DEBUG after 500K cycles: PC=%08h x3=%0d x4=%0d x14=%0d halt=%b",
                         dbg_pc, u_cpu.u_regfile.regs[3], u_cpu.u_regfile.regs[4],
                         u_cpu.u_regfile.regs[14], halt);
                $display("  x8(fb_ptr)=%08h x9(tex_ptr)=%08h x10=%08h",
                         u_cpu.u_regfile.regs[8], u_cpu.u_regfile.regs[9],
                         u_cpu.u_regfile.regs[10]);
                $display("  dmem_addr=%08h dmem_ready=%b dmem_re=%b",
                         dmem_addr, dmem_ready, dmem_re);
            end
        join_none

        // Wait for ECALL
        wait(halt);

        $display("");
        $display("=== Results ===");

        // Check registers
        begin : check_regs
            integer pass_count, fail_count;
            pass_count = 0;
            fail_count = 0;

            if (u_cpu.u_regfile.regs[10] == 32'd0) begin
                $display("  [PASS] Checksum matches (x10 = 0 = PASS)");
                pass_count = pass_count + 1;
            end else begin
                $display("  [FAIL] Checksum mismatch (x10 = %0d, expected 0)", u_cpu.u_regfile.regs[10]);
                $display("         Computed checksum: 0x%08h", u_cpu.u_regfile.regs[10]);
                fail_count = fail_count + 1;
            end

            if (u_cpu.u_regfile.regs[17] == 32'd93) begin
                $display("  [PASS] Exit syscall (x17 = 93)");
                pass_count = pass_count + 1;
            end else begin
                $display("  [FAIL] x17 = %0d (expected 93)", u_cpu.u_regfile.regs[17]);
                fail_count = fail_count + 1;
            end

            if (u_cpu.u_regfile.regs[3] == 32'd10) begin
                $display("  [PASS] Column count = 10 (x3 = %0d)", u_cpu.u_regfile.regs[3]);
                pass_count = pass_count + 1;
            end else begin
                $display("  [FAIL] x3 = %0d (expected 10 = completed all columns)", u_cpu.u_regfile.regs[3]);
                fail_count = fail_count + 1;
            end

            $display("");
            $display("=== Performance ===");
            $display("  Total cycles:    %0d", cycle_count);
            $display("  I-cache misses:  %0d", icache_misses);
            $display("  D-side stalls:   %0d", dside_stalls);
            $display("  Effective CPI:   %0d.%02d", cycle_count / 1000, (cycle_count * 100 / 1000) % 100);
            // Rough instruction count: 10 cols * 32 rows * ~10 insns/pixel + overhead ≈ 3500
            $display("  (est. ~3500 instructions executed)");

            $display("");
            if (fail_count == 0)
                $display("=== ALL DOOM TESTS PASSED ===");
            else
                $display("=== %0d DOOM TESTS FAILED ===", fail_count);
        end

        $display("");
        $finish;
    end

    // Debug: trace first SDRAM access and dmem_ready
    reg debug_first_sdram = 0;
    always @(posedge clk) begin
        if (rst_n && init_done && !debug_first_sdram) begin
            if (dmem_addr[31:28] == 4'h2 && (|dmem_we || dmem_re)) begin
                $display("FIRST SDRAM access: addr=%08h we=%b re=%b ready=%b",
                         dmem_addr, dmem_we, dmem_re, dmem_ready);
                debug_first_sdram = 1;
            end
        end
        if (rst_n && init_done && dmem_ready === 1'bx && cycle_count < 100) begin
            $display("dmem_ready=X at cycle %0d: addr=%08h we=%b re=%b is_sdram=%b",
                     cycle_count, dmem_addr, dmem_we, dmem_re,
                     (dmem_addr[31:28] == 4'h2));
        end
    end

    // PC trace
    reg [31:0] prev_pc = 0;
    integer same_pc_count = 0;
    always @(posedge clk) begin
        if (rst_n && init_done) begin
            if (dbg_pc == prev_pc)
                same_pc_count = same_pc_count + 1;
            else begin
                if (same_pc_count > 50)
                    $display("  STUCK cyc=%0d PC=%08h for %0d cycles", cycle_count, prev_pc, same_pc_count);
                same_pc_count = 0;
            end
            prev_pc = dbg_pc;
        end
        if (rst_n && init_done && dbg_pc >= 32'h20000040 && dbg_pc <= 32'h20000060)
            $display("  NEAR-ECALL cyc=%0d PC=%08h instr=%08h dmem_ready=%b halt=%b",
                     cycle_count, dbg_pc, imem_data, dmem_ready, halt);
        if (rst_n && init_done && dbg_pc > 32'h200000E0 && cycle_count < 50000)
            $display("  RUNAWAY cyc=%0d PC=%08h", cycle_count, dbg_pc);
        if (rst_n && init_done && cycle_count > 100000 && cycle_count < 100010)
            $display("  TRACE cyc=%0d PC=%08h imem_ready=%b dmem_ready=%b dmem_addr=%08h we=%b re=%b",
                     cycle_count, dbg_pc, imem_ready, dmem_ready, dmem_addr, dmem_we, dmem_re);
    end

    // Timeout: 500ms (320 pixels × ~50 cycles each + I-cache fills + SDRAM contention)
    initial begin
        #500_000_000;
        $display("TIMEOUT at PC=0x%08h", dbg_pc);
        $display("  cycle_count=%0d imem_ready=%b dmem_ready=%b", cycle_count, imem_ready, dmem_ready);
        $display("  cache state=%0d ctrl state=%0d", u_icache.state, u_ctrl.state);
        $finish;
    end

endmodule
