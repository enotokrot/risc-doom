// =============================================================================
//  vga_p3_scan_top.v — Targeted P3 pin scan for VGA HS/VS discovery
//
//  Daughter board "OMDAZZ VGA&SD Card" sits on the P3 header.  P3 exposes
//  these FPGA pins:  84, 85, 86, 87, 98, 99, 100, 101, 103, 104, 105, 106
//  (plus input-only 88, 89, 91 used for SD MISO / buttons).
//
//  This bitstream drives the HSYNC waveform on EVERY one of those 12 pins
//  simultaneously, and a fixed-bright "always-on" signal on no other pins.
//  If ANY of the 12 is the daughter-board's VGA-HS line, the monitor will
//  detect signal (probably as a black or noise screen — that's fine).
//
//  Side effect: the LEDs (PIN_84-87) will flicker at ~31.5 kHz (HSYNC rate)
//  which averages to roughly half-bright. That's expected and confirms the
//  pins are being driven.
// =============================================================================

module vga_p3_scan_top (
    input  wire        clk_50,
    input  wire        rst_btn_n,

    // P3 pins driven with HSYNC waveform — no LED port, the LEDs ARE the
    // candidate pins (PIN_84..87).
    output wire        p84, p85, p86, p87,
    output wire        p98, p99, p100, p101,
    output wire        p103, p104, p105, p106
);

    reg clk_pixel = 0;
    always @(posedge clk_50)
        clk_pixel <= ~clk_pixel;

    reg [1:0] rst_sync;
    always @(posedge clk_pixel or negedge rst_btn_n)
        if (!rst_btn_n) rst_sync <= 2'b00;
        else            rst_sync <= {rst_sync[0], 1'b1};
    wire rst_n = rst_sync[1];

    // 640x480 @ 60Hz timing
    reg [9:0] h_cnt, v_cnt;
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin h_cnt <= 0; v_cnt <= 0; end
        else if (h_cnt == 799) begin
            h_cnt <= 0;
            v_cnt <= (v_cnt == 524) ? 10'd0 : v_cnt + 10'd1;
        end else h_cnt <= h_cnt + 10'd1;
    end

    wire hs = ~((h_cnt >= 656) && (h_cnt < 752));   // HSYNC active-low

    reg hs_q;
    always @(posedge clk_pixel) hs_q <= hs;

    // Drive HSYNC on every P3 candidate pin
    assign p84 = hs_q; assign p85 = hs_q; assign p86 = hs_q; assign p87 = hs_q;
    assign p98 = hs_q; assign p99 = hs_q; assign p100 = hs_q; assign p101 = hs_q;
    assign p103 = hs_q; assign p104 = hs_q; assign p105 = hs_q; assign p106 = hs_q;

endmodule
