// MIT License. See LICENSE for details.
// Transfer one frozen 12 KiB snapshot to 24 sequential CMD24 requests.
// The caller supplies a reserved, in-range LBA and a one-cycle start pulse.
// Reset both domains together with the SD subsystem. Reinitialize on error.
module sd_snapshot_stream (
    input wire ram_clk_i, ram_rst_i,
    output wire freeze_o,
    input wire frozen_i,
    output wire snapshot_rd_o,
    output reg [13:0] snapshot_addr_o,
    input wire [7:0] snapshot_data_i,
    input wire snapshot_valid_i,

    input wire sd_clk_i, sd_rst_i, start_i,
    input wire [31:0] base_i,
    output wire busy_o,
    output reg done_o,
    output reg [3:0] error_o,

    output wire writer_start_o,
    output reg [31:0] block_o,
    output wire [7:0] data_o,
    output wire valid_o,
    input wire ready_i, writer_done_i,
    input wire [3:0] writer_error_i
);
    localparam [2:0] IDLE=0, FREEZE=1, START=2, SEND=3, RELEASE=4, FAILED=5;
    reg [2:0] state_r;
    reg [4:0] sector_r;
    reg freeze_r, ack_r;
    reg pending_r, full_r;
    reg [7:0] held_r;
    (* ASYNC_REG = "TRUE" *) reg [1:0] freeze_sync_r, ack_sync_r;
    (* ASYNC_REG = "TRUE" *) reg [1:0] full_sync_r, frozen_sync_r;
    // Hold the entire byte stable from full assertion until returned ACK.
    // Allow two data sampling stages before consuming the synchronized flag.
    (* ASYNC_REG = "TRUE" *) reg [7:0] sample_r, byte_r;
    reg full_delayed_r;

    assign freeze_o = freeze_sync_r[1];
    assign snapshot_rd_o = !ram_rst_i && freeze_o && frozen_i &&
        !pending_r && !full_r && !ack_sync_r[1] && snapshot_addr_o < 14'h3000;

    always @(posedge ram_clk_i) begin
        if (ram_rst_i) begin
            freeze_sync_r <= 0;
            ack_sync_r <= 0;
        end else begin
            freeze_sync_r <= {freeze_sync_r[0],freeze_r};
            ack_sync_r <= {ack_sync_r[0],ack_r};
        end
        if (ram_rst_i || !freeze_o || !frozen_i) begin
            snapshot_addr_o <= 0;
            pending_r <= 0;
            full_r <= 0;
            held_r <= 0;
        end else if (snapshot_rd_o)
            pending_r <= 1;
        else if (pending_r && snapshot_valid_i) begin
            pending_r <= 0;
            held_r <= snapshot_data_i;
            full_r <= 1;
        end else if (full_r && ack_sync_r[1]) begin
            full_r <= 0;
            snapshot_addr_o <= snapshot_addr_o + 1'b1;
        end
    end

    assign writer_start_o = state_r == START;
    assign data_o = byte_r;
    assign valid_o = state_r == SEND && full_sync_r[1] && full_delayed_r && !ack_r;
    assign busy_o = state_r != IDLE && state_r != FAILED;

    always @(posedge sd_clk_i) begin
        if (sd_rst_i) begin
            frozen_sync_r <= 0;
            full_sync_r <= 0;
            sample_r <= 0;
            byte_r <= 0;
            full_delayed_r <= 0;
            ack_r <= 0;
        end else begin
            frozen_sync_r <= {frozen_sync_r[0],frozen_i};
            full_sync_r <= {full_sync_r[0],full_r};
            sample_r <= held_r;
            byte_r <= sample_r;
            full_delayed_r <= full_sync_r[1];
            if (!full_sync_r[1]) ack_r <= 0;
            else if (valid_o && ready_i) ack_r <= 1;
        end
    end

    always @(posedge sd_clk_i) begin
        if (sd_rst_i) begin
            state_r <= IDLE;
            sector_r <= 0;
            block_o <= 0;
            done_o <= 0;
            error_o <= 0;
            freeze_r <= 0;
        end else begin
            done_o <= 0;
            case (state_r)
                IDLE: if (start_i) begin
                    block_o <= base_i;
                    sector_r <= 0;
                    freeze_r <= 1;
                    state_r <= FREEZE;
                end
                FREEZE: if (frozen_sync_r[1]) state_r <= START;
                START: state_r <= SEND;
                SEND: if (writer_done_i) begin
                    if (writer_error_i != 0 || sector_r == 23) begin
                        error_o <= writer_error_i;
                        freeze_r <= 0;
                        state_r <= RELEASE;
                    end else begin
                        sector_r <= sector_r + 1'b1;
                        block_o <= block_o + 1'b1;
                        state_r <= START;
                    end
                end
                RELEASE: if (!frozen_sync_r[1] && !full_sync_r[1] && !ack_r) begin
                    done_o <= 1;
                    state_r <= error_o == 0 ? IDLE : FAILED;
                end
                FAILED: state_r <= FAILED;
                default: begin
                    freeze_r <= 0;
                    state_r <= FAILED;
                end
            endcase
        end
    end
endmodule
