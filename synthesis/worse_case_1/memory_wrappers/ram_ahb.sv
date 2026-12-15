module ram_ahb #(
    parameter XLEN        = 32,
    parameter PA_BITS     = 32,
    parameter ADDR_RANGE  = 65535,
    parameter BASE_ADDR   = 32'h8000_0000,
    parameter PRELOAD     = 0,
    parameter MEMFILE     = "test.mem",
    parameter RAM_LATENCY = 0
)(
    input  logic                HCLK,
    input  logic                HRESETn,
    input  logic                HSELRam,
    input  logic [PA_BITS-1:0]  HADDR,
    input  logic                HWRITE,
    input  logic                HREADY,
    input  logic [1:0]          HTRANS,
    input  logic [XLEN-1:0]     HWDATA,
    input  logic [XLEN/8-1:0]   HWSTRB,
    input  logic                scan_en_i,
    input  logic                test_mode_i,
    output logic [XLEN-1:0]     HREADRam,
    output logic                HRESPRam,
    output logic                HREADYRam
);

    logic [PA_BITS-1:0] HADDRD, RamAddr;
    logic initTrans;
    logic memwrite, memwriteD, memread;
    logic nextHREADYRam;
    logic DelayReady;

    // AHB transaction detection
    assign initTrans = HREADY & HSELRam & HTRANS[1];
    assign memwrite  = initTrans & HWRITE;
    assign memread   = initTrans & ~HWRITE;

    // Address and write-control pipeline
    always_ff @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            memwriteD <= 1'b0;
            HADDRD    <= '0;
        end else if (HREADY) begin
            memwriteD <= memwrite;
            HADDRD    <= HADDR;
        end
    end

    // Preserve original single-port conflict handling
    assign nextHREADYRam =
        (~(memwriteD & memread)) & ~DelayReady;

    always_ff @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn)
            HREADYRam <= 1'b1;
        else
            HREADYRam <= nextHREADYRam;
    end

    assign HRESPRam = 1'b0;

    // SRAM word-address generation
    assign RamAddr =
        (memwriteD | ~HREADY) ? HADDRD : HADDR;

    wire [PA_BITS-1:0] rel_addr = RamAddr - BASE_ADDR;
    wire [12:0] ram_word_addr = rel_addr[14:2];

    // Convert active-high byte strobes to
    // active-low SRAM bit-write enables
    wire [31:0] bit_write_mask = {
        {8{~HWSTRB[3]}},
        {8{~HWSTRB[2]}},
        {8{~HWSTRB[1]}},
        {8{~HWSTRB[0]}}
    };

    wire [XLEN-1:0] sram_q;
    wire            mem_wr_en = memwriteD & ~scan_en_i & ~test_mode_i;

    // TSMC 32 KB single-port SRAM hard macro
    TS1N28HPCPHVTB8192X32M8SWBASO u_sram (
        .CLK   (HCLK),
        .CEB   (1'b0),
        .WEB   (~mem_wr_en),
        .A     (ram_word_addr),
        .D     (HWDATA),
        .BWEB  (bit_write_mask),
        .Q     (sram_q),

        .SLP   (1'b0),
        .SD    (1'b0),
        .AWT   (1'b0),

        .BIST  (1'b0),
        .CEBM  (1'b1),
        .WEBM  (1'b1),
        .AM    (13'b0),
        .DM    (32'b0),
        .BWEBM (32'hFFFFFFFF)
    );

    // ATPG / Scan bypass & observability shadow register for hard ASIC SRAM macro
    logic [XLEN-1:0] dft_bypass_q;
    wire  [XLEN-1:0] dft_obs_word = HWDATA ^
                                    {{(XLEN - 13){1'b0}}, ram_word_addr} ^
                                    {{(XLEN - 8){1'b0}}, memread, memwriteD, HSELRam, HREADY, HWSTRB};

    always_ff @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn)
            dft_bypass_q <= '0;
        else if (test_mode_i)
            dft_bypass_q <= dft_obs_word;
    end

    assign HREADRam = test_mode_i ? dft_bypass_q : sram_q;

    // Preserve original optional latency logic
    generate
        if (RAM_LATENCY > 0) begin : gen_latency
            logic [7:0] Cycle;
            logic CntEn, CntRst;
            logic CycleFlag;

            typedef enum logic {
                READY_ST, DELAY_ST
            } statetype;

            statetype CurrState, NextState;

            always_ff @(posedge HCLK or negedge HRESETn) begin
                if (~HRESETn)
                    CurrState <= READY_ST;
                else
                    CurrState <= NextState;
            end

            always_comb begin
                case (CurrState)
                    READY_ST:
                        if (initTrans & ~CycleFlag)
                            NextState = DELAY_ST;
                        else
                            NextState = READY_ST;

                    DELAY_ST:
                        if (CycleFlag)
                            NextState = READY_ST;
                        else
                            NextState = DELAY_ST;

                    default:
                        NextState = READY_ST;
                endcase
            end

            always_ff @(posedge HCLK or negedge HRESETn) begin
                if (~HRESETn || CntRst)
                    Cycle <= 8'd0;
                else if (CntEn)
                    Cycle <= Cycle + 8'd1;
            end

            assign CycleFlag =
                (Cycle == RAM_LATENCY[7:0]);

            assign CntEn = (NextState == DELAY_ST);
            assign DelayReady = (NextState == DELAY_ST);
            assign CntRst = (NextState == READY_ST);

        end else begin : gen_no_latency
            assign DelayReady = 1'b0;
        end
    endgenerate

endmodule
