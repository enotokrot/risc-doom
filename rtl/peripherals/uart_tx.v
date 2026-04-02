// =============================================================================
//  uart_tx.v — UART transmitter, 8-N-1
//
//  Parameterised for any clock frequency.  Default: 50 MHz / 115200 baud.
//
//  Interface:
//    din[7:0]  — byte to transmit
//    valid     — pulse high for 1 cycle to load din and start transmission
//    ready     — high when the transmitter is idle (safe to write)
//    tx        — serial output (idle high)
//
//  Usage:
//    Write a byte: assert valid=1 with the byte on din while ready=1.
//    The transmitter immediately starts.  ready goes low during transmission
//    (~87 µs at 115200 baud).  Poll ready or connect to an interrupt.
//
//  From the CPU, map to ADDR_UART (0x4000_0000):
//    SW  x1, 0(uart_base)          ; write byte
//    LW  x2, 0(uart_base)          ; read: bit[0] = ready (TX not busy)
// =============================================================================

module uart_tx #(
    parameter CLK_HZ  = 50_000_000,
    parameter BAUD    = 115_200
)(
    input  wire       clk,
    input  wire       rst_n,

    input  wire [7:0] din,
    input  wire       valid,    // 1-cycle strobe: load din and start TX
    output wire       ready,    // 1 = idle, safe to write

    output reg        tx        // serial line (idle = 1)
);

    // ---- Baud-rate generator --------------------------------------------
    localparam integer CLKS_PER_BIT = CLK_HZ / BAUD;   // 434 @ 50 MHz / 115200

    reg [$clog2(CLKS_PER_BIT)-1:0] baud_cnt;
    wire baud_tick = (baud_cnt == CLKS_PER_BIT - 1);

    always @(posedge clk or negedge rst_n)
        if (!rst_n)           baud_cnt <= 0;
        else if (baud_tick)   baud_cnt <= 0;
        else if (!ready)      baud_cnt <= baud_cnt + 1;
        // Counter only runs while actively transmitting.

    // ---- Shift register + bit counter -----------------------------------
    // Frame: START(0) D0 D1 D2 D3 D4 D5 D6 D7 STOP(1)  — 10 bits total
    reg [9:0] shift;    // {STOP, D7..D0, START}
    reg [3:0] bit_cnt;  // counts 0..9 then idles

    assign ready = (bit_cnt == 4'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx      <= 1'b1;
            shift   <= 10'h3FF;
            bit_cnt <= 4'd0;
        end else if (ready && valid) begin
            // Load: START=0, 8 data bits LSB-first, STOP=1
            shift   <= {1'b1, din, 1'b0};
            bit_cnt <= 4'd10;
            tx      <= 1'b0;   // drive START immediately
        end else if (!ready && baud_tick) begin
            shift   <= {1'b1, shift[9:1]};   // shift right, fill with 1
            tx      <= shift[1];              // next bit (shift[0] already sent)
            bit_cnt <= bit_cnt - 4'd1;
        end
    end

endmodule
