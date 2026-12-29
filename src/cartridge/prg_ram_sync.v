// MIT License. See LICENSE for details.
// Snapshot and resynchronize the first 12 KiB of physical cartridge RAM.
// All ports are synchronous to the PRG RAM clock. A write accepted on the
// freeze request edge is included in the snapshot. Hold request until done.
module prg_ram_sync (
    input  wire        clk_i,
    input  wire        rst_i,
    input  wire        main_wr_i,
    input  wire [13:0] main_addr_i,
    input  wire [7:0]  main_data_i,
    output wire        scan_rd_o,
    output wire [13:0] scan_addr_o,
    input  wire [7:0]  scan_data_i,
    input  wire        freeze_i,
    output wire        ready_o,
    output wire        frozen_o,
    input  wire        snapshot_rd_i,
    input  wire [13:0] snapshot_addr_i,
    output wire [7:0]  snapshot_data_o,
    output wire        snapshot_valid_o
);
    localparam [1:0] RESYNC_READ  = 2'd0,
                     RESYNC_WRITE = 2'd1,
                     MIRROR       = 2'd2,
                     FROZEN       = 2'd3;
    localparam [13:0] LAST = 14'h2fff;
    reg [1:0] state_r;
    reg [13:0] addr_r;

    assign ready_o = !rst_i && state_r == MIRROR;
    assign frozen_o = !rst_i && state_r == FROZEN;
    assign scan_addr_o = addr_r;
    assign scan_rd_o = !rst_i && state_r == RESYNC_READ && !main_wr_i;

    // A CPU write owns the shadow write port. Retry from READ even when
    // the CPU writes another byte: the pending copy did not reach RAM.
    wire copy_w = state_r == RESYNC_WRITE && !main_wr_i;
    wire mirror_w = main_wr_i && main_addr_i <= LAST;
    shadow_prg_ram shadow (
        .clk_i(clk_i),
        .frozen_i(frozen_o),
        .wr_i(!rst_i && (mirror_w || copy_w)),
        .wr_addr_i(copy_w ? addr_r : main_addr_i),
        .wr_data_i(copy_w ? scan_data_i : main_data_i),
        .rd_i(snapshot_rd_i),
        .rd_addr_i(snapshot_addr_i),
        .rd_data_o(snapshot_data_o),
        .rd_valid_o(snapshot_valid_o)
    );

    always @(posedge clk_i) begin
        if (rst_i) begin
            state_r <= RESYNC_READ;
            addr_r <= 0;
        end else begin
            case (state_r)
                RESYNC_READ: if (!main_wr_i) state_r <= RESYNC_WRITE;
                RESYNC_WRITE: begin
                    state_r <= RESYNC_READ;
                    if (!main_wr_i) begin
                        if (addr_r == LAST) begin
                            addr_r <= 0;
                            state_r <= MIRROR;
                        end else
                            addr_r <= addr_r + 1'b1;
                    end
                end
                MIRROR: if (freeze_i) state_r <= FROZEN;
                FROZEN: if (!freeze_i) state_r <= RESYNC_READ;
            endcase
        end
    end
endmodule
