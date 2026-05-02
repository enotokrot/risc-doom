`timescale 1ns/1ps

module tb_spi_master;

    reg        clk = 0;
    reg        rst_n = 0;
    reg  [7:0] wr_data;
    reg        wr_en;
    reg        div_wr_en;
    reg        cs_wr_en;
    wire [7:0] rd_data;
    wire       busy;
    wire [7:0] clkdiv;
    wire       cs_n_reg;
    wire       spi_sclk;
    wire       spi_mosi;
    reg        spi_miso;
    wire       spi_cs_n;

    always #10 clk = ~clk;  // 50 MHz

    spi_master uut (
        .clk       (clk),
        .rst_n     (rst_n),
        .wr_data   (wr_data),
        .wr_en     (wr_en),
        .div_wr_en (div_wr_en),
        .cs_wr_en  (cs_wr_en),
        .rd_data   (rd_data),
        .busy      (busy),
        .clkdiv    (clkdiv),
        .cs_n_reg  (cs_n_reg),
        .spi_sclk  (spi_sclk),
        .spi_mosi  (spi_mosi),
        .spi_miso  (spi_miso),
        .spi_cs_n  (spi_cs_n)
    );

    // Track MOSI bits shifted out — sample on rising edge of SCLK
    reg [7:0] mosi_captured;
    reg [2:0] mosi_bit_cnt;

    always @(posedge spi_sclk) begin
        mosi_captured <= {mosi_captured[6:0], spi_mosi};
        mosi_bit_cnt  <= mosi_bit_cnt + 1;
    end

    integer pass_cnt = 0;
    integer fail_cnt = 0;

    task check(input [255:0] name, input condition);
    begin
        if (condition) begin
            $display("  PASS: %0s", name);
            pass_cnt = pass_cnt + 1;
        end else begin
            $display("  FAIL: %0s", name);
            fail_cnt = fail_cnt + 1;
        end
    end
    endtask

    task wait_idle;
    begin
        while (busy) @(posedge clk);
    end
    endtask

    task spi_write(input [7:0] data);
    begin
        @(posedge clk);
        wr_data = data;
        wr_en   = 1;
        @(posedge clk);
        wr_en   = 0;
    end
    endtask

    initial begin
        $dumpfile("tb_spi_master.vcd");
        $dumpvars(0, tb_spi_master);

        wr_data    = 8'h00;
        wr_en      = 0;
        div_wr_en  = 0;
        cs_wr_en   = 0;
        spi_miso   = 0;
        mosi_captured = 0;
        mosi_bit_cnt  = 0;

        // Reset
        #100;
        rst_n = 1;
        #40;

        $display("=== SPI Master Testbench ===");

        // ----- Test 1: Default state after reset -----
        $display("\n--- Test 1: Reset defaults ---");
        check("SCLK idles low", spi_sclk == 0);
        check("CS deasserted (high)", spi_cs_n == 1);
        check("Not busy", busy == 0);
        check("Default clkdiv = 62", clkdiv == 8'd62);

        // ----- Test 2: CS control -----
        $display("\n--- Test 2: CS control ---");
        @(posedge clk);
        wr_data = 8'h00; cs_wr_en = 1;
        @(posedge clk);
        cs_wr_en = 0;
        @(posedge clk);
        check("CS asserted (low)", spi_cs_n == 0);

        @(posedge clk);
        wr_data = 8'h01; cs_wr_en = 1;
        @(posedge clk);
        cs_wr_en = 0;
        @(posedge clk);
        check("CS deasserted (high)", spi_cs_n == 1);

        // ----- Test 3: Set fast clock divider -----
        $display("\n--- Test 3: Clock divider ---");
        @(posedge clk);
        wr_data = 8'd1; div_wr_en = 1;  // clk/(2*(1+1)) = 12.5 MHz
        @(posedge clk);
        div_wr_en = 0;
        @(posedge clk);
        check("Clkdiv set to 1", clkdiv == 8'd1);

        // ----- Test 4: Basic transfer (TX 0xA5, loopback) -----
        $display("\n--- Test 4: TX 0xA5 with loopback ---");
        // Connect MOSI to MISO for loopback
        mosi_bit_cnt = 0;
        mosi_captured = 0;

        // Assert CS
        @(posedge clk);
        wr_data = 8'h00; cs_wr_en = 1;
        @(posedge clk);
        cs_wr_en = 0;

        // Start transfer — feed MISO = pattern 0x3C = 0011_1100
        // Mode 0: data sampled on rising SCLK edge
        // 2-FF sync in SPI master delays MISO by 2 clk cycles,
        // so drive MISO well ahead of rising SCLK (on posedge spi_sclk
        // gives one full half-period before next rising edge samples it)
        spi_miso = 0;  // bit 7 ready before first rising edge
        fork
            begin
                spi_write(8'hA5);
            end
            begin
                // Drive MISO on rising SCLK edge — gives a full half-period
                // for the 2-FF synchronizer to propagate before next sample
                @(posedge spi_sclk); spi_miso = 0;  // bit 6 (sampled at next rising)
                @(posedge spi_sclk); spi_miso = 1;  // bit 5
                @(posedge spi_sclk); spi_miso = 1;  // bit 4
                @(posedge spi_sclk); spi_miso = 1;  // bit 3
                @(posedge spi_sclk); spi_miso = 1;  // bit 2
                @(posedge spi_sclk); spi_miso = 0;  // bit 1
                @(posedge spi_sclk); spi_miso = 0;  // bit 0
            end
        join

        wait_idle;
        @(posedge clk); @(posedge clk);

        check("Busy deasserted after transfer", busy == 0);
        check("MOSI shifted 0xA5", mosi_captured == 8'hA5);
        check("RX captured 0x3C", rd_data == 8'h3C);
        check("SCLK idle low after transfer", spi_sclk == 0);

        // ----- Test 5: Transfer 0xFF (all ones) -----
        $display("\n--- Test 5: TX 0xFF, MISO=0x00 ---");
        spi_miso = 0;
        mosi_bit_cnt = 0;
        mosi_captured = 0;

        spi_write(8'hFF);
        wait_idle;
        @(posedge clk); @(posedge clk);

        check("MOSI shifted 0xFF", mosi_captured == 8'hFF);
        check("RX = 0x00 (MISO tied low)", rd_data == 8'h00);

        // ----- Test 6: Transfer 0x00 (all zeros) -----
        $display("\n--- Test 6: TX 0x00, MISO=1 ---");
        spi_miso = 1;
        mosi_bit_cnt = 0;
        mosi_captured = 0;

        spi_write(8'h00);
        wait_idle;
        @(posedge clk); @(posedge clk);

        check("MOSI shifted 0x00", mosi_captured == 8'h00);
        check("RX = 0xFF (MISO tied high)", rd_data == 8'hFF);

        // ----- Test 7: Busy flag timing -----
        $display("\n--- Test 7: Busy flag ---");
        spi_miso = 0;
        spi_write(8'h55);
        @(posedge clk);
        check("Busy asserted during transfer", busy == 1);
        wait_idle;
        check("Busy deasserted after transfer", busy == 0);

        // ----- Test 8: Back-to-back transfers -----
        $display("\n--- Test 8: Back-to-back ---");
        spi_miso = 1;
        mosi_captured = 0;
        mosi_bit_cnt = 0;

        spi_write(8'hAA);
        wait_idle;
        check("First transfer done", busy == 0);

        mosi_captured = 0;
        mosi_bit_cnt = 0;
        spi_write(8'h55);
        wait_idle;
        @(posedge clk); @(posedge clk);
        check("Second MOSI = 0x55", mosi_captured == 8'h55);

        // ----- Test 9: Slow clock divider -----
        $display("\n--- Test 9: Slow divider (clkdiv=4) ---");
        @(posedge clk);
        wr_data = 8'd4; div_wr_en = 1;
        @(posedge clk);
        div_wr_en = 0;

        spi_miso = 0;
        mosi_captured = 0;
        mosi_bit_cnt = 0;

        spi_write(8'hC3);
        wait_idle;
        @(posedge clk); @(posedge clk);
        check("Slow xfer MOSI = 0xC3", mosi_captured == 8'hC3);

        // ----- Summary -----
        $display("\n========================================");
        $display("  Results: %0d passed, %0d failed", pass_cnt, fail_cnt);
        $display("========================================");
        if (fail_cnt == 0) $display("  ALL TESTS PASSED");
        else               $display("  SOME TESTS FAILED");

        #100;
        $finish;
    end

    // Timeout
    initial begin
        #500000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
