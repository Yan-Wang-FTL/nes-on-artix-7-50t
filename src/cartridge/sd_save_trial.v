// MIT License. See LICENSE for details.
// Board exercise only. The local sink has no connection to the SPI pins.
module sd_save_trial #(
    parameter integer FILTER_CYCLES = 500000
) (
    input wire clk_i, rst_i, boot_i, button_i,
    input wire allowed_i, first_b_i,
    input wire [7:0] slot_i, first_seq_i,
    input wire [31:0] rom_crc_i,
    input wire ram_clk_i, ram_rst_i, ram_ready_i, frozen_i,
    output wire freeze_o, rd_o,
    output wire [13:0] addr_o,
    input wire [7:0] q_i,
    input wire q_valid_i,
    output wire [7:0] status_o, seq_o
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] button_sync_r, ready_sync_r;
    (* ASYNC_REG = "TRUE" *) reg [1:0] reset_sync_r;
    always @(posedge clk_i) begin
        if (rst_i || !boot_i) begin
            button_sync_r <= 0;
            ready_sync_r <= 0;
            reset_sync_r <= 3;
        end else begin
            button_sync_r <= {button_sync_r[0],button_i};
            ready_sync_r <= {ready_sync_r[0],ram_ready_i};
            reset_sync_r <= {reset_sync_r[0],ram_rst_i};
        end
    end
    wire reset_w = rst_i || !boot_i || reset_sync_r[1];
    wire busy_w, done_w, launch_w, valid_w;
    wire [3:0] error_w;
    wire [31:0] block_w;
    wire [7:0] data_w;
    reg target_b_r, last_b_r, pass_r, fail_r, armed_r;
    reg [7:0] seq_r;
    reg [2:0] count_r;
    reg [18:0] filter_r;
    wire ready_w = !reset_w && allowed_i && ready_sync_r[1] && !busy_w && !done_w && !fail_r;
    // Require a stable release after boot and after every transaction.
    wire start_w = ready_w && armed_r && button_sync_r[1] && filter_r == FILTER_CYCLES-1;
    always @(posedge clk_i) begin
        if (!ready_w || start_w) begin
            filter_r <= 0;
            armed_r <= 0;
        end else if (button_sync_r[1] != armed_r)
            filter_r <= 0;
        else if (filter_r == FILTER_CYCLES-1) begin
            armed_r <= 1;
            filter_r <= 0;
        end else filter_r <= filter_r + 1'b1;
    end

    reg active_r, ack_r, bad_r;
    reg [8:0] index_r;
    reg [4:0] sector_r;
    wire commit_w = sector_r == 24;
    wire [31:0] expected_lba_w = {12'd0,slot_i,5'b11111,target_b_r,
                                  commit_w ? 6'd63 : {1'b0,sector_r}};
    wire take_w = valid_w && active_r;
    wire [31:0] check_w;
    // Recompute from accepted bytes and check the four serialized CRC bytes.
    sd_save_crc32 verify (
        .clk_i(clk_i), .rst_i(reset_w), .clear_i(start_w),
        .valid_i(take_w && (!commit_w || (index_r >= 500 && index_r < 508))),
        .data_i(data_w), .crc_o(check_w)
    );
    always @(posedge clk_i) begin
        if (reset_w || start_w) begin
            sector_r <= 0;
            index_r <= 0;
            active_r <= 0;
            ack_r <= 0;
            bad_r <= 0;
        end else begin
            ack_r <= 0;
            if (launch_w) begin
                active_r <= 1;
                index_r <= 0;
                if (block_w != expected_lba_w || sector_r > 24) bad_r <= 1;
            end
            if (take_w) begin
                if (commit_w && index_r >= 508 &&
                    data_w != check_w[index_r[1:0]*8 +: 8]) bad_r <= 1;
                index_r <= index_r + 1'b1;
                if (index_r == 511) begin
                    active_r <= 0;
                    ack_r <= 1;
                    sector_r <= sector_r + 1'b1;
                end
            end
        end
    end
    sd_snapshot_stream stream (
        .ram_clk_i(ram_clk_i), .ram_rst_i(ram_rst_i), .freeze_o(freeze_o),
        .frozen_i(frozen_i), .snapshot_rd_o(rd_o), .snapshot_addr_o(addr_o),
        .snapshot_data_i(q_i), .snapshot_valid_i(q_valid_i),
        .sd_clk_i(clk_i), .sd_rst_i(reset_w), .start_i(start_w),
        .target_valid_i(allowed_i), .target_b_i(target_b_r), .slot_i(slot_i),
        .seq_i(seq_r), .rom_crc_i(rom_crc_i), .busy_o(busy_w),
        .done_o(done_w), .error_o(error_w), .writer_start_o(launch_w),
        .block_o(block_w), .data_o(data_w), .valid_o(valid_w),
        .ready_i(active_r), .writer_done_i(ack_r), .writer_error_i(bad_r ? 4'hf : 4'd0)
    );
    always @(posedge clk_i) begin
        if (reset_w) begin
            target_b_r <= first_b_i;
            seq_r <= first_seq_i;
            count_r <= 0;
            last_b_r <= 0;
            pass_r <= 0;
            fail_r <= 0;
        end else if (start_w) pass_r <= 0;
        else if (done_w) begin
            if (error_w != 0 || sector_r != 25) fail_r <= 1;
            else begin
                pass_r <= 1;
                last_b_r <= target_b_r;
                count_r <= count_r + 1'b1;
                target_b_r <= !target_b_r;
                seq_r <= seq_r + 1'b1;
            end
        end
    end
    assign status_o = {ready_w,busy_w,pass_r,fail_r,last_b_r,count_r};
    assign seq_o = seq_r;
endmodule
