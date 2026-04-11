`timescale 1ns/1ps

module bram_data_8k (
    input  wire        clk,
    // Port A — read-only (rare: CPU instruction fetch from data region)
    input  wire [10:0] a_addr,    // 2048 words
    output reg  [31:0] a_rdata,
    // Port B — read/write with byte enables
    input  wire [10:0] b_addr,
    input  wire [3:0]  b_we,
    input  wire [31:0] b_wdata,
    output reg  [31:0] b_rdata
);
    // Four byte planes for byte-enable writes
    reg [7:0] mem0 [0:2047];
    reg [7:0] mem1 [0:2047];
    reg [7:0] mem2 [0:2047];
    reg [7:0] mem3 [0:2047];

    initial begin
        integer i;
        for (i = 0; i < 2048; i = i + 1) begin
            mem0[i] = 8'd0; mem1[i] = 8'd0;
            mem2[i] = 8'd0; mem3[i] = 8'd0;
        end
    end

    always @(posedge clk) begin
        // Port A — read only
        a_rdata <= {mem3[a_addr], mem2[a_addr], mem1[a_addr], mem0[a_addr]};
        // Port B — read/write with byte enables
        if (b_we[0]) mem0[b_addr] <= b_wdata[ 7: 0];
        if (b_we[1]) mem1[b_addr] <= b_wdata[15: 8];
        if (b_we[2]) mem2[b_addr] <= b_wdata[23:16];
        if (b_we[3]) mem3[b_addr] <= b_wdata[31:24];
        b_rdata <= {mem3[b_addr], mem2[b_addr], mem1[b_addr], mem0[b_addr]};
    end
endmodule
