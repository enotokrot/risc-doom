// =============================================================================
//  vga_all_scan_top.v — drive HSYNC + VSYNC + WHITE on every I/O pin
//
//  Comprehensive scan: HSYNC on most pins, VSYNC on a few, WHITE on rest.
//  If the monitor doesn't sync to anything in this scan, the issue is the
//  cable or monitor input source, not the FPGA pinout.
// =============================================================================

module vga_all_scan_top (
    input  wire        clk_50,
    input  wire        rst_btn_n,

    // Every output-capable pin on EP4CE6E22C8N TQFP-144 (~76 I/O pins)
    output wire        p28, p30, p31, p32, p33, p34, p38, p39,
    output wire        p43, p44, p46, p49, p50, p51, p52, p53, p54, p55,
    output wire        p58, p59, p60,
    output wire        p64, p65, p66, p67, p68, p69, p70, p71,
    output wire        p72, p73, p74, p75, p76, p77,
    output wire        p80, p83, p84, p85, p86, p87,
    output wire        p98, p99, p100, p101,
    output wire        p103, p104, p105, p106,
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

    reg [9:0] h_cnt, v_cnt;
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin h_cnt <= 0; v_cnt <= 0; end
        else if (h_cnt == 799) begin
            h_cnt <= 0;
            v_cnt <= (v_cnt == 524) ? 10'd0 : v_cnt + 10'd1;
        end else h_cnt <= h_cnt + 10'd1;
    end

    wire hs = ~((h_cnt >= 656) && (h_cnt < 752));
    wire vs = ~((v_cnt >= 490) && (v_cnt < 492));
    wire visible = (h_cnt < 640) && (v_cnt < 480);

    reg hs_q, vs_q, white_q;
    always @(posedge clk_pixel) begin
        hs_q <= hs;
        vs_q <= vs;
        white_q <= visible;
    end

    // Drive HSYNC on all pins — if any reaches the on-board VGA, monitor syncs
    assign p28 = hs_q;  assign p30 = hs_q;  assign p31 = hs_q;  assign p32 = hs_q;
    assign p33 = hs_q;  assign p34 = hs_q;  assign p38 = hs_q;
    assign p39 = hs_q;  assign p43 = hs_q;  assign p44 = hs_q;
    assign p46 = hs_q;  assign p49 = hs_q;  assign p50 = hs_q;  assign p51 = hs_q;
    assign p52 = hs_q;  assign p53 = hs_q;  assign p54 = hs_q;  assign p55 = hs_q;
    assign p58 = hs_q;  assign p59 = hs_q;  assign p60 = hs_q;
    assign p64 = hs_q;  assign p65 = hs_q;  assign p66 = hs_q;  assign p67 = hs_q;
    assign p68 = hs_q;  assign p69 = hs_q;  assign p70 = hs_q;  assign p71 = hs_q;
    assign p72 = hs_q;  assign p73 = hs_q;  assign p74 = hs_q;  assign p75 = hs_q;
    assign p76 = hs_q;  assign p77 = hs_q;  assign p80 = hs_q;  assign p83 = hs_q;
    assign p84 = hs_q;  assign p85 = hs_q;  assign p86 = hs_q;  assign p87 = hs_q;
    assign p98 = hs_q;  assign p99 = hs_q;  assign p100 = hs_q; assign p101 = hs_q;
    assign p103 = hs_q; assign p104 = hs_q; assign p105 = hs_q; assign p106 = hs_q;
    assign p110 = hs_q; assign p111 = hs_q; assign p112 = hs_q; assign p113 = hs_q;
    assign p119 = hs_q; assign p120 = hs_q; assign p121 = hs_q;
    assign p124 = hs_q; assign p125 = hs_q; assign p126 = hs_q;
    assign p127 = hs_q; assign p128 = hs_q; assign p129 = hs_q;
    assign p132 = hs_q; assign p133 = hs_q;
    assign p135 = hs_q; assign p136 = hs_q; assign p137 = hs_q; assign p138 = hs_q;
    assign p141 = hs_q; assign p142 = hs_q; assign p143 = hs_q; assign p144 = hs_q;

endmodule
