// =============================================================================
//  tb_divider.v — Testbench for rv32im_divider (32-cycle iterative divider)
//
//  Run with:
//    cd sim && iverilog -g2012 -Wall -DSIMULATION -I ../rtl/core -o tb_divider \
//      ../rtl/core/rv32im_divider.v tb_divider.v && vvp tb_divider
// =============================================================================
`timescale 1ns/1ps

module tb_divider;

    // -------------------------------------------------------------------------
    //  Clock and reset
    // -------------------------------------------------------------------------
    reg clk, rst_n;
    initial clk = 0;
    always #5 clk = ~clk;  // 100 MHz

    // -------------------------------------------------------------------------
    //  DUT signals
    // -------------------------------------------------------------------------
    reg         start;
    reg  [31:0] dividend;
    reg  [31:0] divisor;
    reg         is_signed;
    reg         is_rem;
    wire [31:0] result;
    wire        done;
    wire        busy;

    rv32im_divider dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .start     (start),
        .dividend  (dividend),
        .divisor   (divisor),
        .is_signed (is_signed),
        .is_rem    (is_rem),
        .result    (result),
        .done      (done),
        .busy      (busy)
    );

    // -------------------------------------------------------------------------
    //  Test infrastructure
    // -------------------------------------------------------------------------
    integer pass_count, fail_count;

    task reset;
        begin
            rst_n = 0;
            start = 0;
            dividend = 0;
            divisor = 0;
            is_signed = 0;
            is_rem = 0;
            @(posedge clk);
            @(posedge clk);
            rst_n = 1;
            @(posedge clk);
        end
    endtask

    task do_div;
        input [31:0] a;
        input [31:0] b;
        input        sgn;
        input        rem;
        begin
            @(posedge clk);
            dividend  <= a;
            divisor   <= b;
            is_signed <= sgn;
            is_rem    <= rem;
            start     <= 1'b1;
            @(posedge clk);
            start     <= 1'b0;
            // Wait for done
            while (!done) @(posedge clk);
        end
    endtask

    task check;
        input [127:0] test_name;
        input [31:0]  expected;
        begin
            if (result === expected) begin
                pass_count = pass_count + 1;
            end else begin
                $display("FAIL [%0s] dividend=%08h divisor=%08h sgn=%0b rem=%0b  got=%08h  expected=%08h",
                         test_name, dividend, divisor, is_signed, is_rem, result, expected);
                fail_count = fail_count + 1;
            end
        end
    endtask

    // -------------------------------------------------------------------------
    //  Test vectors
    // -------------------------------------------------------------------------
    initial begin
        $dumpfile("tb_divider.vcd");
        $dumpvars(0, tb_divider);
        pass_count = 0;
        fail_count = 0;

        reset;

        // 1. Basic: 100 / 7 = 14 remainder 2
        do_div(32'd100, 32'd7, 0, 0);  check("100/7 quo", 32'd14);
        do_div(32'd100, 32'd7, 0, 1);  check("100/7 rem", 32'd2);

        // 2. Unsigned: 0xFFFFFFFF / 2 = 0x7FFFFFFF remainder 1
        do_div(32'hFFFF_FFFF, 32'd2, 0, 0);  check("FFFFFFFFu/2 quo", 32'h7FFF_FFFF);
        do_div(32'hFFFF_FFFF, 32'd2, 0, 1);  check("FFFFFFFFu/2 rem", 32'd1);

        // 3. Signed: -100 / 7 = -14 remainder -2
        do_div(32'hFFFF_FF9C, 32'd7, 1, 0);  check("-100/7 quo", 32'hFFFF_FFF2);  // -14
        do_div(32'hFFFF_FF9C, 32'd7, 1, 1);  check("-100/7 rem", 32'hFFFF_FFFE);  // -2

        // 4. Signed: 100 / -7 = -14 remainder 2
        do_div(32'd100, 32'hFFFF_FFF9, 1, 0);  check("100/-7 quo", 32'hFFFF_FFF2);  // -14
        do_div(32'd100, 32'hFFFF_FFF9, 1, 1);  check("100/-7 rem", 32'd2);

        // 5. Signed: -100 / -7 = 14 remainder -2
        do_div(32'hFFFF_FF9C, 32'hFFFF_FFF9, 1, 0);  check("-100/-7 quo", 32'd14);
        do_div(32'hFFFF_FF9C, 32'hFFFF_FFF9, 1, 1);  check("-100/-7 rem", 32'hFFFF_FFFE);  // -2

        // 6. Divide by zero (signed): quo = -1, rem = dividend
        do_div(32'd42, 32'd0, 1, 0);  check("42s/0 quo", 32'hFFFF_FFFF);
        do_div(32'd42, 32'd0, 1, 1);  check("42s/0 rem", 32'd42);

        // 7. Divide by zero (unsigned): quo = 0xFFFFFFFF, rem = dividend
        do_div(32'd42, 32'd0, 0, 0);  check("42u/0 quo", 32'hFFFF_FFFF);
        do_div(32'd42, 32'd0, 0, 1);  check("42u/0 rem", 32'd42);

        // 8. Signed overflow: INT_MIN / -1 → quo = INT_MIN, rem = 0
        do_div(32'h8000_0000, 32'hFFFF_FFFF, 1, 0);  check("INTMIN/-1 quo", 32'h8000_0000);
        do_div(32'h8000_0000, 32'hFFFF_FFFF, 1, 1);  check("INTMIN/-1 rem", 32'd0);

        // 9. Small: 1 / 1 = 1 remainder 0
        do_div(32'd1, 32'd1, 0, 0);  check("1/1 quo", 32'd1);
        do_div(32'd1, 32'd1, 0, 1);  check("1/1 rem", 32'd0);

        // 10. Identity: 7 / 1 = 7 remainder 0
        do_div(32'd7, 32'd1, 0, 0);  check("7/1 quo", 32'd7);
        do_div(32'd7, 32'd1, 0, 1);  check("7/1 rem", 32'd0);

        // ------------------------------------------------------------------
        //  Summary
        // ------------------------------------------------------------------
        $display("");
        $display("===================================");
        $display("  Divider test: %0d passed, %0d failed", pass_count, fail_count);
        $display("===================================");
        if (fail_count == 0) $display("  ALL PASS");
        $display("");
        $finish;
    end

    // Timeout watchdog
    initial begin
        #100000;
        $display("TIMEOUT");
        $finish;
    end

endmodule
