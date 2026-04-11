// =============================================================================
//  sdram_arbiter.v — 2-port arbiter with D-side priority
//
//  Sits between I-cache (read-only burst) and D-side (single-word R/W)
//  upstream ports and one downstream SDRAM controller port.
//  D-side wins on simultaneous requests; no preemption once granted.
// =============================================================================

module sdram_arbiter (
    input  wire        clk,
    input  wire        rst_n,

    // ---- I-cache port (read-only, always burst) ----
    input  wire        i_req_valid,
    input  wire [22:0] i_req_addr,
    output wire        i_req_ready,
    output wire [31:0] i_rsp_data,
    output wire        i_rsp_valid,
    output wire        i_rsp_last,

    // ---- D-side port (single word, read or write) ----
    input  wire        d_req_valid,
    input  wire        d_req_we,
    input  wire [22:0] d_req_addr,
    input  wire [31:0] d_req_wdata,
    input  wire [3:0]  d_req_be,
    output wire        d_req_ready,
    output wire [31:0] d_rsp_data,
    output wire        d_rsp_valid,

    // ---- Downstream — to sdram_ctrl ----
    output wire        ctrl_req_valid,
    output wire        ctrl_req_we,
    output wire [22:0] ctrl_req_addr,
    output wire [31:0] ctrl_req_wdata,
    output wire [3:0]  ctrl_req_be,
    output wire        ctrl_req_burst,
    input  wire        ctrl_req_ready,
    input  wire [31:0] ctrl_rsp_data,
    input  wire        ctrl_rsp_valid,
    input  wire        ctrl_rsp_last
);

    // FSM states
    localparam S_IDLE   = 2'd0;
    localparam S_BUSY_D = 2'd1;
    localparam S_BUSY_I = 2'd2;

    reg [1:0] state, state_next;

    // Grant signals (active in IDLE only)
    wire grant_d = (state == S_IDLE) && d_req_valid && ctrl_req_ready;
    wire grant_i = (state == S_IDLE) && i_req_valid && ctrl_req_ready && !d_req_valid;

    // -----------------------------------------------------------------
    //  FSM next-state
    // -----------------------------------------------------------------
    always @(*) begin
        state_next = state;
        case (state)
            S_IDLE: begin
                if (d_req_valid && ctrl_req_ready)
                    state_next = S_BUSY_D;
                else if (i_req_valid && ctrl_req_ready)
                    state_next = S_BUSY_I;
            end
            S_BUSY_D: begin
                if (ctrl_rsp_valid)
                    state_next = S_IDLE;
            end
            S_BUSY_I: begin
                if (ctrl_rsp_valid && ctrl_rsp_last)
                    state_next = S_IDLE;
            end
            default: state_next = S_IDLE;
        endcase
    end

    // -----------------------------------------------------------------
    //  FSM register
    // -----------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            state <= S_IDLE;
        else
            state <= state_next;
    end

    // -----------------------------------------------------------------
    //  Downstream mux — request path
    // -----------------------------------------------------------------
    wire sel_d = (state == S_IDLE && d_req_valid) || (state == S_BUSY_D);
    wire sel_i = (state == S_IDLE && i_req_valid && !d_req_valid) || (state == S_BUSY_I);

    assign ctrl_req_valid = sel_d ? d_req_valid :
                            sel_i ? i_req_valid : 1'b0;
    assign ctrl_req_we    = sel_d ? d_req_we    : 1'b0;
    assign ctrl_req_addr  = sel_d ? d_req_addr  : i_req_addr;
    assign ctrl_req_wdata = sel_d ? d_req_wdata : 32'd0;
    assign ctrl_req_be    = sel_d ? d_req_be    : 4'b1111;
    assign ctrl_req_burst = sel_i;  // burst only for I-side

    // -----------------------------------------------------------------
    //  Upstream ready signals
    // -----------------------------------------------------------------
    assign d_req_ready = grant_d;
    assign i_req_ready = grant_i;

    // -----------------------------------------------------------------
    //  Upstream response routing
    // -----------------------------------------------------------------
    assign d_rsp_data  = ctrl_rsp_data;
    assign d_rsp_valid = (state == S_BUSY_D) && ctrl_rsp_valid;

    assign i_rsp_data  = ctrl_rsp_data;
    assign i_rsp_valid = (state == S_BUSY_I) && ctrl_rsp_valid;
    assign i_rsp_last  = (state == S_BUSY_I) && ctrl_rsp_valid && ctrl_rsp_last;

endmodule
