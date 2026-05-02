// =============================================================================
//  vga_p1_scan_top.v — Targeted P1 pin scan for VGA HS discovery
//
//  Daughter board is actually on the P1 connector (left header, pins 110-144),
//  not P3 (right header, pins 84-106). This bitstream drives HSYNC on every
//  P1 candidate pin.
// =============================================================================

module vga_p1_scan_top (
    input  wire        clk_50,
    input  wire        rst_btn_n,

    // P1 pins — full range from silkscreen labels
    output wire        p110, p111, p112, p113,
    output wire        p119, p120, p121,
    output wire        p124, p125, p126, p127, p128, p129,
    output wire        p132, p133,
    output wire        p135, p136, p137, p138,
    output wire        p141, p142, p143, p144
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

    // Drive HSYNC on every P1 candidate pin
    assign p110 = hs_q; assign p111 = hs_q; assign p112 = hs_q; assign p113 = hs_q;
    assign p119 = hs_q; assign p120 = hs_q; assign p121 = hs_q;
    assign p124 = hs_q; assign p125 = hs_q; assign p126 = hs_q;
    assign p127 = hs_q; assign p128 = hs_q; assign p129 = hs_q;
    assign p132 = hs_q; assign p133 = hs_q;
    assign p135 = hs_q; assign p136 = hs_q; assign p137 = hs_q; assign p138 = hs_q;
    assign p141 = hs_q; assign p142 = hs_q; assign p143 = hs_q; assign p144 = hs_q;

endmodule
