
/*
 * Description : Clock domain crossing logic module
 * Author      : Deltsov Ignatiy
 * License     : MIT, see LICENSE for details
 */


module cross_clock_path
    #(
        parameter DATA_WIDTH          = 8,       // Data width across the clock boundary
        parameter USE_ACKNOWLEDGEMENT = "TRUE"   // Implement wd_ready_o ("TRUE" or "FALSE")
    )
    (
        input  wire                  wd_clk_i,   // Source clock
        input  wire                  wd_rst_i,   // Source reset
        input  wire                  wd_valid_i, // Source data valid
        input  wire [DATA_WIDTH-1:0] wd_data_i,  // Write data
        output wire                  wd_ready_o, // Ready to accept new source data

        input  wire                  rd_clk_i,   // Destination clock
        input  wire                  rd_rst_i,   // Destination reset
        input  wire                  rd_ready_i, // Ready to accept new data
        output wire [DATA_WIDTH-1:0] rd_data_o,  // Read data
        output wire                  rd_valid_o  // Read data valid
    );


    localparam DW = DATA_WIDTH;


    // Write domain signals
    (* DONT_TOUCH = "TRUE" *)
    reg  [DW-1:0] wd_data_r;
    wire [DW-1:0] wd_data_next_w;
    (* DONT_TOUCH = "TRUE" *)
    reg           wd_load_r;
    wire          wd_load_next_w;
    wire          wd_new_data_w;
    wire          wd_ready_w;

    // Read domain signal
    (* DONT_TOUCH = "TRUE" *)
    reg  [DW-1:0] rd_data_r;
    wire [DW-1:0] rd_data_next_w;
    reg           rd_valid_r;
    reg           rd_valid_next_r;
    wire          rd_load_pulse_w;
    (* ASYNC_REG = "TRUE" *)
    reg  [   2:0] rd_load_r;
    wire [   2:0] rd_load_next_w;


    // Latch data in the write domain
    always @(posedge wd_clk_i)
        if (wd_rst_i) begin
            wd_load_r <= 1'b0;
        end else begin
            wd_load_r <= wd_load_next_w;
        end

    always @(posedge wd_clk_i)
        begin
            wd_data_r <= wd_data_next_w;
        end

    assign wd_new_data_w  = wd_valid_i && wd_ready_w;

    assign wd_load_next_w = (wd_new_data_w) ? ~wd_load_r : wd_load_r;
    assign wd_data_next_w = (wd_new_data_w) ?  wd_data_i : wd_data_r;


    /* Transfer the request across the clock boundary
     * and capture the data in the read domain. */
    always @(posedge rd_clk_i)
        if (rd_rst_i) begin
            rd_load_r  <= 3'b000;
            rd_valid_r <= 1'b0;
        end else begin
            rd_load_r  <= rd_load_next_w;
            rd_valid_r <= rd_valid_next_r;
        end

    always @(posedge rd_clk_i)
        begin
            rd_data_r  <= rd_data_next_w;
        end

    assign rd_load_next_w  = {rd_load_r[1:0], wd_load_r};

    assign rd_load_pulse_w = rd_load_r[2] ^ rd_load_r[1];

    assign rd_data_next_w  = (rd_load_pulse_w) ? wd_data_r : rd_data_r;

    always @(*)
        if      (rd_load_pulse_w) rd_valid_next_r = 1'b1;
        else if (rd_ready_i     ) rd_valid_next_r = 1'b0;
        else                      rd_valid_next_r = rd_valid_r;


    // Acknowledge receipt in the read domain
    generate

        if (USE_ACKNOWLEDGEMENT == "TRUE") begin: use_ack

            reg        wd_ready_r;
            reg        wd_ready_next_r;
            wire       wd_ack_pulse_w;
            (* ASYNC_REG = "TRUE" *)
            reg  [2:0] wd_ack_r;
            wire [2:0] wd_ack_next_w;

            wire       rd_new_data_w;
            (* DONT_TOUCH = "TRUE" *)
            reg        rd_ack_r;
            wire       rd_ack_next_w;


            always @(posedge wd_clk_i)
                if (wd_rst_i) begin
                    wd_ready_r <= 1'b1;
                    wd_ack_r   <= 3'b000;
                end else begin
                    wd_ready_r <= wd_ready_next_r;
                    wd_ack_r   <= wd_ack_next_w;
                end

            assign wd_ack_next_w  = {wd_ack_r[1:0], rd_ack_r};

            assign wd_ack_pulse_w = wd_ack_r[2] ^ wd_ack_r[1];

            wire [1:0] wd_ready_next_case_r = {wd_new_data_w, wd_ack_pulse_w};
            always @(*)
                case (wd_ready_next_case_r) // one hot
                    2'b10:   wd_ready_next_r = 1'b0;
                    2'b01:   wd_ready_next_r = 1'b1;
                    default: wd_ready_next_r = wd_ready_r;
                endcase

            always @(posedge rd_clk_i)
                if   (rd_rst_i) rd_ack_r <= 1'b0;
                else            rd_ack_r <= rd_ack_next_w;

            assign rd_new_data_w = rd_ready_i && rd_valid_r;

            assign rd_ack_next_w = (rd_new_data_w) ? ~rd_ack_r : rd_ack_r;

            assign wd_ready_w = wd_ready_r;

        end else begin: dont_use_ack

            assign wd_ready_w = 1'b1;

        end

    endgenerate


    // Outputs
    assign wd_ready_o = wd_ready_w;

    assign rd_valid_o = rd_valid_r;
    assign rd_data_o  = rd_data_r;


endmodule
