// MIT License. See LICENSE for details.
// Both controllers use clk_i. Boot completion stays high until SD reset.
// Hand off only with CS released and both SPI clocks idle high.
module sd_spi_bus #(
    parameter integer BUSY_BYTES = 1562500,
    parameter integer SOURCE_CYCLES = 5000000
) (
    input wire clk_i, rst_i, boot_complete_i,
    input wire reader_clk_i, reader_ncs_i, reader_ncs_en_i,
    input wire reader_mosi_i, reader_mosi_en_i,
    input wire start_i,
    input wire [31:0] block_i,
    input wire [7:0] data_i,
    input wire valid_i,
    output wire ready_o, busy_o, done_o,
    output wire [3:0] error_o,
    output wire spi_clk_o, spi_ncs_o, spi_ncs_en_o,
    output wire spi_mosi_o, spi_mosi_en_o,
    input wire spi_miso_i
);
    wire writer_clk_w, writer_ncs_w, writer_mosi_w;
    wire writer_selected_w = boot_complete_i;

    sd_block_writer #(
        .BUSY_BYTES(BUSY_BYTES), .SOURCE_CYCLES(SOURCE_CYCLES)
    ) writer (
        .clk_i(clk_i), .rst_i(rst_i || !writer_selected_w),
        .start_i(start_i && writer_selected_w), .block_i(block_i),
        .data_i(data_i), .valid_i(valid_i), .ready_o(ready_o),
        .busy_o(busy_o), .done_o(done_o), .error_o(error_o),
        .spi_clk_o(writer_clk_w), .spi_ncs_o(writer_ncs_w),
        .spi_mosi_o(writer_mosi_w), .spi_miso_i(spi_miso_i)
    );

    assign spi_clk_o     = writer_selected_w ? writer_clk_w  : reader_clk_i;
    assign spi_ncs_o     = writer_selected_w ? writer_ncs_w  : reader_ncs_i;
    assign spi_mosi_o    = writer_selected_w ? writer_mosi_w : reader_mosi_i;
    assign spi_ncs_en_o  = writer_selected_w ? 1'b1          : reader_ncs_en_i;
    assign spi_mosi_en_o = writer_selected_w ? 1'b1          : reader_mosi_en_i;
endmodule
