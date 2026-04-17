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
    //  SDRAM request deduplication
    //
    //  During a D-stall, the EX/MEM register is frozen: dmem_re stays high
    //  and dmem_addr stays the same. When the stall releases, there's a brief
    //  combinational window where the OLD dmem_re=1 overlaps with the NEW
    //  dmem_addr (from the next instruction's ALU result). We must not issue
    //  a spurious request during that window.
    //
    //  Approach: use a 2-state FSM.
    //    IDLE:     accept new SDRAM requests
    //    PENDING:  waiting for response; suppress new requests
    //              → when response arrives, capture data, go to DONE
    //    DONE:     hold dmem_ready=1; go to IDLE when dmem_re/we drops
    //              (pipeline advanced past this instruction)
    // =========================================================================
    localparam DS_IDLE    = 2'd0;
    localparam DS_PENDING = 2'd1;
    localparam DS_DONE    = 2'd2;

    reg [1:0]  ds_state;
    reg [31:0] ds_rdata;    // captured read data

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ds_state <= DS_IDLE;
            ds_rdata <= 32'd0;
        end else begin
            case (ds_state)
                DS_IDLE: begin
                    if (sdram_access)
                        ds_state <= DS_PENDING;
                end
                DS_PENDING: begin
                    if (sdram_req_we ? sdram_req_ready : sdram_rsp_valid) begin
                        ds_state <= DS_DONE;
                        if (!sdram_req_we)
                            ds_rdata <= sdram_rsp_data;
                    end
                end
                DS_DONE: begin
                    // Stay DONE until pipeline advances (re/we drop)
                    if (!dmem_re && !(|dmem_we))
                        ds_state <= DS_IDLE;
                end
                default: ds_state <= DS_IDLE;
            endcase
        end
    end

    // SDRAM request: asserted in IDLE (new request) and PENDING (waiting for accept)
    assign sdram_req_valid = ((ds_state == DS_IDLE) || (ds_state == DS_PENDING)) && sdram_access;
    assign sdram_req_we    = |dmem_we;
    assign sdram_req_addr  = dmem_addr[22:0];
    assign sdram_req_wdata = dmem_wdata;
    assign sdram_req_be    = dmem_we;

    // Read data mux
    assign dmem_rdata = is_bram  ? bram_rdata  :
                        is_mmio  ? mmio_rdata  :
                        is_sdram ? ((ds_state == DS_DONE) ? ds_rdata : sdram_rsp_data) :
                                   32'h0;

    // Ready signal
    wire sdram_done = (ds_state == DS_DONE);
    wire sdram_completing = (ds_state == DS_PENDING) &&
                            (sdram_req_we ? sdram_req_ready : sdram_rsp_valid);
    wire sdram_ready = sdram_done || sdram_completing || !sdram_access;

    assign dmem_ready = is_sdram ? sdram_ready : 1'b1;

endmodule
