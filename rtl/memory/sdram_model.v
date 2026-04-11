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
                    bank_active[ba] <= 1;
                    bank_row[ba]    <= addr[11:0];
                    $display("%0t SDRAM: ACTIVE     bank=%0d  row=%0d",
                             $time, ba, addr);
                end

                4'b0101: begin // READ
                    $display("%0t SDRAM: READ       bank=%0d  col=%0d  A10=%0b",
                             $time, ba, addr[9:0], addr[10]);
                end

                4'b0100: begin // WRITE
                    $display("%0t SDRAM: WRITE      bank=%0d  col=%0d  A10=%0b",
                             $time, ba, addr[9:0], addr[10]);
                end

                4'b0010: begin // PRECHARGE
                    if (addr[10])
                        bank_active <= 4'b0000;
                    else
                        bank_active[ba] <= 0;
                    $display("%0t SDRAM: PRECHARGE  bank=%0d  all=%0b",
                             $time, ba, addr[10]);
                end

                4'b0001: begin // AUTO-REFRESH
                    $display("%0t SDRAM: AUTO-REFRESH", $time);
                end

                4'b0000: begin // LOAD MODE REGISTER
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
