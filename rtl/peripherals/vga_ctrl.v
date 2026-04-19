// =============================================================================
//  vga_ctrl.v — VGA timing generator + framebuffer reader
//
//  Generates 640x480 @ 60 Hz (25 MHz pixel clock).
//  Displays a 320x200 framebuffer doubled (2x2) to fill 640x400,
//  vertically centered in 480 lines (40-line black border top & bottom).
//  256-entry palette RAM maps 8-bit indices to 8-bit RGB (3:3:2).
// =============================================================================

module vga_ctrl (
    input  wire        clk_pixel,    // 25 MHz pixel clock
    input  wire        rst_n,

    // VGA outputs
    output reg  [2:0]  vga_r,
    output reg  [2:0]  vga_g,
    output reg  [1:0]  vga_b,
    output reg         vga_hsync,
    output reg         vga_vsync,

    // Framebuffer read interface (address/data — BRAM or future SDRAM)
    output wire [16:0] fb_addr,      // 0..63999 (320*200)
    input  wire [7:0]  fb_data,      // palette index at fb_addr

    // Palette RAM write port (CPU writes palette via MMIO)
    input  wire        pal_we,
    input  wire [7:0]  pal_addr,
    input  wire [7:0]  pal_wdata     // {R[2:0], G[2:0], B[1:0]}
);

    // =========================================================================
    //  VGA timing parameters — 640x480 @ 60 Hz
    // =========================================================================
    localparam H_VISIBLE    = 640;
    localparam H_FRONT      = 16;
    localparam H_SYNC       = 96;
    localparam H_BACK       = 48;
    localparam H_TOTAL      = 800;  // 640+16+96+48

    localparam V_VISIBLE    = 480;
    localparam V_FRONT      = 10;
    localparam V_SYNC       = 2;
    localparam V_BACK       = 33;
    localparam V_TOTAL      = 525;  // 480+10+2+33

    // Display area: 320x200 doubled to 640x400, centered vertically
    // Top border = (480 - 400) / 2 = 40 lines
    localparam V_BORDER_TOP = 40;
    localparam FB_WIDTH     = 320;
    localparam FB_HEIGHT    = 200;

    // =========================================================================
    //  Counters
    // =========================================================================
    reg [9:0] h_counter;  // 0..799
    reg [9:0] v_counter;  // 0..524

    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            h_counter <= 10'd0;
            v_counter <= 10'd0;
        end else begin
            if (h_counter == H_TOTAL - 1) begin
                h_counter <= 10'd0;
                if (v_counter == V_TOTAL - 1)
                    v_counter <= 10'd0;
                else
                    v_counter <= v_counter + 10'd1;
            end else begin
                h_counter <= h_counter + 10'd1;
            end
        end
    end

    // =========================================================================
    //  Sync signals (active low)
    // =========================================================================
    // hsync active during h = 656..751  (640+16 .. 640+16+96-1)
    // vsync active during v = 490..491  (480+10 .. 480+10+2-1)
    wire hsync_active = (h_counter >= H_VISIBLE + H_FRONT) &&
                        (h_counter <  H_VISIBLE + H_FRONT + H_SYNC);
    wire vsync_active = (v_counter >= V_VISIBLE + V_FRONT) &&
                        (v_counter <  V_VISIBLE + V_FRONT + V_SYNC);

    // =========================================================================
    //  Visible area detection
    // =========================================================================
    wire h_visible = (h_counter < H_VISIBLE);
    wire v_visible = (v_counter < V_VISIBLE);
    wire display_active = h_visible && v_visible;

    // Framebuffer pixel coordinates (doubled: divide by 2)
    wire [8:0] pixel_x = h_counter[9:1];  // 0..319

    // Vertical: subtract border, then divide by 2
    wire [9:0] v_offset = v_counter - V_BORDER_TOP;
    wire [8:0] pixel_y  = v_offset[9:1];   // 0..199 (when in FB area)

    // Are we in the framebuffer display area?
    wire in_fb_area = display_active &&
                      (v_counter >= V_BORDER_TOP) &&
                      (v_counter <  V_BORDER_TOP + FB_HEIGHT * 2);

    // =========================================================================
    //  Framebuffer address — pixel_y * 320 + pixel_x
    //  320 = 256 + 64 = (y << 8) + (y << 6)
    // =========================================================================
    wire [16:0] fb_addr_calc = ({8'd0, pixel_y} << 8) +
                               ({8'd0, pixel_y} << 6) +
                               {8'd0, pixel_x};
    assign fb_addr = fb_addr_calc;

    // =========================================================================
    //  Palette RAM — 256 x 8 bit  (dual-port: CPU writes, VGA reads)
    // =========================================================================
    reg [7:0] palette [0:255];

    // CPU write port
    always @(posedge clk_pixel) begin
        if (pal_we)
            palette[pal_addr] <= pal_wdata;
    end

    // VGA read port — look up the palette index from framebuffer
    wire [7:0] pal_color = palette[fb_data];

    // =========================================================================
    //  Output registers
    // =========================================================================
    always @(posedge clk_pixel or negedge rst_n) begin
        if (!rst_n) begin
            vga_r     <= 3'd0;
            vga_g     <= 3'd0;
            vga_b     <= 2'd0;
            vga_hsync <= 1'b1;
            vga_vsync <= 1'b1;
        end else begin
            vga_hsync <= ~hsync_active;
            vga_vsync <= ~vsync_active;

            if (in_fb_area) begin
                vga_r <= pal_color[7:5];
                vga_g <= pal_color[4:2];
                vga_b <= pal_color[1:0];
            end else begin
                // Black border / blanking
                vga_r <= 3'd0;
                vga_g <= 3'd0;
                vga_b <= 2'd0;
            end
        end
    end

endmodule
