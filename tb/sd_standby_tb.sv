`timescale 1ns/1ps
`define SPI dut.sd_card_controller.sdspi_controller
module sd_standby_tb;
    reg clk = 0, rst = 1, miso = 1;
    wire sclk, cs_en, disabled, fast, done, valid;
    wire [31:0] rom_crc;
    integer received;
    wire [7:0] debug, plan;
    wire allowed;
    reg skip;
    reg [7:0] switches;
    always #10 clk = ~clk;
    always @(posedge clk)
        if (rst) received <= 0;
        else if (valid) received <= received + 1;

    wire rclk, rcs, rmosi, rme, cs, mosi, ce, me, busy;
    wire reader_miso;
    reg [4:0] prev_reader;
    reg prev_done;
    always @(posedge clk) begin
        prev_reader <= {rclk,rcs,cs_en,rmosi,rme};
        prev_done <= done;
    end
    sd_spi_bus bus (
        .reader_miso_o(reader_miso),
        .clk_i(clk), .rst_i(rst), .boot_complete_i(done),
        .reader_clk_i(rclk), .reader_ncs_i(rcs), .reader_ncs_en_i(cs_en),
        .reader_mosi_i(rmosi), .reader_mosi_en_i(rme),
        .start_i(1'b0), .block_i(32'd0), .data_i(8'd0), .valid_i(1'b0),
        .busy_o(busy), .spi_clk_o(sclk), .spi_ncs_o(cs), .spi_ncs_en_o(ce),
        .spi_mosi_o(mosi), .spi_mosi_en_o(me), .spi_miso_i(miso)
    );

    always @(negedge sclk)
        if (done && !rst) $fatal(1,"Unexpected SPI edge after handoff");
    always @(negedge clk) if (!rst) begin
        if (!done && rom_crc !== 0) $fatal(1,"Early ROM ID");
        if (!prev_done && {sclk,cs,ce,mosi,me} !== prev_reader)
            $fatal(1,"Reader signals changed before handoff");
        if (prev_done && {rclk,cs_en,sclk,cs,ce,mosi,me,busy} !== 8'b10111110)
            $fatal(1,"Unsafe handoff or unexpected writer activity");
    end

    reg ram_clk=0;
    always #53 ram_clk=~ram_clk;
    wire stage, cp, zero, ack, wr;
    wire [13:0] sa, wa;
    wire [7:0] sd, wd;
    integer writes;
    prg_ram_sync sync (
        .clk_i(ram_clk), .rst_i(!done), .boot_rst_i(rst),
        .stage_clk_i(clk), .stage_wr_i(stage), .stage_addr_i(sa), .stage_data_i(sd),
        .copy_req_i(cp), .clear_req_i(zero), .ram_done_o(ack),
        .init_wr_o(wr), .init_addr_o(wa), .init_data_o(wd),
        .main_wr_i(1'b0), .main_addr_i(14'd0), .main_data_i(8'd0),
        .scan_data_i(8'd0), .freeze_i(1'b0), .snapshot_rd_i(1'b0), .snapshot_addr_i(14'd0)
    );
    dual_port_prg_ram main (
        .clk_i(ram_clk), .addra_i(wa), .rda_i(1'b0), .wra_i(wr), .dina_i(wd),
        .addrb_i(14'd0), .rdb_i(1'b0)
    );
    always @(posedge ram_clk)
        if (rst) writes <= 0;
        else if (wr) begin
            if (done || wa !== writes || writes>=12288) $fatal(1,"Early release or invalid RAM address");
            writes <= writes+1;
        end

    nes_boot_controller dut (
        .stage_wr_o(stage), .stage_addr_o(sa), .stage_data_o(sd),
        .copy_req_o(cp), .clear_req_o(zero), .ram_done_i(ack),
        .clk_i(clk), .rst_i(rst), .spi_miso_i(reader_miso), .spi_clk_o(rclk), .spi_ncs_o(rcs),
        .spi_mosi_o(rmosi), .spi_mosi_en_o(rme),
        .spi_ncs_en_o(cs_en), .sd_disable_o(disabled), .sd_clk_full_speed_o(fast),
        .skip_scan_i(skip), .save_allowed_o(allowed), .save_plan_o(plan), .save_debug_o(debug), .nes_game_index_i(switches), .boot_receiver_ready_i(1'b1),
        .rom_crc32_o(rom_crc), .nes_boot_complete_o(done), .boot_data_valid_o(valid)
    );

    task send_byte(input [7:0] data);
        for (integer n = 7; n >= 0; n = n - 1) begin
            @(negedge sclk);
            miso <= #14 data[n];
        end
    endtask

    task reply(input [39:0] data, input integer len);
        wait (`SPI.state_r == `SPI.RECEIVING_RESPONSE);
        repeat (7) @(negedge sclk);
        for (integer n = len; n > 0; n = n - 1)
            send_byte(data[n*8-1 -: 8]);
        @(negedge sclk);
        miso <= 1;
        // Count a full idle byte on the pins, independent of the RX pipeline.
        if (`SPI.sd_cmd_data_i[39:32] == 8'h51)
            repeat (7) @(negedge sclk);
        else
            wait (`SPI.state_r == `SPI.CHECK_RESPONSE);
    endtask

    task send_payload(input integer i, input integer mode, input bit replay);
        integer j,k,sector;
        reg [7:0] data;
        reg [15:0] crc;
        reg [31:0] lba;
        for (sector=0; sector<24; sector=sector+1) begin
            lba = (i ? 32'h2fc0 : 32'h2f80) + sector;
            wait (`SPI.state_r == `SPI.RECEIVING_RESPONSE);
            if (`SPI.sd_cmd_data_i !== {8'h51,lba} || done || plan !== 0)
                $fatal(1,"Wrong payload address or premature selection");
            reply(0,1);
            send_byte(8'hfe);
            crc=0;
            for (j=0; j<512; j=j+1) begin
                data = i*97 + sector + j;
                if (((mode==7 && i) || (mode==12 && replay)) && sector==23 && j==511) data = data ^ 1;
                send_byte(data);
                for (k=7; k>=0; k=k-1)
                    crc = (crc << 1) ^ ((crc[15] ^ data[k]) ? 16'h1021 : 16'h0);
            end
            send_byte(crc[15:8]);
            send_byte(crc[7:0] ^ (((mode==8 && i) || (mode==13 && replay)) && sector==2));
            @(negedge sclk);
            miso <= 1;
            wait (`SPI.state_r == `SPI.STOP_TRANSFERRING);
            if (((mode==8 && i) || (mode==13 && replay)) && sector==2) break;
        end
    endtask

    task run_image(input integer chr, input bit corrupt, input integer mode, input [7:0] expected, input [7:0] expected_plan);
        integer last, i, j, k, sector;
        reg [7:0] data;
        reg [15:0] crc;
        reg [31:0] rom_id, lba, checksum;
        rom_id = chr ? 32'h1ecbc219 : 32'h2d4b30d0;
        switches = 8'h40; // SW14 selects slot 2.
        skip = mode == 6;
        rst = 1;
        repeat (10) @(negedge clk);
        rst = 0;
        reply(1,1);
        reply(40'h01000001AA,5);
        reply(1,1);
        reply(40'h0140380000,5);
        reply(1,1);
        reply(0,1);
        reply(40'h00C0380000,5);
        switches = 0; // No effect after the slot was latched.
        wait (`SPI.state_r == `SPI.RECEIVING_RESPONSE);
        skip = !skip;
        if (debug !== 8'h52) $fatal(1,"Expected header phase, got %h",debug);
        last = 32 + 16*chr;
        for (i = 0; i <= last; i = i + 1) begin
            reply(0,1);
            send_byte(8'hfe);
            crc = 0;
            for (j = 0; j < 512; j = j + 1) begin
                case (i*512+j)
                    0: data = "N";
                    1: data = "E";
                    2: data = "S";
                    3: data = 8'h1a;
                    4: data = 1;
                    5: data = chr;
                    default: data = (i*512+j < 16) ? 0 : i+j;
                endcase
                send_byte(data);
                for (k = 7; k >= 0; k = k - 1)
                    crc = (crc << 1) ^ ((crc[15] ^ data[k]) ? 16'h1021 : 16'h0);
            end
            send_byte(crc[15:8]);
            send_byte(crc[7:0] ^ (corrupt && i == last));
            @(negedge sclk);
            miso <= 1;
            wait (`SPI.state_r == `SPI.STOP_TRANSFERRING);
        end
        // 0: blank, 1: A matches, B wrong ROM, 2: bad A CRC, B matches,
        // 3: wrong slot/magic, 4: both valid, 5: bad B transport, 6: bypass.
        // 7: damaged B payload with good SD CRC16, 8: payload transport failure.
        // 9: nonadjacent generations, 10: sequence wrap, 11: damaged metadata.
        if (!corrupt && mode != 6) for (i=0; i<2; i=i+1) begin
            // Precomputed via test_sd_save_layout.writes, using the payload below.
            checksum = i ? 32'h66a98a8f : (chr ? 32'h1f500118 : 32'h2606fe77);
            if (mode == 9 && i) checksum = 32'h642dc273;
            if (mode == 10) checksum = i ? 32'haccd4d03 : 32'h1b66d7c7;
            lba = i ? 32'h2fff : 32'h2fbf;
            wait (`SPI.state_r == `SPI.RECEIVING_RESPONSE);
            if (debug !== (i ? 8'h73 : 8'h63)) $fatal(1,"Bad scan phase %h",debug);
            if (`SPI.sd_cmd_data_i !== {8'h51,lba} || done)
                $fatal(1,"Bad save command %h",`SPI.sd_cmd_data_i);
            reply(0,1);
            send_byte(8'hfe);
            crc = 0;
            for (j=0; j<512; j=j+1) begin
                data = 0;
                if (mode == 0) data = i ? 8'hff : 0;
                else case (j)
                    500: data = (mode == 3 && i == 1) ? 0 : "N";
                    501: data = "S";
                    502: data = (mode == 3 && i == 0) ? 3 : 2;
                    503: data = (mode == 9 && i) ? 5 : (mode == 10 ? 255 : 254) + i +
                                (mode == 11 && !i);
                    504: data = rom_id[7:0] ^ (mode == 1 && i == 1);
                    505: data = rom_id[15:8];
                    506: data = rom_id[23:16];
                    507: data = rom_id[31:24];
                    508,509,510,511: data = checksum[(j-508)*8 +: 8];
                    default: data = 0;
                endcase
                send_byte(data);
                for (k=7; k>=0; k=k-1)
                    crc = (crc << 1) ^ ((crc[15] ^ data[k]) ? 16'h1021 : 16'h0);
            end
            send_byte(crc[15:8]);
            send_byte(crc[7:0] ^ ((mode==2 && i==0) || (mode==5 && i==1)));
            @(negedge sclk);
            miso <= 1;
            wait (`SPI.state_r == `SPI.STOP_TRANSFERRING);
            if (mode==0 || mode==3 || (mode==1 && i) || (mode==2 && !i) ||
                (mode==5 && i)) continue;
            send_payload(i,mode,0);
        end
        if (expected_plan[7] || mode==12 || mode==13)
            send_payload(expected_plan[6] || mode>=12,mode,1);
        if (!corrupt) begin
            wait(done);
            @(negedge clk);
            if (writes!==12288 || cp!==expected_plan[7] || zero===cp)
                $fatal(1,"Bad RAM handoff: writes=%d copy=%b clear=%b",writes,cp,zero);
            for (j=0;j<12288;j=j+1) begin
                data=expected_plan[7] ? expected_plan[6]*97+(j>>9)+(j&511) : 0;
                if (main.ram_r[j]!==data) $fatal(1,"RAM mismatch %h got %h want %h",j,main.ram_r[j],data);
            end
        end
        repeat (256) @(negedge clk);
        if (allowed !== (!corrupt && (mode==0 || mode==4 || mode==7 || mode==10 || mode==11))) $fatal(1,"Unexpected write permission");
        if (plan !== expected_plan) $fatal(1,"mode=%d plan=%h expected=%h",mode,plan,expected_plan);
        if (expected_plan == 8'hbf && dut.next_seq_w !== 8'hff) $fatal(1,"Bad sequence");
        if (debug !== expected) $fatal(1,"mode=%d debug=%h expected=%h",mode,debug,expected);
        if (received !== last*512) $fatal(1,"Unexpected byte count %d",received);
        // zlib.crc32 over header + PRG + CHR, excluding 496 padding bytes.
        repeat (2048) begin
            if (rom_crc !== (corrupt ? 32'd0 : (chr ? 32'h1ecbc219 : 32'h2d4b30d0)))
                $fatal(1,"Incorrect ROM ID %h",rom_crc);
            @(negedge clk);
            if (done !== !corrupt || disabled !== corrupt || valid !== 0)
                $fatal(1,"done=%b disabled=%b valid=%b",done,disabled,valid);
            if (!corrupt && {fast,cs_en,sclk} !== 3'b101)
                $fatal(1,"fast=%b cs_en=%b sclk=%b",fast,cs_en,sclk);
        end
        $display("PASS debug=%h chr=%d corrupt=%b bytes=%d crc=%h",debug,chr,corrupt,received,rom_crc);
    endtask

    initial begin
        run_image(0,0,0,8'hb0,8'h20);
        run_image(1,0,1,8'hbe,8'hbf);
        run_image(0,0,2,8'hd5,8'h00);
        run_image(0,0,3,8'hb8,8'h20);
        run_image(0,0,4,8'hbf,8'he0);
        run_image(0,0,5,8'hea,8'h00);
        run_image(0,1,0,8'h58,8'h00);
        run_image(1,0,6,8'h81,8'h00);
        run_image(0,1,6,8'h58,8'h00);
        run_image(0,0,7,8'hbe,8'hbf);
        run_image(0,0,8,8'hee,8'h00);
        run_image(0,0,9,8'hff,8'h00);
        run_image(0,0,10,8'hbf,8'he1);
        run_image(0,0,11,8'hbd,8'he0);
        // Re-read corruption with valid CRC16, then transport failure.
        run_image(0,0,12,8'h82,8'h00);
        run_image(0,0,13,8'h82,8'h00);
        $display("PASS SD standby and RAM restore");
        $finish;
    end
    initial #600000000 $fatal(1,"Timeout after %d bytes",received);
endmodule
`undef SPI
