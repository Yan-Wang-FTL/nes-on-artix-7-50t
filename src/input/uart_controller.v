
/*
 * Description : UART controller (receiver with input "RXD" filter) module, no parity bit, 1 stop bit
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


module uart_controller
    #(
        parameter CLK_FREQ_HZ = 115200000, // Clock frequency
        parameter BAUDRATE    = 921600     // UART baud rate
    )
    (
        input  wire       clk_i,           // Clock
        input  wire       rst_i,           // Reset

        input  wire       rxd_i,           // UART serial input (RXD)
        input  wire       buffer_ready_i,  // Output consumer ready
        output wire [7:0] data_o,          // Output data
        output wire       data_valid_o     // Output data valid
    );


    // Input filter signal
    wire rxd_gated_w;


    // Filter incoming data
    input_filter
        #(
            .LENGTH             (3             ),
            .RESET_VALUE        (1             )
        )
        rx_filter
        (
            .clk_i              (clk_i         ),
            .rst_i              (rst_i         ),

            .in_i               (rxd_i         ),
            .en_i               (1'b1          ),
            .out_o              (rxd_gated_w   )
        );


    // UART receiver
    uart_receiver
        #(
            .CLK_FREQ_HZ        (CLK_FREQ_HZ   ),
            .BAUDRATE           (BAUDRATE      )
        )
        receiver
        (
            .clk_i              (clk_i         ),
            .rst_i              (rst_i         ),

            .rxd_i              (rxd_gated_w   ),
            .buffer_ready_i     (buffer_ready_i),
            .data_o             (data_o        ),
            .data_valid_o       (data_valid_o  )
        );


endmodule
