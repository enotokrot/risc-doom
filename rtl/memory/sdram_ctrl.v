// =============================================================================
//  sdram_ctrl.v — SDR SDRAM controller FSM
//  Target: HY57V641620ET-7 (4M x 4 banks x 16-bit), BL=2, CL=2 @ 50 MHz
//
//  Hides JEDEC SDR protocol behind a 32-bit ready/valid memory port.
//  Supports single-word and 4-word burst reads, single-word writes,
//  and periodic AUTO-REFRESH.
// =============================================================================
`timescale 1ns/1ps

module sdram_ctrl (
    input  wire        clk,
    input  wire        rst_n,
    // Request port
    input  wire        req_valid,
    input  wire        req_we,           // 0=read, 1=write
    input  wire [22:0] req_addr,         // byte address into 8 MB
    input  wire [31:0] req_wdata,
    input  wire [3:0]  req_be,           // byte enables for writes
    input  wire        req_burst,        // 1 = 4-word burst, 0 = single word
    output reg         req_ready,        // 1 = accepting this cycle
    // Response
    output reg  [31:0] rsp_data,
    output reg         rsp_valid,        // pulse per word
    output reg         rsp_last,         // pulse on last word of burst
    // Status
    output reg         init_done,
    // SDRAM pins
    output reg         sdram_cke,
    output reg         sdram_cs_n,
    output reg         sdram_ras_n,
    output reg         sdram_cas_n,
    output reg         sdram_we_n,
    output reg  [1:0]  sdram_ba,
    output reg [12:0]  sdram_addr,
    output reg  [1:0]  sdram_dqm,
    inout  wire [15:0] sdram_dq
);

    // =========================================================================
    //  Timing parameters (50 MHz, with +1 safety margin)
    // =========================================================================
    localparam INIT_WAIT    = 10000; // 200 us
    localparam TRCD         = 2;     // tRCD: 20 ns + safety
    localparam TRP          = 2;     // tRP:  20 ns + safety
    localparam TRAS         = 3;     // tRAS: 42 ns
    localparam TRC          = 4;     // tRC:  63 ns (also tRFC)
    localparam TMRD         = 2;     // mode register delay
    localparam TDPL         = 2;     // write recovery
    localparam CAS_LAT      = 2;
    localparam REF_INTERVAL = 780;   // 64 ms / 4096 rows / 20 ns

    // Mode register: BL=2, CL=2, sequential, write burst = read burst
    localparam MODE_REG     = 13'h021;

    // =========================================================================
    //  SDRAM command encoding: {cs_n, ras_n, cas_n, we_n}
    // =========================================================================
    localparam CMD_NOP       = 4'b0111;
    localparam CMD_ACTIVE    = 4'b0011;
    localparam CMD_READ      = 4'b0101;
    localparam CMD_WRITE     = 4'b0100;
    localparam CMD_PRECHARGE = 4'b0010;
    localparam CMD_REFRESH   = 4'b0001;
    localparam CMD_LMR       = 4'b0000;
    localparam CMD_BST       = 4'b0110;

    // =========================================================================
    //  FSM states
    // =========================================================================
    localparam S_INIT_WAIT  = 5'd0;
    localparam S_INIT_PRE   = 5'd1;
    localparam S_INIT_PRE_W = 5'd2;
    localparam S_INIT_RFA   = 5'd3;
    localparam S_INIT_RFA_W = 5'd4;
    localparam S_INIT_RFB   = 5'd5;
    localparam S_INIT_RFB_W = 5'd6;
    localparam S_INIT_LMR   = 5'd7;
    localparam S_INIT_LMR_W = 5'd8;
    localparam S_IDLE       = 5'd9;
    localparam S_ACTIVE     = 5'd10;
    localparam S_ACT_WAIT   = 5'd11;
    localparam S_READ       = 5'd12;
    localparam S_READ_CL    = 5'd13;
    localparam S_READ_D0    = 5'd14;
    localparam S_READ_D1    = 5'd15;
    localparam S_WRITE      = 5'd16;
    localparam S_WRITE_D1   = 5'd17;
    localparam S_WRITE_REC  = 5'd18;
    localparam S_PRE        = 5'd19;
    localparam S_PRE_WAIT   = 5'd20;
    localparam S_REFRESH    = 5'd21;
    localparam S_REFRESH_W  = 5'd22;

    // =========================================================================
    //  Registers
    // =========================================================================
    reg [4:0]  state, next_state;
    reg [13:0] timer;           // general-purpose countdown
    reg [1:0]  burst_cnt;       // 0..3 for 4-word burst
    reg        latched_we;
    reg        latched_burst;
    reg [1:0]  latched_bank;
    reg [11:0] latched_row;
    reg [7:0]  latched_col;
    reg [31:0] latched_wdata;
    reg [3:0]  latched_be;
    reg [15:0] read_lo;         // low halfword captured on first DQ beat

    // Refresh counter
    reg [9:0]  ref_counter;
    reg        refresh_pending;

    // DQ tristate
    reg        dq_oe;
    reg [15:0] dq_drive;
    assign sdram_dq = dq_oe ? dq_drive : 16'hzzzz;

    // =========================================================================
    //  SDRAM command issue helper
    // =========================================================================
    task issue_cmd(input [3:0] cmd, input [1:0] ba, input [12:0] a);
    begin
        sdram_cs_n  = cmd[3];
        sdram_ras_n = cmd[2];
        sdram_cas_n = cmd[1];
        sdram_we_n  = cmd[0];
        sdram_ba    = ba;
        sdram_addr  = a;
    end
    endtask

    // =========================================================================
    //  Combinational: default NOP + outputs
    // =========================================================================
    always @(*) begin
        // Defaults
        issue_cmd(CMD_NOP, 2'b00, 13'h0);
        sdram_cke  = 1'b1;
        sdram_dqm  = 2'b11; // masked by default
        req_ready  = 1'b0;
        rsp_valid  = 1'b0;
        rsp_last   = 1'b0;
        rsp_data   = 32'h0;
        dq_oe      = 1'b0;
        dq_drive   = 16'h0;

        case (state)
            // ----- Init sequence -----
            S_INIT_PRE: begin
                issue_cmd(CMD_PRECHARGE, 2'b00, 13'h0400); // A10=1 -> all banks
            end

            S_INIT_RFA, S_INIT_RFB: begin
                issue_cmd(CMD_REFRESH, 2'b00, 13'h0);
            end

            S_INIT_LMR: begin
                issue_cmd(CMD_LMR, 2'b00, MODE_REG);
            end

            // ----- Idle: accept requests or refresh -----
            S_IDLE: begin
                if (!refresh_pending && req_valid && init_done)
                    req_ready = req_valid;
            end

            // ----- Refresh -----
            S_REFRESH: begin
                issue_cmd(CMD_REFRESH, 2'b00, 13'h0);
            end

            // ----- Active (row open) -----
            S_ACTIVE: begin
                issue_cmd(CMD_ACTIVE, latched_bank, {1'b0, latched_row});
            end

            // ----- Read command -----
            S_READ: begin
                issue_cmd(CMD_READ, latched_bank, {5'b0, latched_col});
                sdram_dqm = 2'b00;
            end

            // ----- CL wait: keep DQM unmasked -----
            S_READ_CL: begin
                sdram_dqm = 2'b00;
            end

            // ----- Capture first beat -----
            S_READ_D0: begin
                sdram_dqm = 2'b00;
            end

            // ----- Capture second beat, output word -----
            S_READ_D1: begin
                sdram_dqm = 2'b00;
                rsp_data  = {sdram_dq, read_lo};
                rsp_valid = 1'b1;
                // rsp_last if single-word or last of burst
                if (!latched_burst || burst_cnt == 2'd3)
                    rsp_last = 1'b1;
            end

            // ----- Write: drive low halfword -----
            S_WRITE: begin
                issue_cmd(CMD_WRITE, latched_bank, {5'b0, latched_col});
                dq_oe    = 1'b1;
                dq_drive = latched_wdata[15:0];
                sdram_dqm = {!latched_be[1], !latched_be[0]};
            end

            // ----- Write: drive high halfword -----
            S_WRITE_D1: begin
                dq_oe    = 1'b1;
                dq_drive = latched_wdata[31:16];
                sdram_dqm = {!latched_be[3], !latched_be[2]};
            end

            // ----- Write recovery: signal completion to arbiter -----
            S_WRITE_REC: begin
                if (timer == 0) begin
                    rsp_valid = 1'b1;
                    rsp_last  = 1'b1;
                end
            end

            // ----- Precharge -----
            S_PRE: begin
                issue_cmd(CMD_PRECHARGE, latched_bank, 13'h0);
            end

            default: ;
        endcase
    end

    // =========================================================================
    //  Sequential: state machine + data capture
    // =========================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state           <= S_INIT_WAIT;
            timer           <= INIT_WAIT;
            init_done       <= 1'b0;
            refresh_pending <= 1'b0;
            ref_counter     <= 0;
            burst_cnt       <= 0;
            latched_we      <= 0;
            latched_burst   <= 0;
            latched_bank    <= 0;
            latched_row     <= 0;
            latched_col     <= 0;
            latched_wdata   <= 0;
            latched_be      <= 0;
            read_lo         <= 0;
        end else begin
            // ----- Refresh counter (always ticking after init) -----
            if (init_done) begin
                if (ref_counter >= REF_INTERVAL) begin
                    ref_counter     <= 0;
                    refresh_pending <= 1'b1;
                end else begin
                    ref_counter <= ref_counter + 1;
                end
            end

            // ----- FSM transitions -----
            case (state)
                S_INIT_WAIT: begin
                    if (timer == 0)
                        state <= S_INIT_PRE;
                    else
                        timer <= timer - 1;
                end

                S_INIT_PRE: begin
                    state <= S_INIT_PRE_W;
                    timer <= TRP - 1;
                end

                S_INIT_PRE_W: begin
                    if (timer == 0)
                        state <= S_INIT_RFA;
                    else
                        timer <= timer - 1;
                end

                S_INIT_RFA: begin
                    state <= S_INIT_RFA_W;
                    timer <= TRC - 1;
                end

                S_INIT_RFA_W: begin
                    if (timer == 0)
                        state <= S_INIT_RFB;
                    else
                        timer <= timer - 1;
                end

                S_INIT_RFB: begin
                    state <= S_INIT_RFB_W;
                    timer <= TRC - 1;
                end

                S_INIT_RFB_W: begin
                    if (timer == 0)
                        state <= S_INIT_LMR;
                    else
                        timer <= timer - 1;
                end

                S_INIT_LMR: begin
                    state <= S_INIT_LMR_W;
                    timer <= TMRD - 1;
                end

                S_INIT_LMR_W: begin
                    if (timer == 0) begin
                        state     <= S_IDLE;
                        init_done <= 1'b1;
                    end else begin
                        timer <= timer - 1;
                    end
                end

                // ----- IDLE -----
                S_IDLE: begin
                    if (refresh_pending) begin
                        state <= S_REFRESH;
                    end else if (req_valid && init_done) begin
                        // Latch request
                        latched_we    <= req_we;
                        latched_burst <= req_burst;
                        latched_bank  <= req_addr[22:21];
                        latched_row   <= req_addr[20:9];
                        latched_col   <= {req_addr[8:2], 1'b0}; // word-aligned column
                        latched_wdata <= req_wdata;
                        latched_be    <= req_be;
                        burst_cnt     <= 0;
                        state         <= S_ACTIVE;
                    end
                end

                // ----- ACTIVE -> wait tRCD -----
                S_ACTIVE: begin
                    state <= S_ACT_WAIT;
                    timer <= TRCD - 1;
                end

                S_ACT_WAIT: begin
                    if (timer == 0) begin
                        if (latched_we)
                            state <= S_WRITE;
                        else
                            state <= S_READ;
                    end else begin
                        timer <= timer - 1;
                    end
                end

                // ----- READ path -----
                S_READ: begin
                    state <= S_READ_CL;
                    timer <= CAS_LAT - 1;
                end

                S_READ_CL: begin
                    if (timer == 0)
                        state <= S_READ_D0;
                    else
                        timer <= timer - 1;
                end

                S_READ_D0: begin
                    read_lo <= sdram_dq;
                    state   <= S_READ_D1;
                end

                S_READ_D1: begin
                    if (latched_burst && burst_cnt < 2'd3) begin
                        burst_cnt   <= burst_cnt + 1;
                        latched_col <= latched_col + 2;
                        state       <= S_READ;
                    end else begin
                        state <= S_PRE;
                    end
                end

                // ----- WRITE path -----
                S_WRITE: begin
                    state <= S_WRITE_D1;
                end

                S_WRITE_D1: begin
                    state <= S_WRITE_REC;
                    timer <= TDPL - 1;
                end

                S_WRITE_REC: begin
                    if (timer == 0)
                        state <= S_PRE;
                    else
                        timer <= timer - 1;
                end

                // ----- PRECHARGE -> wait tRP -----
                S_PRE: begin
                    state <= S_PRE_WAIT;
                    timer <= TRP - 1;
                end

                S_PRE_WAIT: begin
                    if (timer == 0)
                        state <= S_IDLE;
                    else
                        timer <= timer - 1;
                end

                // ----- REFRESH -----
                S_REFRESH: begin
                    state           <= S_REFRESH_W;
                    timer           <= TRC - 1;
                    refresh_pending <= 1'b0;
                end

                S_REFRESH_W: begin
                    if (timer == 0)
                        state <= S_IDLE;
                    else
                        timer <= timer - 1;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
