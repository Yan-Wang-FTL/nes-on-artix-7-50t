`timescale 1ns/1ps
// Synthetic card only. No ROM, hardware, or physical storage required.
module sd_save_controller_tb;
    reg clk=0, ram=0, rst=1, miso=1;
    integer half_period=23;
    always #10 clk = ~clk;
    always #(half_period) ram = ~ram;
    initial #100000000 $fatal(1,"Timeout");
    wire freeze, frozen, scan, rd, rv, launch, valid, ready, wd, busy, ram_ready;
    wire sclk, cs, mosi;
    wire [3:0] we;
    wire [7:0] data, q;
    wire [13:0] addr, scan_addr;
    wire [31:0] block_num;
    reg [7:0] main_q;
    reg [31:0] base;
    // Last 12 bytes from tb/test_sd_save_layout.py for the pattern below.
    reg [95:0] expected_tail;
    reg inject=0;
    reg [7:0] sample;
    integer accepted, scenario, launches;
    function automatic [7:0] pattern(input integer a);
        pattern = (a*37) ^ (a>>4) ^ (a>>8);
    endfunction
    always @(posedge ram) if (scan) main_q <= pattern(scan_addr);
    prg_ram_sync sync (
        .stage_clk_i(clk), .stage_wr_i(1'b0), .stage_addr_i(14'd0), .stage_data_i(8'd0),
        .boot_rst_i(rst), .copy_req_i(1'b0), .clear_req_i(1'b0),
        .clk_i(ram), .rst_i(rst), .main_wr_i(frozen || inject), .main_addr_i(14'h123),
        .main_data_i(frozen ? 8'hee : sample), .scan_rd_o(scan), .scan_addr_o(scan_addr),
        .scan_data_i(main_q), .ready_o(ram_ready), .freeze_i(freeze), .frozen_o(frozen),
        .snapshot_rd_i(rd), .snapshot_addr_i(addr),
        .snapshot_data_o(q), .snapshot_valid_o(rv)
    );
    reg press=1, present=1, idle=1, bv=0;
    reg [7:0] media[0:65535], captured, b;
    reg [8:0] idx;
    wire [31:0] lba;
    wire req, boot, writable, target, bank, restore;
    wire [7:0] status, debug, seq;
    sd_save_reader reader (
        .clk_i(clk), .rst_i(rst), .rom_loaded_i(1'b1),
        .slot_i(8'd2), .rom_crc_i(32'h9e179d92),
        .idle_i(idle), .result_ok_i(1'b1), .byte_valid_i(bv),
        .index_i(idx), .byte_i(b), .block_o(lba), .start_o(req),
        .done_o(boot), .writable_o(writable), .debug_o(debug),
        .restore_valid_o(restore), .target_valid_o(target),
        .target_b_o(bank), .next_seq_o(seq)
    );
    sd_save_controller #(.FILTER_CYCLES(6)) control (
        .clk_i(clk), .rst_i(rst), .boot_i(boot), .button_i(press),
        .present_i(present), .allowed_i(writable), .first_b_i(bank), .first_seq_i(seq),
        .slot_i(8'd2), .rom_crc_i(32'h9e179d92),
        .ram_clk_i(ram), .ram_rst_i(rst), .ram_ready_i(ram_ready),
        .freeze_o(freeze), .frozen_i(frozen), .rd_o(rd), .addr_o(addr),
        .q_i(q), .q_valid_i(rv), .status_o(status), .launch_o(launch),
        .block_o(block_num), .data_o(data), .valid_o(valid), .ready_i(ready),
        .done_i(wd), .writer_busy_i(busy), .error_i(we)
    );
    task reboot;
        integer j, offset;
        begin
            rst=1;
            repeat (15) @(negedge clk);
            rst=0;
            while (!boot) begin
                @(negedge clk);
                if (req) begin
                    if (lba<32'h2f80 || lba>32'h2fff) $fatal(1,"Bad read LBA");
                    offset=(lba-32'h2f80)*512;
                    @(negedge clk); idle=0;
                    @(negedge clk);
                    for (j=0;j<512;j=j+1) begin
                        bv=1; idx=j; b=media[offset+j];
                        @(negedge clk);
                    end
                    bv=0; idle=1;
                end
            end
            wait(ram_ready);
            repeat (20) @(negedge clk);
            $display("Scan %h writable=%b next=%h",debug,writable,seq);
        end
    endtask
    task arm(input bit permitted);
        begin
            press=0;
            repeat (20) @(negedge clk);
            if(status[7] !== permitted) $fatal(1,"Ready %h",status);
        end
    endtask
    sd_spi_bus bus (
        .clk_i(clk), .rst_i(rst), .boot_complete_i(1'b1),
        .reader_clk_i(1'b1), .reader_ncs_i(1'b1), .reader_ncs_en_i(1'b0),
        .reader_mosi_i(1'b1), .reader_mosi_en_i(1'b0),
        .start_i(launch), .block_i(block_num), .data_i(data), .valid_i(valid),
        .ready_o(ready), .busy_o(busy), .done_o(wd), .error_o(we),
        .spi_clk_o(sclk), .spi_ncs_o(cs), .spi_mosi_o(mosi), .spi_miso_i(miso)
    );
    always @(posedge clk) begin
        if (rst || status[7]) begin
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
                @(posedge sclk); captured[bit_index]=mosi;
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
    task run_save(input integer count, input bit reject, input [7:0] version);
        integer i,j,k;
        reg [39:0] cmd;
        reg [6:0] crc7;
        reg [15:0] crc;
        reg [7:0] d;
        begin
            @(negedge clk);
            wait(ram_ready);
            @(negedge ram); sample=version; inject=1;
            @(negedge ram); inject=0;
            @(negedge clk);
            base=version[0] ? 32'h2fc0 : 32'h2f80;
            case(version)
                0: expected_tail=96'h4e530200929d179ea21261cc;
                1: expected_tail=96'h4e530201929d179e2d48e03d;
                2: expected_tail=96'h4e530202929d179efda112f4;
                3: expected_tail=96'h4e530203929d179e72fb9305;
                default: $fatal(1,"Missing test vector");
            endcase
            arm(1);
            press=1;
            repeat (12) @(negedge clk);
            if(status !== 8'h40) $fatal(1,"No start");
            for (i=0; i<count; i=i+1) begin
                // Release and press again while writing. Do not queue a save.
                if (i==0) press=0;
                if (i==1) press=1;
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
                    if (i < 24) d = (i*512+j==291) ? version : pattern(i*512+j);
                    else if (j < 500) d = 0;
                    else d = expected_tail[95-(j-500)*8 -: 8];
                    exchange(d,'hff,0);
                    if (!reject || i<count-1) media[(version[0] ? 32768 : 0)+(i==24 ? 63 : i)*512+j]=captured;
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
            while(status==8'h40) @(negedge clk);
            // Hold across the end of the write and the entire resync.
            wait(ram_ready);
            repeat(20) @(negedge clk);
            if (frozen !== 0 || busy !== 0 || accepted !== count*512 ||
                launches !== count || status !== (reject ? 8'h17 : (8'h20 + version[0])))
                $fatal(1,"Incorrect completion %h",status);
            // A short release must not rearm a held button.
            press=0;
            repeat(4) @(negedge clk);
            press=1;
            repeat(20) @(negedge clk);
            if (launches!==count || status !== (reject ? 8'h17 : (8'h20 + version[0])))
                $fatal(1,"Held button retriggered");
            $display("PASS sectors=%0d bytes=%0d status=%h",launches,accepted,status);
        end
    endtask
    integer n;
    initial begin
        scenario=0;
        for(n=0;n<65536;n=n+1) media[n]=0;
        reboot();
        if(debug!==8'hb0 || writable!==1 || status!==0 || launches!==0) $fatal(1,"Boot lock");
        arm(1);
        press=1;
        repeat(4) @(negedge clk);
        press=0;
        repeat(20) @(negedge clk);
        if(status!==8'h80 || launches!==0) $fatal(1,"Short press triggered save");
        present=0;
        repeat(20) @(negedge clk);
        present=1;
        arm(0);
        reboot();
        run_save(3,1,0);
        reboot();
        run_save(25,0,0);
        arm(1);
        if(status!==8'ha0) $fatal(1,"Success lost on rearm");
        run_save(25,0,1);
        // Reject A's commit after changing its payload. B must survive.
        run_save(25,1,2);
        reboot();
        if(debug!==8'hbd || writable!==1 || bank!==0 || seq!==2)
            $fatal(1,"Expected fallback to B");
        run_save(25,0,2);
        reboot();
        if(debug!==8'hbf || writable!==1 || bank!==1 || seq!==3)
            $fatal(1,"Expected A as latest");
        run_save(25,0,3);
        reboot();
        if(debug!==8'hbf || writable!==1 || bank!==0 || seq!==4)
            $fatal(1,"Expected B as latest");
        media[63*512+500]=0;
        reboot();
        if(writable!==0) $fatal(1,"Unknown record was writable");
        arm(0);
        $display("PASS alternating saves and reboot recovery");
        $finish;
    end
endmodule
