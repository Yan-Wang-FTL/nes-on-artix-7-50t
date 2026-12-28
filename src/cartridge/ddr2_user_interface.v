
/*
 * Description : DDR2 user interface (CDC for write data and read data and interface to DDR2 controller) module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


module ddr2_user_interface
    (
        output wire [12:0] ddr2_addr_o,        // DDR address
        output wire [ 2:0] ddr2_ba_o,          // DDR bank address
        output wire        ddr2_ras_n_o,       // Row address strobe
        output wire        ddr2_cas_n_o,       // Column address strobe
        output wire        ddr2_we_n_o,        // DDR write enable
        output wire [ 0:0] ddr2_ck_p_o,        // Differential clock to the DDR device
        output wire [ 0:0] ddr2_ck_n_o,        // Differential clock to the DDR device
        output wire [ 0:0] ddr2_cke_o,         // DDR clock enable
        output wire [ 0:0] ddr2_cs_n_o,        // DDR chip select
        output wire [ 1:0] ddr2_dm_o,          // DDR write data mask
        output wire [ 0:0] ddr2_odt_o,         // DDR on-die termination enable
        inout  wire [15:0] ddr2_dq_io,         // Bidirectional DDR data bus
        inout  wire [ 1:0] ddr2_dqs_p_io,      // Differential DDR data strobes
        inout  wire [ 1:0] ddr2_dqs_n_io,      // Differential DDR data strobes

        input  wire        ddr2_cntrl_clk_i,   // DDR controller clock
        input  wire        ddr2_cntrl_rst_i,   // DDR controller reset

        input  wire        prg_rom_wr_mclk_i,  // PRG ROM load clock
        input  wire        prg_rom_wr_rst_i,   // Reset the asynchronous PRG write FIFO
        input  wire        prg_rom_wr_i,       // PRG ROM write enable
        input  wire [ 7:0] prg_rom_wr_data_i,  // Game data from the SD card
        output wire        prg_rom_wr_ready_o, // DDR controller ready for more data

        input  wire        prg_rom_rd_mclk_i,  // PRG ROM read clock
        input  wire        prg_rom_rd_rst_i,   // Reset the PRG read clock crossing
        input  wire        prg_rom_rd_i,       // PRG ROM read enable
        input  wire [18:0] prg_rom_rd_addr_i,  // PRG ROM address
        output wire [ 7:0] prg_rom_rd_data_o   // PRG ROM read data
    );


    // DDR controller interface signals
    wire        ui_clk_w;
    wire        ui_rst_w;
    wire        cntrl_iface_is_idle_w;
    wire        ui_ddr2_calib_complete_w;

    /* Clock domain crossing
     * for CPU reads during gameplay. */
    wire        rdprg_wd_clk_w;
    wire        rdprg_wd_rst_w;
    wire [18:0] rdprg_wd_data_w;
    wire        rdprg_wd_valid_w;
    wire        rdprg_rd_clk_w;
    wire        rdprg_rd_rst_w;
    wire        rdprg_rd_ready_w;
    wire [18:0] rdprg_rd_data_w;
    wire        rdprg_rd_valid_w;

    /* Clock domain crossing
     * for PRG writes during boot. */
    wire        wrsd_wd_clk_w;
    wire        wrsd_wd_rst_w;
    wire [ 7:0] wrsd_wd_data_w;
    wire        wrsd_wd_write_w;
    wire        wrsd_rd_clk_w;
    wire        wrsd_rd_rst_w;
    wire        wrsd_rd_read_w;
    wire [ 7:0] wrsd_rd_data_w;
    wire        wrsd_rd_empty_w;
    reg         wrsd_rd_valid_r;
    wire        wrsd_rd_valid_next_w;
    reg  [18:0] wrsd_rd_address_r;
    wire [18:0] wrsd_rd_address_next_w;

    // Requests to the DDR controller
    wire [26:0] ui_wr_address_w;
    wire [ 7:0] ui_wr_data_w;
    wire        ui_wr_request_w;

    wire [26:0] ui_rd_address_w;
    wire        ui_rd_request_w;
    wire        ui_rd_data_valid_w;
    wire [ 7:0] ui_rd_data_w;

    // PRG data read from DDR
    reg  [ 7:0] prg_rom_rd_data_r;
    wire [ 7:0] prg_rom_rd_data_next_w;

    // DDR ready signal for the SD loader
    (* DONT_TOUCH = "TRUE" *)
    reg         ui_ddr2_ready_r;
    wire        ui_ddr2_ready_next_w;
    (* ASYNC_REG = "TRUE" *)
    reg  [ 1:0] prg_rom_wr_ready_r;
    wire [ 1:0] prg_rom_wr_ready_next_w;


    // Read PRG data from DDR during gameplay
    assign rdprg_wd_clk_w   = prg_rom_rd_mclk_i;
    assign rdprg_wd_rst_w   = prg_rom_rd_rst_i;
    assign rdprg_wd_data_w  = prg_rom_rd_addr_i;
    assign rdprg_wd_valid_w = prg_rom_rd_i;

    assign rdprg_rd_clk_w   = ui_clk_w;
    assign rdprg_rd_rst_w   = ui_rst_w;
    assign rdprg_rd_ready_w = cntrl_iface_is_idle_w;


    // Transfer the CPU read address into the DDR user clock domain
    cross_clock_path
        #(
            .DATA_WIDTH           (19                      ),
            .USE_ACKNOWLEDGEMENT  ("FALSE"                 )
        )
        cross_read_prg
        (
            .wd_clk_i             (rdprg_wd_clk_w          ),
            .wd_rst_i             (rdprg_wd_rst_w          ),
            .wd_valid_i           (rdprg_wd_valid_w        ),
            .wd_data_i            (rdprg_wd_data_w         ),
            .wd_ready_o           (                        ),

            .rd_clk_i             (rdprg_rd_clk_w          ),
            .rd_rst_i             (rdprg_rd_rst_w          ),
            .rd_ready_i           (rdprg_rd_ready_w        ),
            .rd_data_o            (rdprg_rd_data_w         ),
            .rd_valid_o           (rdprg_rd_valid_w        )
        );


    /* Initialize DDR with PRG bytes
     * from the SD card. */
    assign wrsd_wd_clk_w   = prg_rom_wr_mclk_i;
    assign wrsd_wd_rst_w   = prg_rom_wr_rst_i;
    assign wrsd_wd_data_w  = prg_rom_wr_data_i;
    assign wrsd_wd_write_w = prg_rom_wr_i;

    assign wrsd_rd_clk_w   = ui_clk_w;
    assign wrsd_rd_rst_w   = ui_rst_w;
    assign wrsd_rd_read_w  = cntrl_iface_is_idle_w;

    always @(posedge wrsd_rd_clk_w)
        if (wrsd_rd_rst_w) begin
            wrsd_rd_address_r <= 19'h0;
            wrsd_rd_valid_r   <= 1'b0;
        end else begin
            wrsd_rd_address_r <= wrsd_rd_address_next_w;
            wrsd_rd_valid_r   <= wrsd_rd_valid_next_w;
        end

    assign wrsd_rd_valid_next_w   = cntrl_iface_is_idle_w && ~wrsd_rd_empty_w;
    assign wrsd_rd_address_next_w = wrsd_rd_address_r + wrsd_rd_valid_r;


    // Pass incoming PRG data through the asynchronous FIFO
    async_fifo
        #(
            .DATA_WIDTH           (8                       ),
            .FIFO_DEPTH           (512                     )
        )
        async_fifo_write_sd
        (
            .wd_clk_i             (wrsd_wd_clk_w           ),
            .wd_rst_i             (wrsd_wd_rst_w           ),
            .wd_write_i           (wrsd_wd_write_w         ),
            .wd_data_i            (wrsd_wd_data_w          ),
            .wd_full_o            (                        ),

            .rd_clk_i             (wrsd_rd_clk_w           ),
            .rd_rst_i             (wrsd_rd_rst_w           ),
            .rd_read_i            (wrsd_rd_read_w          ),
            .rd_data_o            (wrsd_rd_data_w          ),
            .rd_empty_o           (wrsd_rd_empty_w         )
        );


    // Assemble DDR interface requests
    assign ui_wr_address_w = {8'h0, wrsd_rd_address_r};
    assign ui_wr_data_w    = wrsd_rd_data_w;
    assign ui_wr_request_w = wrsd_rd_valid_r;

    assign ui_rd_address_w = {8'h0, rdprg_rd_data_w[18:0]};
    assign ui_rd_request_w = rdprg_rd_valid_w;


    // DDR controller interface
    ddr2_controller_interface
        ddr2_controller_interface
        (
            .ddr2_addr_o          (ddr2_addr_o             ),
            .ddr2_ba_o            (ddr2_ba_o               ),
            .ddr2_ras_n_o         (ddr2_ras_n_o            ),
            .ddr2_cas_n_o         (ddr2_cas_n_o            ),
            .ddr2_we_n_o          (ddr2_we_n_o             ),
            .ddr2_ck_p_o          (ddr2_ck_p_o             ),
            .ddr2_ck_n_o          (ddr2_ck_n_o             ),
            .ddr2_cke_o           (ddr2_cke_o              ),
            .ddr2_cs_n_o          (ddr2_cs_n_o             ),
            .ddr2_dm_o            (ddr2_dm_o               ),
            .ddr2_odt_o           (ddr2_odt_o              ),
            .ddr2_dq_io           (ddr2_dq_io              ),
            .ddr2_dqs_p_io        (ddr2_dqs_p_io           ),
            .ddr2_dqs_n_io        (ddr2_dqs_n_io           ),

            .ddr2_cntrl_clk_i     (ddr2_cntrl_clk_i        ),
            .ddr2_cntrl_rst_i     (ddr2_cntrl_rst_i        ),
            .ui_clk_o             (ui_clk_w                ),
            .ui_rst_o             (ui_rst_w                ),

            .rd_request_i         (ui_rd_request_w         ),
            .rd_address_i         (ui_rd_address_w         ),
            .rd_data_o            (ui_rd_data_w            ),
            .rd_data_valid_o      (ui_rd_data_valid_w      ),

            .wr_request_i         (ui_wr_request_w         ),
            .wr_address_i         (ui_wr_address_w         ),
            .wr_data_i            (ui_wr_data_w            ),

            .cntrl_iface_is_idle_o(cntrl_iface_is_idle_w   ),
            .init_calib_complete_o(ui_ddr2_calib_complete_w)
        );


    // Hold the last valid PRG data between DDR responses
    always @(posedge ui_clk_w)
        prg_rom_rd_data_r <= prg_rom_rd_data_next_w;

    // The DDR interface only guarantees data during a valid response.
    // Keep the previous byte available between responses.
    assign prg_rom_rd_data_next_w = (ui_rd_data_valid_w) ? ui_rd_data_w : prg_rom_rd_data_r;


    // Synchronize readiness for the next block into the SD clock domain
    always @(posedge ui_clk_w)
        if (ui_rst_w) begin
            ui_ddr2_ready_r    <= 1'b0;
        end else begin
            ui_ddr2_ready_r    <= ui_ddr2_ready_next_w;
        end

    always @(posedge prg_rom_wr_mclk_i)
        if (prg_rom_wr_rst_i) begin
            prg_rom_wr_ready_r <= 2'h0;
        end else begin
            prg_rom_wr_ready_r <= prg_rom_wr_ready_next_w;
        end

    assign ui_ddr2_ready_next_w    = ui_ddr2_calib_complete_w && wrsd_rd_empty_w;
    assign prg_rom_wr_ready_next_w = {prg_rom_wr_ready_r[0], ui_ddr2_ready_r};


    // Outputs
    assign prg_rom_rd_data_o  = prg_rom_rd_data_r;
    assign prg_rom_wr_ready_o = prg_rom_wr_ready_r[1];


endmodule
