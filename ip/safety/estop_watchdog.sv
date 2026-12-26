// Pure-hardware E-stop latch and host heartbeat watchdog interlock.
//
// Safety behavior:
//   - External estop_btn_n (active-low) kills safe_enable_n/motor_enable_o
//     IMMEDIATELY via combinational gate AND latches estop_latched synchronously.
//   - If host does not pulse wdt_kick within WDT_TIMEOUT_CYCLES, wdt_expired
//     latches and disables motor_enable_o.
//   - Outputs stay disabled until faults are explicitly cleared with clear_faults
//     AND estop_btn_n is released (high) AND armed is high.
module estop_watchdog #(
    parameter int unsigned WDT_TIMEOUT_CYCLES = 5_000_000 // 100 ms @ 50 MHz
) (
    input  logic clk,
    input  logic rst_n,
    input  logic estop_btn_n,     // External active-low E-stop button (0 = STOP)
    input  logic wdt_kick,        // 1-cycle pulse from host/SBC heartbeat
    input  logic armed,           // Host arm command (1 = allow outputs when safe)
    input  logic clear_faults,    // 1-cycle pulse to clear latched faults
    output logic motor_enable_o,  // Final safety enable (0 = motors disabled)
    output logic estop_latched,
    output logic wdt_expired
);
    localparam int CNT_W = (WDT_TIMEOUT_CYCLES > 1) ? $clog2(WDT_TIMEOUT_CYCLES) : 1;

    logic             estop_sync_n;
    logic [CNT_W-1:0] wdt_cnt;

    sync_2ff #(
        .WIDTH   (1),
        .RST_VAL (1'b0) // Safe default during reset: treat as E-stop active
    ) u_sync_estop (
        .clk   (clk),
        .rst_n (rst_n),
        .din   (estop_btn_n),
        .dout  (estop_sync_n)
    );

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            estop_latched <= 1'b1; // Safe power-up: require explicit clear + kick
            wdt_expired   <= 1'b1;
            wdt_cnt       <= '0;
        end else begin
            // Latch E-stop whenever synchronized button goes low
            if (!estop_sync_n) begin
                estop_latched <= 1'b1;
            end else if (clear_faults) begin
                estop_latched <= 1'b0;
            end

            // Watchdog timer
            if (wdt_kick) begin
                wdt_cnt <= '0;
                if (clear_faults && estop_sync_n) begin
                    wdt_expired <= 1'b0;
                end
            end else if (clear_faults && estop_sync_n) begin
                wdt_cnt     <= '0;
                wdt_expired <= 1'b0;
            end else if (!wdt_expired) begin
                if (wdt_cnt == CNT_W'(WDT_TIMEOUT_CYCLES - 1)) begin
                    wdt_expired <= 1'b1;
                end else begin
                    wdt_cnt <= wdt_cnt + 1'b1;
                end
            end
        end
    end

    // Pure-hardware combinational kill path: external estop_btn_n disables
    // motor_enable_o immediately without waiting for synchronizer latency.
    assign motor_enable_o = estop_btn_n & estop_sync_n & (~estop_latched) & (~wdt_expired) & armed;
endmodule
