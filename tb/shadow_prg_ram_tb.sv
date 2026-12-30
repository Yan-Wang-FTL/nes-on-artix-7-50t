`timescale 1ns/1ps
module shadow_prg_ram_tb;
    reg clk = 0;
    reg frozen, wr, rd;
    reg [13:0] wa, ra;
    reg [7:0] wd;
    wire [7:0] q;
    wire valid;
    integer i;
    integer cycles = 0;
    reg [7:0] model [0:12287];
    reg [7:0] expected;
    reg expect_valid;

    shadow_prg_ram dut (
        .stage_clk_i(clk), .stage_wr_i(1'b0), .stage_addr_i(14'd0), .stage_data_i(8'd0),
        .clk_i(clk), .frozen_i(frozen), .wr_i(wr),
        .wr_addr_i(wa), .wr_data_i(wd), .rd_i(rd),
        .rd_addr_i(ra), .rd_data_o(q), .rd_valid_o(valid)
    );

    task step;
        input freeze, write_en, read_en;
        input [13:0] write_addr, read_addr;
        input [7:0] value;
        begin
            frozen = freeze;
            wr = write_en;
            rd = read_en;
            wa = write_addr;
            ra = read_addr;
            wd = value;
            #4;
            if (cycles > 0 && (valid !== expect_valid || (expect_valid && q !== expected)))
                $fatal(1, "Output changed before edge at cycle %0d", cycles);
            if (!freeze && write_en && wa < 12288)
                model[wa] = value;
            expect_valid = freeze && read_en && ra < 12288;
            if (expect_valid) expected = model[ra];
            clk = 1;
            #1;
            if (valid !== expect_valid || (expect_valid && q !== expected))
                $fatal(1, "Cycle %0d addr=%h got=%h/%b expected=%h/%b",
                       cycles, ra, q, valid, expected, expect_valid);
            #5 clk = 0;
            cycles = cycles + 1;
        end
    endtask

    initial begin
        // Mirror all bytes, including the last write before freezing.
        for (i = 0; i < 12288; i = i + 1)
            step(0, 1, 1, i, 0, i ^ (i >> 8));
        // Attempt to overwrite each byte while reading across all six banks.
        for (i = 0; i < 12288; i = i + 1)
            step(1, 1, 1, i, (i % 6)*2048 + i/6, 8'hff);
        step(1, 1, 0, 0, 0, 1);
        for (i = 12288; i < 16384; i = i + 1) begin
            step(1, 0, 1, 0, i, 0);
            step(0, 1, 0, i, 0, 0);
        end
        for (i = 0; i < 12288; i = i + 1)
            step(1, 0, 1, 0, i, 0);
        // Resume mirroring, freeze again and verify the full new snapshot.
        for (i = 0; i < 12288; i = i + 1)
            step(0, 1, 0, i, 0, ~(i ^ (i >> 8)));
        for (i = 0; i < 12288; i = i + 1)
            step(1, 0, 1, 0, i, 0);
        $display("PASS: %0d cycles, 12288 bytes, six banks", cycles);
        $finish;
    end
endmodule
