// Reusable synchronous power-on reset generator.
// Guarantees Yosys one-hot encoded FSMs always enter their reset state after
// FPGA configuration, even when no external reset button is wired.
module por_reset #(
    parameter int unsigned HOLD_CYCLES = 16
) (
    input  logic clk,
    output logic rst_n
);
    localparam int CNT_W = (HOLD_CYCLES > 1) ? $clog2(HOLD_CYCLES) : 1;

    logic [CNT_W-1:0] cnt;

    assign rst_n = (cnt == CNT_W'(HOLD_CYCLES - 1));

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt <= cnt + 1'b1;
        end
    end
endmodule
