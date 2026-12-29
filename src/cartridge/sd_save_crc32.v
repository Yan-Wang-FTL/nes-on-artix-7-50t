// MIT License. See LICENSE for details.
// CRC-32/ISO-HDLC, compatible with zlib.crc32. One byte per enabled clock.
// Assert clear_i before a message or together with its first valid byte.
// crc_o includes the accepted byte after the active edge. Reset wins.
module sd_save_crc32 (
    input  wire        clk_i,
    input  wire        rst_i,
    input  wire        clear_i,
    input  wire        valid_i,
    input  wire [7:0]  data_i,
    output wire [31:0] crc_o
);
    localparam [31:0] INIT = 32'hffffffff;
    reg [31:0] state_r;

    function [31:0] update_byte;
        input [31:0] state;
        input [7:0] data;
        reg [31:0] c;
        integer i;
        begin
            c = state ^ {24'd0, data};
            for (i = 0; i < 8; i = i + 1)
                c = (c >> 1) ^ (c[0] ? 32'hedb88320 : 32'd0);
            update_byte = c;
        end
    endfunction

    always @(posedge clk_i) begin
        if (rst_i)
            state_r <= INIT;
        else if (valid_i)
            state_r <= update_byte(clear_i ? INIT : state_r, data_i);
        else if (clear_i)
            state_r <= INIT;
    end
    assign crc_o = ~state_r;
endmodule
