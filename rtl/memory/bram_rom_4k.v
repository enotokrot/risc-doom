`timescale 1ns/1ps

module bram_rom_4k #(
    parameter INIT_FILE = ""
) (
    input  wire        clk,
    input  wire [9:0]  addr,
    output reg  [31:0] rdata
);

`ifdef SIMULATION
    reg [31:0] mem [0:1023];
    initial begin
        integer i;
        for (i = 0; i < 1024; i = i + 1) mem[i] = 32'h0000_0013;
        if (INIT_FILE != "") $readmemh(INIT_FILE, mem);
    end
    always @(posedge clk) rdata <= mem[addr];
`else
    always @(*) begin
        case (addr)
            10'd0: rdata = 32'h400000B7;
            10'd1: rdata = 32'h01008093;
            10'd2: rdata = 32'h0000A023;
            10'd3: rdata = 32'h0000006F;
            default: rdata = 32'h0000_0013;
        endcase
    end
`endif

endmodule
