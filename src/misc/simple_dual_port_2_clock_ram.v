
/*
 * Description : Simple dual port RAM with 2 clocks module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


module simple_dual_port_2_clock_ram
    #(
        parameter DATA_WIDTH = 8,                        // Data width in bits
        parameter RAM_DEPTH  = 64,                       // Memory depth in words
        parameter RAM_STYLE  = "block",                  // RAM implementation ("block" or "distributed")
        parameter INIT_FILE  = "",                       // Memory initialization file
        parameter INIT_VAL   = 1'bx,                     /* Default bit value when no initialization file is supplied.
                                                          * Use 1'b0 or 1'b1 to fill memory, or 1'bx to leave it uninitialized. */
        parameter SIMULATION = "TRUE"                    /* Randomize simulation contents when INIT_VAL == 1'bx.
                                                          * Select "TRUE" or "FALSE". */
    )
    (
        input  wire                             clka_i,  // Write clock
        input  wire [__clogb2__(RAM_DEPTH)-1:0] addra_i, // Write address
        input  wire                             wra_i,   // Write enable
        input  wire [           DATA_WIDTH-1:0] dina_i,  // Write data

        input  wire                             clkb_i,  // Read clock
        input  wire [__clogb2__(RAM_DEPTH)-1:0] addrb_i, // Read address
        input  wire                             rdb_i,   // Read enable
        output wire [           DATA_WIDTH-1:0] doutb_o  // Read data
    );


    `include "function_clogb2.vh"


    localparam DW = DATA_WIDTH;
    localparam RD = RAM_DEPTH;


    (* ram_style = RAM_STYLE *)
    reg  [DW-1:0] ram_r [RD-1:0];
    wire [DW-1:0] ram_next_w;
    reg  [DW-1:0] ram_data_r;
    wire [DW-1:0] ram_data_next_w;


    generate

        if (INIT_FILE != "") begin: use_init_file

            initial begin
                $readmemh(INIT_FILE, ram_r, 0, (RD-1));
            end

        end else if ((INIT_VAL == 1'b0) || (INIT_VAL == 1'b1)) begin: init_bram_to_val

            integer ram_index;
            initial begin
                for (ram_index = 0; ram_index < RD; ram_index = ram_index + 1) begin
                    ram_r[ram_index] = {DW{INIT_VAL}};
                end
            end

        end else if (SIMULATION == "TRUE") begin: init_bram_to_urandom

            integer ram_index;
            initial begin
                for (ram_index = 0; ram_index < RD; ram_index = ram_index + 1) begin
                    ram_r[ram_index] = $urandom();
                end
            end

        end

    endgenerate


    always @(posedge clka_i)
        ram_r[addra_i] <= ram_next_w;

    always @(posedge clkb_i)
        ram_data_r     <= ram_data_next_w;

    assign ram_next_w      = (wra_i) ? dina_i         : ram_r[addra_i];
    assign ram_data_next_w = (rdb_i) ? ram_r[addrb_i] : ram_data_r;


    assign doutb_o = ram_data_r;


endmodule
