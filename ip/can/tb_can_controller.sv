// Two-node wired-AND CAN 2.0A bus testbench.
// Verifies bit-stuffing (0x00 / 0xFF payload runs), CRC-15, dominant ACK,
// zero-length frames, and corrupted-frame rejection.
module tb_can_controller;
    localparam int unsigned SIM_CLK_HZ  = 16_000;
    localparam int unsigned SIM_BITRATE = 1_000; // 16 clocks/bit for fast sim

    logic clk;
    logic rst_n;

    initial clk = 1'b0;
    always #10 clk = ~clk;

    // Wired-AND CAN bus (recessive=1, dominant=0) + fault injector
    logic tx_a;
    logic tx_b;
    logic force_dom_err;
    logic can_bus;
    assign can_bus = tx_a & tx_b & (~force_dom_err);

    // Node A signals
    logic        a_tx_start;
    logic [10:0] a_tx_id;
    logic [3:0]  a_tx_dlc;
    logic [63:0] a_tx_data;
    logic        a_tx_busy;
    logic        a_tx_done;
    logic        a_tx_ack_ok;
    logic        a_rx_valid;
    logic [10:0] a_rx_id;
    logic [3:0]  a_rx_dlc;
    logic [63:0] a_rx_data;
    logic        a_rx_err;

    // Node B signals
    logic        b_tx_start;
    logic [10:0] b_tx_id;
    logic [3:0]  b_tx_dlc;
    logic [63:0] b_tx_data;
    logic        b_tx_busy;
    logic        b_tx_done;
    logic        b_tx_ack_ok;
    logic        b_rx_valid;
    logic [10:0] b_rx_id;
    logic [3:0]  b_rx_dlc;
    logic [63:0] b_rx_data;
    logic        b_rx_err;

    can_controller #(
        .CLK_FREQ_HZ (SIM_CLK_HZ),
        .BITRATE     (SIM_BITRATE)
    ) node_a (
        .clk          (clk),
        .rst_n        (rst_n),
        .can_rx       (can_bus),
        .can_tx       (tx_a),
        .tx_start     (a_tx_start),
        .tx_id        (a_tx_id),
        .tx_dlc       (a_tx_dlc),
        .tx_data      (a_tx_data),
        .tx_busy      (a_tx_busy),
        .tx_done      (a_tx_done),
        .tx_ack_ok    (a_tx_ack_ok),
        .rx_valid     (a_rx_valid),
        .rx_id        (a_rx_id),
        .rx_dlc       (a_rx_dlc),
        .rx_data      (a_rx_data),
        .rx_err_pulse (a_rx_err)
    );

    can_controller #(
        .CLK_FREQ_HZ (SIM_CLK_HZ),
        .BITRATE     (SIM_BITRATE)
    ) node_b (
        .clk          (clk),
        .rst_n        (rst_n),
        .can_rx       (can_bus),
        .can_tx       (tx_b),
        .tx_start     (b_tx_start),
        .tx_id        (b_tx_id),
        .tx_dlc       (b_tx_dlc),
        .tx_data      (b_tx_data),
        .tx_busy      (b_tx_busy),
        .tx_done      (b_tx_done),
        .tx_ack_ok    (b_tx_ack_ok),
        .rx_valid     (b_rx_valid),
        .rx_id        (b_rx_id),
        .rx_dlc       (b_rx_dlc),
        .rx_data      (b_rx_data),
        .rx_err_pulse (b_rx_err)
    );

    // Capture RX events on Node B and Node A
    int          b_rx_count;
    int          b_err_count;
    logic [10:0] b_cap_id;
    logic [3:0]  b_cap_dlc;
    logic [63:0] b_cap_data;

    int          a_rx_count;
    logic [10:0] a_cap_id;
    logic [3:0]  a_cap_dlc;
    logic [63:0] a_cap_data;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            b_rx_count  <= 0;
            b_err_count <= 0;
            a_rx_count  <= 0;
        end else begin
            if (b_rx_valid) begin
                b_rx_count <= b_rx_count + 1;
                b_cap_id   <= b_rx_id;
                b_cap_dlc  <= b_rx_dlc;
                b_cap_data <= b_rx_data;
            end
            if (b_rx_err) begin
                b_err_count <= b_err_count + 1;
            end
            if (a_rx_valid) begin
                a_rx_count <= a_rx_count + 1;
                a_cap_id   <= a_rx_id;
                a_cap_dlc  <= a_rx_dlc;
                a_cap_data <= a_rx_data;
            end
        end
    end

    initial begin
        $dumpfile("build/sim/ip_can/wave.fst");
        $dumpvars(0, tb_can_controller);

        rst_n         = 1'b0;
        force_dom_err = 1'b0;
        a_tx_start    = 1'b0;
        a_tx_id       = 11'd0;
        a_tx_dlc      = 4'd0;
        a_tx_data     = 64'd0;
        b_tx_start    = 1'b0;
        b_tx_id       = 11'd0;
        b_tx_dlc      = 4'd0;
        b_tx_data     = 64'd0;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (4) @(posedge clk);

        // 1. Node A -> Node B: 8-byte frame with heavy bit-stuffing (0x00 and 0xFF runs)
        a_tx_id    = 11'h123;
        a_tx_dlc   = 4'd8;
        a_tx_data  = 64'hFF00_DEAF_BEEF_00FF;
        a_tx_start = 1'b1;
        @(posedge clk);
        a_tx_start = 1'b0;

        do @(posedge clk); while (!a_tx_done);
        if (!a_tx_busy) $fatal(1, "FAIL: expected Node A busy during IFS");
        do @(posedge clk); while (a_tx_busy || b_tx_busy);

        if (!a_tx_ack_ok) $fatal(1, "FAIL: Node A did not observe dominant ACK from Node B");
        if (b_rx_count != 1) $fatal(1, "FAIL: Node B expected 1 RX frame, got %0d (errs=%0d)", b_rx_count, b_err_count);
        if (b_cap_id !== 11'h123 || b_cap_dlc !== 4'd8 || b_cap_data !== 64'hFF00_DEAF_BEEF_00FF) begin
            $fatal(1, "FAIL: Frame 1 mismatch id=%h dlc=%0d data=%h", b_cap_id, b_cap_dlc, b_cap_data);
        end
        if (b_err_count != 0 || a_rx_err) $fatal(1, "FAIL: unexpected RX errors (%0d) on valid frame", b_err_count);

        // 2. Node B -> Node A: 0-byte frame (ID=0x7FF, heavy stuffing on ID)
        b_tx_id    = 11'h7FF;
        b_tx_dlc   = 4'd0;
        b_tx_data  = 64'd0;
        b_tx_start = 1'b1;
        @(posedge clk);
        b_tx_start = 1'b0;

        do @(posedge clk); while (!b_tx_done);
        do @(posedge clk); while (a_tx_busy || b_tx_busy);

        if (!b_tx_ack_ok) $fatal(1, "FAIL: Node B did not observe ACK on 0-byte frame");
        if (a_rx_count != 1 || a_cap_id !== 11'h7FF || a_cap_dlc !== 4'd0 || a_cap_data !== 64'd0) begin
            $fatal(1, "FAIL: Frame 2 mismatch cnt=%0d id=%h dlc=%0d data=%h", a_rx_count, a_cap_id, a_cap_dlc, a_cap_data);
        end

        // 3. Inject dominant bus fault mid-frame -> Node B must reject (no rx_valid, no ACK, err > 0)
        a_tx_id    = 11'h2A5;
        a_tx_dlc   = 4'd2;
        a_tx_data  = 64'h0000_0000_0000_FFFF;
        a_tx_start = 1'b1;
        @(posedge clk);
        a_tx_start = 1'b0;

        // Corrupt the bus for 10 bit times during data/CRC -> triggers stuff/CRC error
        repeat (20 * 16) @(posedge clk);
        force_dom_err = 1'b1;
        repeat (10 * 16) @(posedge clk);
        force_dom_err = 1'b0;

        do @(posedge clk); while (!a_tx_done);
        repeat (64) @(posedge clk);

        if (b_rx_count != 1) $fatal(1, "FAIL: Corrupted frame was wrongly accepted (b_rx_count=%0d)", b_rx_count);
        if (b_err_count == 0) $fatal(1, "FAIL: Expected RX error pulse on corrupted frame");

        $display("PASS: can_controller verified (8B stuffed TX/RX+ACK, 0B frame, error rejection)");
        $finish;
    end
endmodule
