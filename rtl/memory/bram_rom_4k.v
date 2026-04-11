`timescale 1ns/1ps

module bram_rom_4k #(
    parameter INIT_FILE = ""
) (
    input  wire        clk,
    input  wire [9:0]  addr,    // 1024 word addresses (4 KB / 4 bytes per word)
    output reg  [31:0] rdata
);
    reg [31:0] mem [0:1023];

    initial begin
        integer i;
        for (i = 0; i < 1024; i = i + 1) mem[i] = 32'h0000_0013;  // NOP
        if (INIT_FILE != "") $readmemh(INIT_FILE, mem);
    end

    always @(posedge clk) begin
        rdata <= mem[addr];
    end
endmodule
