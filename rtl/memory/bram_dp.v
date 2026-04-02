// =============================================================================
//  bram_dp.v — True dual-port BRAM (Cyclone IV MLAB / M9K blocks)
//
//  Port A: instruction fetch — synchronous read (1-cycle latency)
//  Port B: data read/write   — synchronous read, byte-enable write
//
//  Quartus automatically infers M9K blocks from this pattern.
//  Size is parameterised; instantiate multiple for larger memories.
//
//  *** For the boot ROM (16 KB) initialise with $readmemh in simulation.
//  *** In synthesis Quartus uses a .mif or .hex file via INIT_FILE param.
//
//  Note on latency:
//    Both ports have 1-cycle read latency (registered address).
//    The CPU's IF stage must therefore accept that imem_data is valid
//    one cycle AFTER imem_addr is driven.  This is handled in top.v by
//    using a simple pipeline-stall wrapper that re-presents the same PC
//    during the first clock after reset (already handled: stall_pc).
// =============================================================================

module bram_dp #(
    parameter ADDR_WIDTH = 12,              // 2^12 words = 4K × 32b = 16 KB
    parameter DATA_WIDTH = 32,
    parameter INIT_FILE  = ""               // .hex file for $readmemh
)(
    // ---- Port A — Instruction fetch (read-only) --------------------------
    input  wire                  clk_a,
    input  wire                  en_a,
    input  wire [ADDR_WIDTH-1:0] addr_a,
    output reg  [DATA_WIDTH-1:0] dout_a,

    // ---- Port B — Data read/write ----------------------------------------
    input  wire                  clk_b,
    input  wire                  en_b,
    input  wire [3:0]            we_b,      // byte-enable
    input  wire [ADDR_WIDTH-1:0] addr_b,
    input  wire [DATA_WIDTH-1:0] din_b,
    output reg  [DATA_WIDTH-1:0] dout_b
);

    localparam DEPTH = 1 << ADDR_WIDTH;

    // ---- Memory array ---------------------------------------------------
    // Declared as four byte-wide planes so byte-enables work cleanly
    // and Quartus/Verilator both handle it correctly.
    reg [7:0] mem0 [0:DEPTH-1];   // byte 0 (LSB)
    reg [7:0] mem1 [0:DEPTH-1];
    reg [7:0] mem2 [0:DEPTH-1];
    reg [7:0] mem3 [0:DEPTH-1];   // byte 3 (MSB)

    // ---- Initialisation -------------------------------------------------
    integer idx;
    initial begin
        for (idx = 0; idx < DEPTH; idx = idx + 1) begin
            mem0[idx] = 8'h93; // NOP (ADDI x0,x0,0) byte 0
            mem1[idx] = 8'h00;
            mem2[idx] = 8'h00;
            mem3[idx] = 8'h00;
        end
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, mem0);  // placeholder — see note below
        // TODO: proper quad-byte readmemh requires a helper task or
        // Quartus .mif file.  Use the tb_cpu.v memory model for simulation;
        // this init only matters for synthesis boot ROM.
    end

    // ---- Port A — synchronous read (instruction fetch) ------------------
    always @(posedge clk_a) begin
        if (en_a)
            dout_a <= {mem3[addr_a], mem2[addr_a],
                       mem1[addr_a], mem0[addr_a]};
    end

    // ---- Port B — synchronous read + byte-enable write ------------------
    always @(posedge clk_b) begin
        if (en_b) begin
            // Write (byte-enable)
            if (we_b[0]) mem0[addr_b] <= din_b[ 7: 0];
            if (we_b[1]) mem1[addr_b] <= din_b[15: 8];
            if (we_b[2]) mem2[addr_b] <= din_b[23:16];
            if (we_b[3]) mem3[addr_b] <= din_b[31:24];
            // Read-during-write: return NEW data (write-first mode)
            dout_b <= {
                we_b[3] ? din_b[31:24] : mem3[addr_b],
                we_b[2] ? din_b[23:16] : mem2[addr_b],
                we_b[1] ? din_b[15: 8] : mem1[addr_b],
                we_b[0] ? din_b[ 7: 0] : mem0[addr_b]
            };
        end
    end

endmodule
