
/*
 * Description : Asynchronous FIFO module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


`include "defines.vh"


module async_fifo
    #(
        parameter DATA_WIDTH = 8,                // Data width in bits
        parameter FIFO_DEPTH = 16                // FIFO depth must be a power of two and at least four
    )
    (
        input  wire                  wd_clk_i,   // FIFO write clock
        input  wire                  wd_rst_i,   // Write domain reset
        input  wire                  wd_write_i, // FIFO write request
        input  wire [DATA_WIDTH-1:0] wd_data_i,  // FIFO write data
        output wire                  wd_full_o,  // FIFO full

        input  wire                  rd_clk_i,   // FIFO read clock
        input  wire                  rd_rst_i,   // Read domain reset
        input  wire                  rd_read_i,  // FIFO read request
        output wire [DATA_WIDTH-1:0] rd_data_o,  // FIFO read data
        output wire                  rd_empty_o  // FIFO empty
    );


    `include "function_clogb2.vh"


    // Address width
    localparam ADDRESS_WIDTH = __clogb2__(FIFO_DEPTH);
    localparam AW            = ADDRESS_WIDTH;


    // FIFO status
    reg           wd_full_r;
    wire          wd_full_next_w;
    reg           rd_empty_r;
    wire          rd_empty_next_w;

    // Write domain signals
    (* DONT_TOUCH = "TRUE" *)
    reg  [  AW:0] wd_wgray_r;
    wire [  AW:0] wd_wgray_next_w;
    reg  [  AW:0] wd_ptr_r;
    wire [  AW:0] wd_ptr_next_w;
    wire          wd_mem_wren_w;
    wire [AW-1:0] wd_act_ptr_w;
    (* ASYNC_REG = "TRUE" *)
    reg  [  AW:0] wd_rgray_r [1:0];

    // Read domain signals
    (* DONT_TOUCH = "TRUE" *)
    reg  [  AW:0] rd_rgray_r;
    wire [  AW:0] rd_rgray_next_w;
    reg  [  AW:0] rd_ptr_r;
    wire [  AW:0] rd_ptr_next_w;
    wire          rd_mem_rden_w;
    wire [AW-1:0] rd_act_ptr_w;
    (* ASYNC_REG = "TRUE" *)
    reg  [  AW:0] rd_wgray_r [1:0];


    /* To check for space in the FIFO, compare the next write pointer
     * with the Gray-coded read pointer synchronized into
     * the write clock domain.
     * The FIFO is full when the write pointer leads by 2**AW entries.
     * In binary the two pointers then differ only in the high bit,
     * which toggles each time the pointer wraps around the buffer.
     * Gray encoding computes g = b ^ (b >> 1).
     * Flipping the binary wrap bit inverts both high bits of g
     * and leaves all lower Gray bits unchanged. */
    assign wd_full_next_w = (wd_wgray_next_w == {~wd_rgray_r[1][AW:AW-1], wd_rgray_r[1][AW-2:0]});

    /* When a write is requested and the FIFO has space,
     * store the data, advance the binary pointer
     * and encode the new pointer in Gray code. */
    assign wd_mem_wren_w   = wd_write_i && ~wd_full_r;
    assign wd_ptr_next_w   = wd_ptr_r + wd_mem_wren_w;
    assign wd_wgray_next_w = {wd_ptr_next_w[AW], wd_ptr_next_w[AW-1:0] ^ wd_ptr_next_w[AW:1]};

    /* Synchronize the Gray-coded read pointer into the write domain.
     * Update both representations of the write pointer.
     * The binary pointer addresses the local memory.
     * The Gray pointer communicates write progress to the read domain.
     * Register the full flag for the next cycle. */
    always @(posedge wd_clk_i)
        if (wd_rst_i) begin
            wd_rgray_r[1] <= {(AW+1){1'b0}};
            wd_rgray_r[0] <= {(AW+1){1'b0}};
            wd_ptr_r      <= {(AW+1){1'b0}};
            wd_wgray_r    <= {(AW+1){1'b0}};
            wd_full_r     <= 1'b0;
        end else begin
            wd_rgray_r[1] <= wd_rgray_r[0];
            wd_rgray_r[0] <= rd_rgray_r;
            wd_ptr_r      <= wd_ptr_next_w;
            wd_wgray_r    <= wd_wgray_next_w;
            wd_full_r     <= wd_full_next_w;
        end


    /* To check whether data is available, compare the next read pointer
     * with the Gray-coded write pointer synchronized into
     * the read clock domain.
     * The FIFO is empty when both pointers match,
     * including the wrap bit. Equal binary pointers
     * also have identical Gray encodings. */
    assign rd_empty_next_w = (rd_rgray_next_w == rd_wgray_r[1]);

    /* When a read is requested and the FIFO contains data,
     * read the entry, advance the binary pointer
     * and encode the new pointer in Gray code. */
    assign rd_mem_rden_w   = rd_read_i && ~rd_empty_r;
    assign rd_ptr_next_w   = rd_ptr_r + rd_mem_rden_w;
    assign rd_rgray_next_w = {rd_ptr_next_w[AW], rd_ptr_next_w[AW-1:0] ^ rd_ptr_next_w[AW:1]};

    /* Synchronize the Gray-coded write pointer into the read domain.
     * Update both representations of the read pointer.
     * The binary pointer selects the local memory entry.
     * The Gray pointer communicates read progress to the write domain.
     * Update the empty flag. Reset leaves the FIFO empty,
     * so the flag starts high. */
    always @(posedge rd_clk_i)
        if (rd_rst_i) begin
            rd_wgray_r[1] <= {(AW+1){1'b0}};
            rd_wgray_r[0] <= {(AW+1){1'b0}};
            rd_ptr_r      <= {(AW+1){1'b0}};
            rd_rgray_r    <= {(AW+1){1'b0}};
            rd_empty_r    <= 1'b1;
        end else begin
            rd_wgray_r[1] <= rd_wgray_r[0];
            rd_wgray_r[0] <= wd_wgray_r;
            rd_ptr_r      <= rd_ptr_next_w;
            rd_rgray_r    <= rd_rgray_next_w;
            rd_empty_r    <= rd_empty_next_w;
        end


    /* Use the low pointer bits to address the FIFO memory.
     * The high bit tracks wraparound for full and empty detection. */
    assign wd_act_ptr_w = wd_ptr_r[AW-1:0];
    assign rd_act_ptr_w = rd_ptr_r[AW-1:0];


    // Dual-port memory
    simple_dual_port_2_clock_ram
        #(
            .DATA_WIDTH(DATA_WIDTH   ),
            .RAM_DEPTH (FIFO_DEPTH   ),
            .RAM_STYLE ("block"      ),
            .INIT_VAL  (`MEM_INIT_VAL),
            .SIMULATION(`MEM_SIM     )
        )
        memory
        (
            .clka_i    (wd_clk_i     ),
            .addra_i   (wd_act_ptr_w ),
            .wra_i     (wd_mem_wren_w),
            .dina_i    (wd_data_i    ),

            .clkb_i    (rd_clk_i     ),
            .addrb_i   (rd_act_ptr_w ),
            .rdb_i     (rd_mem_rden_w),
            .doutb_o   (rd_data_o    )
        );


    // Drive FIFO status outputs
    assign rd_empty_o = rd_empty_r;
    assign wd_full_o  = wd_full_r;


endmodule

