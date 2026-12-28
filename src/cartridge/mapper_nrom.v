
/*
 * Description : NROM mapper (0)
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


module mapper_nrom
    (
        input  wire [14:0] prg_rom_addr_i,         // CPU address within the PRG ROM window
        input  wire [12:0] prg_ram_addr_i,         // PRG RAM address
        input  wire [12:0] chr_mem_addr_i,         // CHR address
        input  wire        hw_nametable_layout_i,  /* Hardware nametable mirroring
                                                    * 0 = horizontal, 1 = vertical. */

        output wire [18:0] nrom_prg_rom_addr_o,    // Mapped PRG ROM address
        output wire [14:0] nrom_prg_ram_addr_o,    // Mapped PRG RAM address
        output wire [17:0] nrom_chr_mem_addr_o,    // Mapped CHR address
        output wire [ 2:0] nrom_nametable_layout_o // Nametable layout
    );


    `include "localparam_nametable_layout.vh"


    wire [18:0] nrom_prg_rom_addr_w;
    wire [14:0] nrom_prg_ram_addr_w;
    wire [17:0] nrom_chr_mem_addr_w;
    wire [ 2:0] nrom_nametable_layout_w;


    assign nrom_prg_rom_addr_w     = {4'h0, prg_rom_addr_i};

    assign nrom_prg_ram_addr_w     = {2'h0, prg_ram_addr_i};

    assign nrom_chr_mem_addr_w     = {5'h0, chr_mem_addr_i};

    assign nrom_nametable_layout_w = (hw_nametable_layout_i) ? NAMETABLE_LAYOUT_VERTICAL_MIRRORING :
                                                               NAMETABLE_LAYOUT_HORIZONTAL_MIRRORING;


    assign nrom_prg_rom_addr_o     = nrom_prg_rom_addr_w;
    assign nrom_prg_ram_addr_o     = nrom_prg_ram_addr_w;
    assign nrom_chr_mem_addr_o     = nrom_chr_mem_addr_w;
    assign nrom_nametable_layout_o = nrom_nametable_layout_w;


endmodule
