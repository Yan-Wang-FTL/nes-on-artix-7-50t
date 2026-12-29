// MIT License. See LICENSE for details.
// Read-only metadata probe. A matching header is only a candidate.
// Never authorize a restore or overwrite before verifying the payload CRC.
module sd_save_reader (
    input wire clk_i, rst_i, rom_loaded_i,
    input wire [7:0] slot_i,
    input wire [31:0] rom_crc_i,
    input wire idle_i, result_ok_i, byte_valid_i,
    input wire [8:0] index_i,
    input wire [7:0] byte_i,
    output wire [31:0] block_o,
    output wire start_o,
    output reg done_o,
    output wire [7:0] debug_o
);
    localparam [1:0] WAIT_ROM=0, REQUEST=1, WAIT_BUSY=2, RECEIVE=3;
    reg [1:0] state_r;
    reg bank_r, magic_r, match_r;
    reg [1:0] read_ok_r, has_magic_r, candidate_r;
    wire [31:0] a_commit_w, b_commit_w;

    // Only the address outputs are needed until the payload check is added.
    sd_save_layout layout_addr (
        .slot_i(slot_i), .scan_ok_i(1'b0), .a_valid_i(1'b0), .b_valid_i(1'b0),
        .a_seq_i(8'd0), .b_seq_i(8'd0),
        .a_commit_o(a_commit_w), .b_commit_o(b_commit_w)
    );
    assign block_o = bank_r ? b_commit_w : a_commit_w;
    assign start_o = state_r == REQUEST && idle_i;
    reg saw_byte_r;
    always @(posedge clk_i) begin
        if (rst_i || start_o) saw_byte_r <= 0;
        else if (state_r == RECEIVE && byte_valid_i) saw_byte_r <= 1;
    end
    // While scanning show the bank, byte activity, idle input and reader state.
    assign debug_o = !done_o ? {3'b011, bank_r, saw_byte_r, idle_i, state_r} :
                     {done_o, done_o && !(&read_ok_r),
                      read_ok_r[0], read_ok_r[1], has_magic_r[0], has_magic_r[1],
                      candidate_r[0], candidate_r[1]};

    always @(posedge clk_i) begin
        if (rst_i) begin
            state_r <= WAIT_ROM;
            bank_r <= 0;
            done_o <= 0;
            read_ok_r <= 0;
            has_magic_r <= 0;
            candidate_r <= 0;
            magic_r <= 0;
            match_r <= 0;
        end else if (!done_o) begin
            case (state_r)
                WAIT_ROM: if (rom_loaded_i) state_r <= REQUEST;
                REQUEST: if (idle_i) begin
                    magic_r <= 1;
                    match_r <= 1;
                    state_r <= WAIT_BUSY;
                end
                // The SD controller registers its start input before leaving IDLE.
                WAIT_BUSY: if (!idle_i) state_r <= RECEIVE;
                RECEIVE: begin
                    if (byte_valid_i) begin
                        if (index_i < 500 && byte_i != 0) match_r <= 0;
                        case (index_i)
                            500: if (byte_i != 8'h4e) magic_r <= 0;
                            501: if (byte_i != 8'h53) magic_r <= 0;
                            502: if (byte_i != slot_i) match_r <= 0;
                            504: if (byte_i != rom_crc_i[7:0]) match_r <= 0;
                            505: if (byte_i != rom_crc_i[15:8]) match_r <= 0;
                            506: if (byte_i != rom_crc_i[23:16]) match_r <= 0;
                            507: if (byte_i != rom_crc_i[31:24]) match_r <= 0;
                            default: ;
                        endcase
                    end
                    // Sample the command result on the first idle cycle.
                    if (idle_i) begin
                        read_ok_r[bank_r] <= result_ok_i;
                        has_magic_r[bank_r] <= result_ok_i && magic_r;
                        candidate_r[bank_r] <= result_ok_i && magic_r && match_r;
                        if (bank_r) done_o <= 1;
                        else begin
                            bank_r <= 1;
                            state_r <= REQUEST;
                        end
                    end
                end
            endcase
        end
    end
endmodule
