`timescale 1ns/1ps
module prg_ram_sync_tb;
    reg clk = 0, rst = 1, freeze = 0, wr = 0, read_snapshot = 0;
    reg [13:0] addr, snapshot_addr;
    reg [7:0] data;
    wire [13:0] scan_addr;
    wire [7:0] scan_data, q;
    wire scan_rd, ready, frozen, valid;
    reg [7:0] model [0:12287];
    reg [7:0] expected [0:12287];
    integer i, n;
    integer seed = 199;

    dual_port_prg_ram #(.INIT_VAL(1'b0)) main (
        .clk_i(clk), .addra_i(addr), .rda_i(1'b0), .wra_i(wr), .dina_i(data),
        .douta_o(), .addrb_i(scan_addr), .rdb_i(scan_rd), .doutb_o(scan_data)
    );
    prg_ram_sync dut (
        .stage_clk_i(clk), .stage_wr_i(1'b0), .stage_addr_i(14'd0), .stage_data_i(8'd0),
        .boot_rst_i(rst), .copy_req_i(1'b0), .clear_req_i(1'b0),
        .clk_i(clk), .rst_i(rst), .main_wr_i(wr), .main_addr_i(addr),
        .main_data_i(data), .scan_rd_o(scan_rd), .scan_addr_o(scan_addr),
        .scan_data_i(scan_data), .freeze_i(freeze), .ready_o(ready),
        .frozen_o(frozen), .snapshot_rd_i(read_snapshot),
        .snapshot_addr_i(snapshot_addr), .snapshot_data_o(q), .snapshot_valid_o(valid)
    );

    task tick;
        begin
            #4;
            if (wr && addr < 12288) model[addr] = data;
            if (wr && scan_rd) $fatal(1, "Read during CPU write");
            clk = 1;
            #4 clk = 0;
        end
    endtask

    task check_snapshot;
        begin
            if (!ready) $fatal(1, "Not ready");
            // The CPU write at the freeze boundary must be included.
            freeze = 1; wr = 1; addr = 12287; data = ~model[12287];
            tick;
            if (!frozen || ready) $fatal(1, "Freeze handshake failed");
            for (i = 0; i < 12288; i = i + 1) expected[i] = model[i];
            read_snapshot = 1;
            for (i = 0; i < 12288; i = i + 1) begin
                snapshot_addr = i;
                addr = i; data = ~expected[i];
                tick;
                if (!valid || q !== expected[i])
                    $fatal(1, "Frozen byte %h: expected %h got %h", i, expected[i], q);
            end
            read_snapshot = 0; freeze = 0; wr = 0;
            tick;
            if (ready || frozen || valid) $fatal(1, "Release failed");
        end
    endtask

    initial begin
        for (i = 0; i < 12288; i = i + 1) model[i] = 0;
        tick; rst = 0;
        repeat (24576) tick;
        if (!ready) $fatal(1, "Initial resync failed");
        wr = 1;
        for (i = 0; i < 12288; i = i + 1) begin
            addr = i; data = i ^ (i >> 8); tick;
        end
        check_snapshot;
        // Stall READ, then interrupt WRITE at the same and a different address.
        wr = 1; addr = 0; data = 8'h31; repeat (3) tick;
        wr = 0; tick;
        wr = 1; data = 8'h99; tick;
        if (scan_addr !== 0) $fatal(1, "Skipped same address");
        wr = 0; tick;
        wr = 1; addr = 42; data = 8'h75; tick;
        if (scan_addr !== 0) $fatal(1, "Skipped different address");
        wr = 0; repeat (2) tick;
        if (scan_addr !== 1) $fatal(1, "Retry did not advance");
        n = $urandom(seed);
        for (n = 0; n < 100000 && scan_addr != 12287; n = n + 1) begin
            wr = ($urandom % 4 == 0);
            addr = $urandom % 12288; data = $urandom;
            tick;
        end
        if (scan_addr !== 12287) $fatal(1, "Resync timeout");
        wr = 0; tick;
        wr = 1; addr = 0; data = 8'h3d; tick;
        if (ready || scan_addr !== 12287) $fatal(1, "Last byte skipped");
        wr = 0; repeat (2) tick;
        check_snapshot;
        repeat (12) tick;
        rst = 1; tick; rst = 0;
        repeat (24576) tick;
        check_snapshot;
        $display("PASS: mirror, 3 full snapshots, freeze boundary, retry, reset");
        $finish;
    end
endmodule
