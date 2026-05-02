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

    // ------------------------------------------------------------------
    //  Address-map decoding
    // ------------------------------------------------------------------
    //  0x0xxx_xxxx  →  boot ROM (combinational, always ready)
    //  0x2xxx_xxxx  →  SDRAM via I-cache
    //  anything else → RETURN A HARD-CODED NOP.  Historically this arm
    //  returned `cache_data` (a stale wire value), which is dangerous: the
    //  CPU then happily "executes" whatever bits were last driven onto the
    //  cache output, producing <r?>/<unk> garbage in the disassembled
    //  instruction stream after ECALL-driven halt or any speculative
    //  fetch past the end of loaded code.  Returning 0x0000_0013
    //  (`addi x0, x0, 0` — a canonical RISC-V NOP) makes every such fetch
    //  well-defined and keeps the pipeline healthy until a trap / halt
    //  catches up.
    wire is_rom   = (cpu_addr[31:28] == 4'h0);
    wire is_sdram = (cpu_addr[31:28] == 4'h2);

    assign rom_addr   = cpu_addr[11:2];
    assign cache_addr = cpu_addr;

    // Canonical RV32I NOP — addi x0, x0, 0.
    localparam [31:0] NOP_INSTR = 32'h0000_0013;

    assign imem_data  = is_rom   ? rom_data
                      : is_sdram ? cache_data
                      :            NOP_INSTR;

    assign imem_ready = is_rom   ? 1'b1
                      : is_sdram ? cache_ready
                      :            1'b1;

endmodule
