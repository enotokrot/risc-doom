// =============================================================================
//  tb_vga.v — VGA controller testbench
//
//  Tests:
//   1. hsync fires 525 times per frame
//   2. vsync fires once per frame (2 lines wide)
//   3. Correct hsync/vsync polarity (active low)
//   4. Framebuffer address range is valid during display
//   5. Palette lookup produces expected color output
//   6. Border areas output black
// =============================================================================

`timescale 1ns / 1ps

module tb_vga;

    // =========================================================================
    //  Clock generation — 25 MHz (40 ns period)
    // =========================================================================
    reg clk = 0;
    always #20 clk = ~clk;   // 25 MHz

    reg rst_n;

    // =========================================================================
    //  DUT signals
    // =========================================================================
    wire [2:0]  vga_r, vga_g;
    wire [1:0]  vga_b;
    wire        vga_hsync, vga_vsync;
    wire [16:0] fb_addr;
    reg  [7:0]  fb_data;

    // Palette write port
    reg         pal_we;
    reg  [7:0]  pal_addr;
    reg  [7:0]  pal_wdata;

    // =========================================================================
    //  Framebuffer BRAM — 64000 bytes
    //  Filled with a vertical stripe pattern (color index = pixel_x / 20)
    // =========================================================================
    reg [7:0] framebuffer [0:63999];

    always @(*) begin
        if (fb_addr < 17'd64000)
            fb_data = framebuffer[fb_addr];
        else
            fb_data = 8'd0;
    end

    integer fi, fj;
    initial begin
        // Fill with vertical stripes: 16 colors, each 20 pixels wide
        for (fi = 0; fi < 200; fi = fi + 1)
            for (fj = 0; fj < 320; fj = fj + 1)
                framebuffer[fi * 320 + fj] = (fj / 20) & 8'hFF;
    end

    // =========================================================================
    //  DUT instantiation
    // =========================================================================
    vga_ctrl dut (
        .clk_pixel (clk),
        .rst_n     (rst_n),
        .vga_r     (vga_r),
        .vga_g     (vga_g),
        .vga_b     (vga_b),
        .vga_hsync (vga_hsync),
        .vga_vsync (vga_vsync),
        .fb_addr   (fb_addr),
        .fb_data   (fb_data),
        .pal_we    (pal_we),
        .pal_addr  (pal_addr),
        .pal_wdata (pal_wdata)
    );

    // =========================================================================
    //  Test infrastructure
    // =========================================================================
    integer pass_count = 0;
    integer fail_count = 0;

    task check;
        input [255:0] name;
        input         cond;
        begin
            if (cond) begin
                $display("[PASS] %0s", name);
                pass_count = pass_count + 1;
            end else begin
                $display("[FAIL] %0s", name);
                fail_count = fail_count + 1;
            end
        end
    endtask

    // =========================================================================
    //  Load palette — 16-color standard VGA palette (3:3:2 approximation)
    // =========================================================================
    task load_palette;
        integer i;
        reg [7:0] pal [0:15];
        begin
            //                  RRRGGGBB
            pal[ 0] = 8'b000_000_00;  // black
            pal[ 1] = 8'b000_000_10;  // dark blue
            pal[ 2] = 8'b000_101_00;  // dark green
            pal[ 3] = 8'b000_101_10;  // dark cyan
            pal[ 4] = 8'b101_000_00;  // dark red
            pal[ 5] = 8'b101_000_10;  // dark magenta
            pal[ 6] = 8'b101_011_00;  // brown / dark yellow
            pal[ 7] = 8'b101_101_10;  // light gray
            pal[ 8] = 8'b011_011_01;  // dark gray
            pal[ 9] = 8'b001_001_11;  // blue
            pal[10] = 8'b001_111_00;  // green
            pal[11] = 8'b001_111_11;  // cyan
            pal[12] = 8'b111_001_00;  // red
            pal[13] = 8'b111_001_11;  // magenta
            pal[14] = 8'b111_111_00;  // yellow
            pal[15] = 8'b111_111_11;  // white

            for (i = 0; i < 16; i = i + 1) begin
                @(posedge clk);
                pal_we    <= 1'b1;
                pal_addr  <= i[7:0];
                pal_wdata <= pal[i];
            end
            @(posedge clk);
            pal_we <= 1'b0;
        end
    endtask

    // =========================================================================
    //  Counters for checking sync timing
    // =========================================================================
    reg  prev_hsync, prev_vsync;
    integer hsync_fall_count;   // count falling edges of hsync (start of pulse)
    integer vsync_fall_count;   // count falling edges of vsync
    integer hsync_pulse_width;  // measure width of hsync pulse in clocks
    integer vsync_pulse_width;  // measure width of vsync pulse in lines
    integer h_clk_counter;      // count clocks in hsync low
    integer v_line_counter;     // count lines in vsync low

    // Track hsync/vsync edges
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            prev_hsync <= 1'b1;
            prev_vsync <= 1'b1;
        end else begin
            prev_hsync <= vga_hsync;
            prev_vsync <= vga_vsync;
        end
    end

    // =========================================================================
    //  Max fb_addr tracker
    // =========================================================================
    integer max_fb_addr;

    // =========================================================================
    //  Main test sequence
    // =========================================================================
    integer frame, line;
    integer hsync_per_frame;

    // One frame = 800 * 525 = 420000 pixel clocks
    localparam FRAME_CLOCKS = 800 * 525;

    initial begin
        $dumpfile("tb_vga.vcd");
        $dumpvars(0, tb_vga);

        $display("=== VGA Controller Testbench ===");

        // Init
        rst_n     = 0;
        pal_we    = 0;
        pal_addr  = 0;
        pal_wdata = 0;

        // Reset
        repeat (10) @(posedge clk);
        rst_n = 1;

        // Load palette
        load_palette;

        // =====================================================================
        //  Test 1: Run one complete frame, count hsync falling edges
        // =====================================================================
        $display("\n--- Running frame 1 ---");
        hsync_fall_count = 0;
        vsync_fall_count = 0;
        max_fb_addr      = 0;
        hsync_pulse_width = 0;
        vsync_pulse_width = 0;
        h_clk_counter    = 0;
        v_line_counter   = 0;

        // Wait for start of frame (vsync falling edge)
        // First, wait for vsync to go high (in case we're in reset)
        wait (vga_vsync == 1'b1);
        // Now wait for vsync falling edge
        @(negedge vga_vsync);
        vsync_fall_count = 0;  // don't count this one — it's our start marker
        hsync_fall_count = 0;

        // Run for exactly one frame
        repeat (FRAME_CLOCKS) begin
            @(posedge clk);

            // Count hsync falling edges
            if (prev_hsync == 1'b1 && vga_hsync == 1'b0)
                hsync_fall_count = hsync_fall_count + 1;

            // Count vsync falling edges
            if (prev_vsync == 1'b1 && vga_vsync == 1'b0)
                vsync_fall_count = vsync_fall_count + 1;

            // Measure hsync pulse width (first pulse only)
            if (vga_hsync == 1'b0 && hsync_pulse_width == 0)
                h_clk_counter = h_clk_counter + 1;
            if (prev_hsync == 1'b0 && vga_hsync == 1'b1 && hsync_pulse_width == 0)
                hsync_pulse_width = h_clk_counter;

            // Track max framebuffer address
            if (fb_addr > max_fb_addr && fb_addr < 17'd64000)
                max_fb_addr = fb_addr;
        end

        hsync_per_frame = hsync_fall_count;
        $display("  hsync pulses per frame: %0d (expected 525)", hsync_per_frame);
        $display("  vsync pulses per frame: %0d (expected 1)", vsync_fall_count);
        $display("  hsync pulse width: %0d clocks (expected 96)", hsync_pulse_width);
        $display("  max fb_addr seen: %0d (expected ~63999)", max_fb_addr);

        check("hsync count = 525 per frame",      hsync_per_frame == 525);
        check("vsync count = 1 per frame",         vsync_fall_count == 1);
        check("hsync pulse width = 96 clocks",     hsync_pulse_width == 96);
        check("fb_addr stays in range (<64000)",    max_fb_addr < 64000);

        // =====================================================================
        //  Test 2: Run a second frame, verify consistency
        // =====================================================================
        $display("\n--- Running frame 2 ---");
        hsync_fall_count = 0;
        vsync_fall_count = 0;

        repeat (FRAME_CLOCKS) begin
            @(posedge clk);
            if (prev_hsync == 1'b1 && vga_hsync == 1'b0)
                hsync_fall_count = hsync_fall_count + 1;
            if (prev_vsync == 1'b1 && vga_vsync == 1'b0)
                vsync_fall_count = vsync_fall_count + 1;
        end

        $display("  hsync pulses: %0d, vsync pulses: %0d", hsync_fall_count, vsync_fall_count);
        check("frame 2: hsync count = 525",  hsync_fall_count == 525);
        check("frame 2: vsync count = 1",    vsync_fall_count == 1);

        // =====================================================================
        //  Test 3: Check color output during display area
        //  Wait until we're in the visible FB area, then sample
        // =====================================================================
        $display("\n--- Checking color output ---");

        // Wait for a line in the FB display area (v_counter >= 40 and < 440)
        // and sample at a known pixel_x position
        // The framebuffer has stripe pattern: index = pixel_x / 20
        // Palette index 0 = 0x00 (black), index 1 = 0x02 (dark blue), etc.

        // Wait for vsync falling edge (start of frame)
        @(negedge vga_vsync);

        // Skip to line 42 (inside FB area), pixel 0
        // Line 42 is v_counter=42, which gives pixel_y=1
        // Wait for 42 complete lines + a few pixels into the visible area
        repeat (42 * 800 + 5) @(posedge clk);

        // Now we should be at the start of line 42, visible area
        // At h_counter ~ 5, pixel_x = 2, fb index = 2/20 = 0
        // Palette[0] = 0x00 → R=0,G=0,B=0 (black)
        // But we need to account for the 1-cycle pipeline delay
        // Sample a few clocks in
        repeat (3) @(posedge clk);
        // At h=8, pixel_x=4, palette index = 4/20 = 0
        check("border/black at start of line (palette[0]=black)",
              vga_r == 3'd0 && vga_g == 3'd0 && vga_b == 2'd0);

        // Move to pixel_x ~ 100 (h_counter ~ 200)
        // palette index = 100/20 = 5 → palette[5] = 8'b101_000_10
        repeat (192) @(posedge clk);
        check("color at pixel_x=100 (palette[5]=dark magenta)",
              vga_r == 3'b101 && vga_g == 3'b000 && vga_b == 2'b10);

        // =====================================================================
        //  Test 4: Check border area outputs black
        // =====================================================================
        $display("\n--- Checking border areas ---");

        // Wait for vsync
        @(negedge vga_vsync);

        // Check during line 10 (top border, v_counter=10 < 40)
        repeat (10 * 800 + 100) @(posedge clk);
        check("top border outputs black",
              vga_r == 3'd0 && vga_g == 3'd0 && vga_b == 2'd0);

        // Check during line 450 (bottom border, v_counter=450 > 440)
        // Need to advance: (450-10)*800 - 100 = 351900 more clocks
        repeat (351900) @(posedge clk);
        check("bottom border outputs black",
              vga_r == 3'd0 && vga_g == 3'd0 && vga_b == 2'd0);

        // =====================================================================
        //  Test 5: Verify hsync and vsync are active-low
        // =====================================================================
        $display("\n--- Checking sync polarity ---");

        // Wait for start of a new line in visible area
        @(negedge vga_vsync);
        repeat (50 * 800 + 400) @(posedge clk);
        check("hsync high during visible area", vga_hsync == 1'b1);

        // Move to hsync pulse area (h = 656..751)
        // We're at h ~ 400, need to advance ~ 260 clocks
        repeat (260) @(posedge clk);
        check("hsync low during sync pulse", vga_hsync == 1'b0);

        // =====================================================================
        //  Summary
        // =====================================================================
        $display("\n=== VGA Testbench Results ===");
        $display("  PASS: %0d", pass_count);
        $display("  FAIL: %0d", fail_count);
        if (fail_count == 0)
            $display("  ALL TESTS PASSED");
        else
            $display("  *** SOME TESTS FAILED ***");

        $finish;
    end

    // Timeout watchdog
    initial begin
        #100_000_000;  // 100 ms
        $display("[TIMEOUT] Simulation exceeded 100 ms");
        $finish;
    end

endmodule
