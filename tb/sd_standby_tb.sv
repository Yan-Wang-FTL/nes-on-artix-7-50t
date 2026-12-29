`timescale 1ns/1ps
`define SPI dut.sd_card_controller.sdspi_controller
module sd_standby_tb;
    reg clk = 0, rst = 1, miso = 1;
    wire sclk, cs_en, disabled, fast, done, valid;
    wire [31:0] rom_crc;
    integer received;
    wire [7:0] debug;
    reg skip;
    reg [7:0] switches;
    always #10 clk = ~clk;
    always @(posedge clk)
        if (rst) received <= 0;
        else if (valid) received <= received + 1;

    wire rclk, rcs, rmosi, rme, cs, mosi, ce, me, busy;
    sd_spi_bus bus (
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
        if (!done && {sclk,cs,ce,mosi,me} !== {rclk,rcs,cs_en,rmosi,rme})
            $fatal(1,"Reader signals changed before handoff");
        if (done && {rclk,cs_en,sclk,cs,ce,mosi,me,busy} !== 8'b10111110)
            $fatal(1,"Unsafe handoff or unexpected writer activity");
    end

    nes_boot_controller dut (
        .clk_i(clk), .rst_i(rst), .spi_miso_i(miso), .spi_clk_o(rclk), .spi_ncs_o(rcs),
        .spi_mosi_o(rmosi), .spi_mosi_en_o(rme),
        .spi_ncs_en_o(cs_en), .sd_disable_o(disabled), .sd_clk_full_speed_o(fast),
        .skip_scan_i(skip), .save_debug_o(debug), .nes_game_index_i(switches), .boot_receiver_ready_i(1'b1),
        .rom_crc32_o(rom_crc), .nes_boot_complete_o(done), .boot_data_valid_o(valid)
    );

    task send_byte(input [7:0] data);
        for (integer n = 7; n >= 0; n = n - 1) begin
            @(negedge sclk);
            miso <= data[n];
        end
    endtask

    task reply(input [39:0] data, input integer len);
        wait (`SPI.state_r == `SPI.RECEIVING_RESPONSE);
        repeat (7) @(negedge sclk);
        for (integer n = len; n > 0; n = n - 1)
            send_byte(data[n*8-1 -: 8]);
        @(negedge sclk);
        miso <= 1;
        wait (`SPI.state_r == `SPI.CHECK_RESPONSE);
    endtask

    task run_image(input integer chr, input bit corrupt, input integer mode, input [7:0] expected);
        integer last, i, j, k;
        reg [7:0] data;
        reg [15:0] crc;
        reg [31:0] rom_id, lba;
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
            wait (`SPI.state_r == `SPI.RECEIVING_TOKEN);
            repeat (6) @(negedge sclk);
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
        // 3: A wrong slot, B wrong magic, 4: both match, 5: bad B CRC.
        if (!corrupt && mode != 6) for (i=0; i<2; i=i+1) begin
            lba = i ? 32'h2fff : 32'h2fbf;
            wait (`SPI.state_r == `SPI.RECEIVING_RESPONSE);
            if (debug !== (i ? 8'h73 : 8'h63)) $fatal(1,"Bad scan phase %h",debug);
            if (`SPI.sd_cmd_data_i !== {8'h51,lba} || done)
                $fatal(1,"Bad save command %h",`SPI.sd_cmd_data_i);
            reply(0,1);
            wait (`SPI.state_r == `SPI.RECEIVING_TOKEN);
            repeat (6) @(negedge sclk);
            send_byte(8'hfe);
            crc = 0;
            for (j=0; j<512; j=j+1) begin
                data = 0;
                if (mode == 0) data = i ? 8'hff : 0;
                else case (j)
                    500: data = (mode == 3 && i == 1) ? 0 : "N";
                    501: data = "S";
                    502: data = (mode == 3 && i == 0) ? 3 : 2;
                    503: data = 8'hfe + i;
                    504: data = rom_id[7:0] ^ (mode == 1 && i == 1);
                    505: data = rom_id[15:8];
                    506: data = rom_id[23:16];
                    507: data = rom_id[31:24];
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
        end
        repeat (256) @(negedge clk);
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
        run_image(0,0,0,8'hb0);
        run_image(1,0,1,8'hbe);
        run_image(0,0,2,8'hd5);
        run_image(0,0,3,8'hb8);
        run_image(0,0,4,8'hbf);
        run_image(0,0,5,8'hea);
        run_image(0,1,0,8'h58);
        run_image(1,0,6,8'h81);
        run_image(0,1,6,8'h58);
        $display("PASS SD standby");
        $finish;
    end
    initial #180000000 $fatal(1,"Timeout after %d bytes",received);
endmodule
`undef SPI
