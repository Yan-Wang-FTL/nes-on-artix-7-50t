
/*
 * Description : PS/2 controller (receiver with input "clk" and "data" filters) module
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


module ps2_controller
    (
        input  wire       clk_i,          // Clock
        input  wire       rst_i,          // Reset

        input  wire       ps2_clk_i,      // PS/2 clock
        input  wire       ps2_data_i,     // PS/2 data

        input  wire       buffer_ready_i, // Output consumer ready
        output wire [7:0] data_o,         // Output data
        output wire       data_valid_o    // Output data valid
    );


    // Input filter signals
    wire ps2_clk_gated_w;
    wire ps2_data_gated_w;


    // Filter the PS/2 clock
    input_filter
        #(
            .LENGTH        (3               ),
            .RESET_VALUE   (1               )
        )
        ps2_clk_filter
        (
            .clk_i         (clk_i           ),
            .rst_i         (rst_i           ),

            .in_i          (ps2_clk_i       ),
            .en_i          (1'b1            ),
            .out_o         (ps2_clk_gated_w )
        );


    // Filter the PS/2 data line
    input_filter
        #(
            .LENGTH        (3               ),
            .RESET_VALUE   (1               )
        )
        ps2_data_filter
        (
            .clk_i         (clk_i           ),
            .rst_i         (rst_i           ),

            .in_i          (ps2_data_i      ),
            .en_i          (1'b1            ),
            .out_o         (ps2_data_gated_w)
        );


    // PS/2 receiver
    ps2_receiver
        ps2_receiver
        (
            .clk_i         (clk_i           ),
            .rst_i         (rst_i           ),

            .ps2_clk_i     (ps2_clk_gated_w ),
            .ps2_data_i    (ps2_data_gated_w),

            .buffer_ready_i(buffer_ready_i  ),
            .data_o        (data_o          ),
            .data_valid_o  (data_valid_o    )
        );


endmodule
