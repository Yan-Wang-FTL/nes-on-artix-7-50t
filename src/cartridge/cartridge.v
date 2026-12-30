
/*
 * Description : NES cartridge logic module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 *
 * Module contains logic for mappers, PRG and CHR memory units including DDR2 controller and
 * SD-card data read controller for memory initialization
 */


`include "defines.vh"


module cartridge
    (
        input  wire        prg_rom_mclk_i,      // PRG ROM clock
        input  wire        prg_rom_rst_i,       // Reset the PRG ROM clock crossing
        input  wire        prg_rom_rd_i,        // PRG ROM read enable
        input  wire [14:0] prg_rom_addr_i,      // PRG ROM address
        output wire [ 7:0] prg_rom_rd_data_o,   // PRG ROM read data

        input  wire        save_button_i,     // BTNU: request a save
        input  wire        card_present_i,
        output wire [ 7:0] snapshot_debug_o,  // SW6: snapshot diagnostics
        output wire        prg_ram_ext_o,       // Enable CPU RAM decode at $5000-$5FFF
        input  wire        prg_ram_mclk_i,      // PRG RAM clock
        input  wire        prg_ram_wr_i,        // PRG RAM write enable
        input  wire        prg_ram_rd_i,        // PRG RAM read enable
        input  wire [12:0] prg_ram_addr_i,      // PRG RAM address
        input  wire [ 7:0] prg_ram_wr_data_i,   // PRG RAM write data
        output wire [ 7:0] prg_ram_rd_data_o,   // PRG RAM read data

        input  wire        chr_mem_mclk_i,      // CHR memory clock
        input  wire        chr_mem_wr_i,        // CHR write enable
        input  wire        chr_mem_rd_i,        // CHR read enable
        input  wire [12:0] chr_mem_addr_i,      // CHR address
        input  wire [ 7:0] chr_mem_wr_data_i,   // CHR write data
        output wire [ 7:0] chr_mem_rd_data_o,   // CHR read data

        input  wire        mapper_clk_i,        // Mapper clock
        input  wire        mapper_rst_i,        // Mapper reset
        input  wire        mapper_wr_i,         // Mapper register write enable
        input  wire [14:0] mapper_addr_i,       // Mapper register address
        input  wire [ 7:0] mapper_wr_data_i,    // Mapper register write data

        output wire [ 2:0] nametable_layout_o,  // PPU nametable layout

        output wire        mapper_irq_o,        // Mapper IRQ

        input  wire        sd_adjust_clk_i,     // SD controller clock (781.25 kHz during startup, then 50 MHz)
        input  wire        sd_full_nobuf_clk_i, // Unbuffered SD clock for the clock mux
        input  wire        sd_rst_i,            // SD controller reset
        output wire        sd_disable_o,        // Power off the SD card
        output wire        sd_clk_full_speed_o, // Switch the SD controller to full speed
        input  wire        skip_scan_i,          // Diagnostic bypass sampled before the first ROM read
        output wire [7:0]  save_plan_o,          // Read-only A/B selection diagnostics
        output wire [7:0]  save_debug_o,         // Read-only save header diagnostics
        output wire [31:0] rom_crc32_o,          // Valid after successful boot
        output wire        nes_boot_complete_o, // Game loaded and ready to run
        input  wire [ 7:0] nes_game_index_i,    // Game slot on the SD card

        output wire        spi_clk_o,           // SPI clock
        output wire        spi_ncs_o,           // SPI chip select
        output wire        spi_ncs_en_o,        // Enable the tri-state chip-select driver
        output wire        spi_mosi_o,          // SPI data to the card (MOSI)
        output wire        spi_mosi_en_o,       // Enable the tri-state MOSI driver
        input  wire        spi_miso_i,          // SPI data from the card (MISO)

        input  wire        ddr2_cntrl_clk_i,    // DDR controller clock
        input  wire        ddr2_cntrl_rst_i,    // DDR controller reset

        output wire [12:0] ddr2_addr_o,         // DDR address
        output wire [ 2:0] ddr2_ba_o,           // DDR bank address
        output wire        ddr2_ras_n_o,        // Row address strobe
        output wire        ddr2_cas_n_o,        // Column address strobe
        output wire        ddr2_we_n_o,         // DDR write enable
        output wire [ 0:0] ddr2_ck_p_o,         // Differential clock to the DDR device
        output wire [ 0:0] ddr2_ck_n_o,         // Differential clock to the DDR device
        output wire [ 0:0] ddr2_cke_o,          // DDR clock enable
        output wire [ 0:0] ddr2_cs_n_o,         // DDR chip select
        output wire [ 1:0] ddr2_dm_o,           // DDR write data mask
        output wire [ 0:0] ddr2_odt_o,          // DDR on-die termination enable
        inout  wire [15:0] ddr2_dq_io,          // Bidirectional DDR data bus
        inout  wire [ 1:0] ddr2_dqs_p_io,       // Differential DDR data strobes
        inout  wire [ 1:0] ddr2_dqs_n_io        // Differential DDR data strobes
    );


    // Supported mappers
    localparam [7:0] MAPPER_NROM  = 8'd0,
                     MAPPER_MMC1  = 8'd1,
                     MAPPER_UxROM = 8'd2,
                     MAPPER_CNROM = 8'd3,
                     MAPPER_MMC3  = 8'd4,
                     MAPPER_AxROM = 8'd7,
                     MAPPER_199   = 8'd199;


    // On-chip cartridge memory sizes in bytes
    localparam       CHR_MEM_SIZE = 256 * 1024;


    // NROM signals
    wire [18:0] nrom_prg_rom_addr_w;
    wire [14:0] nrom_prg_ram_addr_w;
    wire [17:0] nrom_chr_mem_addr_w;
    wire [ 2:0] nrom_nametable_layout_w;

    // MMC1 signals
    wire        mmc1_rst_w;
    wire [18:0] mmc1_prg_rom_addr_w;
    wire [14:0] mmc1_prg_ram_addr_w;
    wire [17:0] mmc1_chr_mem_addr_w;
    wire [ 2:0] mmc1_nametable_layout_w;
    wire        mmc1_prg_ram_en_w;

    // UxROM signals
    wire [18:0] uxrom_prg_rom_addr_w;
    wire [14:0] uxrom_prg_ram_addr_w;
    wire [17:0] uxrom_chr_mem_addr_w;
    wire [ 2:0] uxrom_nametable_layout_w;

    // CNROM signals
    wire [18:0] cnrom_prg_rom_addr_w;
    wire [14:0] cnrom_prg_ram_addr_w;
    wire [17:0] cnrom_chr_mem_addr_w;
    wire [ 2:0] cnrom_nametable_layout_w;

    // MMC3 signals
    wire        mmc3_rst_w;
    wire [19:0] mmc3_prg_rom_addr_w;
    wire [14:0] mmc3_prg_ram_addr_w;
    wire [17:0] mmc3_chr_mem_addr_w;
    wire [ 2:0] mmc3_nametable_layout_w;
    wire        mmc3_prg_ram_en_w;
    wire        mmc3_prg_ram_wr_en_w;
    wire        mmc3_irq_w;

    // AxROM signals
    wire        axrom_rst_w;
    wire [18:0] axrom_prg_rom_addr_w;
    wire [14:0] axrom_prg_ram_addr_w;
    wire [17:0] axrom_chr_mem_addr_w;
    wire [ 2:0] axrom_nametable_layout_w;

    // Combined and multiplexed mapper outputs
    reg  [19:0] mapper_prg_rom_addr_r;
    reg  [14:0] mapper_prg_ram_addr_r;
    reg  [17:0] mapper_chr_mem_addr_r;
    reg  [ 2:0] mapper_nametable_layout_r;
    reg         mapper_prg_ram_en_r;
    reg         mapper_prg_ram_wr_en_r;
    reg         mapper_irq_r;
    wire [19:0] mapper_prg_rom_addr_masked_w;
    wire [14:0] mapper_prg_ram_addr_masked_w;
    wire [17:0] mapper_chr_mem_addr_masked_w;

    // PRG ROM interface
    wire        prg_rom_rd_mclk_w;
    wire        prg_rom_rd_rst_w;
    wire        prg_rom_rd_w;
    wire [19:0] prg_rom_rd_addr_w;
    wire [ 7:0] prg_rom_rd_data_w;

    wire        prg_rom_wr_mclk_w;
    wire        prg_rom_wr_rst_w;
    wire        prg_rom_wr_w;
    wire [ 7:0] prg_rom_wr_data_w;
    wire        prg_rom_wr_ready_w;

    // PRG RAM interface
    wire        prg_ram_mclk_w;
    wire        prg_ram_rd_w;
    wire        prg_ram_wr_w;
    wire [14:0] prg_ram_addr_w;
    wire [ 7:0] prg_ram_rd_data_w;
    wire [ 7:0] prg_ram_wr_data_w;

    // CHR memory interface
    wire        chr_mem_mclk_w;
    wire        chr_mem_rd_w;
    wire        chr_mem_wr_w;
    wire [17:0] chr_mem_addr_w;
    wire [ 7:0] chr_mem_rd_data_w;
    wire [ 7:0] chr_mem_wr_data_w;

    // SD loader interface
    wire [27:0] boot_data_w;
    wire        boot_data_valid_w;
    wire        boot_prg_received_w;
    wire        boot_chr_received_w;
    wire        boot_receiver_ready_w;
    wire        boot_chr_mem_wr_w;
    wire        nes_booting_w;

    // Game and mapper metadata from the iNES header
    wire [ 6:0] prg_banks_num_w;
    wire [ 5:0] chr_banks_num_w;
    wire [ 7:0] mapper_number_w;
    wire        hw_nametable_layout_w;
    wire        alt_nametable_layout_w;

    wire        chr_mem_is_rom_w;
    wire        chr_mem_is_ram_w;
    wire        prg_rom_is_512k_w;
    wire [ 6:0] last_prg_bank_addr_w;
    wire [ 5:0] last_chr_bank_addr_w;
    wire [19:0] prg_rom_addr_mask_w;
    wire [14:0] prg_ram_addr_mask_w;
    wire [17:0] chr_mem_addr_mask_w;


    /* The address masks assume power-of-two PRG and CHR bank counts.
     * Each PRG bank spans 16 KiB ($0000-$3FFF). Each CHR bank spans 8 KiB ($0000-$1FFF).
     * The largest supported configuration provides
     * 512 KiB of PRG ROM and 256 KiB of CHR ROM. */
    wire mapper_199_w = (mapper_number_w == MAPPER_199);
    assign prg_ram_ext_o        = mapper_199_w;

    assign prg_rom_is_512k_w    = (prg_banks_num_w == 8'd32);

    assign last_prg_bank_addr_w =  prg_banks_num_w - 1'b1;
    assign last_chr_bank_addr_w = (chr_mem_is_rom_w) ? chr_banks_num_w - 1'b1 : 6'h0;

    assign prg_rom_addr_mask_w  = {last_prg_bank_addr_w[5:0], 14'h3FFF};
    assign prg_ram_addr_mask_w  = {14'h3FFF};
    assign chr_mem_addr_mask_w  = {last_chr_bank_addr_w[4:0], 13'h1FFF};

    assign axrom_rst_w          = mapper_rst_i || (mapper_number_w != MAPPER_AxROM);
    assign mmc1_rst_w           = mapper_rst_i || (mapper_number_w != MAPPER_MMC1);
    assign mmc3_rst_w           = mapper_rst_i || ((mapper_number_w != MAPPER_MMC3) && !mapper_199_w);


    // NROM mapper
    mapper_nrom
        mapper_nrom
        (
            .prg_rom_addr_i          (prg_rom_addr_i          ),
            .prg_ram_addr_i          (prg_ram_addr_i          ),
            .chr_mem_addr_i          (chr_mem_addr_i          ),
            .hw_nametable_layout_i   (hw_nametable_layout_w   ),
            .nrom_prg_rom_addr_o     (nrom_prg_rom_addr_w     ),
            .nrom_prg_ram_addr_o     (nrom_prg_ram_addr_w     ),
            .nrom_chr_mem_addr_o     (nrom_chr_mem_addr_w     ),
            .nrom_nametable_layout_o (nrom_nametable_layout_w )
        );


    // MMC1 mapper
    mapper_mmc1
        mapper_mmc1
        (
            .clk_i                   (mapper_clk_i            ),
            .rst_i                   (mmc1_rst_w              ),
            .mapper_wr_i             (mapper_wr_i             ),
            .mapper_addr_i           (mapper_addr_i           ),
            .mapper_wr_data_i        (mapper_wr_data_i        ),
            .prg_rom_addr_i          (prg_rom_addr_i          ),
            .prg_ram_addr_i          (prg_ram_addr_i          ),
            .chr_mem_addr_i          (chr_mem_addr_i          ),
            .prg_rom_is_512k_i       (prg_rom_is_512k_w       ),
            .chr_mem_is_ram_i        (chr_mem_is_ram_w        ),
            .mmc1_prg_rom_addr_o     (mmc1_prg_rom_addr_w     ),
            .mmc1_prg_ram_addr_o     (mmc1_prg_ram_addr_w     ),
            .mmc1_chr_mem_addr_o     (mmc1_chr_mem_addr_w     ),
            .mmc1_nametable_layout_o (mmc1_nametable_layout_w ),
            .mmc1_prg_ram_en_o       (mmc1_prg_ram_en_w       )
        );


    // UxROM mapper
    mapper_uxrom
        mapper_uxrom
        (
            .clk_i                   (mapper_clk_i            ),
            .mapper_wr_i             (mapper_wr_i             ),
            .mapper_wr_data_i        (mapper_wr_data_i        ),
            .prg_rom_addr_i          (prg_rom_addr_i          ),
            .prg_ram_addr_i          (prg_ram_addr_i          ),
            .chr_mem_addr_i          (chr_mem_addr_i          ),
            .hw_nametable_layout_i   (hw_nametable_layout_w   ),
            .uxrom_prg_rom_addr_o    (uxrom_prg_rom_addr_w    ),
            .uxrom_prg_ram_addr_o    (uxrom_prg_ram_addr_w    ),
            .uxrom_chr_mem_addr_o    (uxrom_chr_mem_addr_w    ),
            .uxrom_nametable_layout_o(uxrom_nametable_layout_w)
        );


    // CNROM mapper
    mapper_cnrom
        mapper_cnrom
        (
            .clk_i                   (mapper_clk_i            ),
            .mapper_wr_i             (mapper_wr_i             ),
            .mapper_wr_data_i        (mapper_wr_data_i        ),
            .prg_rom_addr_i          (prg_rom_addr_i          ),
            .prg_ram_addr_i          (prg_ram_addr_i          ),
            .chr_mem_addr_i          (chr_mem_addr_i          ),
            .hw_nametable_layout_i   (hw_nametable_layout_w   ),
            .cnrom_prg_rom_addr_o    (cnrom_prg_rom_addr_w    ),
            .cnrom_prg_ram_addr_o    (cnrom_prg_ram_addr_w    ),
            .cnrom_chr_mem_addr_o    (cnrom_chr_mem_addr_w    ),
            .cnrom_nametable_layout_o(cnrom_nametable_layout_w)
        );


    // MMC3 mapper
    mapper_mmc3
        mapper_mmc3
        (
            .clk_i                   (mapper_clk_i            ),
            .rst_i                   (mmc3_rst_w              ),
            .extended_prg_i          (mapper_199_w            ),
            .mapper_wr_i             (mapper_wr_i             ),
            .mapper_addr_i           (mapper_addr_i           ),
            .mapper_wr_data_i        (mapper_wr_data_i        ),
            .prg_rom_addr_i          (prg_rom_addr_i          ),
            .prg_ram_addr_i          (prg_ram_addr_i          ),
            .chr_mem_addr_i          (chr_mem_addr_i          ),
            .alt_nametable_layout_i  (alt_nametable_layout_w  ),
            .mmc3_prg_rom_addr_o     (mmc3_prg_rom_addr_w     ),
            .mmc3_prg_ram_addr_o     (mmc3_prg_ram_addr_w     ),
            .mmc3_chr_mem_addr_o     (mmc3_chr_mem_addr_w     ),
            .mmc3_nametable_layout_o (mmc3_nametable_layout_w ),
            .mmc3_prg_ram_en_o       (mmc3_prg_ram_en_w       ),
            .mmc3_prg_ram_wr_en_o    (mmc3_prg_ram_wr_en_w    ),
            .mmc3_irq_o              (mmc3_irq_w              )
        );


    // AxROM mapper
    mapper_axrom
        mapper_axrom
        (
            .clk_i                   (mapper_clk_i            ),
            .rst_i                   (axrom_rst_w             ),
            .mapper_wr_i             (mapper_wr_i             ),
            .mapper_wr_data_i        (mapper_wr_data_i        ),
            .prg_rom_addr_i          (prg_rom_addr_i          ),
            .prg_ram_addr_i          (prg_ram_addr_i          ),
            .chr_mem_addr_i          (chr_mem_addr_i          ),
            .axrom_prg_rom_addr_o    (axrom_prg_rom_addr_w    ),
            .axrom_prg_ram_addr_o    (axrom_prg_ram_addr_w    ),
            .axrom_chr_mem_addr_o    (axrom_chr_mem_addr_w    ),
            .axrom_nametable_layout_o(axrom_nametable_layout_w)
        );


    // Select the active mapper
    always @(*)
        case (mapper_number_w)
            MAPPER_NROM: begin
                mapper_prg_rom_addr_r     = {1'b0, nrom_prg_rom_addr_w};
                mapper_prg_ram_addr_r     = nrom_prg_ram_addr_w;
                mapper_chr_mem_addr_r     = nrom_chr_mem_addr_w;
                mapper_nametable_layout_r = nrom_nametable_layout_w;
                mapper_prg_ram_en_r       = 1'b1;
                mapper_prg_ram_wr_en_r    = 1'b1;
                mapper_irq_r              = 1'b0;
            end
            MAPPER_MMC1: begin
                mapper_prg_rom_addr_r     = {1'b0, mmc1_prg_rom_addr_w};
                mapper_prg_ram_addr_r     = mmc1_prg_ram_addr_w;
                mapper_chr_mem_addr_r     = mmc1_chr_mem_addr_w;
                mapper_nametable_layout_r = mmc1_nametable_layout_w;
                mapper_prg_ram_en_r       = mmc1_prg_ram_en_w;
                mapper_prg_ram_wr_en_r    = 1'b1;
                mapper_irq_r              = 1'b0;
            end
            MAPPER_UxROM: begin
                mapper_prg_rom_addr_r     = {1'b0, uxrom_prg_rom_addr_w};
                mapper_prg_ram_addr_r     = uxrom_prg_ram_addr_w;
                mapper_chr_mem_addr_r     = uxrom_chr_mem_addr_w;
                mapper_nametable_layout_r = uxrom_nametable_layout_w;
                mapper_prg_ram_en_r       = 1'b1;
                mapper_prg_ram_wr_en_r    = 1'b1;
                mapper_irq_r              = 1'b0;
            end
            MAPPER_CNROM: begin
                mapper_prg_rom_addr_r     = {1'b0, cnrom_prg_rom_addr_w};
                mapper_prg_ram_addr_r     = cnrom_prg_ram_addr_w;
                mapper_chr_mem_addr_r     = cnrom_chr_mem_addr_w;
                mapper_nametable_layout_r = cnrom_nametable_layout_w;
                mapper_prg_ram_en_r       = 1'b1;
                mapper_prg_ram_wr_en_r    = 1'b1;
                mapper_irq_r              = 1'b0;
            end
            MAPPER_MMC3:  begin
                mapper_prg_rom_addr_r     = mmc3_prg_rom_addr_w;
                mapper_prg_ram_addr_r     = mmc3_prg_ram_addr_w;
                mapper_chr_mem_addr_r     = mmc3_chr_mem_addr_w;
                mapper_nametable_layout_r = mmc3_nametable_layout_w;
                mapper_prg_ram_en_r       = mmc3_prg_ram_en_w;
                mapper_prg_ram_wr_en_r    = mmc3_prg_ram_wr_en_w;
                mapper_irq_r              = mmc3_irq_w;
            end
            MAPPER_AxROM: begin
                mapper_prg_rom_addr_r     = {1'b0, axrom_prg_rom_addr_w};
                mapper_prg_ram_addr_r     = axrom_prg_ram_addr_w;
                mapper_chr_mem_addr_r     = axrom_chr_mem_addr_w;
                mapper_nametable_layout_r = axrom_nametable_layout_w;
                mapper_prg_ram_en_r       = 1'b1;
                mapper_prg_ram_wr_en_r    = 1'b1;
                mapper_irq_r              = 1'b0;
            end
            MAPPER_199: begin
                // The Waixing translation remaps CHR RAM pages during split-screen rendering.
                // CPU A13 distinguishes $5000-$5FFF from $6000-$7FFF.
                // Keep the original 8 KiB at offset zero and append 4 KiB.
                mapper_prg_ram_addr_r     = mapper_addr_i[13] ?
                                             {2'b00, prg_ram_addr_i} :
                                             {3'b010, prg_ram_addr_i[11:0]};
                mapper_prg_ram_en_r       = 1'b1;
                mapper_prg_ram_wr_en_r    = 1'b1;
                mapper_prg_rom_addr_r     = mmc3_prg_rom_addr_w;
                mapper_chr_mem_addr_r     = mmc3_chr_mem_addr_w;
                mapper_nametable_layout_r = mmc3_nametable_layout_w;
                mapper_irq_r              = mmc3_irq_w;
            end
            default: begin
                mapper_prg_rom_addr_r     = 20'h0;
                mapper_prg_ram_addr_r     = 15'h0;
                mapper_chr_mem_addr_r     = 18'h0;
                mapper_nametable_layout_r = 3'h0;
                mapper_prg_ram_en_r       = 1'b0;
                mapper_prg_ram_wr_en_r    = 1'b0;
                mapper_irq_r              = 1'b0;
            end
        endcase

    assign mapper_prg_rom_addr_masked_w = mapper_prg_rom_addr_r & prg_rom_addr_mask_w;
    assign mapper_prg_ram_addr_masked_w = mapper_prg_ram_addr_r & prg_ram_addr_mask_w;
    assign mapper_chr_mem_addr_masked_w = mapper_chr_mem_addr_r & chr_mem_addr_mask_w;


    // Cartridge memory access
    assign boot_prg_rom_wr_w     = boot_data_valid_w && ~boot_prg_received_w;
    assign boot_chr_mem_wr_w     = boot_data_valid_w &&  boot_prg_received_w && ~boot_chr_received_w;
    assign boot_receiver_ready_w = (boot_prg_received_w) ? 1'b1 : prg_rom_wr_ready_w;

    assign prg_rom_rd_mclk_w     = prg_rom_mclk_i;
    assign prg_rom_rd_rst_w      = prg_rom_rst_i;
    assign prg_rom_rd_w          = prg_rom_rd_i;
    assign prg_rom_rd_addr_w     = mapper_prg_rom_addr_masked_w;

    assign prg_rom_wr_mclk_w     = sd_adjust_clk_i;
    assign prg_rom_wr_rst_w      = sd_rst_i;
    assign prg_rom_wr_w          = boot_prg_rom_wr_w;
    assign prg_rom_wr_data_w     = boot_data_w[7:0];

    assign prg_ram_mclk_w        = prg_ram_mclk_i;
    assign prg_ram_rd_w          = mapper_prg_ram_en_r && prg_ram_rd_i;
    assign prg_ram_wr_w          = mapper_prg_ram_en_r && mapper_prg_ram_wr_en_r && prg_ram_wr_i;
    assign prg_ram_addr_w        = mapper_prg_ram_addr_masked_w;
    assign prg_ram_wr_data_w     = prg_ram_wr_data_i;

    assign chr_mem_rd_w          = chr_mem_rd_i;
    assign chr_mem_wr_w          = (nes_booting_w) ? boot_chr_mem_wr_w : chr_mem_wr_i;
    assign chr_mem_addr_w        = (nes_booting_w) ? boot_data_w[25:8] : mapper_chr_mem_addr_masked_w;
    assign chr_mem_wr_data_w     = (nes_booting_w) ? boot_data_w[ 7:0] : chr_mem_wr_data_i;


    /* Switch the CHR memory clock between two owners.
     * The SD controller writes tile data during boot.
     * The PPU takes over for rendering after boot. */
    BUFGMUX_CTRL
        chr_mem_mclk_mux_ctrl
        (
            .O                       (chr_mem_mclk_w          ),
            .I0                      (chr_mem_mclk_i          ),
            .I1                      (sd_full_nobuf_clk_i     ),
            .S                       (nes_booting_w           )
        );


    // Eight 32 KiB banks avoid the 64K x 1 BRAM cascade on Artix-7.
    // Split the 18-bit byte address into a 3-bit bank number and a 15-bit offset.
    // Each bank stores 32 KiB across multiple physical RAM blocks.
    wire [2:0] chr_bank_sel_w = chr_mem_addr_w[17:15];
    reg  [2:0] chr_bank_sel_r;
    wire [7:0] chr_bank_data_w [0:7];

    // Match the synchronous RAM latency and hold the output on writes/idle.
    always @(posedge chr_mem_mclk_w) begin
        if (chr_mem_rd_w)
            chr_bank_sel_r <= chr_bank_sel_w;
    end

    generate
        for (genvar i = 0; i < 8; i = i + 1) begin : chr_banks
            // Each generated bank has its own comparator. Only the matching bank
            // accepts the shared address and read or write request.
            wire selected_w = (chr_bank_sel_w == i);

            single_port_no_change_ram
                #(
                    .DATA_WIDTH (8),
                    .RAM_DEPTH  (CHR_MEM_SIZE / 8),
                    .RAM_STYLE  ("block"),
                    .INIT_VAL   (`MEM_INIT_VAL),
                    .SIMULATION (`MEM_SIM)
                )
                chr_mem
                (
                    .clka_i  (chr_mem_mclk_w),
                    .addra_i (chr_mem_addr_w[14:0]),
                    .rda_i   (chr_mem_rd_w && selected_w),
                    .wra_i   (chr_mem_wr_w && selected_w),
                    .dina_i  (chr_mem_wr_data_w),
                    .douta_o (chr_bank_data_w[i])
                );
        end
    endgenerate

    // Select the bank that serviced the read, even if the address has already changed.
    assign chr_mem_rd_data_w = chr_bank_data_w[chr_bank_sel_r];
    
    
    // The mapper mask exposes 16 KiB. Port B reads it for resync.
    wire        scan_rd_w;
    wire [13:0] scan_addr_w;
    wire [7:0]  scan_data_w;
    wire stage_wr_w, copy_req_w, clear_req_w, ram_done_w, init_wr_w;
    wire [13:0] stage_addr_w, init_addr_w;
    wire [7:0] stage_data_w, init_data_w;
    dual_port_prg_ram
        #(
            .INIT_VAL                (`MEM_INIT_VAL           ),
            .SIMULATION              (`MEM_SIM                )
        )
        prg_ram
        (
            .clk_i                   (prg_ram_mclk_w          ),
            .addra_i                 (init_wr_w ? init_addr_w : prg_ram_addr_w[13:0]),
            .rda_i                   (!mapper_rst_i && prg_ram_rd_w),
            .wra_i                   (init_wr_w || (!mapper_rst_i && prg_ram_wr_w)),
            .dina_i                  (init_wr_w ? init_data_w : prg_ram_wr_data_w),
            .douta_o                 (prg_ram_rd_data_w       ),
            .addrb_i                 (scan_addr_w            ),
            .rdb_i                   (scan_rd_w              ),
            .doutb_o                 (scan_data_w            )
        );

    // Match the effective Port A write, including read priority.
    wire main_write_w = prg_ram_wr_w && !prg_ram_rd_w;
    // Mirror physical PRG RAM offsets 0x0000..0x2fff for every mapper.
    // Mapper-specific access permissions still apply through main_write_w.
    wire snapshot_rst_w = mapper_rst_i;
    wire ready_w, frozen_w, snapshot_valid_w;
    wire [7:0] snapshot_data_w;
    wire [7:0] save_slot_w, save_seq_w, writer_data_w;
    wire [31:0] writer_block_w;
    wire [3:0] writer_error_w;
    wire writer_launch_w, writer_valid_w, writer_ready_w, writer_done_w, writer_busy_w;
    wire save_allowed_w, save_bank_w, save_freeze_w, save_rd_w;
    wire [13:0] save_addr_w;
    sd_save_controller save_control (
        .clk_i(sd_adjust_clk_i), .rst_i(sd_rst_i), .boot_i(nes_boot_complete_o),
        .button_i(save_button_i), .present_i(card_present_i),
        .first_b_i(save_bank_w), .first_seq_i(save_seq_w),
        .allowed_i(save_allowed_w), .slot_i(save_slot_w), .rom_crc_i(rom_crc32_o),
        .ram_clk_i(prg_ram_mclk_w), .ram_rst_i(snapshot_rst_w),
        .ram_ready_i(ready_w), .frozen_i(frozen_w),
        .freeze_o(save_freeze_w), .rd_o(save_rd_w), .addr_o(save_addr_w),
        .q_i(snapshot_data_w), .q_valid_i(snapshot_valid_w), .status_o(snapshot_debug_o),
        .launch_o(writer_launch_w), .block_o(writer_block_w), .data_o(writer_data_w),
        .valid_o(writer_valid_w), .ready_i(writer_ready_w), .done_i(writer_done_w),
        .writer_busy_i(writer_busy_w), .error_i(writer_error_w)
    );

    prg_ram_sync snapshot_sync (
        .stage_clk_i(sd_adjust_clk_i), .boot_rst_i(sd_rst_i),
        .stage_wr_i(stage_wr_w), .stage_addr_i(stage_addr_w), .stage_data_i(stage_data_w),
        .copy_req_i(copy_req_w), .clear_req_i(clear_req_w), .ram_done_o(ram_done_w),
        .init_wr_o(init_wr_w), .init_addr_o(init_addr_w), .init_data_o(init_data_w),
        .clk_i(prg_ram_mclk_w),
        .rst_i(snapshot_rst_w),
        .main_wr_i(main_write_w),
        .main_addr_i(prg_ram_addr_w[13:0]),
        .main_data_i(prg_ram_wr_data_w),
        .scan_rd_o(scan_rd_w),
        .scan_addr_o(scan_addr_w),
        .scan_data_i(scan_data_w),
        .freeze_i(save_freeze_w),
        .ready_o(ready_w),
        .frozen_o(frozen_w),
        .snapshot_rd_i(save_rd_w),
        .snapshot_addr_i(save_addr_w),
        .snapshot_data_o(snapshot_data_w),
        .snapshot_valid_o(snapshot_valid_w)
    );

    // DDR controller and interface for PRG ROM
    ddr2_user_interface
        ddr2_user_interface
        (
            .ddr2_addr_o             (ddr2_addr_o             ),
            .ddr2_ba_o               (ddr2_ba_o               ),
            .ddr2_ras_n_o            (ddr2_ras_n_o            ),
            .ddr2_cas_n_o            (ddr2_cas_n_o            ),
            .ddr2_we_n_o             (ddr2_we_n_o             ),
            .ddr2_ck_p_o             (ddr2_ck_p_o             ),
            .ddr2_ck_n_o             (ddr2_ck_n_o             ),
            .ddr2_cke_o              (ddr2_cke_o              ),
            .ddr2_cs_n_o             (ddr2_cs_n_o             ),
            .ddr2_dm_o               (ddr2_dm_o               ),
            .ddr2_odt_o              (ddr2_odt_o              ),
            .ddr2_dq_io              (ddr2_dq_io              ),
            .ddr2_dqs_p_io           (ddr2_dqs_p_io           ),
            .ddr2_dqs_n_io           (ddr2_dqs_n_io           ),

            .ddr2_cntrl_clk_i        (ddr2_cntrl_clk_i        ),
            .ddr2_cntrl_rst_i        (ddr2_cntrl_rst_i        ),

            .prg_rom_wr_mclk_i       (prg_rom_wr_mclk_w       ),
            .prg_rom_wr_rst_i        (prg_rom_wr_rst_w        ),
            .prg_rom_wr_i            (prg_rom_wr_w            ),
            .prg_rom_wr_data_i       (prg_rom_wr_data_w       ),
            .prg_rom_wr_ready_o      (prg_rom_wr_ready_w      ),

            .prg_rom_rd_mclk_i       (prg_rom_rd_mclk_w       ),
            .prg_rom_rd_rst_i        (prg_rom_rd_rst_w        ),
            .prg_rom_rd_i            (prg_rom_rd_w            ),
            .prg_rom_rd_addr_i       (prg_rom_rd_addr_w       ),
            .prg_rom_rd_data_o       (prg_rom_rd_data_w       )
        );


    wire reader_clk_w, reader_ncs_w, reader_ncs_en_w;
    wire reader_mosi_w, reader_mosi_en_w;

    sd_spi_bus sd_spi_bus (
        .clk_i(sd_adjust_clk_i), .rst_i(sd_rst_i),
        .boot_complete_i(nes_boot_complete_o),
        .reader_clk_i(reader_clk_w), .reader_ncs_i(reader_ncs_w),
        .reader_ncs_en_i(reader_ncs_en_w), .reader_mosi_i(reader_mosi_w),
        .reader_mosi_en_i(reader_mosi_en_w),
        .start_i(writer_launch_w), .block_i(writer_block_w),
        .data_i(writer_data_w), .valid_i(writer_valid_w),
        .ready_o(writer_ready_w), .busy_o(writer_busy_w),
        .done_o(writer_done_w), .error_o(writer_error_w),
        .spi_clk_o(spi_clk_o), .spi_ncs_o(spi_ncs_o), .spi_ncs_en_o(spi_ncs_en_o),
        .spi_mosi_o(spi_mosi_o), .spi_mosi_en_o(spi_mosi_en_o), .spi_miso_i(spi_miso_i)
    );

    // Load the NES image from the SD card
    nes_boot_controller
        nes_boot_controller
        (
            .clk_i                   (sd_adjust_clk_i         ),
            .rst_i                   (sd_rst_i                ),

            .spi_clk_o               (reader_clk_w            ),
            .spi_ncs_o               (reader_ncs_w            ),
            .spi_ncs_en_o            (reader_ncs_en_w         ),
            .spi_mosi_o              (reader_mosi_w           ),
            .spi_mosi_en_o           (reader_mosi_en_w        ),
            .spi_miso_i              (spi_miso_i              ),

            .sd_disable_o            (sd_disable_o            ),
            .sd_clk_full_speed_o     (sd_clk_full_speed_o     ),

            .nes_game_index_i        (nes_game_index_i        ),
            .nes_booting_o           (nes_booting_w           ),
            .stage_wr_o(stage_wr_w), .stage_addr_o(stage_addr_w), .stage_data_o(stage_data_w),
            .copy_req_o(copy_req_w), .clear_req_o(clear_req_w), .ram_done_i(ram_done_w),
            .skip_scan_i             (skip_scan_i             ),
            .save_slot_o             (save_slot_w             ),
            .save_seq_o              (save_seq_w),
            .save_allowed_o          (save_allowed_w          ),
            .save_bank_o             (save_bank_w),
            .save_plan_o             (save_plan_o             ),
            .save_debug_o            (save_debug_o            ),
            .rom_crc32_o             (rom_crc32_o             ),
            .nes_boot_complete_o     (nes_boot_complete_o     ),

            .boot_data_o             (boot_data_w             ),
            .boot_data_valid_o       (boot_data_valid_w       ),
            .boot_prg_received_o     (boot_prg_received_w     ),
            .boot_chr_received_o     (boot_chr_received_w     ),
            .boot_receiver_ready_i   (boot_receiver_ready_w   ),

            .prg_banks_num_o         (prg_banks_num_w         ),
            .chr_banks_num_o         (chr_banks_num_w         ),
            .chr_mem_is_rom_o        (chr_mem_is_rom_w        ),
            .chr_mem_is_ram_o        (chr_mem_is_ram_w        ),
            .mapper_number_o         (mapper_number_w         ),
            .hw_nametable_layout_o   (hw_nametable_layout_w   ),
            .alt_nametable_layout_o  (alt_nametable_layout_w  )
        );


    // Outputs
    assign prg_rom_rd_data_o  = prg_rom_rd_data_w;
    assign prg_ram_rd_data_o  = prg_ram_rd_data_w;
    assign chr_mem_rd_data_o  = chr_mem_rd_data_w;
    assign nametable_layout_o = mapper_nametable_layout_r;
    assign mapper_irq_o       = mapper_irq_r;


endmodule
