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
    // Synthesis: combinational ROM (uses LUTs, not M9K)
    // Small enough for bring-up (11 instructions = ~350 LUTs)
    // TODO: switch back to M9K once pipeline latency is resolved
    always @(*) begin
        case (addr)
            // LED counter program
            10'd0:  rdata = 32'h400000B7; // LUI x1, 0x40000
            10'd1:  rdata = 32'h01008093; // ADDI x1, x1, 0x10  (GPIO addr)
            10'd2:  rdata = 32'h00000113; // ADDI x2, x0, 0     (counter=0)
            10'd3:  rdata = 32'h004001B7; // LUI x3, 0x400      (delay limit)
            10'd4:  rdata = 32'h00F14213; // XORI x4, x2, 0xF   (invert for LEDs)
            10'd5:  rdata = 32'h0040A023; // SW x4, 0(x1)       (write GPIO)
            10'd6:  rdata = 32'h00000293; // ADDI x5, x0, 0     (delay=0)
            10'd7:  rdata = 32'h00128293; // ADDI x5, x5, 1     (delay++)
            10'd8:  rdata = 32'hFE329EE3; // BNE x5, x3, -4     (delay loop)
            10'd9:  rdata = 32'h00110113; // ADDI x2, x2, 1     (counter++)
            10'd10: rdata = 32'hFE9FF06F; // JAL x0, -24        (back to XORI)
            default: rdata = 32'h0000_0013; // NOP
        endcase
    end
`endif

endmodule
