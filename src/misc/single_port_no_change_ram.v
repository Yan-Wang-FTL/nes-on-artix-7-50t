
/*
 * Description : Single port "no change" RAM module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


module single_port_no_change_ram
    #(
        parameter DATA_WIDTH = 8,                        // Data width in bits
        parameter RAM_DEPTH  = 64,                       // Memory depth in words
        parameter RAM_STYLE  = "block",                  // RAM implementation ("block" or "distributed")
        parameter INIT_FILE  = "",                       // Memory initialization file
        parameter INIT_VAL   = 1'bx,                     /* Default bit value when no initialization file is supplied.
                                                          * Use 1'b0 or 1'b1 to fill memory, or 1'bx to leave it uninitialized. */
        parameter SIMULATION = "FALSE"                   /* Randomize simulation contents when INIT_VAL == 1'bx.
                                                          * Select "TRUE" or "FALSE". */
    )
    (
        input  wire                             clka_i,  // Clock
        input  wire [__clogb2__(RAM_DEPTH)-1:0] addra_i, // Address
        input  wire                             rda_i,   // Read enable
        input  wire                             wra_i,   // Write enable
        input  wire [           DATA_WIDTH-1:0] dina_i,  // Write data
        output wire [           DATA_WIDTH-1:0] douta_o  // Read data
    );


    `include "function_clogb2.vh"


    localparam DW = DATA_WIDTH;
    localparam RD = RAM_DEPTH;


    (* ram_style = RAM_STYLE *)
    reg  [DW-1:0] ram_r [RD-1:0];
    wire [DW-1:0] ram_next_w;
    reg  [DW-1:0] ram_data_r;
    wire [DW-1:0] ram_data_next_w;

    wire         write_w;
    wire         read_w;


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


    always @(posedge clka_i) begin
        ram_r[addra_i] <= ram_next_w;
        ram_data_r     <= ram_data_next_w;
    end

    assign write_w         = ~rda_i && wra_i;
    assign read_w          =  rda_i;

    assign ram_next_w      = (write_w) ? dina_i         : ram_r[addra_i];
    assign ram_data_next_w = (read_w ) ? ram_r[addra_i] : ram_data_r;


    assign douta_o = ram_data_r;


endmodule
