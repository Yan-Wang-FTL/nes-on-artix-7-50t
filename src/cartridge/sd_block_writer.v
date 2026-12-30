// MIT License. See LICENSE for details.
// Single-sector SPI writer for an initialized, block-addressed SDHC/SDXC card.
// Own the bus exclusively from start until done. SCLK idles high like spi_phy.
// Inputs use clk_i (50 MHz). Supply exactly 512 bytes via valid/ready.
// After an error or interrupted transfer, reinitialize the card before reuse.
module sd_block_writer #(
    parameter integer BUSY_BYTES = 1562500, // >= 500 ms at 25 MHz SPI
    parameter integer SOURCE_CYCLES = 5000000
) (
    input  wire clk_i,
    input  wire rst_i,
    input  wire start_i,              // One cycle, only while idle
    input  wire [31:0] block_i,       // LBA, not a byte offset
    input  wire [7:0] data_i,
    input  wire valid_i,
    output wire ready_o,
    output wire busy_o,
    output reg  done_o,               // One cycle on success or failure
    output reg  [3:0] error_o,        // Sample with done_o
    output reg  spi_clk_o,
    output reg  spi_ncs_o,
    output reg  spi_mosi_o,
    input  wire spi_miso_i
);
    localparam [3:0] IDLE=0, WAIT_READY=1, COMMAND=2, COMMAND_CRC=3,
        R1=4, GAP=5, TOKEN=6, PAYLOAD=7, CRC_HI=8, CRC_LO=9,
        RESPONSE=10, PROGRAM=11, STATUS=12, RELEASE=13, TRAIL=14;
    localparam [3:0] OK=0, NOT_READY=1, R1_TIMEOUT=2, R1_ERROR=3,
        SOURCE_TIMEOUT=4, RESPONSE_TIMEOUT=5, CRC_REJECT=6,
        WRITE_REJECT=7, BAD_RESPONSE=8, BUSY_TIMEOUT=9, STATUS_ERROR=10;
    reg [3:0] state_r;
    reg [39:0] command_r;
    reg [2:0] cmd_index_r;
    reg status_cmd_r;
    reg [8:0] index_r;
    reg [31:0] wait_r;

    // Shift one byte, MSB first. No SCLK edges between bytes until launched.
    reg active_r, byte_done_r;
    reg [2:0] bit_r;
    reg [7:0] tx_r, rx_r;
    // Drain the registered pin pipeline before inspecting the final bit.
    reg [1:0] rx_valid_r, last_r;
    wire slot_w = !active_r && !(|last_r) && !byte_done_r;
    assign busy_o = state_r != IDLE;
    assign ready_o = !rst_i && state_r == PAYLOAD && slot_w;
    wire launch_w = slot_w && state_r != IDLE && state_r != RELEASE &&
                    (state_r != PAYLOAD || valid_i);
    wire [6:0] cmd_crc_w;
    wire [15:0] data_crc_w;
    wire sample_w = active_r && !spi_clk_o;
    crc_logic #(.WIDTH(7), .NORMAL_REPRESENT(7'h09), .INITIAL_VALUE(7'd0)) crc7 (
        .clk_i(clk_i), .rst_i(rst_i || state_r == IDLE || state_r == PROGRAM),
        .data_bit_i(spi_mosi_o), .data_bit_valid_i(sample_w && state_r == COMMAND),
        .shift_bit_out_i(1'b0), .crc_word_o(cmd_crc_w), .crc_bit_o()
    );
    crc_logic crc16 (
        .clk_i(clk_i), .rst_i(rst_i || state_r == IDLE),
        .data_bit_i(spi_mosi_o), .data_bit_valid_i(sample_w && state_r == PAYLOAD),
        .shift_bit_out_i(1'b0), .crc_word_o(data_crc_w), .crc_bit_o()
    );
    reg [7:0] next_byte_r;
    always @(*) begin
        case (state_r)
            COMMAND:     next_byte_r = command_r[39:32];
            COMMAND_CRC: next_byte_r = {cmd_crc_w, 1'b1};
            TOKEN:       next_byte_r = 8'hfe;
            PAYLOAD:     next_byte_r = data_i;
            CRC_HI:      next_byte_r = data_crc_w[15:8];
            CRC_LO:      next_byte_r = data_crc_w[7:0];
            default:     next_byte_r = 8'hff;
        endcase
    end

    always @(posedge clk_i) begin
        if (rst_i) begin
            spi_clk_o <= 1;
            spi_mosi_o <= 1;
            active_r <= 0;
            byte_done_r <= 0;
            bit_r <= 0;
            rx_valid_r <= 0;
            last_r <= 0;
        end else begin
            rx_valid_r <= {rx_valid_r[0], sample_w};
            last_r <= {last_r[0], sample_w && bit_r == 0};
            byte_done_r <= last_r[1];
            if (rx_valid_r[1])
                rx_r <= {rx_r[6:0], spi_miso_i};
            if (launch_w) begin
                tx_r <= next_byte_r;
                active_r <= 1;
                bit_r <= 7;
            end else if (active_r) begin
                spi_clk_o <= !spi_clk_o;
                if (spi_clk_o) begin
                    spi_mosi_o <= tx_r[7];
                    tx_r <= {tx_r[6:0], 1'b1};
                end else begin
                    bit_r <= bit_r - 1'b1;
                    if (bit_r == 0) active_r <= 0;
                end
            end else if (state_r == RELEASE)
                spi_mosi_o <= 1;
        end
    end

    always @(posedge clk_i) begin
        if (rst_i) begin
            state_r <= IDLE;
            spi_ncs_o <= 1;
            done_o <= 0;
            error_o <= OK;
            wait_r <= 0;
        end else begin
            done_o <= 0;
            if (state_r == IDLE && start_i) begin
                command_r <= {8'h58, block_i};
                cmd_index_r <= 0;
                index_r <= 0;
                status_cmd_r <= 0;
                wait_r <= 0;
                error_o <= OK;
                spi_ncs_o <= 0;
                state_r <= WAIT_READY;
            end else if (state_r == RELEASE) begin
                spi_ncs_o <= 1;
                state_r <= TRAIL;
            end else if (ready_o && !valid_i) begin
                if (wait_r == SOURCE_CYCLES-1) begin
                    error_o <= SOURCE_TIMEOUT;
                    state_r <= RELEASE;
                end else wait_r <= wait_r + 1'b1;
            end else if (byte_done_r) begin
                wait_r <= 0;
                case (state_r)
                    WAIT_READY, PROGRAM: begin
                        if (rx_r == 8'hff) begin
                            if (state_r == PROGRAM) begin
                                // CMD13 checks programming errors after busy ends.
                                command_r <= 40'h4d_00000000;
                                cmd_index_r <= 0;
                                status_cmd_r <= 1;
                            end
                            state_r <= COMMAND;
                        end else if (wait_r == BUSY_BYTES-1) begin
                            error_o <= state_r == PROGRAM ? BUSY_TIMEOUT : NOT_READY;
                            state_r <= RELEASE;
                        end else wait_r <= wait_r + 1'b1;
                    end
                    COMMAND: begin
                        command_r <= {command_r[31:0], 8'hff};
                        cmd_index_r <= cmd_index_r + 1'b1;
                        if (cmd_index_r == 4) state_r <= COMMAND_CRC;
                    end
                    COMMAND_CRC: state_r <= R1;
                    R1: begin
                        if (!rx_r[7]) begin
                            if (rx_r != 0) begin
                                error_o <= R1_ERROR;
                                state_r <= RELEASE;
                            end else state_r <= status_cmd_r ? STATUS : GAP;
                        end else if (wait_r == 15) begin
                            error_o <= R1_TIMEOUT;
                            state_r <= RELEASE;
                        end else wait_r <= wait_r + 1'b1;
                    end
                    GAP: state_r <= TOKEN;
                    TOKEN: state_r <= PAYLOAD;
                    PAYLOAD: begin
                        if (index_r == 511) state_r <= CRC_HI;
                        else index_r <= index_r + 1'b1;
                    end
                    CRC_HI: state_r <= CRC_LO;
                    CRC_LO: state_r <= RESPONSE;
                    RESPONSE: begin
                        if (rx_r == 8'hff && wait_r < 15)
                            wait_r <= wait_r + 1'b1;
                        else if (rx_r[4:0] == 5'h05)
                            state_r <= PROGRAM;
                        else begin
                            case (rx_r[4:0])
                                5'h0b: error_o <= CRC_REJECT;
                                5'h0d: error_o <= WRITE_REJECT;
                                default: error_o <= rx_r == 8'hff ? RESPONSE_TIMEOUT : BAD_RESPONSE;
                            endcase
                            state_r <= RELEASE;
                        end
                    end
                    STATUS: begin
                        if (rx_r != 0) error_o <= STATUS_ERROR;
                        state_r <= RELEASE;
                    end
                    TRAIL: begin
                        state_r <= IDLE;
                        done_o <= 1;
                    end
                    default: begin
                        error_o <= BAD_RESPONSE;
                        state_r <= RELEASE;
                    end
                endcase
            end
        end
    end
endmodule
