`timescale 1ns/1ps
module dual_port_prg_ram_tb;
    reg clk = 0;
    reg [13:0] a, b;
    reg rd, wr, scan;
    reg [7:0] data;
    wire [7:0] qa, qb, legacy;
    reg [7:0] model [0:16383];
    reg [7:0] exp_a, exp_b;
    integer i;
    integer cycles = 0;

    single_port_no_change_ram #(.RAM_DEPTH(16384), .INIT_VAL(1'b0)) reference (
        .clka_i(clk), .addra_i(a), .rda_i(rd), .wra_i(wr),
        .dina_i(data), .douta_o(legacy)
    );
    dual_port_prg_ram #(.INIT_VAL(1'b0)) dut (
        .clk_i(clk), .addra_i(a), .rda_i(rd), .wra_i(wr),
        .dina_i(data), .douta_o(qa), .addrb_i(b), .rdb_i(scan), .doutb_o(qb)
    );

    task step;
        input [13:0] addr_a, addr_b;
        input read_a, write_a, read_b;
        input [7:0] value;
        begin
            a = addr_a;
            b = addr_b;
            rd = read_a;
            wr = write_a;
            scan = read_b;
            data = value;
            #4;
            if (qa !== exp_a || qb !== exp_b)
                $fatal(1, "Output changed before edge at cycle %0d", cycles);
            if (rd) exp_a = model[a];
            if (scan && !(wr && !rd && a == b)) exp_b = model[b];
            if (wr && !rd) model[a] = data;
            clk = 1;
            #1;
            if (qa !== legacy || qa !== exp_a || qb !== exp_b)
                $fatal(1, "Cycle %0d A=%h B=%h got=%h/%h expected=%h/%h legacy=%h",
                       cycles, a, b, qa, qb, exp_a, exp_b, legacy);
            #5 clk = 0;
            cycles = cycles + 1;
        end
    endtask

    initial begin
        for (i = 0; i < 16384; i = i + 1) model[i] = 0;
        step(0, 1, 1, 0, 1, 0);
        for (i = 0; i < 16384; i = i + 1)
            step(i, i-1, 0, 1, 1, i ^ (i >> 8));
        for (i = 0; i < 16384; i = i + 1)
            step(i, 16383-i, 1, 0, 1, 0);
        step(0, 42, 0, 0, 1, 0);
        step(0, 0, 0, 1, 1, 8'h5a); // Collision: B must hold.
        step(0, 0, 1, 0, 1, 0);     // Retry: both see the new byte.
        step(0, 0, 1, 1, 1, 8'ha5); // A read wins over A write.
        step(0, 0, 1, 0, 1, 0);
        step(1, 1, 0, 0, 0, 0);
        $display("PASS: %0d cycles, all 16384 addresses", cycles);
        $finish;
    end
endmodule
