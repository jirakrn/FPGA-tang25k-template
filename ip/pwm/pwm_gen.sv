// Glitch-free (shadow-buffered) PWM generator with pure-hardware E-stop kill.
// Duty cycle updates synchronously at the end of each period.
// When estop_n == 1'b0 (active-low), pwm_out is forced LOW combinationally
// without waiting for the counter or FSM.
module pwm_gen #(
    parameter int WIDTH = 12
) (
    input  logic             clk,
    input  logic             rst_n,
    input  logic             enable,
    input  logic             estop_n,      // Active-low hardware kill (0 = immediate off)
    input  logic [WIDTH-1:0] period_m1,    // Period in clock cycles minus 1
    input  logic [WIDTH-1:0] duty,         // High cycles per period (0..period_m1+1)
    output logic             pwm_out,
    output logic             period_tick
);
    logic [WIDTH-1:0] cnt;
    logic [WIDTH-1:0] duty_shadow;
    logic             pwm_raw;

    always_ff @(posedge clk) begin
        if (!rst_n || !enable || !estop_n) begin
            cnt         <= '0;
            duty_shadow <= '0;
            pwm_raw     <= 1'b0;
            period_tick <= 1'b0;
        end else begin
            period_tick <= 1'b0;

            if (cnt >= period_m1) begin
                cnt         <= '0;
                duty_shadow <= duty;
                period_tick <= 1'b1;
                pwm_raw     <= (duty != '0);
            end else begin
                cnt     <= cnt + 1'b1;
                pwm_raw <= ((cnt + 1'b1) < duty_shadow);
            end
        end
    end

    // Pure-hardware combinational safety gate: disables output immediately on E-stop
    assign pwm_out = pwm_raw & enable & estop_n;
endmodule
