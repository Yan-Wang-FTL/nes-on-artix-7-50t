`timescale 1ns/1ps
// Synthetic card only. No ROM, hardware, or physical storage required.
module sd_snapshot_stream_tb;
    reg clk=0, ram=0, rst=1, start=0, miso=1;
    integer half_period=23;
    always #10 clk = ~clk;
    always #(half_period) ram = ~ram;
    initial #60000000 $fatal(1,"Timeout");
    wire freeze, frozen, scan, rd, rv, launch, valid, ready, wd, busy, done;
    wire sclk, cs, mosi;
    wire [3:0] we, error_code;
    wire [7:0] data, q;
    wire [13:0] addr, scan_addr;
    wire [31:0] block_num;
    reg [7:0] main_q;
    reg [31:0] base;
    reg authorized=0, bank;
    reg [7:0] slot, seq;
    reg [31:0] rom_id;
    // Last 12 bytes from tb/test_sd_save_layout.py for the pattern below.
    reg [95:0] expected_tail;
    localparam [95:0] RECORD_A=96'h4e5302ff929d179ed698d02a, RECORD_B=96'h4e530200929d179e5a5fb4e0;
    integer accepted, scenario, launches;
    function automatic [7:0] pattern(input integer a);
        pattern = (a*37) ^ (a>>4) ^ (a>>8);
    endfunction
    always @(posedge ram) if (scan) main_q <= pattern(scan_addr);
    prg_ram_sync sync (
        .stage_clk_i(clk), .stage_wr_i(1'b0), .stage_addr_i(14'd0), .stage_data_i(8'd0),
        .boot_rst_i(rst), .copy_req_i(1'b0), .clear_req_i(1'b0),
        .clk_i(ram), .rst_i(rst), .main_wr_i(frozen), .main_addr_i(14'h123),
        .main_data_i(8'hee), .scan_rd_o(scan), .scan_addr_o(scan_addr),
        .scan_data_i(main_q), .freeze_i(freeze), .frozen_o(frozen),
        .snapshot_rd_i(rd), .snapshot_addr_i(addr),
        .snapshot_data_o(q), .snapshot_valid_o(rv)
    );
    sd_snapshot_stream stream (
        .ram_clk_i(ram), .ram_rst_i(rst), .freeze_o(freeze), .frozen_i(frozen),
        .snapshot_rd_o(rd), .snapshot_addr_o(addr), .snapshot_data_i(q),
        .snapshot_valid_i(rv), .sd_clk_i(clk), .sd_rst_i(rst), .start_i(start),
        .target_valid_i(authorized), .target_b_i(bank), .slot_i(slot),
        .seq_i(seq), .rom_crc_i(rom_id), .busy_o(busy), .done_o(done), .error_o(error_code),
        .writer_start_o(launch), .block_o(block_num), .data_o(data),
        .valid_o(valid), .ready_i(ready), .writer_done_i(wd), .writer_error_i(we)
    );
    sd_spi_bus bus (
        .clk_i(clk), .rst_i(rst), .boot_complete_i(1'b1),
        .reader_clk_i(1'b1), .reader_ncs_i(1'b1), .reader_ncs_en_i(1'b0),
        .reader_mosi_i(1'b1), .reader_mosi_en_i(1'b0),
        .start_i(launch), .block_i(block_num), .data_i(data), .valid_i(valid),
        .ready_o(ready), .done_o(wd), .error_o(we),
        .spi_clk_o(sclk), .spi_ncs_o(cs), .spi_mosi_o(mosi), .spi_miso_i(miso)
    );
    always @(posedge clk) begin
        if (start && !busy) begin
            accepted <= 0;
            launches <= 0;
        end else begin
            if (launch) begin
                if (!frozen || block_num !== base+(launches==24 ? 63 : launches) || accepted !== launches*512)
                    $fatal(1,"Bad sector sequence");
                launches <= launches+1;
            end
            if (valid && ready) accepted <= accepted+1;
        end
    end
    task exchange;
        input [7:0] tx, rx;
        input deselected;
        integer bit_index;
        begin
            for (bit_index=7; bit_index>=0; bit_index=bit_index-1) begin
                @(negedge sclk);
                miso = rx[bit_index];
                @(posedge sclk);
                if (cs !== deselected || mosi !== tx[bit_index])
                    $fatal(1, "Case %0d accepted %0d bit %0d want %h got bit %b CS %b",
                           scenario, accepted, bit_index, tx, mosi, cs);
            end
        end
    endtask

    task command;
        input [47:0] packet;
        integer k;
        begin
            for (k=5; k>=0; k=k-1)
                exchange(packet[k*8 +: 8], 8'hff, 0);
        end
    endtask
    task run_save(input integer count, input bit reject);
        integer i,j,k;
        reg [39:0] cmd;
        reg [6:0] crc7;
        reg [15:0] crc;
        reg [7:0] d;
        begin
            @(negedge clk);
            authorized=1;
            bank=scenario[0];
            base=bank ? 32'h2fc0 : 32'h2f80;
            expected_tail=bank ? RECORD_B : RECORD_A;
            slot=2;
            seq=bank ? 0 : 255;
            rom_id=32'h9e179d92;
            start=1;
            @(negedge clk);
            start=0;
            // Changing inputs during a transaction must not redirect it.
            slot=7; bank=!bank; seq=19; rom_id=0;
            for (i=0; i<count; i=i+1) begin
                cmd = {8'h58,base+(i==24 ? 32'd63 : i)};
                crc7 = 0;
                for (k=39; k>=0; k=k-1)
                    crc7 = (crc7<<1) ^ ((crc7[6]^cmd[k]) ? 7'h09 : 7'h00);
                exchange('hff,'hff,0);
                command({cmd,crc7,1'b1});
                exchange('hff,0,0);
                exchange('hff,'hff,0);
                exchange('hfe,'hff,0);
                crc = 0;
                for (j=0; j<512; j=j+1) begin
                    if (i < 24) d = pattern(i*512+j);
                    else if (j < 500) d = 0;
                    else d = expected_tail[95-(j-500)*8 -: 8];
                    exchange(d,'hff,0);
                    for (k=7; k>=0; k=k-1)
                        crc = (crc<<1) ^ ((crc[15]^d[k]) ? 16'h1021 : 16'h0);
                end
                exchange(crc[15:8],'hff,0);
                exchange(crc[7:0],'hff,0);
                if (reject && i==count-1) exchange('hff,'h0d,0);
                else begin
                    exchange('hff,'he5,0);
                    repeat (3) exchange('hff,0,0);
                    exchange('hff,'hff,0);
                    command(48'h4d_00000000_0d);
                    exchange('hff,0,0);
                    exchange('hff,0,0);
                end
                exchange('hff,'hff,1);
            end
            @(posedge done); #1;
            if (frozen !== 0 || busy !== 0 || accepted !== count*512 ||
                launches !== count || error_code !== (reject ? 4'd7 : 4'd0))
                $fatal(1,"Incorrect completion");
            $display("PASS sectors=%0d bytes=%0d error=%0d",launches,accepted,error_code);
        end
    endtask
    initial begin
        scenario=0;
        repeat (12) @(negedge clk);
        rst=0;
        @(negedge clk); start=1;
        @(negedge clk); start=0;
        repeat (100) @(negedge clk);
        if (busy || freeze || launch || !cs) $fatal(1,"Unauthorized start");
        run_save(25,0);
        scenario=1;
        half_period=7;
        run_save(25,0);
        scenario=2;
        run_save(3,1);
        @(negedge clk); start=1;
        @(negedge clk); start=0;
        repeat (100) @(negedge clk);
        if (stream.freeze_r || launch || busy || !cs || error_code !== 7)
            $fatal(1,"Unexpected retry after error");
        @(negedge clk); rst=1;
        repeat (12) @(negedge clk);
        rst=0;
        scenario=3;
        run_save(25,1);
        if (error_code !== 7) $fatal(1,"Commit rejection was hidden");
        $display("PASS snapshot stream and commit");
        $finish;
    end
endmodule
