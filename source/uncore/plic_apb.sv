// plic_apb.sv
// Purpose: Platform-Level Interrupt Controller (PLIC) on APB Bus

module plic_apb #(
    parameter XLEN = 32
)(
    input  logic              PCLK,
    input  logic              PRESETn,
    input  logic              PSEL,
    input  logic [27:0]       PADDR,
    input  logic [31:0]       PWDATA,
    input  logic              PWRITE,
    input  logic              PENABLE,
    output logic [31:0]       PRDATA,
    output logic              PREADY,
    input  logic              UARTIntr,
    input  logic              GPIOIntr,
    input  logic              SPIIntr,
    input  logic              SDCIntr,
    output logic              MExtInt
);

    // spyglass disable_block W528
    // SMD: Variable set but not read
    // SJ: Reads, on purpose, input bits this module does not need, so they are not reported
    //     as unused (W240); this wire itself is never read (W528, waived here). Unused bits:
    //     PADDR[27:24] and PWDATA[31:5]. Not decoding PADDR[27:24] makes the 64 MB PLIC window repeat every 16 MB (harmless: nothing else is mapped there, documented); the 5 interrupt sources need only PWDATA[4:0].
    wire unused_ok = &{1'b0, PADDR[27:24], PWDATA[31:5], 1'b0};
    // spyglass enable_block W528

    // Register Offsets
    localparam PLIC_PRIORITY_SRC1 = 24'h000004; // Priority for Source 1 (UART)
    localparam PLIC_PRIORITY_SRC2 = 24'h000008; // Priority for Source 2 (GPIO)
    localparam PLIC_PRIORITY_SRC3 = 24'h00000C; // Priority for Source 3 (SPI)
    localparam PLIC_PRIORITY_SRC4 = 24'h000010; // Priority for Source 4 (SDC)
    localparam PLIC_PENDING       = 24'h001000;
    localparam PLIC_ENABLE        = 24'h002000;
    localparam PLIC_THRESHOLD     = 24'h200000;
    localparam PLIC_CLAIM         = 24'h200004;

    logic [2:0] priority_src1;
    logic [2:0] priority_src2;
    logic [2:0] priority_src3;
    logic [2:0] priority_src4;
    logic [2:0] threshold;
    logic [4:0] enables; // bit 1: UART, bit 2: GPIO, bit 3: SPI, bit 4: SDC

    wire memwrite = PWRITE & PENABLE & PSEL;
    assign PREADY  = 1'b1;
    // R12: no SExtInt output (machine mode only, no supervisor context)

    wire [4:0] pending = {SDCIntr, SPIIntr, GPIOIntr, UARTIntr, 1'b0};

    // Calculate active interrupts above threshold
    wire src1_active = pending[1] & enables[1] & (priority_src1 > threshold);
    wire src2_active = pending[2] & enables[2] & (priority_src2 > threshold);
    wire src3_active = pending[3] & enables[3] & (priority_src3 > threshold);
    wire src4_active = pending[4] & enables[4] & (priority_src4 > threshold);

    // Determine highest priority active interrupt
    wire       win1  = src1_active && (priority_src1 > threshold);
    wire [2:0] prio1 = win1 ? priority_src1 : threshold;
    wire [2:0] id1   = win1 ? 3'd1 : 3'd0;

    wire       win2  = src2_active && (priority_src2 > prio1);
    wire [2:0] prio2 = win2 ? priority_src2 : prio1;
    wire [2:0] id2   = win2 ? 3'd2 : id1;

    wire       win3  = src3_active && (priority_src3 > prio2);
    wire [2:0] prio3 = win3 ? priority_src3 : prio2;
    wire [2:0] id3   = win3 ? 3'd3 : id2;

    wire       win4  = src4_active && (priority_src4 > prio3);
    wire [2:0] id4   = win4 ? 3'd4 : id3;

    wire [2:0] claim_id = id4;

    // Interrupt output to CPU
    always_ff @(posedge PCLK or negedge PRESETn) begin
        if (!PRESETn) begin
            MExtInt <= 1'b0;
        end else begin
            MExtInt <= (claim_id != 3'd0);
        end
    end

    // APB Read
    always_ff @(posedge PCLK or negedge PRESETn) begin
        if (!PRESETn) begin
            PRDATA <= 32'd0;
        end else begin
            case (PADDR[23:0])
                PLIC_PRIORITY_SRC1: PRDATA <= {29'b0, priority_src1};
                PLIC_PRIORITY_SRC2: PRDATA <= {29'b0, priority_src2};
                PLIC_PRIORITY_SRC3: PRDATA <= {29'b0, priority_src3};
                PLIC_PRIORITY_SRC4: PRDATA <= {29'b0, priority_src4};
                PLIC_PENDING:       PRDATA <= {27'b0, pending};
                PLIC_ENABLE:        PRDATA <= {27'b0, enables};
                PLIC_THRESHOLD:     PRDATA <= {29'b0, threshold};
                PLIC_CLAIM:         PRDATA <= {29'b0, claim_id};
                default:            PRDATA <= 32'd0;
            endcase
        end
    end

    // APB Write
    always_ff @(posedge PCLK or negedge PRESETn) begin
        if (!PRESETn) begin
            priority_src1 <= 3'd1;
            priority_src2 <= 3'd1;
            priority_src3 <= 3'd1;
            priority_src4 <= 3'd1;
            threshold     <= 3'd0;
            enables       <= 5'd0;
        end else if (memwrite) begin
            case (PADDR[23:0])
                PLIC_PRIORITY_SRC1: priority_src1 <= PWDATA[2:0];
                PLIC_PRIORITY_SRC2: priority_src2 <= PWDATA[2:0];
                PLIC_PRIORITY_SRC3: priority_src3 <= PWDATA[2:0];
                PLIC_PRIORITY_SRC4: priority_src4 <= PWDATA[2:0];
                PLIC_ENABLE:        enables       <= PWDATA[4:0];
                PLIC_THRESHOLD:     threshold     <= PWDATA[2:0];
                default: begin end
            endcase
        end
    end

endmodule
