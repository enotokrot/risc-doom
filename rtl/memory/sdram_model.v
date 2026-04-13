// =============================================================================
//  sdram_model.v — Behavioural SDR SDRAM model (HY57V641620ET-7)
//  Simulation only — decodes JEDEC SDR commands and prints diagnostics.
//  No memory storage or timing assertions yet (see Tasks A2–A4).
//
//  Command encoding: {cs_n, ras_n, cas_n, we_n}
//    0111 = NOP          0011 = ACTIVE        0101 = READ
//    0100 = WRITE        0010 = PRECHARGE     0001 = AUTO-REFRESH
//    0000 = LOAD-MODE    0110 = BURST-TERM    1xxx = DESELECT
// =============================================================================
`timescale 1ns/1ps

module sdram_model (
    input  wire        clk,
    input  wire        cke,
    input  wire        cs_n,
    input  wire        ras_n,
    input  wire        cas_n,
    input  wire        we_n,
    input  wire [1:0]  ba,
    input  wire [12:0] addr,
    input  wire [1:0]  dqm,
    inout  wire [15:0] dq
);

    // -------------------------------------------------------------------------
    //  Per-bank state tracking
    // -------------------------------------------------------------------------
    reg [3:0]  bank_active;
    reg [11:0] bank_row [0:3];

    initial begin
        bank_active = 4'b0000;
    end

    // -------------------------------------------------------------------------
    //  Timing constants (clock cycles, chip spec at 50 MHz / 20 ns)
    // -------------------------------------------------------------------------
    localparam TRCD_MIN = 1;   // 20 ns / 20 ns = 1 cycle (model checks actual spec)
    localparam TRP_MIN  = 1;
    localparam TRAS_MIN = 3;   // 42 ns / 20 ns → 3
    localparam TRC_MIN  = 4;   // 63 ns / 20 ns → 4
    localparam TDPL_MIN = 2;   // 2 CLK per spec

    // -------------------------------------------------------------------------
    //  Per-bank timestamps & cycle counter
    // -------------------------------------------------------------------------
    integer last_active    [0:3];
    integer last_precharge [0:3];
    integer last_write     [0:3];
    integer last_refresh;
    integer cycle_counter;

    initial begin : init_timestamps
        integer k;
        for (k = 0; k < 4; k = k + 1) begin
            last_active[k]    = -1000;
            last_precharge[k] = -1000;
            last_write[k]     = -1000;
        end
        last_refresh  = -1000;
        cycle_counter = 0;
    end

    always @(posedge clk) cycle_counter <= cycle_counter + 1;

    // -------------------------------------------------------------------------
    //  Memory storage — 4 banks x 1M words (4096 rows x 256 cols)
    // -------------------------------------------------------------------------
    reg [15:0] mem [0:3][0:1048575];

    // -------------------------------------------------------------------------
    //  Configurable burst length (set via LOAD-MODE-REGISTER)
    // -------------------------------------------------------------------------
    reg [2:0] burst_len = 4;  // default BL=4, updated by LMR

    // -------------------------------------------------------------------------
    //  Write burst tracking
    // -------------------------------------------------------------------------
    reg [2:0]  write_beats_left = 0;
    reg [1:0]  write_bank       = 0;
    reg [7:0]  write_col        = 0;
    reg [11:0] write_row        = 0;

    // -------------------------------------------------------------------------
    //  Read pipeline (CL=2, BL=4)
    //  Uses a countdown + burst counter approach to avoid shift-register races.
    // -------------------------------------------------------------------------
    reg [2:0]  read_delay     = 0;    // CL countdown (loaded with CL value)
    reg [2:0]  read_burst_left = 0;   // beats remaining in current burst
    reg [1:0]  read_bank      = 0;
    reg [11:0] read_row       = 0;
    reg [7:0]  read_col       = 0;

    // -------------------------------------------------------------------------
    //  DQ tristate control — driven from read burst output
    // -------------------------------------------------------------------------
    reg [15:0] dq_out    = 0;
    reg        dq_out_en = 0;
    assign dq = dq_out_en ? dq_out : 16'hzzzz;

    // -------------------------------------------------------------------------
    //  Read pipeline: CL countdown then burst output
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (read_delay > 1) begin
            // Still counting down CAS latency
            read_delay <= read_delay - 1;
            dq_out_en  <= 0;
        end else if (read_delay == 1) begin
            // CL expired — start outputting burst data
            read_delay     <= 0;
            dq_out         <= mem[read_bank][read_row * 256 + read_col];
            dq_out_en      <= 1;
            read_col       <= read_col + 1;
            read_burst_left <= read_burst_left - 1;
        end else if (read_burst_left > 0) begin
            // Continuing burst output
            dq_out         <= mem[read_bank][read_row * 256 + read_col];
            dq_out_en      <= 1;
            read_col       <= read_col + 1;
            read_burst_left <= read_burst_left - 1;
        end else begin
            dq_out_en <= 0;
        end
    end

    // -------------------------------------------------------------------------
    //  Write burst continuation (captures DQ on subsequent beats)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (write_beats_left > 0) begin
            if (!dqm[0]) mem[write_bank][write_row * 256 + write_col][ 7:0] <= dq[ 7:0];
            if (!dqm[1]) mem[write_bank][write_row * 256 + write_col][15:8] <= dq[15:8];
            $display("%0t SDRAM: WRITE-BURST bank=%0d  row=%0d  col=%0d  data=%04h",
                     $time, write_bank, write_row, write_col, dq);
            write_col        <= write_col + 1;
            write_beats_left <= write_beats_left - 1;
        end
    end

    // -------------------------------------------------------------------------
    //  Command decode — on every rising clk when CKE is high
    // -------------------------------------------------------------------------
    wire [3:0] cmd = {cs_n, ras_n, cas_n, we_n};

    always @(posedge clk) begin
        if (cke) begin
            casez (cmd)
                4'b1???: begin /* DESELECT — do nothing */ end
                4'b0111: begin /* NOP      — do nothing */ end

                4'b0011: begin // ACTIVE
                    // Timing assertions
                    if (bank_active[ba]) begin
                        $display("FATAL: ACTIVE to already-active bank %0d at cycle %0d", ba, cycle_counter);
                        $finish;
                    end
                    if (cycle_counter - last_precharge[ba] < TRP_MIN) begin
                        $display("FATAL: tRP violation bank %0d (cycle %0d, last_pre %0d, need %0d)",
                                 ba, cycle_counter, last_precharge[ba], TRP_MIN);
                        $finish;
                    end
                    if (last_active[ba] >= 0 && cycle_counter - last_active[ba] < TRC_MIN) begin
                        $display("FATAL: tRC violation bank %0d (cycle %0d, last_act %0d, need %0d)",
                                 ba, cycle_counter, last_active[ba], TRC_MIN);
                        $finish;
                    end
                    // State update
                    bank_active[ba] <= 1;
                    bank_row[ba]    <= addr[11:0];
                    last_active[ba]  = cycle_counter;
                    $display("%0t SDRAM: ACTIVE     bank=%0d  row=%0d",
                             $time, ba, addr);
                end

                4'b0101: begin // READ
                    if (!bank_active[ba]) begin
                        $display("FATAL: READ to inactive bank %0d at cycle %0d", ba, cycle_counter);
                        $finish;
                    end
                    if (cycle_counter - last_active[ba] < TRCD_MIN) begin
                        $display("FATAL: tRCD violation on READ bank %0d (cycle %0d, last_act %0d)",
                                 ba, cycle_counter, last_active[ba]);
                        $finish;
                    end
                    // Load read pipeline: CL=2, BL from mode register
                    read_delay      <= 2;     // CAS latency
                    read_burst_left <= burst_len;
                    read_bank       <= ba;
                    read_row        <= bank_row[ba];
                    read_col        <= addr[7:0];
                    $display("%0t SDRAM: READ       bank=%0d  col=%0d  A10=%0b",
                             $time, ba, addr[9:0], addr[10]);
                end

                4'b0100: begin // WRITE
                    if (!bank_active[ba]) begin
                        $display("FATAL: WRITE to inactive bank %0d at cycle %0d", ba, cycle_counter);
                        $finish;
                    end
                    if (cycle_counter - last_active[ba] < TRCD_MIN) begin
                        $display("FATAL: tRCD violation on WRITE bank %0d (cycle %0d, last_act %0d)",
                                 ba, cycle_counter, last_active[ba]);
                        $finish;
                    end
                    // First beat: write with DQM masking
                    if (!dqm[0]) mem[ba][bank_row[ba] * 256 + addr[7:0]][ 7:0] <= dq[ 7:0];
                    if (!dqm[1]) mem[ba][bank_row[ba] * 256 + addr[7:0]][15:8] <= dq[15:8];
                    // Set up burst for remaining beats
                    write_beats_left <= burst_len - 1;
                    write_bank       <= ba;
                    write_row        <= bank_row[ba];
                    write_col        <= addr[7:0] + 1;
                    last_write[ba]    = cycle_counter;
                    $display("%0t SDRAM: WRITE      bank=%0d  col=%0d  A10=%0b  data=%04h",
                             $time, ba, addr[9:0], addr[10], dq);
                end

                4'b0010: begin : precharge_block // PRECHARGE
                    integer pb;
                    if (addr[10]) begin
                        // PRECHARGE ALL
                        for (pb = 0; pb < 4; pb = pb + 1) begin
                            if (bank_active[pb]) begin
                                if (cycle_counter - last_active[pb] < TRAS_MIN) begin
                                    $display("FATAL: tRAS violation bank %0d on PRE-ALL (cycle %0d, last_act %0d)",
                                             pb, cycle_counter, last_active[pb]);
                                    $finish;
                                end
                                if (last_write[pb] >= 0 && cycle_counter - last_write[pb] < TDPL_MIN) begin
                                    $display("FATAL: tDPL violation bank %0d on PRE-ALL (cycle %0d, last_wr %0d)",
                                             pb, cycle_counter, last_write[pb]);
                                    $finish;
                                end
                            end
                        end
                        bank_active <= 4'b0000;
                        for (pb = 0; pb < 4; pb = pb + 1)
                            last_precharge[pb] = cycle_counter;
                    end else begin
                        if (bank_active[ba] && cycle_counter - last_active[ba] < TRAS_MIN) begin
                            $display("FATAL: tRAS violation bank %0d (cycle %0d, last_act %0d, need %0d)",
                                     ba, cycle_counter, last_active[ba], TRAS_MIN);
                            $finish;
                        end
                        if (last_write[ba] >= 0 && cycle_counter - last_write[ba] < TDPL_MIN) begin
                            $display("FATAL: tDPL violation bank %0d (cycle %0d, last_wr %0d)",
                                     ba, cycle_counter, last_write[ba]);
                            $finish;
                        end
                        bank_active[ba]    <= 0;
                        last_precharge[ba]  = cycle_counter;
                    end
                    $display("%0t SDRAM: PRECHARGE  bank=%0d  all=%0b",
                             $time, ba, addr[10]);
                end

                4'b0001: begin // AUTO-REFRESH
                    if (bank_active != 0) begin
                        $display("FATAL: AUTO-REFRESH with active banks (%04b) at cycle %0d",
                                 bank_active, cycle_counter);
                        $finish;
                    end
                    last_refresh = cycle_counter;
                    $display("%0t SDRAM: AUTO-REFRESH", $time);
                end

                4'b0000: begin // LOAD MODE REGISTER
                    if (bank_active != 0) begin
                        $display("FATAL: LOAD-MODE with active banks (%04b) at cycle %0d",
                                 bank_active, cycle_counter);
                        $finish;
                    end
                    // Parse burst length from A[2:0]
                    case (addr[2:0])
                        3'b000: burst_len <= 1;
                        3'b001: burst_len <= 2;
                        3'b010: burst_len <= 4;
                        3'b011: burst_len <= 8; // full page not really supported
                        default: burst_len <= 4;
                    endcase
                    $display("%0t SDRAM: LOAD-MODE  ba=%0d  addr=%013b  BL=%0d  CL=%0d",
                             $time, ba, addr,
                             (addr[2:0] == 3'b000) ? 1 :
                             (addr[2:0] == 3'b001) ? 2 :
                             (addr[2:0] == 3'b010) ? 4 : 8,
                             addr[6:4]);
                end

                4'b0110: begin // BURST TERMINATE
                    read_delay       <= 0;
                    read_burst_left  <= 0;
                    write_beats_left <= 0;
                    $display("%0t SDRAM: BURST-TERM", $time);
                end

                default: begin
                    $display("%0t SDRAM: UNKNOWN CMD %04b", $time, cmd);
                end
            endcase
        end
    end

endmodule
