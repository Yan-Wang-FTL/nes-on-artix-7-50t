`timescale 1ns/1ps
// Card-side test. Drive MISO at falling edges and inspect MOSI at rising edges.
module sd_block_writer_tb;
    reg clk=0, rst=1, start=0, miso=1;
    reg [31:0] lba;
    wire sclk, cs, mosi, ready, busy, done;
    wire [3:0] error_code;
    integer accepted, delay_count, scenario;
    wire valid = (scenario != 4 || accepted < 9) && accepted < 512 && delay_count == 0;
    always #10 clk = ~clk;
    initial #8000000 $fatal(1, "Writer test timed out");

    sd_spi_bus #(.BUSY_BYTES(8), .SOURCE_CYCLES(32)) dut (
        .boot_complete_i(1'b1),
        .reader_clk_i(1'b1), .reader_ncs_i(1'b1), .reader_ncs_en_i(1'b0),
        .reader_mosi_i(1'b1), .reader_mosi_en_i(1'b0),
        .clk_i(clk), .rst_i(rst), .start_i(start), .block_i(lba),
        .data_i(accepted[7:0]), .valid_i(valid), .ready_o(ready),
        .busy_o(busy), .done_o(done), .error_o(error_code),
        .spi_clk_o(sclk), .spi_ncs_o(cs), .spi_mosi_o(mosi), .spi_miso_i(miso)
    );

    always @(posedge clk) begin
        if (rst || (start && !busy)) begin
            accepted <= 0;
            delay_count <= 0;
        end else if (ready && valid) begin
            accepted <= accepted + 1;
            delay_count <= 18 + (accepted % 17);
        end else if (delay_count > 0)
            delay_count <= delay_count - 1;
        if (!rst && ready && !valid && !sclk)
            $fatal(1, "Clock advanced while waiting for a byte");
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

    task test_case;
        input integer mode;
        integer j;
        begin
            scenario = mode;
            @(negedge clk);
            start = 1; lba = 32'h1234abcd;
            @(negedge clk);
            start = 0; lba = 0;
            if (busy !== 1) $fatal(1, "Writer did not accept start");
            @(negedge clk); // CS is registered after the bus mux.
            if (busy !== 1 || cs !== 0) $fatal(1, "Start not accepted");
            if (mode == 1)
                repeat (8) exchange('hff, 0, 0);
            else begin
                exchange('hff, 'hff, 0);
                command(48'h58_1234abcd_fd);
                if (mode == 2)
                    repeat (16) exchange('hff, 'hff, 0);
                else if (mode == 3)
                    exchange('hff, 'h20, 0);
                else begin
                    exchange('hff, 'hff, 0);
                    exchange('hff, 0, 0);
                    exchange('hff, 'hff, 0);
                    exchange('hfe, 'hff, 0);
                    for (j=0; j<(mode==4 ? 9 : 512); j=j+1)
                        exchange(j[7:0], 'hff, 0);
                    if (mode != 4) begin
                        // CRC-16/XMODEM of 00..ff repeated twice, initial value 0.
                        exchange('h40, 'hff, 0);
                        exchange('hda, 'hff, 0);
                        case (mode)
                            5: repeat (16) exchange('hff, 'hff, 0);
                            6: exchange('hff, 'h0b, 0);
                            7: exchange('hff, 'h0d, 0);
                            8: exchange('hff, 'h00, 0);
                            default: begin
                                exchange('hff, 'hff, 0);
                                exchange('hff, 'he5, 0);
                                if (mode == 9)
                                    repeat (8) exchange('hff, 0, 0);
                                else begin
                                    repeat (3) exchange('hff, 0, 0);
                                    exchange('hff, 'hff, 0);
                                    command(48'h4d_00000000_0d);
                                    exchange('hff, 0, 0);
                                    exchange('hff, mode==10 ? 8'h04 : 8'h00, 0);
                                end
                            end
                        endcase
                    end
                end
            end
            exchange('hff, 'hff, 1);
            @(posedge done);
            #1;
            if (error_code !== mode[3:0] || busy !== 0 || cs !== 1 || sclk !== 1 ||
                accepted != (mode==4 ? 9 : (mode>=1 && mode<=3 ? 0 : 512)))
                $fatal(1, "Case %0d error=%0d count=%0d", mode, error_code, accepted);
            @(posedge clk); #1;
            if (done !== 0) $fatal(1, "Done must be a pulse");
            $display("PASS case=%0d accepted=%0d", mode, accepted);
        end
    endtask

    integer i;
    initial begin
        repeat (4) @(negedge clk);
        rst = 0;
        for (i=0; i<=10; i=i+1) test_case(i);
        test_case(0);
        $finish;
    end
endmodule
