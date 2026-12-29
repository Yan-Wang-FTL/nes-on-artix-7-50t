// MIT License. See LICENSE for details.
// Combinational A/B selection for one 2 MiB game slot. No SD commands.
// slot_i is the latched, bit-reversed boot slot, never the live switches.
// Assert scan_ok_i only after both copies were inspected without I/O errors.
// A valid copy has a matching ROM ID, a valid record and a verified payload.
module sd_save_layout (
    input  wire [7:0] slot_i,
    input  wire       scan_ok_i,
    input  wire       a_valid_i, b_valid_i,
    input  wire [7:0] a_seq_i, b_seq_i,
    output wire       conflict_o,
    output wire       restore_valid_o, restore_b_o,
    output wire       target_valid_o, target_b_o,
    output wire [7:0] next_seq_o,
    output wire [31:0] a_data_o, b_data_o, a_commit_o, b_commit_o,
    output wire [31:0] target_data_o, target_commit_o
);
    // 4096 sectors/slot. Each bank spans 64 sectors: 24 data, 39 spare, 1 commit.
    assign a_data_o   = {12'd0, slot_i, 12'hf80};
    assign b_data_o   = {12'd0, slot_i, 12'hfc0};
    assign a_commit_o = {12'd0, slot_i, 12'hfbf};
    assign b_commit_o = {12'd0, slot_i, 12'hfff};

    // Successful writes alternate. Adjacent sequence numbers include ff -> 00.
    wire [7:0] delta_w = b_seq_i - a_seq_i;
    assign conflict_o = scan_ok_i && a_valid_i && b_valid_i &&
                        delta_w != 8'h01 && delta_w != 8'hff;
    assign target_valid_o = scan_ok_i && !conflict_o;
    assign restore_valid_o = target_valid_o && (a_valid_i || b_valid_i);
    assign restore_b_o = restore_valid_o && b_valid_i && (!a_valid_i || delta_w == 8'h01);
    assign target_b_o = restore_valid_o && !restore_b_o;
    assign next_seq_o = restore_valid_o ? (restore_b_o ? b_seq_i : a_seq_i) + 8'd1 : 8'd0;
    // The caller must gate start with target_valid_o and latch the entire plan.
    assign target_data_o   = target_b_o ? b_data_o   : a_data_o;
    assign target_commit_o = target_b_o ? b_commit_o : a_commit_o;
endmodule
