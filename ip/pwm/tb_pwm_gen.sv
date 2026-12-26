module tb_pwm_gen;
    logic       clk;
    logic       rst_n;
    logic       enable;
    logic       estop_n;
    logic [7:0] period_m1;
    logic [7:0] duty;
    logic       pwm_out;
    logic       period_tick;

    initial clk = 1'b0;
    always #10 clk = ~clk;

    pwm_gen #(
        .WIDTH (8)
    ) dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .enable      (enable),
        .estop_n     (estop_n),
        .period_m1   (period_m1),
        .duty        (duty),
        .pwm_out     (pwm_out),
        .period_tick (period_tick)
    );

    int high_cnt;

    initial begin
        $dumpfile("build/sim/ip_pwm/wave.fst");
        $dumpvars(0, tb_pwm_gen);

        rst_n     = 1'b0;
        enable    = 1'b0;
        estop_n   = 1'b1;
        period_m1 = 8'd9; // 10 cycles per period
        duty      = 8'd3; // 30% duty

        repeat (2) @(posedge clk);
        rst_n  = 1'b1;
        enable = 1'b1;

        // Wait for first period boundary so shadow register loads duty=3
        do @(posedge clk); while (!period_tick);

        high_cnt = 0;
        for (int i = 0; i < 10; i++) begin
            #1;
            if (pwm_out) high_cnt++;
            @(posedge clk);
        end
        if (high_cnt != 3) $fatal(1, "FAIL: expected 3 high cycles, got %0d", high_cnt);

        // Verify immediate combinational E-stop kill while PWM is high
        duty = 8'd8;
        do @(posedge clk); while (!period_tick);
        #1;
        if (!pwm_out) $fatal(1, "FAIL: expected pwm_out=1 at start of 80%% period");
        estop_n = 1'b0;
        #1;
        if (pwm_out !== 1'b0) $fatal(1, "FAIL: E-stop did not kill pwm_out immediately");

        $display("PASS: pwm_gen verified (duty=3/10 + instant E-stop kill)");
        $finish;
    end
endmodule
