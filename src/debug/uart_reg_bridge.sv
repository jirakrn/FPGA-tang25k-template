// Universal UART-to-register-bus bridge.
// Reusable across projects without modification.
//
// ASCII line protocol (CR ignored, LF terminated, hex case-insensitive):
//   R <addr_hex>\n             -> <DATA_HEX_8>\n
//   W <addr_hex> <data_hex>\n  -> OK\n
//   (malformed/unknown)        -> ERR\n
module uart_reg_bridge #(
    parameter int unsigned CLK_FREQ_HZ = 50_000_000,
    parameter int unsigned BAUD_RATE   = 115_200
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        uart_rx_i,
    output logic        uart_tx_o,

    output logic        bus_wr_en,
    output logic        bus_rd_en,
    output logic [7:0]  bus_addr,
    output logic [31:0] bus_wdata,
    input  logic [31:0] bus_rdata
);
    logic [7:0] rx_data;
    logic       rx_valid;

    logic [7:0] tx_data;
    logic       tx_start;
    logic       tx_busy;

    // Internal power-on reset guard: ensures one-hot FSMs encoded by Yosys
    // always initialize to ST_IDLE even when rst_n is tied high at top level.
    logic [3:0] por_cnt;
    logic       eff_rst_n;

    assign eff_rst_n = rst_n & (&por_cnt);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            por_cnt <= 4'd0;
        end else if (!(&por_cnt)) begin
            por_cnt <= por_cnt + 4'd1;
        end
    end

    uart_rx #(
        .CLK_FREQ_HZ (CLK_FREQ_HZ),
        .BAUD_RATE   (BAUD_RATE)
    ) u_rx (
        .clk      (clk),
        .rst_n    (eff_rst_n),
        .rx       (uart_rx_i),
        .rx_data  (rx_data),
        .rx_valid (rx_valid)
    );

    uart_tx #(
        .CLK_FREQ_HZ (CLK_FREQ_HZ),
        .BAUD_RATE   (BAUD_RATE)
    ) u_tx (
        .clk      (clk),
        .rst_n    (eff_rst_n),
        .tx_data  (tx_data),
        .tx_start (tx_start),
        .tx       (uart_tx_o),
        .tx_busy  (tx_busy)
    );

    function automatic logic is_hex(input logic [7:0] ch);
        is_hex = ((ch >= 8'h30) && (ch <= 8'h39)) || // '0'-'9'
                 ((ch >= 8'h41) && (ch <= 8'h46)) || // 'A'-'F'
                 ((ch >= 8'h61) && (ch <= 8'h66));   // 'a'-'f'
    endfunction

    function automatic logic [3:0] hex_to_nibble(input logic [7:0] ch);
        if ((ch >= 8'h30) && (ch <= 8'h39)) begin
            hex_to_nibble = ch[3:0];
        end else if ((ch >= 8'h41) && (ch <= 8'h46)) begin
            hex_to_nibble = ch[3:0] + 4'd9;
        end else begin
            hex_to_nibble = ch[3:0] + 4'd9;
        end
    endfunction

    function automatic logic [7:0] nibble_to_hex(input logic [3:0] n);
        if (n < 4'd10) begin
            nibble_to_hex = 8'h30 + {4'd0, n};
        end else begin
            nibble_to_hex = 8'h37 + {4'd0, n}; // 'A' - 10
        end
    endfunction

    typedef enum logic [3:0] {
        ST_RX_IDLE      = 4'd0,
        ST_ADDR_SPACE   = 4'd1,
        ST_ADDR         = 4'd2,
        ST_R_TRAIL      = 4'd3,
        ST_DATA_SPACE   = 4'd4,
        ST_DATA         = 4'd5,
        ST_W_TRAIL      = 4'd6,
        ST_FLUSH_ERR    = 4'd7,
        ST_RD_CAPTURE   = 4'd8,
        ST_TX_RD        = 4'd9,
        ST_TX_OK        = 4'd10,
        ST_TX_ERR       = 4'd11,
        ST_TX_WAIT      = 4'd12,
        ST_RD_WAIT      = 4'd13
    } state_t;

    state_t      state;
    state_t      tx_next_state;
    logic        cmd_write;
    logic        has_addr;
    logic        has_data;
    logic [7:0]  addr_reg;
    logic [31:0] data_reg;
    logic [31:0] rdata_buf;
    logic [3:0]  tx_idx;

    assign bus_addr  = addr_reg;
    assign bus_wdata = data_reg;

    always_ff @(posedge clk) begin
        if (!eff_rst_n) begin
            state         <= ST_RX_IDLE;
            tx_next_state <= ST_RX_IDLE;
            cmd_write     <= 1'b0;
            has_addr      <= 1'b0;
            has_data      <= 1'b0;
            addr_reg      <= '0;
            data_reg      <= '0;
            rdata_buf     <= '0;
            tx_idx        <= '0;
            bus_wr_en     <= 1'b0;
            bus_rd_en     <= 1'b0;
            tx_data       <= '0;
            tx_start      <= 1'b0;
        end else begin
            bus_wr_en <= 1'b0;
            bus_rd_en <= 1'b0;
            tx_start  <= 1'b0;

            case (state)
                ST_RX_IDLE: begin
                    if (rx_valid) begin
                        if ((rx_data == 8'h52) || (rx_data == 8'h72)) begin // 'R'/'r'
                            cmd_write <= 1'b0;
                            addr_reg  <= '0;
                            has_addr  <= 1'b0;
                            state     <= ST_ADDR_SPACE;
                        end else if ((rx_data == 8'h57) || (rx_data == 8'h77)) begin // 'W'/'w'
                            cmd_write <= 1'b1;
                            addr_reg  <= '0;
                            data_reg  <= '0;
                            has_addr  <= 1'b0;
                            has_data  <= 1'b0;
                            state     <= ST_ADDR_SPACE;
                        end else if ((rx_data == 8'h20) || (rx_data == 8'h0D) || (rx_data == 8'h0A)) begin
                            state <= ST_RX_IDLE;
                        end else begin
                            state <= ST_FLUSH_ERR;
                        end
                    end
                end

                ST_ADDR_SPACE: begin
                    if (rx_valid) begin
                        if (rx_data == 8'h20) begin
                            state <= ST_ADDR_SPACE;
                        end else if (is_hex(rx_data)) begin
                            addr_reg <= {4'd0, hex_to_nibble(rx_data)};
                            has_addr <= 1'b1;
                            state    <= ST_ADDR;
                        end else if (rx_data == 8'h0A) begin
                            tx_idx <= '0;
                            state  <= ST_TX_ERR;
                        end else if (rx_data == 8'h0D) begin
                            state <= ST_ADDR_SPACE;
                        end else begin
                            state <= ST_FLUSH_ERR;
                        end
                    end
                end

                ST_ADDR: begin
                    if (rx_valid) begin
                        if (is_hex(rx_data)) begin
                            addr_reg <= {addr_reg[3:0], hex_to_nibble(rx_data)};
                        end else if (rx_data == 8'h20) begin
                            if (cmd_write && has_addr) begin
                                state <= ST_DATA_SPACE;
                            end else if (!cmd_write && has_addr) begin
                                state <= ST_R_TRAIL;
                            end else begin
                                state <= ST_FLUSH_ERR;
                            end
                        end else if (rx_data == 8'h0D) begin
                            state <= ST_ADDR;
                        end else if (rx_data == 8'h0A) begin
                            if (!cmd_write && has_addr) begin
                                bus_rd_en <= 1'b1;
                                state     <= ST_RD_WAIT;
                            end else begin
                                tx_idx <= '0;
                                state  <= ST_TX_ERR;
                            end
                        end else begin
                            state <= ST_FLUSH_ERR;
                        end
                    end
                end

                ST_R_TRAIL: begin
                    if (rx_valid) begin
                        if ((rx_data == 8'h20) || (rx_data == 8'h0D)) begin
                            state <= ST_R_TRAIL;
                        end else if (rx_data == 8'h0A) begin
                            bus_rd_en <= 1'b1;
                            state     <= ST_RD_WAIT;
                        end else begin
                            state <= ST_FLUSH_ERR;
                        end
                    end
                end

                ST_DATA_SPACE: begin
                    if (rx_valid) begin
                        if ((rx_data == 8'h20) || (rx_data == 8'h0D)) begin
                            state <= ST_DATA_SPACE;
                        end else if (is_hex(rx_data)) begin
                            data_reg <= {28'd0, hex_to_nibble(rx_data)};
                            has_data <= 1'b1;
                            state    <= ST_DATA;
                        end else if (rx_data == 8'h0A) begin
                            tx_idx <= '0;
                            state  <= ST_TX_ERR;
                        end else begin
                            state <= ST_FLUSH_ERR;
                        end
                    end
                end

                ST_DATA: begin
                    if (rx_valid) begin
                        if (is_hex(rx_data)) begin
                            data_reg <= {data_reg[27:0], hex_to_nibble(rx_data)};
                        end else if (rx_data == 8'h20) begin
                            state <= ST_W_TRAIL;
                        end else if (rx_data == 8'h0D) begin
                            state <= ST_DATA;
                        end else if (rx_data == 8'h0A) begin
                            if (has_data) begin
                                bus_wr_en <= 1'b1;
                                tx_idx    <= '0;
                                state     <= ST_TX_OK;
                            end else begin
                                tx_idx <= '0;
                                state  <= ST_TX_ERR;
                            end
                        end else begin
                            state <= ST_FLUSH_ERR;
                        end
                    end
                end

                ST_W_TRAIL: begin
                    if (rx_valid) begin
                        if ((rx_data == 8'h20) || (rx_data == 8'h0D)) begin
                            state <= ST_W_TRAIL;
                        end else if (rx_data == 8'h0A) begin
                            bus_wr_en <= 1'b1;
                            tx_idx    <= '0;
                            state     <= ST_TX_OK;
                        end else begin
                            state <= ST_FLUSH_ERR;
                        end
                    end
                end

                ST_FLUSH_ERR: begin
                    if (rx_valid && (rx_data == 8'h0A)) begin
                        tx_idx <= '0;
                        state  <= ST_TX_ERR;
                    end
                end

                ST_RD_WAIT: begin
                    // Allow 1 cycle for synchronous register-bank reads.
                    state <= ST_RD_CAPTURE;
                end

                ST_RD_CAPTURE: begin
                    rdata_buf <= bus_rdata;
                    tx_idx    <= '0;
                    state     <= ST_TX_RD;
                end

                ST_TX_RD: begin
                    if (!tx_busy) begin
                        case (tx_idx)
                            4'd0: tx_data <= nibble_to_hex(rdata_buf[31:28]);
                            4'd1: tx_data <= nibble_to_hex(rdata_buf[27:24]);
                            4'd2: tx_data <= nibble_to_hex(rdata_buf[23:20]);
                            4'd3: tx_data <= nibble_to_hex(rdata_buf[19:16]);
                            4'd4: tx_data <= nibble_to_hex(rdata_buf[15:12]);
                            4'd5: tx_data <= nibble_to_hex(rdata_buf[11:8]);
                            4'd6: tx_data <= nibble_to_hex(rdata_buf[7:4]);
                            4'd7: tx_data <= nibble_to_hex(rdata_buf[3:0]);
                            default: tx_data <= 8'h0A; // '\n'
                        endcase
                        tx_start <= 1'b1;
                        if (tx_idx == 4'd8) begin
                            tx_next_state <= ST_RX_IDLE;
                        end else begin
                            tx_idx        <= tx_idx + 1'b1;
                            tx_next_state <= ST_TX_RD;
                        end
                        state <= ST_TX_WAIT;
                    end
                end

                ST_TX_OK: begin
                    if (!tx_busy) begin
                        case (tx_idx)
                            4'd0:    tx_data <= 8'h4F; // 'O'
                            4'd1:    tx_data <= 8'h4B; // 'K'
                            default: tx_data <= 8'h0A; // '\n'
                        endcase
                        tx_start <= 1'b1;
                        if (tx_idx == 4'd2) begin
                            tx_next_state <= ST_RX_IDLE;
                        end else begin
                            tx_idx        <= tx_idx + 1'b1;
                            tx_next_state <= ST_TX_OK;
                        end
                        state <= ST_TX_WAIT;
                    end
                end

                ST_TX_ERR: begin
                    if (!tx_busy) begin
                        case (tx_idx)
                            4'd0:    tx_data <= 8'h45; // 'E'
                            4'd1:    tx_data <= 8'h52; // 'R'
                            4'd2:    tx_data <= 8'h52; // 'R'
                            default: tx_data <= 8'h0A; // '\n'
                        endcase
                        tx_start <= 1'b1;
                        if (tx_idx == 4'd3) begin
                            tx_next_state <= ST_RX_IDLE;
                        end else begin
                            tx_idx        <= tx_idx + 1'b1;
                            tx_next_state <= ST_TX_ERR;
                        end
                        state <= ST_TX_WAIT;
                    end
                end

                ST_TX_WAIT: begin
                    // Wait 1 cycle so tx_start registers and tx_busy asserts.
                    state <= tx_next_state;
                end

                default: state <= ST_RX_IDLE;
            endcase
        end
    end
endmodule
