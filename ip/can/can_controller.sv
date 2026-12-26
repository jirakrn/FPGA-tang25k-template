// Synthesizable CAN 2.0A (11-bit standard ID, 0..8 byte data frame) controller.
// Pairs with an external 3.3 V CAN transceiver (e.g., SN65HVD230, MCP2562FD).
//
// Features:
//   - 2-stage FF synchronizer on can_rx (single primary clock domain)
//   - Full NRZ 5-bit bit-stuffing (TX) and bit-destuffing + stuff-error check (RX)
//   - Bosch CAN CRC-15 (0x4599) generation (TX) and verification (RX)
//   - Automatic dominant ACK generation on valid CRC + TX ACK detection
//   - Byte layout: data[7:0] = byte 0, data[15:8] = byte 1, ..., data[63:56] = byte 7
//     (transmitted MSB-first per byte, matching standard CAN byte order)
module can_controller #(
    parameter int unsigned CLK_FREQ_HZ = 50_000_000,
    parameter int unsigned BITRATE     = 500_000
) (
    input  logic        clk,
    input  logic        rst_n,

    // External CAN transceiver pins (1 = recessive, 0 = dominant)
    input  logic        can_rx,
    output logic        can_tx,

    // Transmit interface
    input  logic        tx_start,    // 1-cycle pulse to send a frame when !tx_busy
    input  logic [10:0] tx_id,
    input  logic [3:0]  tx_dlc,      // 0..8 bytes (values > 8 clamped to 8)
    input  logic [63:0] tx_data,
    output logic        tx_busy,
    output logic        tx_done,     // 1-cycle pulse when frame completes
    output logic        tx_ack_ok,   // High if dominant ACK observed on last TX

    // Receive interface
    output logic        rx_valid,    // 1-cycle pulse when valid frame received
    output logic [10:0] rx_id,
    output logic [3:0]  rx_dlc,
    output logic [63:0] rx_data,
    output logic        rx_err_pulse // 1-cycle pulse on stuff/CRC/form error
);
    localparam int CLKS_PER_BIT = (CLK_FREQ_HZ / BITRATE > 4) ? int'(CLK_FREQ_HZ / BITRATE) : 4;
    localparam int SAMPLE_CLK   = (CLKS_PER_BIT * 3) / 4;
    localparam int BIT_CNT_W    = $clog2(CLKS_PER_BIT);

    function automatic logic [14:0] crc15_next(input logic [14:0] crc, input logic bit_in);
        logic fb;
        fb = bit_in ^ crc[14];
        crc15_next = {crc[13:0], 1'b0} ^ (fb ? 15'h4599 : 15'h0000);
    endfunction

    // Synchronize external CAN RX pin
    logic rx_s;
    logic rx_prev;

    sync_2ff #(
        .WIDTH   (1),
        .RST_VAL (1'b1) // Idle recessive
    ) u_sync_rx (
        .clk   (clk),
        .rst_n (rst_n),
        .din   (can_rx),
        .dout  (rx_s)
    );

    typedef enum logic [3:0] {
        ST_IDLE        = 4'd0,
        ST_TX_SOF      = 4'd1,
        ST_TX_HDR      = 4'd2,
        ST_TX_DATA     = 4'd3,
        ST_TX_CRC      = 4'd4,
        ST_TX_FIXED    = 4'd5,
        ST_RX_SOF      = 4'd6,
        ST_RX_HDR      = 4'd7,
        ST_RX_DATA     = 4'd8,
        ST_RX_CRC      = 4'd9,
        ST_RX_CRC_DEL  = 4'd10,
        ST_RX_ACK      = 4'd11,
        ST_RX_EOF      = 4'd12,
        ST_IFS         = 4'd13
    } state_t;

    state_t               state;
    logic [BIT_CNT_W-1:0] bit_cnt;

    // Shared stuffing / CRC / framing state (half-duplex bus)
    logic        last_bit;
    logic [2:0]  same_cnt;
    logic [14:0] crc_reg;
    logic [5:0]  field_idx;
    logic [3:0]  dlc_latched;

    // TX buffers
    logic [17:0] tx_hdr_shift; // {ID[10:0], RTR=0, IDE=0, r0=0, DLC[3:0]}
    logic [63:0] tx_data_buf;
    logic [14:0] tx_crc_shift;
    logic        tx_out_reg;

    // RX buffers
    logic [17:0] rx_hdr_shift;
    logic [63:0] rx_data_buf;
    logic [14:0] rx_crc_rx;
    logic        rx_crc_ok;
    logic [3:0]  rx_byte_idx;
    logic [2:0]  rx_bit_in_byte;

    // TX byte/bit index helper
    logic [3:0]  tx_byte_idx;
    logic [2:0]  tx_bit_in_byte;

    assign can_tx  = tx_out_reg;
    assign tx_busy = (state != ST_IDLE);

    logic bit_end;
    logic sample_pt;
    assign bit_end   = (bit_cnt == BIT_CNT_W'(CLKS_PER_BIT - 1));
    assign sample_pt = (bit_cnt == BIT_CNT_W'(SAMPLE_CLK));

    logic [3:0] tx_dlc_clamped;
    assign tx_dlc_clamped = (tx_dlc > 4'd8) ? 4'd8 : tx_dlc;

    // Helper: pick next unstuffed data bit for TX (byte 0..DLC-1, MSB first)
    logic tx_cur_data_bit;
    always_comb begin
        tx_cur_data_bit = tx_data_buf[{tx_byte_idx[2:0], tx_bit_in_byte}];
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state            <= ST_IDLE;
            rx_prev          <= 1'b1;
            bit_cnt          <= '0;
            last_bit         <= 1'b1;
            same_cnt         <= 3'd0;
            crc_reg          <= 15'd0;
            field_idx        <= 6'd0;
            dlc_latched      <= 4'd0;
            tx_hdr_shift     <= 18'd0;
            tx_data_buf      <= 64'd0;
            tx_crc_shift     <= 15'd0;
            tx_out_reg       <= 1'b1;
            tx_byte_idx      <= 4'd0;
            tx_bit_in_byte   <= 3'd7;
            rx_hdr_shift     <= 18'd0;
            rx_data_buf      <= 64'd0;
            rx_crc_rx        <= 15'd0;
            rx_crc_ok        <= 1'b0;
            rx_byte_idx      <= 4'd0;
            rx_bit_in_byte   <= 3'd7;
            tx_done          <= 1'b0;
            tx_ack_ok        <= 1'b0;
            rx_valid         <= 1'b0;
            rx_id            <= 11'd0;
            rx_dlc           <= 4'd0;
            rx_data          <= 64'd0;
            rx_err_pulse     <= 1'b0;
        end else begin
            rx_prev      <= rx_s;
            tx_done      <= 1'b0;
            rx_valid     <= 1'b0;
            rx_err_pulse <= 1'b0;

            case (state)
                ST_IDLE: begin
                    tx_out_reg <= 1'b1;
                    bit_cnt    <= '0;

                    if (rx_prev && !rx_s) begin
                        // Hard sync on incoming SOF falling edge
                        state          <= ST_RX_SOF;
                        bit_cnt        <= '0;
                        crc_reg        <= 15'd0;
                        same_cnt       <= 3'd0;
                        last_bit       <= 1'b1;
                        rx_hdr_shift   <= 18'd0;
                        rx_data_buf    <= 64'd0;
                        rx_crc_rx      <= 15'd0;
                        rx_crc_ok      <= 1'b0;
                        field_idx      <= 6'd0;
                        rx_byte_idx    <= 4'd0;
                        rx_bit_in_byte <= 3'd7;
                    end else if (tx_start && rx_s) begin
                        // Start transmitting SOF (dominant 0)
                        state            <= ST_TX_SOF;
                        bit_cnt          <= '0;
                        tx_out_reg       <= 1'b0;
                        last_bit         <= 1'b0;
                        same_cnt         <= 3'd1;
                        crc_reg          <= crc15_next(15'd0, 1'b0);
                        tx_hdr_shift     <= {tx_id, 3'b000, tx_dlc_clamped};
                        dlc_latched      <= tx_dlc_clamped;
                        tx_data_buf      <= tx_data;
                        tx_byte_idx      <= 4'd0;
                        tx_bit_in_byte   <= 3'd7;
                        tx_ack_ok        <= 1'b0;
                        field_idx        <= 6'd0;
                    end
                end

                // =============================================================
                // TRANSMIT PATH
                // =============================================================
                ST_TX_SOF: begin
                    if (bit_end) begin
                        bit_cnt    <= '0;
                        tx_out_reg <= tx_hdr_shift[17];
                        if (tx_hdr_shift[17] == last_bit) begin
                            same_cnt <= same_cnt + 3'd1;
                        end else begin
                            last_bit <= tx_hdr_shift[17];
                            same_cnt <= 3'd1;
                        end
                        crc_reg      <= crc15_next(crc_reg, tx_hdr_shift[17]);
                        tx_hdr_shift <= {tx_hdr_shift[16:0], 1'b0};
                        field_idx    <= 6'd1; // 1 of 18 header bits now on bus
                        state        <= ST_TX_HDR;
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_TX_HDR: begin
                    if (bit_end) begin
                        bit_cnt <= '0;
                        if (same_cnt == 3'd5) begin
                            // Insert opposite stuff bit
                            tx_out_reg <= ~last_bit;
                            last_bit   <= ~last_bit;
                            same_cnt   <= 3'd1;
                        end else if (field_idx < 6'd18) begin
                            tx_out_reg <= tx_hdr_shift[17];
                            if (tx_hdr_shift[17] == last_bit) begin
                                same_cnt <= same_cnt + 3'd1;
                            end else begin
                                last_bit <= tx_hdr_shift[17];
                                same_cnt <= 3'd1;
                            end
                            crc_reg      <= crc15_next(crc_reg, tx_hdr_shift[17]);
                            tx_hdr_shift <= {tx_hdr_shift[16:0], 1'b0};
                            field_idx    <= field_idx + 6'd1;
                        end else if (dlc_latched != 4'd0) begin
                            // First data bit
                            tx_out_reg <= tx_cur_data_bit;
                            if (tx_cur_data_bit == last_bit) begin
                                same_cnt <= same_cnt + 3'd1;
                            end else begin
                                last_bit <= tx_cur_data_bit;
                                same_cnt <= 3'd1;
                            end
                            crc_reg        <= crc15_next(crc_reg, tx_cur_data_bit);
                            tx_bit_in_byte <= 3'd6;
                            field_idx      <= 6'd1;
                            state          <= ST_TX_DATA;
                        end else begin
                            // Zero-length payload -> jump straight to CRC
                            tx_out_reg   <= crc_reg[14];
                            if (crc_reg[14] == last_bit) begin
                                same_cnt <= same_cnt + 3'd1;
                            end else begin
                                last_bit <= crc_reg[14];
                                same_cnt <= 3'd1;
                            end
                            tx_crc_shift <= {crc_reg[13:0], 1'b0};
                            field_idx    <= 6'd1;
                            state        <= ST_TX_CRC;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_TX_DATA: begin
                    if (bit_end) begin
                        bit_cnt <= '0;
                        if (same_cnt == 3'd5) begin
                            tx_out_reg <= ~last_bit;
                            last_bit   <= ~last_bit;
                            same_cnt   <= 3'd1;
                        end else if (tx_byte_idx < dlc_latched) begin
                            tx_out_reg <= tx_cur_data_bit;
                            if (tx_cur_data_bit == last_bit) begin
                                same_cnt <= same_cnt + 3'd1;
                            end else begin
                                last_bit <= tx_cur_data_bit;
                                same_cnt <= 3'd1;
                            end
                            crc_reg <= crc15_next(crc_reg, tx_cur_data_bit);
                            if (tx_bit_in_byte == 3'd0) begin
                                tx_bit_in_byte <= 3'd7;
                                tx_byte_idx    <= tx_byte_idx + 4'd1;
                            end else begin
                                tx_bit_in_byte <= tx_bit_in_byte - 3'd1;
                            end
                        end else begin
                            // Finished data -> emit first CRC bit
                            tx_out_reg <= crc_reg[14];
                            if (crc_reg[14] == last_bit) begin
                                same_cnt <= same_cnt + 3'd1;
                            end else begin
                                last_bit <= crc_reg[14];
                                same_cnt <= 3'd1;
                            end
                            tx_crc_shift <= {crc_reg[13:0], 1'b0};
                            field_idx    <= 6'd1;
                            state        <= ST_TX_CRC;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_TX_CRC: begin
                    if (bit_end) begin
                        bit_cnt <= '0;
                        if (same_cnt == 3'd5) begin
                            tx_out_reg <= ~last_bit;
                            last_bit   <= ~last_bit;
                            same_cnt   <= 3'd1;
                        end else if (field_idx < 6'd15) begin
                            tx_out_reg <= tx_crc_shift[14];
                            if (tx_crc_shift[14] == last_bit) begin
                                same_cnt <= same_cnt + 3'd1;
                            end else begin
                                last_bit <= tx_crc_shift[14];
                                same_cnt <= 3'd1;
                            end
                            tx_crc_shift <= {tx_crc_shift[13:0], 1'b0};
                            field_idx    <= field_idx + 6'd1;
                        end else begin
                            // Enter fixed unstuffed fields:
                            // idx 0: CRC delim (1), idx 1: ACK slot (1, sample RX),
                            // idx 2: ACK delim (1), idx 3..9: EOF (7x 1)
                            tx_out_reg       <= 1'b1;
                            field_idx        <= 6'd0;
                            state            <= ST_TX_FIXED;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_TX_FIXED: begin
                    tx_out_reg <= 1'b1;
                    if (sample_pt && (field_idx == 6'd1)) begin
                        // Dominant 0 on bus during ACK slot means a receiver ACKed
                        tx_ack_ok <= ~rx_s;
                    end
                    if (bit_end) begin
                        bit_cnt <= '0;
                        if (field_idx == 6'd9) begin
                            tx_done   <= 1'b1;
                            field_idx <= 6'd0;
                            state     <= ST_IFS;
                        end else begin
                            field_idx <= field_idx + 6'd1;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                // =============================================================
                // RECEIVE PATH
                // =============================================================
                ST_RX_SOF: begin
                    if (sample_pt) begin
                        if (!rx_s) begin
                            last_bit <= 1'b0;
                            same_cnt <= 3'd1;
                            crc_reg  <= crc15_next(15'd0, 1'b0);
                        end else begin
                            // SOF glitch -> return to idle
                            state <= ST_IDLE;
                        end
                    end
                    if (bit_end) begin
                        bit_cnt   <= '0;
                        field_idx <= 6'd0;
                        state     <= ST_RX_HDR;
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_RX_HDR: begin
                    if (sample_pt) begin
                        if (same_cnt == 3'd5) begin
                            if (rx_s == last_bit) begin
                                rx_err_pulse <= 1'b1;
                                field_idx    <= 6'd0;
                                state        <= ST_IFS;
                            end else begin
                                last_bit <= rx_s;
                                same_cnt <= 3'd1;
                            end
                        end else begin
                            if (rx_s == last_bit) begin
                                same_cnt <= same_cnt + 3'd1;
                            end else begin
                                last_bit <= rx_s;
                                same_cnt <= 3'd1;
                            end
                            crc_reg      <= crc15_next(crc_reg, rx_s);
                            rx_hdr_shift <= {rx_hdr_shift[16:0], rx_s};
                            field_idx    <= field_idx + 6'd1;
                        end
                    end
                    if (bit_end) begin
                        bit_cnt <= '0;
                        if (field_idx == 6'd18) begin
                            // Header complete: {ID[10:0], RTR, IDE, r0, DLC[3:0]}
                            dlc_latched <= (rx_hdr_shift[3:0] > 4'd8) ? 4'd8 : rx_hdr_shift[3:0];
                            field_idx   <= 6'd0;
                            if (rx_hdr_shift[3:0] != 4'd0) begin
                                rx_byte_idx    <= 4'd0;
                                rx_bit_in_byte <= 3'd7;
                                state          <= ST_RX_DATA;
                            end else begin
                                state <= ST_RX_CRC;
                            end
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_RX_DATA: begin
                    if (sample_pt) begin
                        if (same_cnt == 3'd5) begin
                            if (rx_s == last_bit) begin
                                rx_err_pulse <= 1'b1;
                                field_idx    <= 6'd0;
                                state        <= ST_IFS;
                            end else begin
                                last_bit <= rx_s;
                                same_cnt <= 3'd1;
                            end
                        end else begin
                            if (rx_s == last_bit) begin
                                same_cnt <= same_cnt + 3'd1;
                            end else begin
                                last_bit <= rx_s;
                                same_cnt <= 3'd1;
                            end
                            crc_reg <= crc15_next(crc_reg, rx_s);
                            rx_data_buf[{rx_byte_idx[2:0], rx_bit_in_byte}] <= rx_s;
                            if (rx_bit_in_byte == 3'd0) begin
                                rx_bit_in_byte <= 3'd7;
                                rx_byte_idx    <= rx_byte_idx + 4'd1;
                            end else begin
                                rx_bit_in_byte <= rx_bit_in_byte - 3'd1;
                            end
                        end
                    end
                    if (bit_end) begin
                        bit_cnt <= '0;
                        if (rx_byte_idx == dlc_latched) begin
                            field_idx <= 6'd0;
                            state     <= ST_RX_CRC;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_RX_CRC: begin
                    if (sample_pt) begin
                        if (same_cnt == 3'd5) begin
                            if (rx_s == last_bit) begin
                                rx_err_pulse <= 1'b1;
                                field_idx    <= 6'd0;
                                state        <= ST_IFS;
                            end else begin
                                last_bit <= rx_s;
                                same_cnt <= 3'd1;
                            end
                        end else begin
                            if (rx_s == last_bit) begin
                                same_cnt <= same_cnt + 3'd1;
                            end else begin
                                last_bit <= rx_s;
                                same_cnt <= 3'd1;
                            end
                            rx_crc_rx <= {rx_crc_rx[13:0], rx_s};
                            field_idx <= field_idx + 6'd1;
                        end
                    end
                    if (bit_end) begin
                        bit_cnt <= '0;
                        if (field_idx == 6'd15) begin
                            rx_crc_ok <= (rx_crc_rx == crc_reg);
                            state     <= ST_RX_CRC_DEL;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_RX_CRC_DEL: begin
                    if (sample_pt && !rx_s) begin
                        rx_err_pulse <= 1'b1;
                        rx_crc_ok    <= 1'b0;
                    end
                    if (bit_end) begin
                        bit_cnt    <= '0;
                        // Drive dominant ACK during ACK slot if CRC & delimiter matched
                        tx_out_reg <= ~rx_crc_ok;
                        state      <= ST_RX_ACK;
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_RX_ACK: begin
                    if (bit_end) begin
                        bit_cnt    <= '0;
                        tx_out_reg <= 1'b1; // Release ACK before ACK delimiter
                        field_idx  <= 6'd0;
                        if (rx_crc_ok) begin
                            rx_id    <= rx_hdr_shift[17:7];
                            rx_dlc   <= dlc_latched;
                            rx_data  <= rx_data_buf;
                            rx_valid <= 1'b1;
                        end else begin
                            rx_err_pulse <= 1'b1;
                        end
                        state <= ST_RX_EOF;
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_RX_EOF: begin
                    // ACK delimiter (1 bit) + EOF (7 bits) = 8 recessive bits
                    tx_out_reg <= 1'b1;
                    if (bit_end) begin
                        bit_cnt <= '0;
                        if (field_idx == 6'd7) begin
                            field_idx <= 6'd0;
                            state     <= ST_IFS;
                        end else begin
                            field_idx <= field_idx + 6'd1;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                ST_IFS: begin
                    // 3-bit Interframe Space (recessive)
                    tx_out_reg <= 1'b1;
                    if (bit_end) begin
                        bit_cnt <= '0;
                        if (field_idx == 6'd2) begin
                            state <= ST_IDLE;
                        end else begin
                            field_idx <= field_idx + 6'd1;
                        end
                    end else begin
                        bit_cnt <= bit_cnt + 1'b1;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
