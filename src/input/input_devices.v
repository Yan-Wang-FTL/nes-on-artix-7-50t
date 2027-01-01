
/*
 * Description : Dual NES controllers over a single UART
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */

module input_devices
    #(
        parameter UART_CLK_FREQ_HZ = 100000000, // Clock frequency
        parameter UART_BAUDRATE    = 115200     // UART baud rate
    )
    (
        input  wire       cpu_clk_i,            // CPU clock
        input  wire       cpu_rst_i,            // CPU reset

        input  wire       uart_clk_i,           // UART controller clock
        input  wire       uart_rst_i,           // UART controller reset
        input  wire       uart_rxd_i,           // UART serial input (RXD)

        output wire [7:0] device_1_input_o,     // Controller 1 data
        output wire [7:0] device_2_input_o      // Controller 2 data
    );


    wire [7:0] uart_data_w;
    wire       uart_data_valid_w;

    wire       cross_uart_ready_w;
    wire [7:0] cross_uart_data_w;
    wire       cross_uart_data_valid_w;

    // UART receiver (no parity, one stop bit)
    uart_controller
        #(
            .CLK_FREQ_HZ        (UART_CLK_FREQ_HZ    ),
            .BAUDRATE           (UART_BAUDRATE       )
        )
        uart_controller
        (
            .clk_i              (uart_clk_i          ),
            .rst_i              (uart_rst_i          ),

            .rxd_i              (uart_rxd_i          ),

            .buffer_ready_i     (cross_uart_ready_w  ),
            .data_o             (uart_data_w         ),
            .data_valid_o       (uart_data_valid_w   )
        );


    /* Transfer received UART data
     * into the CPU clock domain. */
    cross_clock_path
        #(
            .DATA_WIDTH         (8                      ),
            .USE_ACKNOWLEDGEMENT("TRUE"                 )
        )
        cross_uart_controller
        (
            .wd_clk_i           (uart_clk_i             ),
            .wd_rst_i           (uart_rst_i             ),
            .wd_valid_i         (uart_data_valid_w      ),
            .wd_data_i          (uart_data_w            ),
            .wd_ready_o         (cross_uart_ready_w     ),

            .rd_clk_i           (cpu_clk_i              ),
            .rd_rst_i           (cpu_rst_i              ),
            .rd_ready_i         (1'b1                   ),
            .rd_data_o          (cross_uart_data_w      ),
            .rd_valid_o         (cross_uart_data_valid_w)
        );



    // Decode in the NTSC CPU clock domain (~1.79 MHz).
    localparam [1:0] SYNC = 0, PLAYER1 = 1, PLAYER2 = 2, CHECK = 3;
    localparam [7:0] HEADER = 8'hA5;
    localparam [11:0] GAP_LIMIT = 12'd3580;       // About 2 ms between bytes
    localparam [18:0] RELEASE_LIMIT = 19'd447500; // About 250 ms without a valid frame

    reg [1:0] state_r;
    reg [7:0] p1_r, p2_r, crc_r;
    reg [11:0] gap_r;
    reg [18:0] age_r;
    reg [15:0] buttons_r;

    // CRC-8, polynomial 0x07, initial value 0, MSB first, no final XOR.
    function [7:0] crc8;
        input [7:0] previous;
        input [7:0] data;
        integer i;
        reg [7:0] c;
        begin
            c = previous ^ data;
            for (i = 0; i < 8; i = i + 1)
                c = (c << 1) ^ (c[7] ? 8'h07 : 8'h00);
            crc8 = c;
        end
    endfunction

    always @(posedge cpu_clk_i) begin
        if (cpu_rst_i) begin
            state_r <= SYNC;
            gap_r <= 0;
            crc_r <= 0;
            p1_r <= 0;
            p2_r <= 0;
        end else if (cross_uart_data_valid_w) begin
            gap_r <= 0;
            case (state_r)
                SYNC: if (cross_uart_data_w == HEADER) begin
                    crc_r <= crc8(0, HEADER);
                    state_r <= PLAYER1;
                end
                PLAYER1: begin
                    p1_r <= cross_uart_data_w;
                    crc_r <= crc8(crc_r, cross_uart_data_w);
                    state_r <= PLAYER2;
                end
                PLAYER2: begin
                    p2_r <= cross_uart_data_w;
                    crc_r <= crc8(crc_r, cross_uart_data_w);
                    state_r <= CHECK;
                end
                default: state_r <= SYNC;
            endcase
        end else if (state_r != SYNC) begin
            if (gap_r == GAP_LIMIT - 1'b1)
                state_r <= SYNC;
            else
                gap_r <= gap_r + 1'b1;
        end
    end

    // Commit both players together. Invalid packets never refresh the watchdog.
    always @(posedge cpu_clk_i) begin
        if (cpu_rst_i) begin
            buttons_r <= 0;
            age_r <= 0;
        end else if (cross_uart_data_valid_w && state_r == CHECK && crc_r == cross_uart_data_w) begin
            buttons_r <= {p2_r, p1_r};
            age_r <= 0;
        end else if (age_r == RELEASE_LIMIT - 1'b1) begin
            buttons_r <= 0;
        end else begin
            age_r <= age_r + 1'b1;
        end
    end

    assign device_1_input_o = buttons_r[7:0];
    assign device_2_input_o = buttons_r[15:8];
endmodule
