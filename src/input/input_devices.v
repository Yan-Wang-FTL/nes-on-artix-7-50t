
/*
 * Description : NES input devices (PS/2 controller and UART controller) module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 *
 * NES A       = Q
 * NES B       = W
 * NES SELECT  = Space
 * NES START   = Enter
 * NES UP      = Up arrow or keypad 8
 * NES DOWN    = Down arrow or keypad 2
 * NES LEFT    = Left arrow or keypad 4
 * NES RIGHT   = Right arrow or keypad 6
 */


module input_devices
    #(
        parameter UART_CLK_FREQ_HZ = 115200000, // Clock frequency
        parameter UART_BAUDRATE    = 921600     // UART baud rate
    )
    (
        input  wire       cpu_clk_i,            // CPU clock
        input  wire       cpu_rst_i,            // CPU reset

        input  wire       uart_clk_i,           // UART controller clock
        input  wire       uart_rst_i,           // UART controller reset
        input  wire       uart_rxd_i,           // UART serial input (RXD)

        input  wire       ps2_clk_i,            // PS/2 clock
        input  wire       ps2_data_i,           // PS/2 data

        input  wire       devices_swap_sel_i,   // Swap controller assignments
        output wire [7:0] device_1_input_o,     // Controller 1 data
        output wire [7:0] device_2_input_o      // Controller 2 data
    );


    wire [7:0] uart_data_w;
    wire       uart_data_valid_w;

    wire       cross_uart_ready_w;
    wire [7:0] cross_uart_data_w;
    wire       cross_uart_data_valid_w;

    wire [7:0] ps2_data_w;
    wire       ps2_data_valid_w;

    wire       swap_sel_gated_w;

    reg  [7:0] device_1_data_r;
    reg  [7:0] device_1_data_next_r;
    reg  [7:0] device_2_data_r;
    reg  [7:0] device_2_data_next_r;


    // Latch controller inputs
    always @(posedge cpu_clk_i)
        if (cpu_rst_i) begin
            device_1_data_r <= 8'h0;
            device_2_data_r <= 8'h0;
        end else begin
            device_1_data_r <= device_1_data_next_r;
            device_2_data_r <= device_2_data_next_r;
        end

    always @(*)
        if (swap_sel_gated_w) begin
            device_1_data_next_r = (cross_uart_data_valid_w) ? cross_uart_data_w : device_1_data_r;
            device_2_data_next_r = (ps2_data_valid_w       ) ? ps2_data_w        : device_2_data_r;
        end else begin
            device_1_data_next_r = (ps2_data_valid_w       ) ? ps2_data_w        : device_1_data_r;
            device_2_data_next_r = (cross_uart_data_valid_w) ? cross_uart_data_w : device_2_data_r;
        end


    // Filter devices_swap_sel_i
    input_filter
        #(
            .LENGTH             (3                   ),
            .RESET_VALUE        (1                   )
        )
        swap_sel_filter
        (
            .clk_i              (cpu_clk_i           ),
            .rst_i              (cpu_rst_i           ),

            .in_i               (devices_swap_sel_i  ),
            .en_i               (1'b1                ),
            .out_o              (swap_sel_gated_w    )
        );


    // UART receiver (no parity, one stop bit)
    uart_controller
        #(
            .CLK_FREQ_HZ        (UART_CLK_FREQ_HZ    ),
            .BAUDRATE           (UART_BAUDRATE       )
        )
        uart_controller
        (
            .clk_i              (uart_clk_i          ),
            .rst_i              (uart_rst_i          ),

            .rxd_i              (uart_rxd_i          ),

            .buffer_ready_i     (cross_uart_ready_w  ),
            .data_o             (uart_data_w         ),
            .data_valid_o       (uart_data_valid_w   )
        );


    /* Transfer received UART data
     * into the CPU clock domain. */
    cross_clock_path
        #(
            .DATA_WIDTH         (8                      ),
            .USE_ACKNOWLEDGEMENT("TRUE"                 )
        )
        cross_uart_controller
        (
            .wd_clk_i           (uart_clk_i             ),
            .wd_rst_i           (uart_rst_i             ),
            .wd_valid_i         (uart_data_valid_w      ),
            .wd_data_i          (uart_data_w            ),
            .wd_ready_o         (cross_uart_ready_w     ),

            .rd_clk_i           (cpu_clk_i              ),
            .rd_rst_i           (cpu_rst_i              ),
            .rd_ready_i         (1'b1                   ),
            .rd_data_o          (cross_uart_data_w      ),
            .rd_valid_o         (cross_uart_data_valid_w)
        );


    // PS/2 receiver controller
    ps2_controller
        ps2_controller
        (
            .clk_i              (cpu_clk_i              ),
            .rst_i              (cpu_rst_i              ),

            .ps2_clk_i          (ps2_clk_i              ),
            .ps2_data_i         (ps2_data_i             ),

            .buffer_ready_i     (1'b1                   ),
            .data_o             (ps2_data_w             ),
            .data_valid_o       (ps2_data_valid_w       )
        );


    assign device_1_input_o = device_1_data_r;
    assign device_2_input_o = device_2_data_r;


endmodule
