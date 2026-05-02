// =============================================================================
//  vga_test_top.v — Minimal VGA aliveness test
//
//  No CPU, no SDRAM, no PLL.  Just a free-running counter that drives a
//  640x480 @ 60Hz color-bar pattern. Pixel clock = clk_50 / 2 = 25 MHz
//  (close enough to 25.175 MHz spec — most monitors lock fine).
//
//  Test pattern: 8 vertical color bars across the screen.
//    bar 0: white       bar 4: magenta
//    bar 1: yellow      bar 5: red
//    bar 2: cyan        bar 6: blue
//    bar 3: green       bar 7: black
//
//  LEDs:
//    led[3]: pixel-clock heartbeat (~0.75 Hz blink)
//    led[2]: vsync alive (~60 Hz, looks dim)
//    led[1:0]: always on (sanity)
// =============================================================================

module vga_test_top (
    input  wire        clk_50,
    input  wire        rst_btn_n,

    output wire [3:0]  led,

    // VGA — 3+3+2 R2R DAC + 2 sync
    output wire [2:0]  vga_r,
    output wire [2:0]  vga_g,
    output wire [1:0]  vga_b,
    output wire        vga_hsync,
    output wire        vga_vsync
);

    // -------------------------------------------------------------------------
    //  25 MHz pixel clock by /2 of the 50 MHz oscillator
    // -------------------------------------------------------------------------
    reg clk_pixel = 0;
    always @(posedge clk_50)
        clk_pixel <= ~clk_pixel;

    // Reset sync
    reg [1:0] rst_sync;
    always @(posedge clk_pixel or negedge rst_btn_n)
        if (!rst_btn_n) rst_sync <= 2'b00;
        else            rst_sync <= {rst_sync[0], 1'b1};
    wire rst_n = rst_sync[1];

    // -------------------------------------------------------------------------
    //  VGA timing — 640x480 @ 60Hz
    // -------------------------------------------------------------------------
    localparam H_VISIBLE = 640, H_FRONT = 16, H_SYNC = 96, H_BACK = 48;
    localparam H_TOTAL   = 800;
    localparam V_VISIBLE = 480, V_FRONT = 10, V_SYNC = 2,  V_BACK = 33;
    localparam V_TOTAL   = 525;

    reg [9:0] h_cnt, v_cnt;

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            h_cnt <= 10'd0;
            v_cnt <= 10'd0;
        end else begin
            if (h_cnt == H_TOTAL - 1) begin
                h_cnt <= 10'd0;
                v_cnt <= (v_cnt == V_TOTAL - 1) ? 10'd0 : v_cnt + 10'd1;
            end else begin
                h_cnt <= h_cnt + 10'd1;
            end
        end
    end

    // Sync (active low)
    wire hsync_active = (h_cnt >= H_VISIBLE + H_FRONT) &&
                        (h_cnt <  H_VISIBLE + H_FRONT + H_SYNC);
    wire vsync_active = (v_cnt >= V_VISIBLE + V_FRONT) &&
                        (v_cnt <  V_VISIBLE + V_FRONT + V_SYNC);

    wire visible = (h_cnt < H_VISIBLE) && (v_cnt < V_VISIBLE);

    // -------------------------------------------------------------------------
    //  Test pattern — 8 vertical color bars (80 px each)
    // -------------------------------------------------------------------------
    reg [2:0] r_pat;
    reg [2:0] g_pat;
    reg [1:0] b_pat;

    always @(*) begin
        if (!visible) begin
            r_pat = 3'd0; g_pat = 3'd0; b_pat = 2'd0;
        end else if      (h_cnt < 10'd80)  begin r_pat=3'b111; g_pat=3'b111; b_pat=2'b11; end // white
        else if (h_cnt < 10'd160) begin r_pat=3'b111; g_pat=3'b111; b_pat=2'b00; end // yellow
        else if (h_cnt < 10'd240) begin r_pat=3'b000; g_pat=3'b111; b_pat=2'b11; end // cyan
        else if (h_cnt < 10'd320) begin r_pat=3'b000; g_pat=3'b111; b_pat=2'b00; end // green
        else if (h_cnt < 10'd400) begin r_pat=3'b111; g_pat=3'b000; b_pat=2'b11; end // magenta
        else if (h_cnt < 10'd480) begin r_pat=3'b111; g_pat=3'b000; b_pat=2'b00; end // red
        else if (h_cnt < 10'd560) begin r_pat=3'b000; g_pat=3'b000; b_pat=2'b11; end // blue
        else                       begin r_pat=3'b000; g_pat=3'b000; b_pat=2'b00; end // black
    end

    // -------------------------------------------------------------------------
    //  Output registers (reduce timing skew on R2R ladder)
    // -------------------------------------------------------------------------
    reg [2:0] r_q, g_q;
    reg [1:0] b_q;
    reg       hs_q, vs_q;

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            r_q <= 3'd0; g_q <= 3'd0; b_q <= 2'd0;
            hs_q <= 1'b1; vs_q <= 1'b1;
        end else begin
            r_q  <= r_pat;
            g_q  <= g_pat;
            b_q  <= b_pat;
            hs_q <= ~hsync_active;
            vs_q <= ~vsync_active;
        end
    end

    assign vga_r     = r_q;
    assign vga_g     = g_q;
    assign vga_b     = b_q;
    assign vga_hsync = hs_q;
    assign vga_vsync = vs_q;

    // -------------------------------------------------------------------------
    //  LED diagnostics (active-low LEDs — invert)
    // -------------------------------------------------------------------------
    reg [24:0] hb_cnt;
    always @(posedge clk_pixel) hb_cnt <= hb_cnt + 25'd1;

    // led[3] = ~0.75 Hz heartbeat (proves pixel clock is running)
    // led[2] = vsync directly (active-low, ON during 60Hz vsync pulse, looks dim)
    // led[1:0] = ON solid (sanity — board is alive)
    assign led = {~hb_cnt[24], ~vs_q, 1'b0, 1'b0};

endmodule
