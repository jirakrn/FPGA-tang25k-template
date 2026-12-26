module tb_spi_slave;
    logic       clk;
    logic       rst_n;
    logic       spi_cs_n;
    logic       spi_sclk;
    logic       spi_mosi;
    logic       spi_miso;
    logic [7:0] tx_data;
    logic [7:0] rx_data;
    logic       rx_valid;
    logic       cs_active;

    initial clk = 1'b0;
    always #10 clk = ~clk; // 50 MHz

    spi_slave dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .spi_cs_n  (spi_cs_n),
        .spi_sclk  (spi_sclk),
        .spi_mosi  (spi_mosi),
        .spi_miso  (spi_miso),
        .tx_data   (tx_data),
        .rx_data   (rx_data),
        .rx_valid  (rx_valid),
        .cs_active (cs_active)
    );

    logic [7:0] last_rx;
    int         rx_count;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            last_rx  <= 8'h00;
            rx_count <= 0;
        end else if (rx_valid) begin
            last_rx  <= rx_data;
            rx_count <= rx_count + 1;
        end
    end

    task automatic spi_xfer_byte(input logic [7:0] mosi_b, output logic [7:0] miso_b);
        miso_b = 8'h00;
        for (int b = 7; b >= 0; b--) begin
            spi_mosi = mosi_b[b];
            repeat (6) @(posedge clk);
            miso_b[b] = spi_miso;
            spi_sclk  = 1'b1;
            repeat (6) @(posedge clk);
            spi_sclk  = 1'b0;
        end
    endtask

    logic [7:0] got_miso;

    initial begin
        $dumpfile("build/sim/ip_spi/wave.fst");
        $dumpvars(0, tb_spi_slave);

        rst_n    = 1'b0;
        spi_cs_n = 1'b1;
        spi_sclk = 1'b0;
        spi_mosi = 1'b0;
        tx_data  = 8'hA5;

        repeat (3) @(posedge clk);
        rst_n = 1'b1;
        repeat (4) @(posedge clk);

        // Start 2-byte transfer
        spi_cs_n = 1'b0;
        repeat (6) @(posedge clk);

        spi_xfer_byte(8'h3C, got_miso);
        if (got_miso !== 8'hA5) $fatal(1, "FAIL: byte 0 MISO got %h, want A5", got_miso);
        repeat (4) @(posedge clk);
        if (rx_count !== 1 || last_rx !== 8'h3C) $fatal(1, "FAIL: byte 0 MOSI got %h (cnt=%0d)", last_rx, rx_count);

        tx_data = 8'h5A;
        repeat (2) @(posedge clk);
        spi_xfer_byte(8'hE7, got_miso);
        repeat (4) @(posedge clk);
        if (rx_count !== 2 || last_rx !== 8'hE7) $fatal(1, "FAIL: byte 1 MOSI got %h (cnt=%0d)", last_rx, rx_count);

        spi_cs_n = 1'b1;
        repeat (6) @(posedge clk);
        if (cs_active !== 1'b0) $fatal(1, "FAIL: cs_active still high after CS release");

        $display("PASS: spi_slave Mode 0 verified (full-duplex 2-byte transfer)");
        $finish;
    end
endmodule
