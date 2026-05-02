// Minimal LED test — no CPU, just a counter on the LEDs
module led_test_top (
    input  wire       clk_50,
    input  wire       rst_btn_n,
    output wire [3:0] led
);
    reg [25:0] cnt;
    always @(posedge clk_50 or negedge rst_btn_n)
        if (!rst_btn_n) cnt <= 0;
        else cnt <= cnt + 1;

    // LEDs are active-low: invert counter bits
    assign led = ~cnt[25:22];
endmodule
