module top #(
    parameter int unsigned HALF_PERIOD     = 25_000_000 // 1 Hz blink @ 50 MHz
`ifdef ENABLE_DEBUG
    ,parameter int unsigned DBG_CLK_FREQ_HZ = 50_000_000
    ,parameter int unsigned DBG_BAUD_RATE   = 115_200
`endif
) (
    input  logic clk,
`ifdef ENABLE_DEBUG
    input  logic uart_rx,
    output logic uart_tx,
`endif
    output logic led
);
    localparam int CNT_W = (HALF_PERIOD > 1) ? $clog2(HALF_PERIOD) : 1;

    logic             rst_n;
    logic [CNT_W-1:0] cnt;
    logic             led_reg;

    por_reset #(
        .HOLD_CYCLES (16)
    ) u_por (
        .clk   (clk),
        .rst_n (rst_n)
    );

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt     <= '0;
            led_reg <= 1'b0;
        end else if (cnt == CNT_W'(HALF_PERIOD - 1)) begin
            cnt     <= '0;
            led_reg <= ~led_reg;
        end else begin
            cnt <= cnt + 1'b1;
        end
    end

`ifdef ENABLE_DEBUG
    `include "reg_map.svh"
    localparam logic [31:0] VERSION   = 32'h0001_0000; // 1.0.0
    localparam int          ILA_DEPTH = 512;

    logic        dbg_wr_en;
    logic        dbg_rd_en;
    logic [7:0]  dbg_addr;
    logic [31:0] dbg_wdata;
    logic [31:0] dbg_rdata;

    logic        led_override_en;
    logic        led_override_val;
    logic [31:0] toggle_cnt;
    logic [31:0] scratch_reg;

    // On-chip BSRAM Logic Analyzer signals
    logic        ila_arm;
    logic        ila_force_trig;
    logic        ila_reset_rd;
    logic [31:0] ila_trig_mask;
    logic [31:0] ila_trig_val;
    logic        ila_rd_pop;
    logic [31:0] ila_rd_data;
    logic [1:0]  ila_state;
    logic        ila_done;
    logic [31:0] ila_probe;

    logic [31:0] cnt_ext;
    assign cnt_ext   = {{(32 - CNT_W){1'b0}}, cnt};
    // Probe bit mapping matches "ila_probes" in regs.json
    assign ila_probe = {toggle_cnt[3:0], led_override_en, led_reg, led, cnt_ext[24:0]};

    assign ila_arm        = dbg_wr_en && (dbg_addr == REG_ILA_CTRL) && dbg_wdata[0];
    assign ila_force_trig = dbg_wr_en && (dbg_addr == REG_ILA_CTRL) && dbg_wdata[1];
    assign ila_reset_rd   = dbg_wr_en && (dbg_addr == REG_ILA_CTRL) && dbg_wdata[2];
    assign ila_rd_pop     = dbg_rd_en && (dbg_addr == REG_ILA_DATA);

    debug_ila #(
        .DEPTH (ILA_DEPTH)
    ) u_ila (
        .clk            (clk),
        .rst_n          (rst_n),
        .probe          (ila_probe),
        .arm_pulse      (ila_arm),
        .force_trig     (ila_force_trig),
        .reset_rd_pulse (ila_reset_rd),
        .trig_mask      (ila_trig_mask),
        .trig_val       (ila_trig_val),
        .rd_pop         (ila_rd_pop),
        .rd_data        (ila_rd_data),
        .ila_state      (ila_state),
        .ila_done       (ila_done)
    );

    uart_reg_bridge #(
        .CLK_FREQ_HZ (DBG_CLK_FREQ_HZ),
        .BAUD_RATE   (DBG_BAUD_RATE)
    ) u_dbg (
        .clk       (clk),
        .rst_n     (rst_n),
        .uart_rx_i (uart_rx),
        .uart_tx_o (uart_tx),
        .bus_wr_en (dbg_wr_en),
        .bus_rd_en (dbg_rd_en),
        .bus_addr  (dbg_addr),
        .bus_wdata (dbg_wdata),
        .bus_rdata (dbg_rdata)
    );

    // Track autonomous blink toggles for live telemetry
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            toggle_cnt <= 32'd0;
        end else if (cnt == CNT_W'(HALF_PERIOD - 1)) begin
            toggle_cnt <= toggle_cnt + 32'd1;
        end
    end

    // Register writes (addresses generated from regs.json)
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            led_override_val <= 1'b0;
            led_override_en  <= 1'b0;
            scratch_reg      <= 32'd0;
            ila_trig_mask    <= 32'd0;
            ila_trig_val     <= 32'd0;
        end else if (dbg_wr_en) begin
            case (dbg_addr)
                REG_LED_CTRL: begin
                    led_override_val <= dbg_wdata[0];
                    led_override_en  <= dbg_wdata[1];
                end
                REG_SCRATCH:       scratch_reg   <= dbg_wdata;
                REG_ILA_TRIG_MASK: ila_trig_mask <= dbg_wdata;
                REG_ILA_TRIG_VAL:  ila_trig_val  <= dbg_wdata;
                default: ;
            endcase
        end
    end

    // Register reads (synchronous; matches ST_RD_WAIT in uart_reg_bridge)
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            dbg_rdata <= 32'd0;
        end else if (dbg_rd_en) begin
            case (dbg_addr)
                REG_DESIGN_ID:     dbg_rdata <= REG_DESIGN_ID_VAL;
                REG_VERSION:       dbg_rdata <= VERSION;
                REG_STATUS:        dbg_rdata <= {30'd0, led_override_en, led};
                REG_LED_CTRL:      dbg_rdata <= {30'd0, led_override_en, led_override_val};
                REG_COUNTER:       dbg_rdata <= cnt_ext;
                REG_TOGGLES:       dbg_rdata <= toggle_cnt;
                REG_SCRATCH:       dbg_rdata <= scratch_reg;
                REG_ILA_STATUS:    dbg_rdata <= {16'd0, 12'(ILA_DEPTH), 1'b0, ila_done, ila_state};
                REG_ILA_TRIG_MASK: dbg_rdata <= ila_trig_mask;
                REG_ILA_TRIG_VAL:  dbg_rdata <= ila_trig_val;
                REG_ILA_DATA:      dbg_rdata <= ila_rd_data;
                default:           dbg_rdata <= 32'h0000_0000;
            endcase
        end
    end

    assign led = led_override_en ? led_override_val : led_reg;
`else
    assign led = led_reg;
`endif
endmodule
