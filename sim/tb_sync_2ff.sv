module tb_sync_2ff;
    logic       clk;
    logic       rst_n;
    logic [3:0] din;
    logic [3:0] dout;

    initial clk = 1'b0;
    always #10 clk = ~clk;

    sync_2ff #(
        .WIDTH   (4),
        .RST_VAL (4'h5)
    ) dut (
        .clk   (clk),
        .rst_n (rst_n),
        .din   (din),
        .dout  (dout)
    );

    initial begin
        $dumpfile("build/sim/tb_sync_2ff/wave.fst");
        $dumpvars(0, tb_sync_2ff);

        rst_n = 1'b0;
        din   = 4'h0;

        // Hold reset
        @(posedge clk);
        #1;
        if (dout !== 4'h5) $fatal(1, "FAIL: expected reset value 4'h5, got %h", dout);

        // Release reset and drive new input
        rst_n = 1'b1;
        din   = 4'hA;

        // After 1 posedge, stage1 captures 4'hA while dout still holds 4'h5
        @(posedge clk);
        #1;
        if (dout !== 4'h5) $fatal(1, "FAIL: expected 2-cycle latency (still 4'h5 after 1 clk), got %h", dout);

        // After 2nd posedge, dout updates to 4'hA
        @(posedge clk);
        #1;
        if (dout !== 4'hA) $fatal(1, "FAIL: expected 4'hA after 2 clks, got %h", dout);

        $display("PASS: sync_2ff verified (reset + 2-stage latency)");
        $finish;
    end
endmodule
