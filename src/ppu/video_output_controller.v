
/*
 * Description : Video output controller (ppu picture buffer and VGA controller) module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


`include "defines.vh"


module video_output_controller
    (
        input  wire       ppu_clk_i,          // PPU clock

        input  wire       vga_clk_i,          // VGA clock
        input  wire       vga_rst_i,          // VGA reset

        input  wire [7:0] ppu_output_pixel_i, // Current PPU output pixel
        input  wire [8:0] ppu_x_pos_i,        // Horizontal PPU position
        input  wire [8:0] ppu_y_pos_i,        // Vertical PPU position

        output wire       vga_hsync_o,        // VGA horizontal sync
        output wire       vga_vsync_o,        // VGA vertical sync
        output wire [3:0] vga_red_o,          // VGA red component
        output wire [3:0] vga_green_o,        // VGA green component
        output wire [3:0] vga_blue_o          // VGA blue component
    );


    // PPU-to-VGA boundaries and timing
    localparam ACTIVE_COLUMNS_PER_ROW         = 640;
    localparam ACTIVE_ROWS_PER_SCREEN         = 480;
    localparam PPU_COLUMNS_PER_ROW            = 512; // Scale each axis by two
    localparam PPU_ROWS_PER_SCREEN            = 480; // Scale each axis by two
    localparam ACT_CLMNS_RW                   = ACTIVE_COLUMNS_PER_ROW;
    localparam ACT_RWS_SCRN                   = ACTIVE_ROWS_PER_SCREEN;
    localparam PPU_CLMNS_RW                   = PPU_COLUMNS_PER_ROW;
    localparam PPU_RWS_SCRN                   = PPU_ROWS_PER_SCREEN;
    localparam PPU_COLUMNS_BOUNDARIES_PER_ROW = (ACT_CLMNS_RW - PPU_CLMNS_RW) / 2;
    localparam PPU_CLMNS_BOUNDS_RW            = PPU_COLUMNS_BOUNDARIES_PER_ROW;
    localparam BUFFER_TO_DISPLAY_LATENCY      = 3;
    localparam B2DL                           = BUFFER_TO_DISPLAY_LATENCY;
    localparam PPU_TO_BUFFER_LATENCY          = 1;
    localparam PPU2BL                         = PPU_TO_BUFFER_LATENCY;


    wire [9:0] vga_column_counter_w;
    wire [9:0] vga_row_counter_w;

    // Store six palette bits per pixel in distributed RAM. This saves 122,880 bits
    // over an 8-bit 256 x 240 buffer. Map out-of-range indices to black ($3F).
    wire [5:0] pixel_line_w [239:0];
    wire       display_w;

    wire [8:0] ppu_x_coord_w;
    wire [7:0] ppu_x_addr_w;
    wire       ppu_wr_w [239:0];

    reg  [8:0] vga_x_coord_r;
    wire [8:0] vga_x_coord_next_w;
    wire [7:0] vga_x_addr_w;
    wire [7:0] vga_y_addr_w;
    reg        vga_in_en_r;
    reg  [7:0] vga_in_pixel_r;
    wire [7:0] vga_in_pixel_next_w;


    // VGA controller
    vga_controller
        vga
        (
            .clk_i             (vga_clk_i           ),
            .rst_i             (vga_rst_i           ),

            .input_pixel_i     (vga_in_pixel_r      ),

            .column_counter_o  (vga_column_counter_w),
            .row_counter_o     (vga_row_counter_w   ),

            .vga_hsync_o       (vga_hsync_o         ),
            .vga_vsync_o       (vga_vsync_o         ),
            .vga_red_o         (vga_red_o           ),
            .vga_green_o       (vga_green_o         ),
            .vga_blue_o        (vga_blue_o          )
        );


    /* Start fetching three VGA cycles early (B2DL = 3). The buffer read,
     * vga_in_pixel_r and the RGB output registers each take one cycle. */
    assign display_w = (vga_column_counter_w > (PPU_CLMNS_BOUNDS_RW - 1'b1 - B2DL))         &&
                       (vga_column_counter_w < (ACT_CLMNS_RW - PPU_CLMNS_BOUNDS_RW - B2DL)) &&
                       (vga_row_counter_w    < (ACT_RWS_SCRN));

    /* Delay the pixel enable by one cycle to match the buffer read.
     * The 9-bit horizontal counter wraps naturally after 512 displayed
     * columns, ready for the next line. */
    always @(posedge vga_clk_i)
        if (vga_rst_i) begin
            vga_x_coord_r  <= 9'h0;
        end else begin
            vga_x_coord_r  <= vga_x_coord_next_w;
        end

    always @(posedge vga_clk_i)
        begin
            vga_in_en_r    <= display_w;
            vga_in_pixel_r <= vga_in_pixel_next_w;
        end

    // Dropping bit 0 repeats each pixel and each scanline twice. The 512 visible
    // NES columns leave a 64-pixel border on each side of a 640-pixel VGA line.
    assign vga_x_addr_w        = vga_x_coord_r    [8:1];
    assign vga_y_addr_w        = vga_row_counter_w[8:1];

    assign vga_x_coord_next_w  = vga_x_coord_r + display_w;
    assign vga_in_pixel_next_w = (vga_in_en_r) ? {2'b00, pixel_line_w[vga_y_addr_w]} : 8'h0F;

    /* The PPU starts rendering at x = 1. Its output register delays
     * the first pixel until x = 2, so subtract the extra cycle
     * when computing the write address (PPU2BL = 1). */
    assign ppu_x_coord_w       = ppu_x_pos_i - 1'b1 - PPU2BL;
    assign ppu_x_addr_w        = ppu_x_coord_w[7:0];

    /* Buffer PPU pixels for scanout at the VGA resolution
     * and pixel clock. */
    generate
        // The PPU writes one row while VGA reads the same column from every row.
        // The VGA row selects one result. Clocks are independent and share one frame,
        // so scanout may show parts of two frames if the writer catches the reader.
        for (genvar i = 0; i < 240; i = i + 1) begin : ppu_to_vga_buffer

            assign ppu_wr_w[i] = (ppu_x_coord_w < 9'd256) && (ppu_y_pos_i == i);


            // One memory per NES scanline
            simple_dual_port_2_clock_ram
                #(
                    .DATA_WIDTH(6                 ),
                    .RAM_DEPTH (256               ),
                    .RAM_STYLE ("distributed"     ),
                    .INIT_VAL  (`MEM_INIT_VAL     ),
                    .SIMULATION(`MEM_SIM          )
                )
                pixel_line_buffer
                (
                    .clka_i    (ppu_clk_i         ),
                    .addra_i   (ppu_x_addr_w      ),
                    .wra_i     (ppu_wr_w[i]       ),
                    .dina_i    ((|ppu_output_pixel_i[7:6])? 6'h3F : ppu_output_pixel_i[5:0]),
                    .clkb_i    (vga_clk_i         ),
                    .addrb_i   (vga_x_addr_w      ),
                    .rdb_i     (display_w         ),
                    .doutb_o   (pixel_line_w[i]   )
                );


        end
    endgenerate


endmodule
