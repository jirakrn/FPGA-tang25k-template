module tb_debug_ila;
    localparam int DEPTH = 32;

    logic        clk;
    logic        rst_n;
    logic [31:0] probe;
    logic        arm_pulse;
    logic        force_trig;
    logic        reset_rd_pulse;
    logic [31:0] trig_mask;
    logic [31:0] trig_val;
    logic        rd_pop;
    logic [31:0] rd_data;
    logic [1:0]  ila_state;
    logic        ila_done;

    initial clk = 1'b0;
    always #10 clk = ~clk;

    debug_ila #(
        .DEPTH (DEPTH)
    ) dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .probe          (probe),
        .arm_pulse      (arm_pulse),
        .force_trig     (force_trig),
        .reset_rd_pulse (reset_rd_pulse),
        .trig_mask      (trig_mask),
        .trig_val       (trig_val),
        .rd_pop         (rd_pop),
        .rd_data        (rd_data),
        .ila_state      (ila_state),
        .ila_done       (ila_done)
    );

    // Free-running ramp on probe
    always_ff @(posedge clk) begin
        if (!rst_n) probe <= 32'd0;
        else        probe <= probe + 32'd1;
    end

    logic [31:0] first_sample;
    logic [31:0] cur_sample;

    initial begin
        $dumpfile("build/sim/tb_debug_ila/wave.fst");
        $dumpvars(0, tb_debug_ila);

        rst_n          = 1'b0;
        arm_pulse      = 1'b0;
        force_trig     = 1'b0;
        reset_rd_pulse = 1'b0;
        trig_mask      = 32'h0000_00FF;
        trig_val       = 32'h0000_0028; // Trigger when ramp hits 40
        rd_pop         = 1'b0;

        repeat (3) @(posedge clk);
        #1;
        rst_n = 1'b1;

        // Arm capture
        arm_pulse = 1'b1;
        @(posedge clk);
        #1;
        arm_pulse = 1'b0;

        // Wait until capture completes
        do begin
            @(posedge clk);
            #1;
        end while (!ila_done);

        if (ila_state !== 2'd3) $fatal(1, "FAIL: expected ST_DONE (3), got %0d", ila_state);

        // Allow 1 cycle for synchronous BSRAM pre-fetch of sample 0
        @(posedge clk);
        #1;
        first_sample = rd_data;

        // Verify all DEPTH samples are strictly consecutive (+1 per clock)
        // and include pre-trigger (< 40) AND post-trigger (> 40) samples!
        if (first_sample >= 32'd40) $fatal(1, "FAIL: missing pre-trigger window (first=%0d)", first_sample);
        if ((first_sample + 32'(DEPTH - 1)) <= 32'd40) $fatal(1, "FAIL: missing post-trigger window");

        for (int i = 0; i < DEPTH; i++) begin
            cur_sample = rd_data;
            if (cur_sample !== (first_sample + 32'(i))) begin
                $fatal(1, "FAIL: sample %0d got %0d, want %0d", i, cur_sample, first_sample + 32'(i));
            end
            rd_pop = 1'b1;
            @(posedge clk);
            #1;
            rd_pop = 1'b0;
            @(posedge clk); // 1 cycle for BSRAM read latency (UART takes ~4300 cycles)
            #1;
        end

        $display("PASS: debug_ila verified (DEPTH=%0d, first=%0d, trig=40, pre+post contiguous)", DEPTH, first_sample);
        $finish;
    end
endmodule
