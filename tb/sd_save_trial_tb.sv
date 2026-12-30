`timescale 1ns/1ps
module sd_save_trial_tb;
    reg clk=0, ram=0, rst=1, boot=0, press=1, allowed=0, first_b=0;
    reg [7:0] first_seq=0;
    always #10 clk=~clk;
    always #23 ram=~ram;
    initial #50000000 $fatal(1,"Timeout");
    wire freeze,frozen,ready,rd,rv,scan;
    wire [13:0] scan_addr,addr;
    wire [7:0] q,status,seq;
    reg [7:0] main_q;
    always @(posedge ram) if (scan) main_q <= scan_addr[7:0];
    prg_ram_sync sync (
        .stage_clk_i(clk), .stage_wr_i(1'b0), .stage_addr_i(14'd0), .stage_data_i(8'd0),
        .boot_rst_i(rst), .copy_req_i(1'b0), .clear_req_i(1'b0),
        .clk_i(ram), .rst_i(rst), .main_wr_i(frozen), .main_addr_i(14'h13),
        .main_data_i(8'hee), .scan_rd_o(scan), .scan_addr_o(scan_addr),
        .scan_data_i(main_q), .freeze_i(freeze), .frozen_o(frozen), .ready_o(ready),
        .snapshot_rd_i(rd), .snapshot_addr_i(addr), .snapshot_data_o(q),
        .snapshot_valid_o(rv)
    );
    sd_save_trial #(.FILTER_CYCLES(8)) dut (
        .clk_i(clk),.rst_i(rst),.boot_i(boot),.button_i(press),.allowed_i(allowed),
        .first_b_i(first_b),.first_seq_i(first_seq),.slot_i(8'd2),.rom_crc_i(32'h9e179d92),
        .ram_clk_i(ram),.ram_rst_i(rst),.ram_ready_i(ready),.frozen_i(frozen),
        .freeze_o(freeze),.rd_o(rd),.addr_o(addr),.q_i(q),.q_valid_i(rv),
        .status_o(status),.seq_o(seq)
    );
    integer launches=0, transfers=0;
    always @(posedge clk) begin
        if (dut.launch_w) launches <= launches+1;
        if (dut.take_w) transfers <= transfers+1;
    end
    task delay_cycles(input integer n);
        repeat(n) @(negedge clk);
    endtask
    task trial(input [7:0] expected, input [7:0] expected_seq);
        begin
            press=0; delay_cycles(30);
            press=1; delay_cycles(3); press=0; delay_cycles(5);
            if (status[6]) $fatal(1,"Bounce");
            launches=0; transfers=0; press=1;
            while (!status[6]) @(negedge clk);
            while (!(status[7] || status[4])) @(negedge clk);
            delay_cycles(60);
            if (status !== expected || seq !== expected_seq || launches!=25 ||
                transfers!=12800 || frozen) $fatal(1,"Trial status %h seq %h",status,seq);
            $display("PASS status=%h next=%h",status,seq);
        end
    endtask
    initial begin
        delay_cycles(15); rst=0; boot=1; wait(ready); delay_cycles(40);
        if (launches || status!==0) $fatal(1,"Blocked scan");
        allowed=1; delay_cycles(60);
        if (launches || status!==8'h80) $fatal(1,"Held at boot");
        trial(8'ha1,1);
        trial(8'haa,2);
        boot=0; rst=1; first_b=1; first_seq=255; delay_cycles(15);
        rst=0; boot=1; wait(status[7]); delay_cycles(60);
        if (status!==8'h80 || seq!==255) $fatal(1,"Reset");
        trial(8'ha9,0);
        $display("PASS dry run");
        $finish;
    end
endmodule
