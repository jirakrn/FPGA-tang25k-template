// 4x Quadrature Encoder Decoder with 2-stage input synchronization.
// Counts every valid A/B edge (+1 forward, -1 reverse) and flags invalid
// simultaneous A+B transitions (missed step / noise).
module quad_encoder #(
    parameter int COUNT_W = 32
) (
    input  logic                      clk,
    input  logic                      rst_n,
    input  logic                      clear,
    input  logic                      enc_a,
    input  logic                      enc_b,
    output logic signed [COUNT_W-1:0] position,
    output logic                      err_pulse
);
    localparam logic signed [COUNT_W-1:0] ONE = {{(COUNT_W - 1){1'b0}}, 1'b1};

    logic [1:0] ab_sync;
    logic [1:0] ab_prev;

    sync_2ff #(
        .WIDTH   (2),
        .RST_VAL (2'b00)
    ) u_sync_ab (
        .clk   (clk),
        .rst_n (rst_n),
        .din   ({enc_a, enc_b}),
        .dout  (ab_sync)
    );

    always_ff @(posedge clk) begin
        if (!rst_n || clear) begin
            ab_prev   <= ab_sync;
            position  <= '0;
            err_pulse <= 1'b0;
        end else begin
            ab_prev   <= ab_sync;
            err_pulse <= 1'b0;

            case ({ab_prev, ab_sync})
                // Forward sequence: 00 -> 01 -> 11 -> 10 -> 00
                4'b00_01, 4'b01_11, 4'b11_10, 4'b10_00: position <= position + ONE;
                // Reverse sequence: 00 -> 10 -> 11 -> 01 -> 00
                4'b00_10, 4'b10_11, 4'b11_01, 4'b01_00: position <= position - ONE;
                // No change
                4'b00_00, 4'b01_01, 4'b10_10, 4'b11_11: ;
                // Both bits changed in one clock -> invalid transition
                default: err_pulse <= 1'b1;
            endcase
        end
    end
endmodule
