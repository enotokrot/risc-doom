// =============================================================================
//  icache.v — 4 KB direct-mapped instruction cache
//
//  256 lines x 16 bytes (4 words) per line = 4096 bytes
//  Tag: addr[31:12] (20 bits), Index: addr[11:4] (8 bits),
//  Word offset: addr[3:2] (2 bits), byte offset addr[1:0] ignored
//
//  FSM: S_RESET → S_IDLE → S_MISS_REQ → S_MISS_FILL → S_IDLE
//  Combinational hit path for single-cycle hits.
// =============================================================================

module icache (
    input  wire        clk,
    input  wire        rst_n,

    // CPU side
    input  wire [31:0] cpu_addr,        // PC from IF stage
    output wire [31:0] cpu_data,        // instruction word
    output wire        cpu_ready,       // 1 = data valid (hit)

    // SDRAM side (to arbiter I-port)
    output reg         sdram_req_valid,
    output reg  [22:0] sdram_req_addr,  // line-aligned byte addr
    input  wire        sdram_req_ready,
    input  wire [31:0] sdram_rsp_data,
    input  wire        sdram_rsp_valid,
    input  wire        sdram_rsp_last
);

    // -------------------------------------------------------------------------
    //  Address decomposition
    // -------------------------------------------------------------------------
    wire [19:0] addr_tag  = cpu_addr[31:12];
    wire [7:0]  addr_idx  = cpu_addr[11:4];
    wire [1:0]  addr_word = cpu_addr[3:2];

    // Is address in SDRAM range? (0x2000_0000 .. 0x2FFF_FFFF)
    wire addr_in_sdram = (cpu_addr[31:28] == 4'h2);

    // -------------------------------------------------------------------------
    //  Storage arrays (combinational read)
    // -------------------------------------------------------------------------
    (* ramstyle = "M9K" *) reg [19:0] tag_ram  [0:255];
    reg        valid    [0:255];          // distributed (only 256 bits)
    (* ramstyle = "M9K" *) reg [31:0] data_ram [0:1023];   // 256 lines x 4 words

    // -------------------------------------------------------------------------
    //  Tag/data reads: combinational (SIM) or registered (SYNTH for M9K)
    // -------------------------------------------------------------------------
`ifdef SIMULATION
    wire [19:0] stored_tag  = tag_ram[addr_idx];
    wire [31:0] stored_data = data_ram[{addr_idx, addr_word}];
`else
    reg [19:0] stored_tag;
    reg [31:0] stored_data;
    always @(posedge clk) begin
        stored_tag  <= tag_ram[addr_idx];
        stored_data <= data_ram[{addr_idx, addr_word}];
    end
`endif

    // -------------------------------------------------------------------------
    //  Hit detection
    // -------------------------------------------------------------------------
    wire hit = valid[addr_idx] && (stored_tag == addr_tag);

    // -------------------------------------------------------------------------
    //  CPU data output
    // -------------------------------------------------------------------------
    assign cpu_data = stored_data;

    // -------------------------------------------------------------------------
    //  FSM
    // -------------------------------------------------------------------------
    localparam S_RESET    = 2'd0;
    localparam S_IDLE     = 2'd1;
    localparam S_MISS_REQ = 2'd2;
    localparam S_MISS_FILL = 2'd3;

    reg [1:0] state;
    reg [7:0] reset_cnt;       // counts 0..255 during valid-bit clear
    reg [1:0] fill_word_cnt;   // which burst word we're receiving

    // cpu_ready: hit only when IDLE and in SDRAM range
    assign cpu_ready = (state == S_IDLE) && addr_in_sdram && hit;

    // -------------------------------------------------------------------------
    //  FSM logic
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_RESET;
            reset_cnt      <= 8'd0;
            fill_word_cnt  <= 2'd0;
            sdram_req_valid <= 1'b0;
            sdram_req_addr  <= 23'd0;
        end else begin
            case (state)
                // ---------------------------------------------------------
                //  S_RESET: clear all 256 valid bits, one per cycle
                // ---------------------------------------------------------
                S_RESET: begin
                    valid[reset_cnt] <= 1'b0;
                    if (reset_cnt == 8'd255) begin
                        state <= S_IDLE;
                    end
                    reset_cnt <= reset_cnt + 8'd1;
                end

                // ---------------------------------------------------------
                //  S_IDLE: serve hits, detect misses
                // ---------------------------------------------------------
                S_IDLE: begin
                    sdram_req_valid <= 1'b0;
                    if (addr_in_sdram && !hit) begin
                        state           <= S_MISS_REQ;
                        sdram_req_valid <= 1'b1;
                        sdram_req_addr  <= {cpu_addr[22:4], 4'b0000};
                        fill_word_cnt   <= 2'd0;
                    end
                end

                // ---------------------------------------------------------
                //  S_MISS_REQ: wait for SDRAM controller to accept request
                // ---------------------------------------------------------
                S_MISS_REQ: begin
                    if (sdram_req_ready) begin
                        sdram_req_valid <= 1'b0;
                        state           <= S_MISS_FILL;
                    end
                end

                // ---------------------------------------------------------
                //  S_MISS_FILL: capture 4 burst words
                // ---------------------------------------------------------
                S_MISS_FILL: begin
                    if (sdram_rsp_valid) begin
                        data_ram[{addr_idx, fill_word_cnt}] <= sdram_rsp_data;
                        fill_word_cnt <= fill_word_cnt + 2'd1;

                        if (sdram_rsp_last) begin
                            // Write tag and set valid
                            tag_ram[addr_idx] <= addr_tag;
                            valid[addr_idx]   <= 1'b1;
                            state             <= S_IDLE;
                        end
                    end
                end

                default: state <= S_RESET;
            endcase
        end
    end

endmodule
