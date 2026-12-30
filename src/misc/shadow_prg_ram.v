// MIT License. See LICENSE for details.
// One 12 KiB snapshot, in mapper-translated PRG RAM address order.
// The SD port writes only during boot while the runtime port is idle.
// Finish resynchronizing before taking the next snapshot.
module shadow_prg_ram (
    input  wire        stage_clk_i, stage_wr_i,
    input  wire [13:0] stage_addr_i,
    input  wire [7:0]  stage_data_i,
    input  wire        clk_i,
    input  wire        frozen_i,
    input  wire        wr_i,
    input  wire [13:0] wr_addr_i,
    input  wire [7:0]  wr_data_i,
    input  wire        rd_i,
    input  wire [13:0] rd_addr_i,
    output wire [7:0]  rd_data_o,
    output reg         rd_valid_o
);
    // A frozen snapshot is read-only. Ignore offsets outside 0x0000..0x2fff.
    wire [13:0] addr_w = frozen_i ? rd_addr_i : wr_addr_i;
    wire [2:0] bank_w = addr_w[13:11];
    wire valid_w = bank_w < 3'd6;
    wire read_w = frozen_i && rd_i && valid_w;
    wire write_w = !frozen_i && wr_i && valid_w;

    // Delay the bank select to match the synchronous BRAM output.
    reg [2:0] bank_r;
    wire [7:0] data_w [0:5];
    always @(posedge clk_i) begin
        rd_valid_o <= read_w;
        if (read_w)
            bank_r <= bank_w;
    end

    genvar i;
    generate
        for (i = 0; i < 6; i = i + 1) begin : banks
            (* ram_style = "block" *) reg [7:0] mem [0:2047];
            reg [7:0] dout_r;
            // Independent write-only BRAM port. No clock multiplexing.
            always @(posedge stage_clk_i) begin
                if (stage_wr_i && stage_addr_i[13:11] == i)
                    mem[stage_addr_i[10:0]] <= stage_data_i;
            end
            always @(posedge clk_i) begin
                if (bank_w == i) begin
                    if (write_w)
                        mem[addr_w[10:0]] <= wr_data_i;
                    else if (read_w)
                        dout_r <= mem[addr_w[10:0]];
                end
            end
            assign data_w[i] = dout_r;
        end
    endgenerate

    assign rd_data_o = data_w[bank_r];
endmodule
