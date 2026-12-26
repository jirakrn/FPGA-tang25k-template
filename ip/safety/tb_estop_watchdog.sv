module tb_estop_watchdog;
    logic clk;
    logic rst_n;
    logic estop_btn_n;
    logic wdt_kick;
    logic armed;
    logic clear_faults;
    logic motor_enable_o;
    logic estop_latched;
    logic wdt_expired;

    initial clk = 1'b0;
    always #10 clk = ~clk;

    estop_watchdog #(
        .WDT_TIMEOUT_CYCLES (10)
    ) dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .estop_btn_n    (estop_btn_n),
        .wdt_kick       (wdt_kick),
        .armed          (armed),
        .clear_faults   (clear_faults),
        .motor_enable_o (motor_enable_o),
        .estop_latched  (estop_latched),
        .wdt_expired    (wdt_expired)
    );

    initial begin
        $dumpfile("build/sim/ip_safety/wave.fst");
        $dumpvars(0, tb_estop_watchdog);

        rst_n        = 1'b0;
        estop_btn_n  = 1'b1;
        wdt_kick     = 1'b0;
        armed        = 1'b1;
        clear_faults = 1'b0;

        repeat (2) @(posedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        // Must stay disabled after power-up until explicit clear
        #1;
        if (motor_enable_o !== 1'b0) $fatal(1, "FAIL: motors enabled before fault clear");

        // Clear faults and verify enable turns on
        clear_faults = 1'b1;
        @(posedge clk);
        #1;
        clear_faults = 1'b0;
        if (motor_enable_o !== 1'b1) begin
            $fatal(1, "FAIL: motors did not enable after clear (btn=%b sync=%b latch=%b wdt=%b arm=%b)",
                   estop_btn_n, dut.estop_sync_n, estop_latched, wdt_expired, armed);
        end

        // Kick watchdog once, verify still enabled
        repeat (5) @(posedge clk);
        #1;
        wdt_kick = 1'b1;
        @(posedge clk);
        #1;
        wdt_kick = 1'b0;
        repeat (5) @(posedge clk);
        #1;
        if (motor_enable_o !== 1'b1) $fatal(1, "FAIL: watchdog tripped despite kick");

        // Stop kicking -> watchdog must expire within 10 cycles
        repeat (12) @(posedge clk);
        #1;
        if (!wdt_expired || motor_enable_o !== 1'b0) $fatal(1, "FAIL: watchdog failed to trip");

        // Re-arm and test instant hardware E-stop kill
        clear_faults = 1'b1;
        @(posedge clk);
        #1;
        clear_faults = 1'b0;
        if (motor_enable_o !== 1'b1) $fatal(1, "FAIL: failed to re-enable after wdt clear");

        // Pull E-stop low: combinational output must drop immediately (same delta)
        estop_btn_n = 1'b0;
        #1;
        if (motor_enable_o !== 1'b0) $fatal(1, "FAIL: E-stop did not kill output immediately");

        // Release E-stop after latch: must stay latched off until clear_faults
        repeat (3) @(posedge clk);
        estop_btn_n = 1'b1;
        repeat (3) @(posedge clk);
        #1;
        if (!estop_latched || motor_enable_o !== 1'b0) $fatal(1, "FAIL: E-stop did not stay latched");

        $display("PASS: estop_watchdog verified (power-up safe, wdt trip, instant E-stop latch)");
        $finish;
    end
endmodule
