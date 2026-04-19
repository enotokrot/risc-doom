`timescale 1ns/1ps

// =============================================================================
//  bram_byte_plane — single 8-bit x 2048 true dual-port RAM
//  Port A: read-only.  Port B: read + byte-enable write.
//  Quartus infers M9K true dual-port from this pattern.
// =============================================================================
module bram_byte_plane (
    input  wire        clk,
    input  wire [10:0] a_addr,
    output reg  [7:0]  a_rdata,
    input  wire [10:0] b_addr,
    input  wire        b_we,
    input  wire [7:0]  b_wdata,
    output reg  [7:0]  b_rdata
);
    (* ramstyle = "M9K" *) reg [7:0] mem [0:2047];

`ifdef SIMULATION
    initial begin : init_mem
        integer i;
        for (i = 0; i < 2048; i = i + 1) mem[i] = 8'd0;
    end

    // Combinational reads for simulation (CPU expects same-cycle data)
    always @(*) a_rdata = mem[a_addr];
    always @(*) b_rdata = mem[b_addr];

    always @(posedge clk)
        if (b_we) mem[b_addr] <= b_wdata;
`else
    // Registered reads for synthesis — Quartus true dual-port M9K template
    // Port A: read-only
    always @(posedge clk) begin
        a_rdata <= mem[a_addr];
    end
    // Port B: read + write
    always @(posedge clk) begin
        if (b_we) mem[b_addr] <= b_wdata;
        b_rdata <= mem[b_addr];
    end
`endif
endmodule

// =============================================================================
//  bram_data_8k — 8 KB data RAM with byte enables
//  Built from 4 byte-plane sub-modules for clean M9K inference.
// =============================================================================
module bram_data_8k (
    input  wire        clk,
    // Port A — read-only
    input  wire [10:0] a_addr,    // 2048 words
    output wire [31:0] a_rdata,
    // Port B — read/write with byte enables
    input  wire [10:0] b_addr,
    input  wire [3:0]  b_we,
    input  wire [31:0] b_wdata,
    output wire [31:0] b_rdata
);
    wire [7:0] a_rd0, a_rd1, a_rd2, a_rd3;
    wire [7:0] b_rd0, b_rd1, b_rd2, b_rd3;

    assign a_rdata = {a_rd3, a_rd2, a_rd1, a_rd0};
    assign b_rdata = {b_rd3, b_rd2, b_rd1, b_rd0};

    bram_byte_plane bp0 (
        .clk(clk), .a_addr(a_addr), .a_rdata(a_rd0),
        .b_addr(b_addr), .b_we(b_we[0]), .b_wdata(b_wdata[7:0]),   .b_rdata(b_rd0)
    );
    bram_byte_plane bp1 (
        .clk(clk), .a_addr(a_addr), .a_rdata(a_rd1),
        .b_addr(b_addr), .b_we(b_we[1]), .b_wdata(b_wdata[15:8]),  .b_rdata(b_rd1)
    );
    bram_byte_plane bp2 (
        .clk(clk), .a_addr(a_addr), .a_rdata(a_rd2),
        .b_addr(b_addr), .b_we(b_we[2]), .b_wdata(b_wdata[23:16]), .b_rdata(b_rd2)
    );
    bram_byte_plane bp3 (
        .clk(clk), .a_addr(a_addr), .a_rdata(a_rd3),
        .b_addr(b_addr), .b_we(b_we[3]), .b_wdata(b_wdata[31:24]), .b_rdata(b_rd3)
    );
endmodule
