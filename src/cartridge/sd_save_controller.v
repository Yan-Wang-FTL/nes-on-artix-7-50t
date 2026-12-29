// MIT License. See LICENSE for details.
// Alternate physical saves. Require a fresh switch cycle for each write.
// Advance only after the entire transaction, including the commit, succeeds.
module sd_save_controller #(
    parameter integer FILTER_CYCLES = 500000
) (
    input wire clk_i, rst_i, boot_i, button_i, enable_i, present_i,
    input wire allowed_i, first_b_i,
    input wire [7:0] first_seq_i,
    input wire [7:0] slot_i,
    input wire [31:0] rom_crc_i,
    input wire ram_clk_i, ram_rst_i, ram_ready_i, frozen_i,
    output wire freeze_o, rd_o,
    output wire [13:0] addr_o,
    input wire [7:0] q_i,
    input wire q_valid_i,
    output wire [7:0] status_o,
    output wire launch_o, valid_o,
    output wire [31:0] block_o,
    output wire [7:0] data_o,
    input wire ready_i, done_i, writer_busy_i,
    input wire [3:0] error_i
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] btn_r, enable_r, present_r, ready_r, reset_r;
    always @(posedge clk_i) begin
        if (rst_i) begin
            btn_r <= 3;
            enable_r <= 3;
            present_r <= 0;
            ready_r <= 0;
            reset_r <= 3;
        end else begin
            btn_r <= {btn_r[0],button_i};
            enable_r <= {enable_r[0],enable_i};
            present_r <= {present_r[0],present_i};
            ready_r <= {ready_r[0],ram_ready_i};
            reset_r <= {reset_r[0],ram_rst_i};
        end
    end

    localparam [2:0] LOCKED=0, OFF_SEEN=1, ARMED=2, RUN=3, PASS=4, ERROR=5;
    reg [2:0] state_r;
    reg [18:0] timer_r;
    reg [3:0] failure_r;
    reg removed_r, saved_r, last_b_r;
    reg [7:0] last_seq_r;
    wire target_b_w = saved_r ? !last_b_r : first_b_i;
    wire [7:0] seq_w = saved_r ? last_seq_r + 8'd1 : first_seq_i;
    wire elapsed_w = timer_r == FILTER_CYCLES-1;
    wire eligible_w = boot_i && allowed_i && present_r[1] && !removed_r &&
                      !reset_r[1] && ready_r[1] && !writer_busy_i;
    wire start_w = state_r == ARMED && eligible_w && enable_r[1] && btn_r[1] && elapsed_w;
    wire complete_w, request_w;
    wire [3:0] result_w;
    // Do not redirect writes after card removal. Require a fresh boot scan.
    always @(posedge clk_i) begin
        if (rst_i) removed_r <= 0;
        else if (boot_i && !present_r[1]) removed_r <= 1;
    end

    always @(posedge clk_i) begin
        if (rst_i) begin
            state_r <= LOCKED;
            timer_r <= 0;
            failure_r <= 0;
            saved_r <= 0;
            last_b_r <= 0;
            last_seq_r <= 0;
        end else begin
            timer_r <= 0;
            case (state_r)
                LOCKED: if (eligible_w && !enable_r[1] && !btn_r[1]) begin
                    if (elapsed_w) state_r <= OFF_SEEN;
                    else timer_r <= timer_r + 1'b1;
                end
                OFF_SEEN: begin
                    if (!eligible_w || btn_r[1]) state_r <= LOCKED;
                    else if (enable_r[1]) begin
                        if (elapsed_w) state_r <= ARMED;
                        else timer_r <= timer_r + 1'b1;
                    end
                end
                ARMED: begin
                    if (!eligible_w || !enable_r[1]) state_r <= LOCKED;
                    else if (start_w) state_r <= RUN;
                    else if (btn_r[1]) timer_r <= timer_r + 1'b1;
                end
                // Once started, switch changes cannot truncate the transaction.
                RUN: begin
                    if (removed_r || !present_r[1] || reset_r[1]) begin
                        failure_r <= 4'he;
                        state_r <= ERROR;
                    end else if (complete_w) begin
                        failure_r <= result_w;
                        if (result_w == 0) begin
                            saved_r <= 1;
                            last_b_r <= target_b_w;
                            last_seq_r <= seq_w;
                        end
                        state_r <= result_w == 0 ? PASS : ERROR;
                    end
                end
                PASS: if (!enable_r[1] && !btn_r[1]) state_r <= LOCKED;
                ERROR: state_r <= ERROR;
                default: state_r <= LOCKED;
            endcase
        end
    end

    assign launch_o = request_w && state_r == RUN && present_r[1] && !removed_r && !reset_r[1];
    assign status_o = {state_r == ARMED, state_r == RUN, state_r == PASS,
                       state_r == ERROR, (state_r == PASS ? {3'b000,last_b_r} : failure_r)};

    sd_snapshot_stream stream (
        .ram_clk_i(ram_clk_i), .ram_rst_i(ram_rst_i), .freeze_o(freeze_o),
        .frozen_i(frozen_i), .snapshot_rd_o(rd_o), .snapshot_addr_o(addr_o),
        .snapshot_data_i(q_i), .snapshot_valid_i(q_valid_i),
        .sd_clk_i(clk_i), .sd_rst_i(rst_i || !boot_i || reset_r[1] || removed_r),
        .start_i(start_w), .target_valid_i(allowed_i), .target_b_i(target_b_w),
        .slot_i(slot_i), .seq_i(seq_w), .rom_crc_i(rom_crc_i),
        .busy_o(), .done_o(complete_w), .error_o(result_w),
        .writer_start_o(request_w), .block_o(block_o), .data_o(data_o),
        .valid_o(valid_o), .ready_i(ready_i), .writer_done_i(done_i), .writer_error_i(error_i)
    );
endmodule
