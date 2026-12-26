// On-chip BSRAM Logic Analyzer (ILA) for the universal UART debug bridge.
// Included only when DEBUG=1 (compiles to 0 LUTs / 0 BSRAMs with DEBUG=0).
//
// Features:
//   - Infers GW5A Simple Dual-Port BSRAM (512 x 32-bit -> 2 of 56 BSRAMs)
//   - 25% pre-trigger ring buffer + 75% post-trigger capture at full clk rate
//   - Masked value trigger: (probe & trig_mask) == (trig_val & trig_mask)
//     (set trig_mask = 0 or force_trig = 1 for immediate capture)
//   - Auto-incrementing readout port for fast dumping via tools/fpga_dbg.py
module debug_ila #(
    parameter int DEPTH = 512
) (
    input  logic        clk,
    input  logic        rst_n,

    // 32-bit internal signals to sample every clock cycle
    input  logic [31:0] probe,

    // Register-bridge control interface
    input  logic        arm_pulse,      // Start capture (resets buffer & read ptr)
    input  logic        force_trig,     // Force immediate trigger while armed
    input  logic        reset_rd_pulse, // Rewind read pointer to sample 0
    input  logic [31:0] trig_mask,
    input  logic [31:0] trig_val,
    input  logic        rd_pop,         // 1-cycle pulse when host reads ila_data

    output logic [31:0] rd_data,        // Pre-fetched current sample
    output logic [1:0]  ila_state,      // 0=IDLE, 1=ARMED, 2=POST, 3=DONE
    output logic        ila_done
);
    localparam int ADDR_W      = $clog2(DEPTH);
    localparam int PRE_SAMPLES = DEPTH / 4;
    localparam int POST_COUNT  = DEPTH - PRE_SAMPLES;

    typedef enum logic [1:0] {
        ST_IDLE  = 2'd0,
        ST_ARMED = 2'd1,
        ST_POST  = 2'd2,
        ST_DONE  = 2'd3
    } state_t;

    state_t            state;
    logic [ADDR_W-1:0] wr_ptr;
    logic [ADDR_W-1:0] pre_cnt;
    logic [ADDR_W-1:0] post_cnt;
    logic [ADDR_W-1:0] rd_idx;

    // Simple Dual-Port BSRAM (no async reset so Yosys infers GW5A SDPB)
    logic [31:0]       mem [0:DEPTH-1];
    logic              mem_we;
    logic [ADDR_W-1:0] rd_addr;
    logic [31:0]       mem_rdata;

    assign mem_we  = (state == ST_ARMED) || (state == ST_POST);
    // When capture finishes, wr_ptr points to the oldest sample in the ring buffer.
    assign rd_addr = wr_ptr + rd_idx;

    always_ff @(posedge clk) begin
        if (mem_we) begin
            mem[wr_ptr] <= probe;
        end
    end

    always_ff @(posedge clk) begin
        mem_rdata <= mem[rd_addr];
    end

    assign rd_data   = mem_rdata;
    assign ila_state = state;
    assign ila_done  = (state == ST_DONE);

    logic trig_match;
    assign trig_match = force_trig || ((probe & trig_mask) == (trig_val & trig_mask));

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state    <= ST_IDLE;
            wr_ptr   <= '0;
            pre_cnt  <= '0;
            post_cnt <= '0;
            rd_idx   <= '0;
        end else if (arm_pulse) begin
            state    <= ST_ARMED;
            wr_ptr   <= '0;
            pre_cnt  <= '0;
            post_cnt <= '0;
            rd_idx   <= '0;
        end else begin
            case (state)
                ST_IDLE: begin
                    if (reset_rd_pulse) begin
                        rd_idx <= '0;
                    end
                end

                ST_ARMED: begin
                    wr_ptr <= wr_ptr + 1'b1;
                    if (pre_cnt < ADDR_W'(PRE_SAMPLES)) begin
                        pre_cnt <= pre_cnt + 1'b1;
                    end else if (trig_match) begin
                        post_cnt <= '0;
                        state    <= ST_POST;
                    end
                end

                ST_POST: begin
                    wr_ptr <= wr_ptr + 1'b1;
                    if (post_cnt == ADDR_W'(POST_COUNT - 1)) begin
                        rd_idx <= '0;
                        state  <= ST_DONE;
                    end else begin
                        post_cnt <= post_cnt + 1'b1;
                    end
                end

                ST_DONE: begin
                    if (reset_rd_pulse) begin
                        rd_idx <= '0;
                    end else if (rd_pop) begin
                        rd_idx <= rd_idx + 1'b1;
                    end
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
