
/*
 * Description : Top module of nexys4ddr_fpga_nes
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


module nexys4ddr_fpga_nes_top
    (
        input  wire        sys_100mhz_clk_i,

        input  wire [15:0] sw_i,

        input  wire        cpu_resetn_i,
        input  wire        btnc_i,
        input  wire        btnu_i,

        input  wire        ps2_clk_i,
        input  wire        ps2_data_i,

        input  wire        uart_txd_i,

        output wire [ 3:0] vga_red_o,
        output wire [ 3:0] vga_green_o,
        output wire [ 3:0] vga_blue_o,
        output wire        vga_hsync_o,
        output wire        vga_vsync_o,

        output wire        aud_sd_o,
        output wire        aud_pwm_o,

        output wire [15:0] led_o,

        output wire        sd_disable_o,
        input  wire        sd_ncd_i,
        output wire        sd_spi_clk_o,
        output wire        sd_spi_mosi_o,
        input  wire        sd_spi_miso_i,
        output wire        sd_spi_ncs_o,

        inout  wire [15:0] ddr2_dq,
        inout  wire [ 1:0] ddr2_dqs_n,
        inout  wire [ 1:0] ddr2_dqs_p,
        output wire [12:0] ddr2_addr,
        output wire [ 2:0] ddr2_ba,
        output wire        ddr2_ras_n,
        output wire        ddr2_cas_n,
        output wire        ddr2_we_n,
        output wire [ 0:0] ddr2_ck_p,
        output wire [ 0:0] ddr2_ck_n,
        output wire [ 0:0] ddr2_cke,
        output wire [ 0:0] ddr2_cs_n,
        output wire [ 1:0] ddr2_dm,
        output wire [ 0:0] ddr2_odt
    );


    // UART parameters
    localparam UART_CLK_FREQ_HZ = 100000000;
    localparam UART_BAUDRATE    = 115200;


    // Clock and reset inputs
    wire        sys_main_arstn_w;
    wire        sys_nes_arstn_w;

    // Clocks and synchronized resets
    wire        cpu_clk_w;
    wire        prg_req_clk_w;
    wire        cpu_mclk_w;
    wire        cpu_rst_w;
    wire        ppu_clk_w;
    wire        ppu_mclk_w;
    wire        ppu_rst_w;
    wire        uart_clk_w;
    wire        uart_rst_w;
    wire        vga_clk_w;
    wire        vga_rst_w;
    wire        sd_adjust_clk_w;
    wire        sd_full_nobuf_clk_w;
    wire        sd_rst_w;
    wire        ddr2_cntrl_clk_w;
    wire        ddr2_cntrl_rst_w;

    // SD game loader signals
    wire        sd_clk_full_speed_w;
    wire        nes_boot_complete_w;
    wire [7:0] save_debug_w;
    wire [ 7:0] nes_game_index_w;

    // SD card SPI physical interface
    wire        sd_spi_ncs_val_w;
    wire        sd_spi_ncs_en_w;
    wire        sd_spi_mosi_val_w;
    wire        sd_spi_mosi_en_w;

    // Audio signals and samples
    wire [15:0] apu_output_w;
    wire        dac_output_w;

    // NES PPU interface
    wire        ppu_wr_w;
    wire        ppu_rd_w;
    wire [ 2:0] ppu_addr_w;
    wire [ 7:0] ppu_wr_data_w;
    wire [ 7:0] ppu_rd_data_w;
    wire        ppu_nmi_w;
    wire [ 7:0] ppu_output_pixel_w;
    wire [ 8:0] ppu_x_pos_w;
    wire [ 8:0] ppu_y_pos_w;
    wire [ 2:0] nametable_layout_w;

    // PRG ROM interface for game code
    wire        prg_rom_mclk_w;
    wire        prg_rom_rst_w;
    wire        prg_rom_rd_w;
    wire [14:0] prg_rom_addr_w;
    wire [ 7:0] prg_rom_rd_data_w;

    // Cartridge PRG RAM interface
    wire [7:0]  snapshot_debug_w;
    wire        prg_ram_ext_w;
    wire        prg_ram_mclk_w;
    wire        prg_ram_wr_w;
    wire        prg_ram_rd_w;
    wire [12:0] prg_ram_addr_w;
    wire [ 7:0] prg_ram_wr_data_w;
    wire [ 7:0] prg_ram_rd_data_w;

    // CHR interface for tile data
    wire        chr_mem_mclk_w;
    wire        chr_mem_wr_w;
    wire        chr_mem_rd_w;
    wire [12:0] chr_mem_addr_w;
    wire [ 7:0] chr_mem_wr_data_w;
    wire [ 7:0] chr_mem_rd_data_w;

    // Mapper interface
    wire        mapper_clk_w;
    wire        mapper_rst_w;
    wire        mapper_wr_w;
    wire [14:0] mapper_addr_w;
    wire [ 7:0] mapper_wr_data_w;
    wire        mapper_irq_w;

    // NES controller inputs
    wire [ 7:0] device_1_input_w;
    wire [ 7:0] device_2_input_w;

    // CPU status and debug signals
    wire        new_instruction_w;
    wire        state_invalid_w;


    // Menu boot controller. The CPU divider runs even while the core is reset.
    // SW0 off or BTNC clears the selected slot. A launch keeps it across reset.
    // Synchronize the physical inputs independently before combining them.
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] sw0_sync_r = 2'b00;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] btnc_sync_r = 2'b11;
    always @(posedge cpu_clk_w) begin
        sw0_sync_r <= {sw0_sync_r[0], sw_i[0]};
        btnc_sync_r <= {btnc_sync_r[0], btnc_i};
    end
    wire physical_release_w = sw0_sync_r[1] && !btnc_sync_r[1];
    reg [3:0] menu_release_r = 4'b0;
    reg [7:0] menu_slot_r = 8'b0;
    reg [1:0] menu_key_r = 2'b0;
    reg [17:0] menu_delay_r = 18'b0;
    reg menu_run_r = 1'b0;
    wire in_menu_w = (menu_slot_r == 0);
    wire menu_save_button_w = btnu_i && !in_menu_w;

    always @(posedge cpu_clk_w)
        if (!physical_release_w)
            menu_release_r <= 4'b0;
        else
            menu_release_r <= {menu_release_r[2:0], 1'b1};

    // NROM ignores mapper writes. Decode only the menu's three-write command.
    // mapper_addr_w omits A15 because mapper_wr_w already selects $8000-$FFFF.
    wire menu_launch_w = in_menu_w && menu_run_r && !cpu_rst_w &&
                         mapper_wr_w && menu_key_r == 2'd2 &&
                         mapper_addr_w == 15'h75a2 && mapper_wr_data_w != 0;

    always @(posedge cpu_clk_w) begin
        if (!menu_release_r[3] || cpu_rst_w || !in_menu_w || !menu_run_r)
            menu_key_r <= 0;
        else if (mapper_wr_w) begin
            if (mapper_addr_w == 15'h75a0 && mapper_wr_data_w == 8'ha5)
                menu_key_r <= 1;
            else if (menu_key_r == 1 && mapper_addr_w == 15'h75a1 &&
                     mapper_wr_data_w == 8'h5a)
                menu_key_r <= 2;
            else
                menu_key_r <= 0;
        end
    end

    // Hold the slot stable across the complete SD/DDR restart (~146 ms).
    // Do not reset this state from cpu_rst_w or the launch would be lost.
    always @(posedge cpu_clk_w) begin
        if (!menu_release_r[3]) begin
            menu_slot_r <= 0;
            menu_delay_r <= 0;
            menu_run_r <= 0;
        end else if (menu_launch_w) begin
            menu_slot_r <= mapper_wr_data_w;
            menu_delay_r <= 0;
            menu_run_r <= 0;
        end else if (!menu_run_r) begin
            if (&menu_delay_r)
                menu_run_r <= 1;
            else
                menu_delay_r <= menu_delay_r + 1'b1;
        end
    end

    wire [7:0] menu_switch_order_w;
    for (genvar k = 0; k < 8; k = k + 1) begin : menu_bit_order
        // The SD boot controller reverses the physical switch bits.
        assign menu_switch_order_w[k] = menu_slot_r[7-k];
    end
    // The CPU clock keeps running during reset. Drive the reset tree
    // from one flip-flop without a combinational gate before the synchronizers.
    assign sys_main_arstn_w = menu_run_r;
    assign nes_game_index_w = menu_switch_order_w;
    assign aud_sd_o = sw_i[1];

    assign sys_nes_arstn_w    = cpu_resetn_i;

    // Check the boot sequence on the board: LED5 = card present, LED6 = card enabled,
    // LED7 = image loaded, LED1 = CPU released from reset. LED0 shows system reset release.
    assign led_o[   0]        = sys_main_arstn_w;
    assign led_o[   1]        = ~cpu_rst_w;
    assign led_o[   2]        = new_instruction_w;
    assign led_o[   3]        = ppu_wr_w || ppu_rd_w;
    assign led_o[   4]        = ppu_nmi_w;
    assign led_o[   5]        = ~sd_ncd_i;
    assign led_o[   6]        = ~sd_disable_o;
    assign led_o[   7]        = nes_boot_complete_w;
    assign led_o[15:8]        = (~sys_main_arstn_w) ? nes_game_index_w :
                                sw_i[3] ? save_debug_w : snapshot_debug_w;

    // Tri-state drivers for SPI outputs
    assign sd_spi_mosi_o = (sd_spi_mosi_en_w) ? sd_spi_mosi_val_w : 1'bZ;
    assign sd_spi_ncs_o  = (sd_spi_ncs_en_w ) ? sd_spi_ncs_val_w  : 1'bZ;

    // Tri-state DAC output driver
    assign aud_pwm_o     = (dac_output_w) ? 1'bZ : 1'b0;


    // Generate clocks and synchronize resets
    clock_reset_management
        clock_reset_management
        (
            .sys_100mhz_clk_i   (sys_100mhz_clk_i   ),
            .sys_main_arstn_i   (sys_main_arstn_w   ),
            .sys_nes_arstn_i    (sys_nes_arstn_w    ),

            .sd_clk_full_speed_i(sd_clk_full_speed_w),
            .nes_boot_complete_i(nes_boot_complete_w),

            .cpu_clk_o          (cpu_clk_w          ),
            .prg_req_clk_o      (prg_req_clk_w      ),
            .cpu_mclk_o         (cpu_mclk_w         ),
            .cpu_rst_o          (cpu_rst_w          ),

            .ppu_clk_o          (ppu_clk_w          ),
            .ppu_mclk_o         (ppu_mclk_w         ),
            .ppu_rst_o          (ppu_rst_w          ),

            .uart_clk_o         (uart_clk_w         ),
            .uart_rst_o         (uart_rst_w         ),

            .vga_clk_o          (vga_clk_w          ),
            .vga_rst_o          (vga_rst_w          ),

            .ddr2_cntrl_clk_o   (ddr2_cntrl_clk_w   ),
            .ddr2_cntrl_rst_o   (ddr2_cntrl_rst_w   ),

            .sd_adjust_clk_o    (sd_adjust_clk_w    ),
            .sd_full_nobuf_clk_o(sd_full_nobuf_clk_w),
            .sd_rst_o           (sd_rst_w           )
        );


    /* The cartridge combines the memories and address mapping used by each game.
     * PRG ROM holds the program that runs on the CPU.
     * CHR memory supplies tile patterns for the PPU.
     * Depending on the game, CHR is either ROM or writable RAM.
     * Some cartridges also provide PRG RAM for working data
     * or game saves.
     * The mapper selects which PRG and CHR banks appear
     * in the address windows visible to the CPU and PPU.
     * This module also loads the game image from the SD card
     * and provides access to the PRG bytes stored in DDR. */
    cartridge
        cartridge
        (
            .prg_rom_mclk_i     (prg_rom_mclk_w     ),
            .prg_rom_rst_i      (prg_rom_rst_w      ),
            .prg_rom_rd_i       (prg_rom_rd_w       ),
            .prg_rom_addr_i     (prg_rom_addr_w     ),
            .prg_rom_rd_data_o  (prg_rom_rd_data_w  ),

            .save_button_i      (menu_save_button_w ),
            .card_present_i     (~sd_ncd_i          ),
            .snapshot_debug_o   (snapshot_debug_w   ),
            .prg_ram_ext_o      (prg_ram_ext_w      ),
            .prg_ram_mclk_i     (prg_ram_mclk_w     ),
            .prg_ram_wr_i       (prg_ram_wr_w       ),
            .prg_ram_rd_i       (prg_ram_rd_w       ),
            .prg_ram_addr_i     (prg_ram_addr_w     ),
            .prg_ram_wr_data_i  (prg_ram_wr_data_w  ),
            .prg_ram_rd_data_o  (prg_ram_rd_data_w  ),

            .chr_mem_mclk_i     (chr_mem_mclk_w     ),
            .chr_mem_wr_i       (chr_mem_wr_w       ),
            .chr_mem_rd_i       (chr_mem_rd_w       ),
            .chr_mem_addr_i     (chr_mem_addr_w     ),
            .chr_mem_wr_data_i  (chr_mem_wr_data_w  ),
            .chr_mem_rd_data_o  (chr_mem_rd_data_w  ),

            .mapper_clk_i       (mapper_clk_w       ),
            .mapper_rst_i       (mapper_rst_w       ),
            .mapper_wr_i        (mapper_wr_w        ),
            .mapper_addr_i      (mapper_addr_w      ),
            .mapper_wr_data_i   (mapper_wr_data_w   ),

            .nametable_layout_o (nametable_layout_w ),

            .mapper_irq_o       (mapper_irq_w       ),

            .sd_adjust_clk_i    (sd_adjust_clk_w    ),
            .sd_full_nobuf_clk_i(sd_full_nobuf_clk_w),
            .sd_rst_i           (sd_rst_w           ),
            .sd_disable_o       (sd_disable_o       ),
            .sd_clk_full_speed_o(sd_clk_full_speed_w),
            .skip_scan_i        (sw_i[4]),
            .save_debug_o       (save_debug_w       ),
            .nes_boot_complete_o(nes_boot_complete_w),
            .nes_game_index_i   (nes_game_index_w   ),

            .spi_clk_o          (sd_spi_clk_o       ),
            .spi_ncs_o          (sd_spi_ncs_val_w   ),
            .spi_ncs_en_o       (sd_spi_ncs_en_w    ),
            .spi_mosi_o         (sd_spi_mosi_val_w  ),
            .spi_mosi_en_o      (sd_spi_mosi_en_w   ),
            .spi_miso_i         (sd_spi_miso_i      ),

            .ddr2_cntrl_clk_i   (ddr2_cntrl_clk_w   ),
            .ddr2_cntrl_rst_i   (ddr2_cntrl_rst_w   ),
            .ddr2_addr_o        (ddr2_addr          ),
            .ddr2_ba_o          (ddr2_ba            ),
            .ddr2_ras_n_o       (ddr2_ras_n         ),
            .ddr2_cas_n_o       (ddr2_cas_n         ),
            .ddr2_we_n_o        (ddr2_we_n          ),
            .ddr2_ck_p_o        (ddr2_ck_p          ),
            .ddr2_ck_n_o        (ddr2_ck_n          ),
            .ddr2_cke_o         (ddr2_cke           ),
            .ddr2_cs_n_o        (ddr2_cs_n          ),
            .ddr2_dm_o          (ddr2_dm            ),
            .ddr2_odt_o         (ddr2_odt           ),
            .ddr2_dq_io         (ddr2_dq            ),
            .ddr2_dqs_p_io      (ddr2_dqs_p         ),
            .ddr2_dqs_n_io      (ddr2_dqs_n         )
        );


    /* The RP2A03 combines the CPU, the audio processing unit
     * and the DMA controller on the CPU bus. */
    cpu_RP2A03
        cpu
        (
            .clk_i              (cpu_clk_w          ),
            .prg_req_clk_i      (prg_req_clk_w      ),
            .mclk_i             (cpu_mclk_w         ),
            .rst_i              (cpu_rst_w          ),

            .ppu_nmi_i          (ppu_nmi_w          ),
            .mapper_irq_i       (mapper_irq_w       ),

            .prg_rom_mclk_o     (prg_rom_mclk_w     ),
            .prg_rom_rst_o      (prg_rom_rst_w      ),
            .prg_rom_rd_o       (prg_rom_rd_w       ),
            .prg_rom_addr_o     (prg_rom_addr_w     ),
            .prg_rom_rd_data_i  (prg_rom_rd_data_w  ),

            .prg_ram_ext_i      (prg_ram_ext_w      ),
            .prg_ram_mclk_o     (prg_ram_mclk_w     ),
            .prg_ram_wr_o       (prg_ram_wr_w       ),
            .prg_ram_rd_o       (prg_ram_rd_w       ),
            .prg_ram_addr_o     (prg_ram_addr_w     ),
            .prg_ram_wr_data_o  (prg_ram_wr_data_w  ),
            .prg_ram_rd_data_i  (prg_ram_rd_data_w  ),

            .ppu_wr_o           (ppu_wr_w           ),
            .ppu_rd_o           (ppu_rd_w           ),
            .ppu_addr_o         (ppu_addr_w         ),
            .ppu_wr_data_o      (ppu_wr_data_w      ),
            .ppu_rd_data_i      (ppu_rd_data_w      ),

            .mapper_clk_o       (mapper_clk_w       ),
            .mapper_rst_o       (mapper_rst_w       ),
            .mapper_wr_o        (mapper_wr_w        ),
            .mapper_addr_o      (mapper_addr_w      ),
            .mapper_wr_data_o   (mapper_wr_data_w   ),

            .device_1_input_i   (device_1_input_w   ),
            .device_2_input_i   (device_2_input_w   ),

            .apu_output_o       (apu_output_w       ),

            .new_instruction_o  (new_instruction_w  ),
            .state_invalid_o    (state_invalid_w    )
        );


    // RP2C02 picture processing unit
    ppu_RP2C02
        ppu
        (
            .clk_i              (ppu_clk_w          ),
            .mclk_i             (ppu_mclk_w         ),
            .rst_i              (ppu_rst_w          ),

            .chr_mem_mclk_o     (chr_mem_mclk_w     ),
            .chr_mem_rd_o       (chr_mem_rd_w       ),
            .chr_mem_wr_o       (chr_mem_wr_w       ),
            .chr_mem_addr_o     (chr_mem_addr_w     ),
            .chr_mem_wr_data_o  (chr_mem_wr_data_w  ),
            .chr_mem_rd_data_i  (chr_mem_rd_data_w  ),

            .ppu_wr_i           (ppu_wr_w           ),
            .ppu_rd_i           (ppu_rd_w           ),
            .ppu_addr_i         (ppu_addr_w         ),
            .ppu_wr_data_i      (ppu_wr_data_w      ),
            .ppu_rd_data_o      (ppu_rd_data_w      ),

            .nametable_layout_i (nametable_layout_w ),

            .ppu_nmi_o          (ppu_nmi_w          ),

            .ppu_output_pixel_o (ppu_output_pixel_w ),
            .ppu_x_pos_o        (ppu_x_pos_w        ),
            .ppu_y_pos_o        (ppu_y_pos_w        )
        );


    /* Scale the NES frame for VGA output
     * and generate VGA timing. */
    video_output_controller
        video_output_controller
        (
            .ppu_clk_i          (ppu_clk_w          ),

            .vga_clk_i          (vga_clk_w          ),
            .vga_rst_i          (vga_rst_w          ),

            .ppu_output_pixel_i (ppu_output_pixel_w ),
            .ppu_x_pos_i        (ppu_x_pos_w        ),
            .ppu_y_pos_i        (ppu_y_pos_w        ),

            .vga_hsync_o        (vga_hsync_o        ),
            .vga_vsync_o        (vga_vsync_o        ),
            .vga_red_o          (vga_red_o          ),
            .vga_green_o        (vga_green_o        ),
            .vga_blue_o         (vga_blue_o         )
        );


    // Fixed UART player order. PS/2 pins remain reserved.
    input_devices
        #(
            .UART_CLK_FREQ_HZ   (UART_CLK_FREQ_HZ   ),
            .UART_BAUDRATE      (UART_BAUDRATE      )
        )
        input_devices
        (
            .cpu_clk_i          (cpu_clk_w          ),
            .cpu_rst_i          (cpu_rst_w          ),

            .uart_clk_i         (uart_clk_w         ),
            .uart_rst_i         (uart_rst_w         ),
            .uart_rxd_i         (uart_txd_i         ), // TXD -> RXD

            .device_1_input_o   (device_1_input_w   ),
            .device_2_input_o   (device_2_input_w   )
        );


    // Delta-sigma DAC for audio output
    dsm_dac
        #(
            .DATA_WIDTH         (16                 ),
            .DSM_ORDER          (1                  )
        )
        dac
        (
            .clk_i              (cpu_clk_w          ),
            .rst_i              (cpu_rst_w          ),

            .input_i            (apu_output_w       ),
            .output_o           (dac_output_w       )
        );


endmodule
