`timescale 1ns/1ps

module imem_router (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [31:0] cpu_addr,
    output wire [31:0] imem_data,
    output wire        imem_ready,

    // Boot ROM (0x0000_xxxx)
    output wire [9:0]  rom_addr,
    input  wire [31:0] rom_data,

    // I-cache (0x2000_xxxx)
    output wire [31:0] cache_addr,
    input  wire [31:0] cache_data,
    input  wire        cache_ready
);

    wire is_rom   = (cpu_addr[31:28] == 4'h0);
    wire is_sdram = (cpu_addr[31:28] == 4'h2);

    assign rom_addr   = cpu_addr[11:2];
    assign cache_addr = cpu_addr;

    assign imem_data  = is_rom ? rom_data : cache_data;
    // ROM is combinational (LUT-based for bring-up) — always ready
    assign imem_ready = is_rom ? 1'b1 : (is_sdram ? cache_ready : 1'b1);

endmodule
