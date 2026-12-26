module tb_por_reset;
    localparam int unsigned HOLD = 8;

    logic clk;
    logic rst_n;

    initial clk = 1'b0;
    always #10 clk = ~clk;

    por_reset #(
        .HOLD_CYCLES (HOLD)
    ) dut (
        .clk   (clk),
        .rst_n (rst_n)
    );

    initial begin
        $dumpfile("build/sim/tb_por_reset/wave.fst");
        $dumpvars(0, tb_por_reset);

        // rst_n must stay low for HOLD - 1 cycles
        for (int i = 0; i < int'(HOLD - 1); i++) begin
            #1;
            if (rst_n !== 1'b0) $fatal(1, "FAIL: rst_n deasserted early at cycle %0d", i);
            @(posedge clk);
        end

        // On cycle HOLD - 1, rst_n deasserts high and stays high
        #1;
        if (rst_n !== 1'b1) $fatal(1, "FAIL: rst_n did not deassert after %0d cycles", HOLD);

        repeat (4) begin
            @(posedge clk);
            #1;
            if (rst_n !== 1'b1) $fatal(1, "FAIL: rst_n dropped after deassertion");
        end

        $display("PASS: por_reset verified (HOLD_CYCLES=%0d)", HOLD);
        $finish;
    end
endmodule
