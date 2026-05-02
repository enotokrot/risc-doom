// =============================================================================
//  vga_p2_scan_top.v — Targeted P2 (SDRAM-range) pin scan
//
//  Drives HSYNC on every P2 connector pin (which doubles as SDRAM data/addr).
//  Side effect: SDRAM chip sees noise on its lines (harmless, just ignored).
// =============================================================================

module vga_p2_scan_top (
    input  wire        clk_50,
    input  wire        rst_btn_n,

    output wire        p28, p30, p31, p32, p33, p34, p38, p39,
    output wire        p44, p46, p49, p50, p51, p52, p53, p54,
    output wire        p55, p58, p59, p60,
    output wire        p64, p65, p66, p67, p68, p69, p70, p71,
    output wire        p72, p73, p74, p75, p76, p77, p80, p83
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

    reg hs_q;
    always @(posedge clk_pixel) hs_q <= hs;

    assign p28 = hs_q; assign p30 = hs_q; assign p31 = hs_q; assign p32 = hs_q;
    assign p33 = hs_q; assign p34 = hs_q; assign p38 = hs_q; assign p39 = hs_q;
    assign p44 = hs_q; assign p46 = hs_q; assign p49 = hs_q; assign p50 = hs_q;
    assign p51 = hs_q; assign p52 = hs_q; assign p53 = hs_q; assign p54 = hs_q;
    assign p55 = hs_q; assign p58 = hs_q; assign p59 = hs_q; assign p60 = hs_q;
    assign p64 = hs_q; assign p65 = hs_q; assign p66 = hs_q; assign p67 = hs_q;
    assign p68 = hs_q; assign p69 = hs_q; assign p70 = hs_q; assign p71 = hs_q;
    assign p72 = hs_q; assign p73 = hs_q; assign p74 = hs_q; assign p75 = hs_q;
    assign p76 = hs_q; assign p77 = hs_q; assign p80 = hs_q; assign p83 = hs_q;

endmodule
