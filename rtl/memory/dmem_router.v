`timescale 1ns/1ps

module dmem_router (
    input  wire        clk,
    input  wire        rst_n,

    // CPU side
    input  wire [31:0] dmem_addr,
    input  wire [31:0] dmem_wdata,
    input  wire [3:0]  dmem_we,
    input  wire        dmem_re,
    output wire [31:0] dmem_rdata,
    output wire        dmem_ready,

    // Data BRAM (0x0001_xxxx)
    output wire [10:0] bram_addr,
    output wire [31:0] bram_wdata,
    output wire [3:0]  bram_we,
    input  wire [31:0] bram_rdata,

    // MMIO (0x4000_xxxx)
    output wire        mmio_select,
    output wire [31:0] mmio_wdata,
    output wire [3:0]  mmio_we,
    input  wire [31:0] mmio_rdata,

    // SDRAM D-port (0x2xxx_xxxx) — to arbiter
    output wire        sdram_req_valid,
    output wire        sdram_req_we,
    output wire [22:0] sdram_req_addr,
    output wire [31:0] sdram_req_wdata,
    output wire [3:0]  sdram_req_be,
    input  wire        sdram_req_ready,
    input  wire [31:0] sdram_rsp_data,
    input  wire        sdram_rsp_valid
);

    // Address decode
    wire is_bram  = (dmem_addr[31:16] == 16'h0001);
    wire is_mmio  = (dmem_addr[31:24] == 8'h40);
    wire is_sdram = (dmem_addr[31:28] == 4'h2);

    wire sdram_access = is_sdram && (|dmem_we || dmem_re);

    // BRAM
    assign bram_addr  = dmem_addr[12:2];
    assign bram_wdata = dmem_wdata;
    assign bram_we    = is_bram ? dmem_we : 4'b0;

    // MMIO
    assign mmio_select = is_mmio;
    assign mmio_wdata  = dmem_wdata;
    assign mmio_we     = is_mmio ? dmem_we : 4'b0;

    // =========================================================================
    //  SDRAM request tracking
    //
    //  Problem: during a D-side stall, the EX/MEM register is frozen, so
    //  dmem_re stays high for multiple cycles. Without tracking, we'd issue
    //  the same SDRAM request every cycle, causing infinite re-stalls.
    //
    //  Solution: track whether the current SDRAM transaction has been served.
    //  Once served, hold dmem_ready=1 and don't re-issue until the pipeline
    //  advances (dmem_addr or dmem_re changes = new transaction).
    // =========================================================================

    // Latch the address+type of the last served transaction
    reg        req_served;     // 1 = current request was already served
    reg [31:0] served_addr;    // address that was served
    reg        served_we;      // was it a write?
    reg [31:0] served_rdata;   // read data captured from the served response

    // Detect new transaction: address or we/re changed since last served
    wire new_request = sdram_access && !req_served;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            req_served  <= 1'b0;
            served_addr <= 32'd0;
            served_we   <= 1'b0;
            served_rdata <= 32'd0;
        end else begin
            if (sdram_access && !req_served) begin
                // Waiting for response
                if (sdram_req_we ? sdram_req_ready : sdram_rsp_valid) begin
                    // Transaction completed — mark as served
                    req_served   <= 1'b1;
                    served_addr  <= dmem_addr;
                    served_we    <= |dmem_we;
                    if (!sdram_req_we)
                        served_rdata <= sdram_rsp_data;
                end
            end

            // Clear served flag when the pipeline advances
            // (address changes, or re/we deasserts = different instruction in MEM)
            if (req_served) begin
                if (dmem_addr != served_addr || (!dmem_re && !(|dmem_we)))
                    req_served <= 1'b0;
            end
        end
    end

    // SDRAM request: only issue if not already served
    assign sdram_req_valid = new_request;
    assign sdram_req_we    = |dmem_we;
    assign sdram_req_addr  = dmem_addr[22:0];
    assign sdram_req_wdata = dmem_wdata;
    assign sdram_req_be    = dmem_we;

    // Read data mux
    assign dmem_rdata = is_bram  ? bram_rdata  :
                        is_mmio  ? mmio_rdata  :
                        is_sdram ? (req_served ? served_rdata : sdram_rsp_data) :
                                   32'h0;

    // Ready signal
    wire sdram_ready = req_served ? 1'b1 :
                       (sdram_access ? (sdram_req_we ? sdram_req_ready : sdram_rsp_valid) :
                                       1'b1);

    assign dmem_ready = is_sdram ? sdram_ready : 1'b1;

endmodule
