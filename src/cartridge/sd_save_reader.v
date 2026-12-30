// MIT License. See LICENSE for details.
// Verify both saves, then optionally stage the selected payload in shadow RAM.
// A transport error invalidates the scan. A CRC32 mismatch invalidates one copy.
module sd_save_reader #(
    parameter STAGE_SELECTED = 0
) (
    output wire stage_wr_o,
    output wire [13:0] stage_addr_o,
    output reg stage_error_o,
    input wire clk_i, rst_i, rom_loaded_i,
    input wire [7:0] slot_i,
    input wire [31:0] rom_crc_i,
    input wire idle_i, result_ok_i, byte_valid_i,
    input wire [8:0] index_i,
    input wire [7:0] byte_i,
    output wire [31:0] block_o,
    output wire start_o,
    output reg done_o,
    output wire writable_o,
    output wire [7:0] debug_o,
    output wire restore_valid_o, restore_b_o,
    output wire target_valid_o, target_b_o,
    output wire [7:0] next_seq_o
);
    localparam [2:0] WAIT_ROM=0, REQUEST=1, WAIT_BUSY=2, RECEIVE=3,
                     APPEND=4, VERIFY=5, ADVANCE=6, SELECT_BANK=7;
    reg [2:0] state_r;
    reg bank_r, payload_r, magic_r, match_r, saw_byte_r;
    reg [4:0] sector_r;
    reg [2:0] tail_r;
    reg [1:0] read_ok_r, has_magic_r, verified_r;
    reg [7:0] a_seq_r, b_seq_r;
    reg [63:0] metadata_r;
    reg [31:0] expected_r;
    wire [31:0] a_commit_w, b_commit_w, a_data_w, b_data_w, crc_w;
    // Missing magic alone cannot establish that a commit sector is unused.
    reg all_zero_r, all_ff_r;
    reg [1:0] blank_r, matching_r;
    reg [9:0] seen_r;
    wire conflict_w;
    wire [31:0] base_w = bank_r ? b_data_w : a_data_w;
    reg scanned_r, staging_r;
    reg [31:0] payload_crc_a_r, payload_crc_b_r;
    wire scan_ok_w = scanned_r && (&read_ok_r);
    // Preserve unknown records, including records for another ROM.
    // A damaged payload can be replaced only with a verified fallback.
    assign writable_o = done_o && !stage_error_o && target_valid_o && ((&blank_r) ||
                        (restore_valid_o && (blank_r[target_b_o] || matching_r[target_b_o])));
    sd_save_layout layout_addr (
        .slot_i(slot_i), .scan_ok_i(scan_ok_w),
        .a_valid_i(verified_r[0]), .b_valid_i(verified_r[1]),
        .a_seq_i(a_seq_r), .b_seq_i(b_seq_r), .conflict_o(conflict_w),
        .a_data_o(a_data_w), .b_data_o(b_data_w),
        .a_commit_o(a_commit_w), .b_commit_o(b_commit_w),
        .restore_valid_o(restore_valid_o), .restore_b_o(restore_b_o),
        .target_valid_o(target_valid_o), .target_b_o(target_b_o),
        .next_seq_o(next_seq_o), .target_data_o(), .target_commit_o()
    );
    // Both bank starts are aligned to 64 sectors. Payload indices are 0..23.
    assign block_o = payload_r ? {base_w[31:5], sector_r} :
                                 (bank_r ? b_commit_w : a_commit_w);
    assign start_o = state_r == REQUEST && idle_i && !done_o;
    wire receive_w = state_r == RECEIVE && byte_valid_i;
    wire append_w = state_r == APPEND;
    assign stage_wr_o = staging_r && receive_w && seen_r < 512;
    assign stage_addr_o = {sector_r,seen_r[8:0]};
    // Clear once per bank. The eight header bytes follow the payload in
    // the CRC input stream, even though the commit sector was read first.
    sd_save_crc32 save_crc (
        .clk_i(clk_i), .rst_i(rst_i), .clear_i(start_o && (!payload_r || (staging_r && sector_r == 0))),
        .valid_i((receive_w && payload_r) || append_w),
        .data_i(append_w ? metadata_r[7:0] : byte_i), .crc_o(crc_w)
    );

    // LED9/8 indicate verified A/B copies. LED14 flags I/O or sequence conflict.
    assign debug_o = !done_o ? {3'b011, bank_r, saw_byte_r, idle_i, state_r[1:0]} :
                     {done_o, !scan_ok_w || conflict_w,
                      read_ok_r[0], read_ok_r[1], has_magic_r[0], has_magic_r[1],
                      verified_r[0], verified_r[1]};

    always @(posedge clk_i) begin
        if (rst_i) begin
            state_r <= WAIT_ROM;
            bank_r <= 0;
            payload_r <= 0;
            sector_r <= 0;
            tail_r <= 0;
            done_o <= 0;
            staging_r <= 0;
            scanned_r <= 0;
            stage_error_o <= 0;
            payload_crc_a_r <= 0;
            payload_crc_b_r <= 0;
            read_ok_r <= 0;
            blank_r <= 0;
            matching_r <= 0;
            all_zero_r <= 0;
            all_ff_r <= 0;
            seen_r <= 0;
            has_magic_r <= 0;
            verified_r <= 0;
            magic_r <= 0;
            match_r <= 0;
            saw_byte_r <= 0;
            a_seq_r <= 0;
            b_seq_r <= 0;
            metadata_r <= 0;
            expected_r <= 0;
        end else if (!done_o) begin
            case (state_r)
                WAIT_ROM: if (rom_loaded_i) state_r <= REQUEST;
                REQUEST: if (idle_i) begin
                    all_zero_r <= 1;
                    all_ff_r <= 1;
                    seen_r <= 0;
                    magic_r <= 1;
                    match_r <= 1;
                    saw_byte_r <= 0;
                    state_r <= WAIT_BUSY;
                end
                WAIT_BUSY: if (!idle_i) state_r <= RECEIVE;
                RECEIVE: begin
                    if (byte_valid_i) begin
                        saw_byte_r <= 1;
                        seen_r <= seen_r + 1'b1;
                        if (byte_i != 0) all_zero_r <= 0;
                        if (byte_i != 8'hff) all_ff_r <= 0;
                    end
                    if (byte_valid_i && !payload_r) begin
                        if (index_i < 500 && byte_i != 0) match_r <= 0;
                        if (index_i >= 500 && index_i < 508)
                            metadata_r <= {byte_i, metadata_r[63:8]};
                        if (index_i >= 508)
                            expected_r <= {byte_i, expected_r[31:8]};
                        case (index_i)
                            500: if (byte_i != 8'h4e) magic_r <= 0;
                            501: if (byte_i != 8'h53) magic_r <= 0;
                            502: if (byte_i != slot_i) match_r <= 0;
                            503: if (bank_r) b_seq_r <= byte_i;
                                 else a_seq_r <= byte_i;
                            504: if (byte_i != rom_crc_i[7:0]) match_r <= 0;
                            505: if (byte_i != rom_crc_i[15:8]) match_r <= 0;
                            506: if (byte_i != rom_crc_i[23:16]) match_r <= 0;
                            507: if (byte_i != rom_crc_i[31:24]) match_r <= 0;
                            default: ;
                        endcase
                    end
                    // Sample CMD17 status on the first idle cycle.
                    if (idle_i) begin
                        if (!result_ok_i || seen_r != 512) begin
                            if (staging_r) begin
                                stage_error_o <= 1;
                                done_o <= 1;
                            end else begin
                                read_ok_r[bank_r] <= 0;
                                state_r <= ADVANCE;
                            end
                        end else if (!payload_r) begin
                            read_ok_r[bank_r] <= 1;
                            has_magic_r[bank_r] <= magic_r;
                            blank_r[bank_r] <= all_zero_r || all_ff_r;
                            matching_r[bank_r] <= magic_r && match_r;
                            if (magic_r && match_r) begin
                                sector_r <= 0;
                                payload_r <= 1;
                                state_r <= REQUEST;
                            end else state_r <= ADVANCE;
                        end else if (sector_r == 23) begin
                            // Compare the second read with the verified payload
                            // before appending the metadata to the first-pass CRC.
                            if (staging_r) begin
                                stage_error_o <= crc_w != (bank_r ? payload_crc_b_r : payload_crc_a_r);
                                done_o <= 1;
                            end else begin
                                if (bank_r) payload_crc_b_r <= crc_w;
                                else payload_crc_a_r <= crc_w;
                                tail_r <= 0;
                                state_r <= APPEND;
                            end
                        end else begin
                            sector_r <= sector_r + 1'b1;
                            state_r <= REQUEST;
                        end
                    end
                end
                APPEND: begin
                    metadata_r <= {8'd0, metadata_r[63:8]};
                    tail_r <= tail_r + 1'b1;
                    if (tail_r == 7) state_r <= VERIFY;
                end
                VERIFY: begin
                    verified_r[bank_r] <= crc_w == expected_r;
                    state_r <= ADVANCE;
                end
                ADVANCE: begin
                    payload_r <= 0;
                    if (bank_r) begin
                        scanned_r <= 1;
                        state_r <= SELECT_BANK;
                    end
                    else begin
                        bank_r <= 1;
                        state_r <= REQUEST;
                    end
                end
                SELECT_BANK: begin
                    if (STAGE_SELECTED && restore_valid_o) begin
                        staging_r <= 1;
                        payload_r <= 1;
                        bank_r <= restore_b_o;
                        sector_r <= 0;
                        state_r <= REQUEST;
                    end else done_o <= 1;
                end
                default: state_r <= WAIT_ROM;
            endcase
        end
    end
endmodule
