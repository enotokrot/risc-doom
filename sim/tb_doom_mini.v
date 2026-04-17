// Minimal Doom test: 4 pixels, texture read + MUL + FB write + ECALL
`timescale 1ns/1ps
`include "defines.vh"

module tb_doom_mini;
    reg clk = 0;
    always #10 clk = ~clk;
    reg rst_n = 0;

    wire [31:0] imem_addr, imem_data;
    wire imem_ready;
    wire [31:0] dmem_addr, dmem_wdata;
    wire [3:0] dmem_we;
    wire dmem_re;
    wire [31:0] dmem_rdata;
    wire dmem_ready;
    wire [31:0] dbg_pc;
    wire trap, halt;

    wire [9:0] rom_addr;
    wire [31:0] rom_data;
    wire [31:0] cache_addr, cache_data;
    wire cache_ready;
    wire ic_req_valid;
    wire [22:0] ic_req_addr;
    wire ic_req_ready;
    wire [31:0] ic_rsp_data;
    wire ic_rsp_valid, ic_rsp_last;
    wire d_req_valid, d_req_we;
    wire [22:0] d_req_addr;
    wire [31:0] d_req_wdata;
    wire [3:0] d_req_be;
    wire d_req_ready;
    wire [31:0] d_rsp_data;
    wire d_rsp_valid;
    wire ctrl_req_valid, ctrl_req_we, ctrl_req_burst;
    wire [22:0] ctrl_req_addr;
    wire [31:0] ctrl_req_wdata;
    wire [3:0] ctrl_req_be;
    wire ctrl_req_ready;
    wire [31:0] ctrl_rsp_data;
    wire ctrl_rsp_valid, ctrl_rsp_last;
    wire init_done;
    wire sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0] sdram_ba;
    wire [12:0] sdram_addr;
    wire [1:0] sdram_dqm;
    wire [15:0] sdram_dq;
    wire [10:0] bram_addr;
    wire [31:0] bram_wdata, bram_rdata;
    wire [3:0] bram_we;
    wire mmio_select;
    wire [31:0] mmio_wdata;
    wire [3:0] mmio_we;

    rv32im_cpu u_cpu (.clk(clk), .rst_n(rst_n),
        .imem_addr(imem_addr), .imem_data(imem_data), .imem_ready(imem_ready),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_we(dmem_we),
        .dmem_re(dmem_re), .dmem_rdata(dmem_rdata), .dmem_ready(dmem_ready),
        .dbg_pc(dbg_pc), .trap(trap), .trap_pc(), .halt(halt));

    // Boot ROM: combinational
    reg [31:0] boot_rom [0:1023];
    assign rom_data = boot_rom[rom_addr];
    initial begin : init_rom
        integer i;
        for (i = 0; i < 1024; i = i + 1) boot_rom[i] = 32'h00000013;
        boot_rom[0] = 32'h200000B7;  // LUI x1, 0x20000
        boot_rom[1] = 32'h00008067;  // JALR x0, x1, 0
    end

    imem_router u_imem (.cpu_addr(imem_addr), .imem_data(imem_data), .imem_ready(imem_ready),
        .rom_addr(rom_addr), .rom_data(rom_data),
        .cache_addr(cache_addr), .cache_data(cache_data), .cache_ready(cache_ready));

    icache u_icache (.clk(clk), .rst_n(rst_n),
        .cpu_addr(cache_addr), .cpu_data(cache_data), .cpu_ready(cache_ready),
        .sdram_req_valid(ic_req_valid), .sdram_req_addr(ic_req_addr),
        .sdram_req_ready(ic_req_ready),
        .sdram_rsp_data(ic_rsp_data), .sdram_rsp_valid(ic_rsp_valid), .sdram_rsp_last(ic_rsp_last));

    dmem_router u_dmem (.clk(clk), .rst_n(rst_n),
        .dmem_addr(dmem_addr), .dmem_wdata(dmem_wdata), .dmem_we(dmem_we),
        .dmem_re(dmem_re), .dmem_rdata(dmem_rdata), .dmem_ready(dmem_ready),
        .bram_addr(bram_addr), .bram_wdata(bram_wdata), .bram_we(bram_we), .bram_rdata(bram_rdata),
        .mmio_select(mmio_select), .mmio_wdata(mmio_wdata), .mmio_we(mmio_we), .mmio_rdata(32'd0),
        .sdram_req_valid(d_req_valid), .sdram_req_we(d_req_we),
        .sdram_req_addr(d_req_addr), .sdram_req_wdata(d_req_wdata), .sdram_req_be(d_req_be),
        .sdram_req_ready(d_req_ready), .sdram_rsp_data(d_rsp_data), .sdram_rsp_valid(d_rsp_valid));

    bram_data_8k u_bram (.clk(clk), .a_addr(11'd0), .a_rdata(),
        .b_addr(bram_addr), .b_we(bram_we), .b_wdata(bram_wdata), .b_rdata(bram_rdata));

    sdram_arbiter u_arb (.clk(clk), .rst_n(rst_n),
        .i_req_valid(ic_req_valid), .i_req_addr(ic_req_addr),
        .i_req_ready(ic_req_ready), .i_rsp_data(ic_rsp_data),
        .i_rsp_valid(ic_rsp_valid), .i_rsp_last(ic_rsp_last),
        .d_req_valid(d_req_valid), .d_req_we(d_req_we),
        .d_req_addr(d_req_addr), .d_req_wdata(d_req_wdata), .d_req_be(d_req_be),
        .d_req_ready(d_req_ready), .d_rsp_data(d_rsp_data), .d_rsp_valid(d_rsp_valid),
        .ctrl_req_valid(ctrl_req_valid), .ctrl_req_we(ctrl_req_we),
        .ctrl_req_addr(ctrl_req_addr), .ctrl_req_wdata(ctrl_req_wdata),
        .ctrl_req_be(ctrl_req_be), .ctrl_req_burst(ctrl_req_burst),
        .ctrl_req_ready(ctrl_req_ready),
        .ctrl_rsp_data(ctrl_rsp_data), .ctrl_rsp_valid(ctrl_rsp_valid), .ctrl_rsp_last(ctrl_rsp_last));

    sdram_ctrl u_ctrl (.clk(clk), .rst_n(rst_n),
        .req_valid(ctrl_req_valid), .req_we(ctrl_req_we), .req_addr(ctrl_req_addr),
        .req_wdata(ctrl_req_wdata), .req_be(ctrl_req_be), .req_burst(ctrl_req_burst),
        .req_ready(ctrl_req_ready),
        .rsp_data(ctrl_rsp_data), .rsp_valid(ctrl_rsp_valid), .rsp_last(ctrl_rsp_last),
        .init_done(init_done),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n),
        .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_ba(sdram_ba), .sdram_addr(sdram_addr), .sdram_dqm(sdram_dqm), .sdram_dq(sdram_dq));

    sdram_model u_model (.clk(clk), .cke(sdram_cke),
        .cs_n(sdram_cs_n), .ras_n(sdram_ras_n), .cas_n(sdram_cas_n), .we_n(sdram_we_n),
        .ba(sdram_ba), .addr(sdram_addr), .dqm(sdram_dqm), .dq(sdram_dq));

    // Pre-load program into SDRAM at 0x2000_0000 (bank=0, row=0)
    initial begin : load_prog
        integer i;
        reg [31:0] p [0:15];
        $readmemh("doom_mini.hex", p);
        for (i = 0; i < 16; i = i + 1) begin
            u_model.mem[0][i*2]   = p[i][15:0];
            u_model.mem[0][i*2+1] = p[i][31:16];
        end
    end

    // Pre-load texture at 0x2002_0000 (bank=0, row=256, col=0)
    // 4 bytes = 2 halfwords
    initial begin
        u_model.mem[0][256*256 + 0] = {8'd150, 8'd100};  // tex[0]=100, tex[1]=150
        u_model.mem[0][256*256 + 1] = {8'd50, 8'd200};   // tex[2]=200, tex[3]=50
    end

    integer cycle_count = 0;
    always @(posedge clk) if (rst_n && init_done) cycle_count = cycle_count + 1;

    // Trace every cycle
    always @(posedge clk) begin
        if (rst_n && init_done && cycle_count < 200)
            $display("cyc %4d PC=%08h dmem=%08h we=%b re=%b ready=%b x4=%0d",
                     cycle_count, dbg_pc, dmem_addr, dmem_we, dmem_re, dmem_ready,
                     u_cpu.u_regfile.regs[4]);
    end

    initial begin
        $dumpfile("tb_doom_mini.vcd");
        $dumpvars(0, tb_doom_mini);
        rst_n = 0; #100; rst_n = 1;
        wait(init_done);
        repeat(300) @(posedge clk); // cache reset

        #100_000_000; // 100ms timeout = 5M cycles
        $display("TIMEOUT at PC=%08h cycle=%0d", dbg_pc, cycle_count);
        $display("  x4=%0d x5=%0d x7=%0d x10=%0d halt=%b",
                 u_cpu.u_regfile.regs[4], u_cpu.u_regfile.regs[5],
                 u_cpu.u_regfile.regs[7], u_cpu.u_regfile.regs[10], halt);
        $finish;
    end

    always @(posedge clk) begin
        if (halt) begin
            $display("\n=== HALT at cycle %0d ===", cycle_count);
            $display("  x4=%0d x5=%0d x10=%0d x17=%0d",
                     u_cpu.u_regfile.regs[4], u_cpu.u_regfile.regs[5],
                     u_cpu.u_regfile.regs[10], u_cpu.u_regfile.regs[17]);
            if (u_cpu.u_regfile.regs[10] == 0 && u_cpu.u_regfile.regs[17] == 93)
                $display("  PASS");
            else
                $display("  FAIL");
            $finish;
        end
    end
endmodule
