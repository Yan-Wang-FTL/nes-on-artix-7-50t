
/*
 * Description : UART receiver module, no parity bit, 1 stop bit
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


module uart_receiver
    #(
        parameter CLK_FREQ_HZ = 115200000, // Clock frequency
        parameter BAUDRATE    = 921600     // UART baud rate
    )
    (
        input  wire       clk_i,           // Clock
        input  wire       rst_i,           // Reset

        input  wire       rxd_i,           // UART serial input (RXD)
        input  wire       buffer_ready_i,  // Output consumer ready
        output wire [7:0] data_o,          // Output data
        output wire       data_valid_o     // Output data valid
    );


    `include "function_clogb2.vh"


    // Baud rate parameters
    localparam FULL_BIT_DURATION_IN_CYCLES = CLK_FREQ_HZ / BAUDRATE;
    localparam HALF_BIT_DURATION_IN_CYCLES = FULL_BIT_DURATION_IN_CYCLES / 2;
    localparam CYCLES_COUNTER_WIDTH        = __clogb2__(FULL_BIT_DURATION_IN_CYCLES);
    localparam CCW                         = CYCLES_COUNTER_WIDTH;


    // State machine encodings
    localparam [2:0] IDLE              = 0,
                     OFFSET_START_BIT  = 1,
                     RECEIVE_START_BIT = 2,
                     OFFSET_DATA_BIT   = 3,
                     RECEIVE_DATA_BIT  = 4,
                     OFFSET_STOP_BIT   = 5,
                     RECEIVE_STOP_BIT  = 6;


    // State machine
    reg [    2:0] state_r;
    reg [    2:0] state_next_r;

    // Control signals
    wire          halfbod_w;
    wire          fullbod_w;
    wire          all_data_received_w;
    wire          start_bit_w;
    reg           rxd_r;
    reg           rxd_prev_r;

    // Receive data
    reg [    2:0] bit_counter_r;
    reg [    2:0] bit_counter_next_r;
    reg [CCW-1:0] cycles_counter_r;
    reg [CCW-1:0] cycles_counter_next_r;
    reg [    7:0] received_data_r;
    reg [    7:0] received_data_next_r;
    reg [    7:0] output_data_r;
    reg [    7:0] output_data_next_r;
    reg           output_data_valid_r;
    reg           output_data_valid_next_r;


    // Track the start and end of a transfer
    assign halfbod_w           = (cycles_counter_r == HALF_BIT_DURATION_IN_CYCLES);
    assign fullbod_w           = (cycles_counter_r == FULL_BIT_DURATION_IN_CYCLES);
    assign start_bit_w         = ~rxd_r & rxd_prev_r;
    assign all_data_received_w = ~|bit_counter_r; // bit_counter_r == 3'h0

    always @(posedge clk_i)
        if   (rst_i) {rxd_prev_r, rxd_r} <= 2'b11;
        else         {rxd_prev_r, rxd_r} <= {rxd_r, rxd_i};


    // State machine logic
    always @(posedge clk_i)
        if   (rst_i) state_r  <= IDLE;
        else         state_r  <= state_next_r;

    always @(*)
        case (state_r)

            // Wait for a start bit
            IDLE:              state_next_r = (start_bit_w) ? OFFSET_START_BIT : IDLE;

            // Advance to the center of the start bit
            OFFSET_START_BIT:  state_next_r = (halfbod_w) ? RECEIVE_START_BIT : OFFSET_START_BIT;

            // Sample the start bit
            RECEIVE_START_BIT: state_next_r = OFFSET_DATA_BIT;

            // Advance one bit at a time to keep sampling at the center
            OFFSET_DATA_BIT:   state_next_r = (fullbod_w) ? RECEIVE_DATA_BIT : OFFSET_DATA_BIT;

            // Sample the next data bit
            RECEIVE_DATA_BIT:  state_next_r = (all_data_received_w) ? OFFSET_STOP_BIT : OFFSET_DATA_BIT;

            // Advance one more bit period to the stop bit
            OFFSET_STOP_BIT:   state_next_r = (fullbod_w) ? RECEIVE_STOP_BIT : OFFSET_STOP_BIT;

            // Sample the stop bit at its center and return to IDLE
            RECEIVE_STOP_BIT:  state_next_r = IDLE;

            default:           state_next_r = IDLE;

        endcase


    // Receive UART data
    always @(posedge clk_i)
        if (rst_i) begin
            output_data_valid_r <= 1'b0;
        end else begin
            output_data_valid_r <= output_data_valid_next_r;
        end

    always @(posedge clk_i)
        begin
            bit_counter_r       <= bit_counter_next_r;
            cycles_counter_r    <= cycles_counter_next_r;
            received_data_r     <= received_data_next_r;
            output_data_r       <= output_data_next_r;
        end

    always @(*)
        case (state_next_r)
            IDLE: begin
                bit_counter_next_r       = 3'h0;
                received_data_next_r     = received_data_r;
            end
            RECEIVE_DATA_BIT: begin
                bit_counter_next_r       = bit_counter_r + 1'b1;
                received_data_next_r     = {rxd_r, received_data_r[7:1]};
            end
            default: begin
                bit_counter_next_r       = bit_counter_r;
                received_data_next_r     = received_data_r;
            end
        endcase

    always @(*)
        case (state_next_r)
            RECEIVE_STOP_BIT: begin
                output_data_next_r       = (~output_data_valid_r) ? received_data_r[7:0] : output_data_r[7:0];
                output_data_valid_next_r = 1'b1;
            end
            default: begin
                output_data_next_r       = output_data_r;
                output_data_valid_next_r = (buffer_ready_i) ? 1'b0 : output_data_valid_r;
            end
        endcase

    always @(*)
        case (state_next_r)
            OFFSET_DATA_BIT,
            OFFSET_STOP_BIT,
            OFFSET_START_BIT: cycles_counter_next_r = cycles_counter_r + 1'b1;
            default:          cycles_counter_next_r = {CCW{1'b0}};
        endcase


    // Outputs
    assign data_valid_o = output_data_valid_r;
    assign data_o       = output_data_r;


endmodule
