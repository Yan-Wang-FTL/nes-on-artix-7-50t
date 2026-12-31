
/*
 * Description : Reset synchronizer module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


module reset_synchronizer
    (
        input  wire clk_i,        // Clock
        input  wire rstn_async_i, // Asynchronous reset input
        output wire rst_sync_o    // Synchronized reset output
    );


    // Initialize both stages asserted. The FPGA's power-on GSR sets each
    // register to its INIT value, so this guarantees a reset pulse even when
    // the asynchronous reset input is already inactive at configuration.
    (* ASYNC_REG = "TRUE" *)
    reg [1:0] rst_sync_r = 2'b11;
    wire      rst_async_w;


    assign rst_async_w = ~rstn_async_i;

    always @(posedge clk_i or posedge rst_async_w)
        if   (rst_async_w) rst_sync_r <= 2'b11;
        else               rst_sync_r <= {rst_sync_r[0], 1'b0};


    assign rst_sync_o = rst_sync_r[1];


endmodule
