// Synchronous SPI Mode 0 (CPOL=0, CPHA=0) Slave for Linux SBC bridge.
// Synchronizes CS_N, SCLK, and MOSI into the primary system clock domain.
// Requirement: clk >= 8 * SCLK (e.g., up to ~6 MHz SPI on 50 MHz system clock).
module spi_slave (
    input  logic       clk,
    input  logic       rst_n,

    // External SPI pins
    input  logic       spi_cs_n,
    input  logic       spi_sclk,
    input  logic       spi_mosi,
    output logic       spi_miso,

    // Byte-level internal streaming interface
    input  logic [7:0] tx_data,    // Loaded on CS falling edge & after each rx_valid
    output logic [7:0] rx_data,
    output logic       rx_valid,   // 1-cycle pulse per completed received byte
    output logic       cs_active   // High while CS_N is asserted
);
    logic [2:0] spi_sync;
    logic       cs_n_s;
    logic       sclk_s;
    logic       mosi_s;
    logic       cs_n_prev;
    logic       sclk_prev;

    sync_2ff #(
        .WIDTH   (3),
        .RST_VAL (3'b100) // cs_n idle high, sclk=0, mosi=0
    ) u_sync_spi (
        .clk   (clk),
        .rst_n (rst_n),
        .din   ({spi_cs_n, spi_sclk, spi_mosi}),
        .dout  (spi_sync)
    );

    assign cs_n_s = spi_sync[2];
    assign sclk_s = spi_sync[1];
    assign mosi_s = spi_sync[0];

    logic cs_fall;
    logic sclk_rise;
    logic sclk_fall;

    assign cs_fall   =  cs_n_prev & ~cs_n_s;
    assign sclk_rise = ~sclk_prev &  sclk_s;
    assign sclk_fall =  sclk_prev & ~sclk_s;

    logic [6:0] rx_shift;
    logic [7:0] tx_shift;
    logic [2:0] bit_cnt;

    assign cs_active = ~cs_n_s;
    assign spi_miso  = cs_active ? tx_shift[7] : 1'b0;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cs_n_prev <= 1'b1;
            sclk_prev <= 1'b0;
            rx_shift  <= 7'd0;
            tx_shift  <= 8'd0;
            bit_cnt   <= 3'd0;
            rx_data   <= 8'd0;
            rx_valid  <= 1'b0;
        end else begin
            cs_n_prev <= cs_n_s;
            sclk_prev <= sclk_s;
            rx_valid  <= 1'b0;

            if (cs_n_s) begin
                bit_cnt  <= 3'd0;
                tx_shift <= tx_data;
            end else if (cs_fall) begin
                bit_cnt  <= 3'd0;
                tx_shift <= tx_data;
            end else begin
                if (sclk_rise) begin
                    // Mode 0: sample MOSI on SCLK rising edge (MSB first)
                    rx_shift <= {rx_shift[5:0], mosi_s};
                    if (bit_cnt == 3'd7) begin
                        bit_cnt  <= 3'd0;
                        rx_data  <= {rx_shift, mosi_s};
                        rx_valid <= 1'b1;
                    end else begin
                        bit_cnt <= bit_cnt + 3'd1;
                    end
                end

                if (sclk_fall) begin
                    // Mode 0: shift out next MISO bit on SCLK falling edge
                    if (bit_cnt == 3'd0) begin
                        tx_shift <= tx_data;
                    end else begin
                        tx_shift <= {tx_shift[6:0], 1'b0};
                    end
                end
            end
        end
    end
endmodule
