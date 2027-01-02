
/*
 * Description : Clock signals generation and reset signals synchronization module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


`include "defines.vh"


module clock_reset_management
    (
        input  wire sys_100mhz_clk_i,    // 100 MHz board clock
        input  wire sys_main_arstn_i,    // System reset input
        input  wire sys_nes_arstn_i,     // NES reset input

        input  wire sd_clk_full_speed_i, // Switch the SD controller to full speed
        input  wire nes_boot_complete_i, // Game image loaded and ready to run

        output wire cpu_clk_o,           // NES CPU clock (1.789 MHz)
        output wire prg_req_clk_o,       // Early PRG ROM request capture
        output wire cpu_mclk_o,          // CPU memory clock (1.789 MHz, opposite phase)
        output wire cpu_rst_o,           // Synchronized CPU reset

        output wire ppu_clk_o,           // NES PPU clock (5.369 MHz)
        output wire ppu_mclk_o,          // PPU memory clock (5.369 MHz, opposite phase)
        output wire ppu_rst_o,           // Synchronized PPU reset

        output wire uart_clk_o,          // UART controller clock
        output wire uart_rst_o,          // Synchronized UART reset

        output wire vga_clk_o,           // VGA pixel clock
        output wire vga_rst_o,           // Synchronized VGA reset

        output wire ddr2_cntrl_clk_o,    // 200 MHz DDR controller clock
        output wire ddr2_cntrl_rst_o,    // Synchronized DDR reset

        output wire sd_adjust_clk_o,     // SD controller clock (781.25 kHz during startup, then 50 MHz)
        output wire sd_full_nobuf_clk_o, // Unbuffered SD clock for the clock mux
        output wire sd_rst_o             // Synchronized SD controller reset
    );


    wire       _100mhz_clk_w;
    wire       _100mhz_rst_w;

    wire       _200mhz_clk_w;
    wire       _200mhz_rst_w;

    wire       _50mhz_clk_w;
    wire       _50mhz_rst_w;
    wire       _50mhz_no_buf_clk_w;
    wire       clk_wiz_sd_fb_out_w;
    wire       clk_wiz_sd_fb_in_w;

    wire       _25mhz_clk_w;
    wire       _25mhz_rst_w;

    wire       _5mhz369_clk_w;
    wire       prg_phase_w;
    wire       _5mhz369_mclk_w;
    wire       _5mhz369_rst_w;

    reg  [1:0] _1mhz789_counter_r;
    wire [1:0] _1mhz789_counter_next_w;
    wire       _1mhz789_clk_period_w;
    reg        _1mhz789_mclk_period_r;
    wire       _1mhz789_clk_w;
    wire       _1mhz789_mclk_w;

    reg        sd_clk_full_speed_r;
    reg  [5:0] _781khz250_counter_r;
    wire [5:0] _781khz250_counter_next_w;
    wire       _781khz250_clk_period_w;
    wire       _781khz250_50mhz_clk_w;

    reg        nes_boot_complete_r;
    reg        nes_reset_r = 1'b1;
    wire       sd_clk_select_w;


    /* Generate the main system clocks.
     * clk_out1 drives the PPU clock generator and UART controller.
     * clk_out2 supplies the DDR controller at 200 MHz.
     * clk_out3 supplies the VGA pixel clock. */
    clocking_wizard_main
        clk_wiz_main
        (
            .clk_out1    (_100mhz_clk_w         ),
            .clk_out2    (_200mhz_clk_w         ),
            .clk_out3    (_25mhz_clk_w          ),
            .clk_in1     (sys_100mhz_clk_i      )
        );


    /* Generate the 50 MHz SD source clock without an output buffer.
     * Feed this source directly to the BUFGCE so the controller
     * and loader can run at two speeds. The card needs a slower
     * clock during initialization and runs at full speed for reads.
     * The same source also feeds chr_mem_mclk_mux_ctrl in the cartridge.
     * That mux clocks CHR memory from the SD side during loading
     * and from the PPU once the image is ready.
     * Sharing the unbuffered source avoids cascading two global
     * buffers and the associated placement warning [Place 30-120].
     * A dual-port CHR memory with separate clocks could eliminate
     * the clock mux. */
    clocking_wizard_sd
        clk_wiz_sd
        (
            .clk_out1    (_50mhz_no_buf_clk_w   ),
            .clk_in1     (_100mhz_clk_w         ),
            .clkfb_in    (clk_wiz_sd_fb_in_w    ),
            .clkfb_out   (clk_wiz_sd_fb_out_w   )
        );


    /* Keep a free-running 50 MHz clock for reset synchronization
     * and for generating the BUFGCE enable that controls
     * the SD controller clock. */
    BUFG
        bufg_sd
        (
            .O           (_50mhz_clk_w          ),
            .I           (_50mhz_no_buf_clk_w   )
        );


    // Buffer the SD clock generator feedback path
    BUFG
        bufg_sdfb
        (
            .O           (clk_wiz_sd_fb_in_w    ),
            .I           (clk_wiz_sd_fb_out_w   )
        );


    /* Generate the 5.369 MHz PPU clock.
     * The CPU divider also uses this clock
     * as its input. */
    clocking_wizard_ppu
        clk_wiz_ppu
        (
            .clk_out1    (_5mhz369_clk_w        ),
            .clk_out2    (_5mhz369_mclk_w       ),
            .clk_out3    (prg_phase_w          ),
            .clk_in1     (_100mhz_clk_w         )
        );


    // Synchronize the DDR controller reset
    reset_synchronizer
        reset_synchronizer_ddr_cntrl
        (
            .clk_i       (_200mhz_clk_w         ),
            .rstn_async_i(sys_main_arstn_i      ),
            .rst_sync_o  (_200mhz_rst_w         )
        );


    // Keep the speed selector in the free-running 50 MHz domain.
    reset_synchronizer
        reset_synchronizer_sd
        (
            .clk_i       (_50mhz_clk_w          ),
            .rstn_async_i(sys_main_arstn_i      ),
            .rst_sync_o  (_50mhz_rst_w          )
        );


    // Release reset only after two edges of the actual SD clock.
    reset_synchronizer
        reset_synchronizer_sd_adjust
        (
            .clk_i       (_781khz250_50mhz_clk_w),
            .rstn_async_i(sys_main_arstn_i      ),
            .rst_sync_o  (sd_rst_o              )
        );


    // Synchronize the UART reset
    reset_synchronizer
        reset_synchronizer_uart
        (
            .clk_i       (_100mhz_clk_w         ),
            .rstn_async_i(sys_main_arstn_i      ),
            .rst_sync_o  (_100mhz_rst_w         )
        );


    // Synchronize the VGA reset
    reset_synchronizer
        reset_synchronizer_vga
        (
            .clk_i       (_25mhz_clk_w          ),
            .rstn_async_i(sys_main_arstn_i      ),
            .rst_sync_o  (_25mhz_rst_w          )
        );


    // Register reset on the running parent clock of the CPU and PRG clocks.
    // sys_main_arstn_i comes from menu_run_r on the related CPU clock.
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] boot_sync_r = 2'b00;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *) reg [1:0] resetn_sync_r = 2'b00;
    always @(posedge _5mhz369_clk_w) begin
        boot_sync_r <= {boot_sync_r[0], nes_boot_complete_r};
        resetn_sync_r <= {resetn_sync_r[0], sys_nes_arstn_i};
        nes_reset_r <= !sys_main_arstn_i || !boot_sync_r[1] || !resetn_sync_r[1];
    end


    // Derive the 1.789 MHz CPU clock
    always @(posedge _5mhz369_clk_w)
        begin
            _1mhz789_counter_r     <= _1mhz789_counter_next_w;
            _1mhz789_mclk_period_r <= _1mhz789_clk_period_w;
        end

    // _1mhz789_counter_r == (5mhz369/1mhz789 - 1) == (3 - 1)
    assign _1mhz789_clk_period_w   = (_1mhz789_counter_r == 2'd2);

    assign _1mhz789_counter_next_w = (_1mhz789_clk_period_w) ? 2'd0 : _1mhz789_counter_r + 1'b1;


    /* Use a clock buffer with an enable to divide the source
     * for the NES CPU clock. */
    BUFGCE
        #(
            .SIM_DEVICE  ("7SERIES"             ),
            .CE_TYPE     ("SYNC"                ) // Explicit default value for clarity
        )
        bufgce_cpu
        (
            .O           (_1mhz789_clk_w        ),
            .CE          (_1mhz789_clk_period_w ),
            .I           (_5mhz369_clk_w        )
        );


    /* Use a clock buffer with an enable to divide the source
     * for the CPU memory clock. */
    BUFGCE
        #(
            .SIM_DEVICE  ("7SERIES"             ),
            .CE_TYPE     ("SYNC"                ) // Explicit default value for clarity
        )
        bufgce_cpu_mem
        (
            .O           (_1mhz789_mclk_w       ),
            .CE          (_1mhz789_mclk_period_r),
            .I           (_5mhz369_mclk_w       )
        );


    // CLKOUT2 trails the PPU rising edge by 25 VCO periods (~40.13 ns).
    // Reuse the registered divide-by-three pulse, not the live counter decode.
    BUFGCE #(.SIM_DEVICE("7SERIES"), .CE_TYPE("SYNC"))
        bufgce_prg_req (
            .O  (prg_req_clk_o),
            .CE (_1mhz789_mclk_period_r),
            .I  (prg_phase_w)
        );


    /* Select 781.25 kHz or 50 MHz for the SD controller
     * and the logic that runs alongside it. */
    always @(posedge _50mhz_clk_w)
        if (_50mhz_rst_w) begin
            sd_clk_full_speed_r  <= 1'b0;
            nes_boot_complete_r  <= 1'b0;
        end else begin
            sd_clk_full_speed_r  <= sd_clk_full_speed_i;
            nes_boot_complete_r  <= nes_boot_complete_i;
        end

    always @(posedge _50mhz_clk_w)
        begin
            _781khz250_counter_r <= _781khz250_counter_next_w;
        end

    // _781khz250_counter_r == (50mhz/781khz - 1) == (64 - 1)
    assign _781khz250_clk_period_w   = &_781khz250_counter_r;

    assign _781khz250_counter_next_w = _781khz250_counter_r + 1'b1;

    // Keep the controller clock running after boot. The SPI PHY idles SCLK.
    // sd_clk = (sd_clk_full_speed_r) ? 50 MHz : 781 KHz;
    assign sd_clk_select_w           = sd_clk_full_speed_r || _781khz250_clk_period_w;


    assign _5mhz369_rst_w = nes_reset_r;


    /* Use a clock buffer with an enable to divide the source
     * for the SD controller and its associated logic. */
    BUFGCE
        #(
            .SIM_DEVICE  ("7SERIES"             ),
            .CE_TYPE     ("SYNC"                ) // Explicit default value for clarity
        )
        bufgce_sd
        (
            .O           (_781khz250_50mhz_clk_w),
            .CE          (sd_clk_select_w       ),
            .I           (_50mhz_no_buf_clk_w   )
        );


    // Outputs
    assign cpu_clk_o           = _1mhz789_clk_w;
    assign cpu_mclk_o          = _1mhz789_mclk_w;
    assign cpu_rst_o           = _5mhz369_rst_w;

    assign ppu_clk_o           = _5mhz369_clk_w;
    assign ppu_mclk_o          = _5mhz369_mclk_w;
    assign ppu_rst_o           = _5mhz369_rst_w;

    assign uart_clk_o          = _100mhz_clk_w;
    assign uart_rst_o          = _100mhz_rst_w;

    assign vga_clk_o           = _25mhz_clk_w;
    assign vga_rst_o           = _25mhz_rst_w;

    assign sd_adjust_clk_o     = _781khz250_50mhz_clk_w;
    assign sd_full_nobuf_clk_o = _50mhz_no_buf_clk_w;

    assign ddr2_cntrl_clk_o    = _200mhz_clk_w;
    assign ddr2_cntrl_rst_o    = _200mhz_rst_w;


    // Simulation only
`ifdef SIMULATION
    initial begin
        _1mhz789_counter_r     = $urandom();
        _1mhz789_mclk_period_r = $urandom();
        _781khz250_counter_r   = $urandom();
    end
`endif


endmodule
