// =============================================================================
//  uart_rx.v — UART receiver, 8-N-1
//
//  Parameterised for any clock frequency.  Default: 50 MHz / 115200 baud.
//
//  Interface:
//    rx        — serial input (idle high)
//    dout[7:0] — received byte
//    valid     — high when a byte is ready; cleared by 'clear' pulse
//    clear     — pulse high for 1 cycle to consume the byte
//
//  Usage:
//    Poll valid; when high, read dout and pulse clear to acknowledge.
//
//  From the CPU, map to ADDR_UART_RX (e.g. 0x4000_0004):
//    LW  x2, 0(uart_rx_base)  ; read: bits[7:0] = data, bit[8] = valid
//    (reading clears valid automatically via clear strobe from bus logic)
// =============================================================================

`timescale 1ns / 1ps

module uart_rx #(
    parameter CLK_HZ = 50_000_000,
    parameter BAUD   = 115_200
)(
    input  wire       clk,
    input  wire       rst_n,
    input  wire       rx,          // serial input (idle = 1)
    output reg  [7:0] dout,        // received byte
    output reg        valid,       // 1 when byte ready, cleared by 'clear'
    input  wire       clear        // pulse to consume the byte
);

    // ---- Baud-rate constants ------------------------------------------------
    localparam integer CLKS_PER_BIT = CLK_HZ / BAUD;          // 434 @ 50 MHz / 115200
    localparam integer HALF_BIT     = CLKS_PER_BIT / 2;       // 217

    // ---- Double-flop synchronizer on rx input -------------------------------
    reg rx_s1, rx_s2;
    always @(posedge clk) begin
        rx_s1 <= rx;
        rx_s2 <= rx_s1;
    end
    wire rx_in = rx_s2;

    // ---- FSM states ---------------------------------------------------------
    localparam [1:0] S_IDLE  = 2'd0,
                     S_START = 2'd1,
                     S_DATA  = 2'd2,
                     S_STOP  = 2'd3;

    reg [1:0] state;
    reg [$clog2(CLKS_PER_BIT)-1:0] baud_cnt;
    reg [2:0] bit_idx;     // 0..7
    reg [7:0] shift;       // shift register (LSB first)

    // ---- FSM ----------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            baud_cnt <= 0;
            bit_idx  <= 3'd0;
            shift    <= 8'd0;
            dout     <= 8'd0;
            valid    <= 1'b0;
        end else begin
            // Clear valid when CPU acknowledges
            if (clear)
                valid <= 1'b0;

            case (state)
                // ---- IDLE: wait for falling edge (start bit) ----------------
                S_IDLE: begin
                    baud_cnt <= 0;
                    bit_idx  <= 3'd0;
                    if (rx_in == 1'b0)
                        state <= S_START;
                end

                // ---- START: wait half-bit to reach centre, verify low -------
                S_START: begin
                    if (baud_cnt == HALF_BIT - 1) begin
                        baud_cnt <= 0;
                        if (rx_in == 1'b0)
                            state <= S_DATA;   // valid start bit
                        else
                            state <= S_IDLE;   // glitch — abort
                    end else begin
                        baud_cnt <= baud_cnt + 1;
                    end
                end

                // ---- DATA: sample 8 bits at baud centre ---------------------
                S_DATA: begin
                    if (baud_cnt == CLKS_PER_BIT - 1) begin
                        baud_cnt <= 0;
                        shift    <= {rx_in, shift[7:1]};   // LSB first
                        if (bit_idx == 3'd7)
                            state <= S_STOP;
                        else
                            bit_idx <= bit_idx + 3'd1;
                    end else begin
                        baud_cnt <= baud_cnt + 1;
                    end
                end

                // ---- STOP: wait full bit, latch byte, assert valid ----------
                S_STOP: begin
                    if (baud_cnt == CLKS_PER_BIT - 1) begin
                        baud_cnt <= 0;
                        dout     <= shift;
                        valid    <= 1'b1;
                        state    <= S_IDLE;
                    end else begin
                        baud_cnt <= baud_cnt + 1;
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
