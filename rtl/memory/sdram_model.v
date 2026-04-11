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
    //  DQ tristate control
    // -------------------------------------------------------------------------
    reg        dq_out_en = 0;
    reg [15:0] dq_out    = 0;
    assign dq = dq_out_en ? dq_out : 16'hzzzz;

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
                    last_write[ba] = cycle_counter;
                    $display("%0t SDRAM: WRITE      bank=%0d  col=%0d  A10=%0b",
                             $time, ba, addr[9:0], addr[10]);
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
                    $display("%0t SDRAM: LOAD-MODE  ba=%0d  addr=%013b",
                             $time, ba, addr);
                end

                4'b0110: begin // BURST TERMINATE
                    $display("%0t SDRAM: BURST-TERM", $time);
                end

                default: begin
                    $display("%0t SDRAM: UNKNOWN CMD %04b", $time, cmd);
                end
            endcase
        end
    end

endmodule
