# Source from the Vivado Tcl Console after routing impl_1.
# Only the two named x4 outputs and the matching .prm are regenerated.
proc nes_write_flash_image {} {
    if {[current_design -quiet] eq ""} {
        open_run impl_1
    }
    if {[get_property PART [current_design]] ne "xc7a50tcsg324-1" || [llength [get_ports -quiet sys_100mhz_clk_i]] != 1} {
        error "Open the routed Nexys A7-50T NES design first."
    }
    set flash_dir [file join [file dirname [file normalize [info script]]] flash_output]
    file mkdir $flash_dir
    set flash_base [file join $flash_dir nes_a7_50t_x4]
    set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
    set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
    write_bitstream -force ${flash_base}.bit
    write_cfgmem -force -format mcs -size 16 -interface SPIx4 -loadbit [list up 0x00000000 ${flash_base}.bit] -file ${flash_base}.mcs
    puts "Flash image ready: ${flash_base}.mcs"
}
nes_write_flash_image
