// =============================================================================
//  vga_scan_top.v — VGA pin discovery test
//
//  Drives HSYNC/VSYNC and a fixed bright color on EVERY plausible
//  extension-connector pin. If ANY of those pins is the real VGA-HS line
//  on the daughter board, the monitor will lock to sync and we'll see
//  *something* (garbage colors are fine — we just need "signal present").
//
//  Once the monitor wakes up, we know the correct HSYNC/VSYNC pins are
//  somewhere in the broadcast set, and we can narrow down with a follow-up.
//
//  Pin coverage: PIN_88..PIN_144 minus the SDRAM/UART/LED/clock pins
//  already assigned in risc_doom.qsf.
// =============================================================================

module vga_scan_top (
    input  wire        clk_50,
    input  wire        rst_btn_n,

    output wire [3:0]  led,

    // Many candidate pins, all driven with HSYNC or VSYNC or solid white
    // (PIN_88-91 omitted — input-only pins on this device package)
    output wire        p98, p99, p100, p101,
    output wire        p103, p104, p105, p106,
    output wire        p110, p111, p112, p113,
    output wire        p119, p120, p121,
    output wire        p124, p125, p126, p127, p128, p129,
    output wire        p132, p133,
    output wire        p135, p136, p137, p138,
    output wire        p141, p142, p143, p144
);

    // 25 MHz pixel clock from /2 of 50 MHz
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
        if (!rst_n) begin
            h_cnt <= 0; v_cnt <= 0;
        end else if (h_cnt == 799) begin
            h_cnt <= 0;
            v_cnt <= (v_cnt == 524) ? 10'd0 : v_cnt + 10'd1;
        end else begin
            h_cnt <= h_cnt + 10'd1;
        end
    end

    wire hs = ~((h_cnt >= 656) && (h_cnt < 752));   // active-low
    wire vs = ~((v_cnt >= 490) && (v_cnt < 492));   // active-low
    wire visible = (h_cnt < 640) && (v_cnt < 480);

    reg hs_q, vs_q, white_q;
    always @(posedge clk_pixel) begin
        hs_q <= hs;
        vs_q <= vs;
        white_q <= visible;  // always-bright pixel during visible
    end

    // GROUP A — drive HSYNC on these pins (most likely HS candidates)
    assign p101 = hs_q;
    assign p103 = hs_q;
    assign p119 = hs_q;
    assign p141 = hs_q;
    assign p99  = hs_q;

    // GROUP B — drive VSYNC on these pins (most likely VS candidates)
    assign p100 = vs_q;
    assign p104 = vs_q;
    assign p120 = vs_q;
    assign p142 = vs_q;
    assign p98  = vs_q;

    // GROUP C — drive WHITE (visible-area pixel) on remaining pins
    // If any happens to land on R/G/B, we'll see a constant-color screen
    assign p105 = white_q;
    assign p106 = white_q;
    assign p110 = white_q;
    assign p111 = white_q;
    assign p112 = white_q;
    assign p113 = white_q;
    assign p121 = white_q;
    assign p124 = white_q;
    assign p125 = white_q;
    assign p126 = white_q;
    assign p127 = white_q;
    assign p128 = white_q;
    assign p129 = white_q;
    assign p132 = white_q;
    assign p133 = white_q;
    assign p135 = white_q;
    assign p136 = white_q;
    assign p137 = white_q;
    assign p138 = white_q;
    assign p143 = white_q;
    assign p144 = white_q;

    // LEDs: heartbeat + alive
    reg [24:0] hb;
    always @(posedge clk_pixel) hb <= hb + 25'd1;
    assign led = {~hb[24], ~vs_q, 1'b0, 1'b0};

endmodule
