module tb_quad_encoder;
    logic               clk;
    logic               rst_n;
    logic               clear;
    logic               enc_a;
    logic               enc_b;
    logic signed [31:0] position;
    logic               err_pulse;

    initial clk = 1'b0;
    always #10 clk = ~clk;

    quad_encoder #(
        .COUNT_W (32)
    ) dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .clear     (clear),
        .enc_a     (enc_a),
        .enc_b     (enc_b),
        .position  (position),
        .err_pulse (err_pulse)
    );

    task automatic drive_ab(input logic a, input logic b);
        enc_a = a;
        enc_b = b;
        repeat (4) @(posedge clk);
    endtask

    initial begin
        $dumpfile("build/sim/ip_encoder/wave.fst");
        $dumpvars(0, tb_quad_encoder);

        rst_n = 1'b0;
        clear = 1'b0;
        enc_a = 1'b0;
        enc_b = 1'b0;

        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (3) @(posedge clk);

        // 1 full forward cycle (4 counts): 00 -> 01 -> 11 -> 10 -> 00
        drive_ab(1'b0, 1'b1);
        drive_ab(1'b1, 1'b1);
        drive_ab(1'b1, 1'b0);
        drive_ab(1'b0, 1'b0);
        if (position !== 32'sd4) $fatal(1, "FAIL: expected +4 forward, got %0d", position);

        // 2 full reverse cycles (-8 counts -> net -4)
        repeat (2) begin
            drive_ab(1'b1, 1'b0);
            drive_ab(1'b1, 1'b1);
            drive_ab(1'b0, 1'b1);
            drive_ab(1'b0, 1'b0);
        end
        if (position !== -32'sd4) $fatal(1, "FAIL: expected -4 after reverse, got %0d", position);

        // Clear counter
        clear = 1'b1;
        @(posedge clk);
        clear = 1'b0;
        @(posedge clk);
        #1;
        if (position !== 32'sd0) $fatal(1, "FAIL: expected 0 after clear, got %0d", position);

        // Invalid simultaneous double transition (00 -> 11) must flag err_pulse
        enc_a = 1'b1;
        enc_b = 1'b1;
        repeat (3) @(posedge clk);
        #1;
        if (!err_pulse) $fatal(1, "FAIL: expected err_pulse on simultaneous 00->11 jump");

        $display("PASS: quad_encoder verified (+4 forward, -8 reverse, clear, err_pulse)");
        $finish;
    end
endmodule
