// MIT License. See LICENSE for details.
// Common-clock cartridge RAM: CPU read/write and an independent snapshot reader.
// Reads update the corresponding output after the rising clock edge.
// An inactive port holds its last read data.
module dual_port_prg_ram #(
    parameter INIT_VAL = 1'bx,
    parameter SIMULATION = "FALSE"
) (
    input  wire        clk_i,
    input  wire [13:0] addra_i,
    input  wire        rda_i,
    input  wire        wra_i,
    input  wire [7:0]  dina_i,
    output reg  [7:0]  douta_o,
    input  wire [13:0] addrb_i,
    input  wire        rdb_i,
    output reg  [7:0]  doutb_o
);
    localparam DEPTH = 16384;
    (* ram_style = "block" *) reg [7:0] ram_r [0:DEPTH-1];

    generate
        if ((INIT_VAL == 1'b0) || (INIT_VAL == 1'b1)) begin : init_constant
            integer i;
            initial for (i = 0; i < DEPTH; i = i + 1)
                ram_r[i] = {8{INIT_VAL}};
        end else if (SIMULATION == "TRUE") begin : init_random
            integer i;
            initial for (i = 0; i < DEPTH; i = i + 1)
                ram_r[i] = $urandom();
        end
    endgenerate

    // Preserve the original read priority and no-change behavior on writes.
    wire write_a_w = wra_i && !rda_i;
    always @(posedge clk_i) begin
        if (write_a_w)
            ram_r[addra_i] <= dina_i;
        if (rda_i)
            douta_o <= ram_r[addra_i];
    end

    // A same-address write wins. B holds its output and must retry that read.
    wire collision_w = write_a_w && (addra_i == addrb_i);
    always @(posedge clk_i) begin
        if (rdb_i && !collision_w)
            doutb_o <= ram_r[addrb_i];
    end
endmodule
