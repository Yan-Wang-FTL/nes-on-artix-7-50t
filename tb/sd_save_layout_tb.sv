`timescale 1ns/1ps
module sd_save_layout_tb;
    reg [7:0] slot, a, b;
    reg ok, av, bv;
    wire conflict, rv, rb, tv, tb_sel;
    wire [7:0] seq;
    wire [31:0] ad, bd, ac, bc, target_addr, commit_addr;
    integer i, j;
    sd_save_layout dut (
        .slot_i(slot), .scan_ok_i(ok), .a_valid_i(av), .b_valid_i(bv),
        .a_seq_i(a), .b_seq_i(b), .conflict_o(conflict),
        .restore_valid_o(rv), .restore_b_o(rb), .target_valid_o(tv),
        .target_b_o(tb_sel), .next_seq_o(seq),
        .a_data_o(ad), .b_data_o(bd), .a_commit_o(ac), .b_commit_o(bc),
        .target_data_o(target_addr), .target_commit_o(commit_addr)
    );
    task check_plan(input bit valid, input bit from_b, input bit to_b, input [7:0] next_id);
        begin
            #1;
            if ({conflict,tv,rv,rb,tb_sel,seq} !== {1'b0,1'b1,valid,from_b,to_b,next_id} ||
                target_addr !== (to_b ? bd : ad) || commit_addr !== (to_b ? bc : ac))
                $fatal(1,"Unexpected plan for a=%d b=%d",a,b);
        end
    endtask
    initial begin
        ok=0; av=0; bv=0; a=0; b=0; slot=0; #1;
        if ({tv,rv} !== 0) $fatal(1,"Incomplete scan");
        ok=1;
        for (i=0; i<256; i=i+1) begin
            slot=i;
            check_plan(0,0,0,0);
            if (ad !== i*4096+3968 || bd !== i*4096+4032 ||
                ac !== i*4096+4031 || bc !== i*4096+4095)
                $fatal(1,"Slot %d",i);
        end
        for (i=0; i<256; i=i+1) begin
            av=1; bv=0; a=i; check_plan(1,0,1,i+1);
            av=0; bv=1; b=i; check_plan(1,1,0,i+1);
            av=1;
            for (j=0; j<256; j=j+1) begin
                b=j;
                if (j == (i+1)%256) check_plan(1,1,0,j+1);
                else if (i == (j+1)%256) check_plan(1,0,1,i+1);
                else begin
                    #1;
                    if ({conflict,tv,rv} !== 3'b100) $fatal(1,"Ambiguous copies");
                end
            end
        end
        ok=0; a=2; b=3; #1;
        if ({tv,rv} !== 0) $fatal(1,"I/O error must block both actions");
        $display("PASS 256 slots, single copies, 65536 pairs, scan gating");
        $finish;
    end
endmodule
