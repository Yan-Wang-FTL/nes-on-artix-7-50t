`timescale 1ns/1ps
module sd_save_crc32_tb;
    reg clk=0, rst=1, clear_msg=0, valid=0;
    reg [7:0] data=0;
    wire [31:0] crc;
    integer i;
    reg [127:0] header=128'h4e45531a010100000000000000000000;
    reg [63:0] meta=64'h4e5302fff450931b;
    always #10 clk=~clk;
    sd_save_crc32 dut(.clk_i(clk), .rst_i(rst), .clear_i(clear_msg),
                      .valid_i(valid), .data_i(data), .crc_o(crc));

    task put(input bit first, input bit enable, input [7:0] d);
        begin
            clear_msg=first; valid=enable; data=d;
            @(posedge clk); #1;
        end
    endtask
    task check_crc(input [31:0] expected);
        if (crc !== expected) $fatal(1,"CRC %h expected %h",crc,expected);
    endtask

    initial begin
        put(1,1,8'hff);
        check_crc(0);
        rst=0;
        for (i=1; i<=9; i=i+1) put(0,1,8'h30+i);
        check_crc(32'hcbf43926);
        put(1,0,0);
        check_crc(0);

        // zlib.crc32 of a synthetic iNES header and 16 KiB PRG + 8 KiB CHR.
        for (i=0; i<16; i=i+1) put(0,1,header[127-8*i -: 8]);
        for (i=0; i<24576; i=i+1) put(0,1,i[7:0]);
        check_crc(32'h1b9350f4);

        // 24 sectors with pauses. Restart on the first accepted byte.
        for (i=0; i<12288; i=i+1) begin
            if (i%13==0) put(0,0,8'haa);
            put(i==0,1,i[7:0]);
        end
        repeat(30) put(0,0,8'hff);
        check_crc(32'h3f962478);
        // Append NS, slot 2, sequence 255 and the little-endian ROM CRC.
        for (i=0; i<8; i=i+1) put(0,1,meta[63-8*i -: 8]);
        check_crc(32'hd51c68cd);
        $display("PASS CRC32 reset, standard vector, ROM, stalled snapshot, metadata");
        $finish;
    end
endmodule
