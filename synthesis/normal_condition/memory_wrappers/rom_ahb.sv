module rom_ahb #(
    parameter XLEN       = 32,
    parameter PA_BITS    = 32,
    parameter ADDR_RANGE = 4095,
    parameter PRELOAD    = 0,
    parameter MEMFILE    = ""
)(
    input  logic                HCLK,
    input  logic                HRESETn,
    input  logic                HSELRom,
    input  logic [PA_BITS-1:0]  HADDR,
    input  logic                HREADY,
    input  logic [1:0]          HTRANS,
    input  logic                test_mode_i,
    output logic [XLEN-1:0]     HREADRom,
    output logic                HRESPRom,
    output logic                HREADYRom
);

    // Preserve original AHB response
    assign HREADYRom = 1'b1;
    assign HRESPRom  = 1'b0;

    // ROM word address: 1024 x 32 bits
    wire [9:0] word_addr = HADDR[11:2];

    // Valid AHB ROM transaction (disabled during ATPG macro-bypass mode)
    wire rom_read_en =
        HRESETn & HSELRom & HREADY & HTRANS[1] & ~test_mode_i;

    wire [31:0] rom_q;

    // Preserve original reset behavior
    logic rom_valid;

    always_ff @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn)
            rom_valid <= 1'b0;
        else if (rom_read_en)
            rom_valid <= 1'b1;
    end

    // ATPG / Scan bypass & observability shadow register for hard ASIC ROM macro
    logic [XLEN-1:0] dft_bypass_q;
    wire  [XLEN-1:0] dft_obs_word = {{(XLEN - 13){1'b0}}, HSELRom, HREADY, HTRANS[1], word_addr};

    always_ff @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn)
            dft_bypass_q <= '0;
        else if (test_mode_i)
            dft_bypass_q <= dft_obs_word;
    end

    assign HREADRom = test_mode_i ? dft_bypass_q : (rom_valid ? rom_q : 32'b0);

    // TSMC 4 KB programmed boot ROM
    TS3N28HPCPA1024X32M16FBS u_rom (
        .CLK   (HCLK),
        .CEB   (~rom_read_en),
        .A     (word_addr),
        .Q     (rom_q),

        .SLP   (1'b0),
        .BIST  (1'b0),
        .AM    (10'b0),
        .CEBM  (1'b1),

        .RTSEL (2'b00),
        .PTSEL (2'b01),
        .TRB   (2'b01)
    );

endmodule
