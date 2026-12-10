// uart_apb.sv
// Purpose: APB interface to the PC16550D-compatible UART (uartPC16550D: baud generator,
//          16-byte TX/RX FIFOs, line status, interrupts). R12: the simulation model
//          (gen_fast_model, USE_REAL_UART = 0) is removed; the real UART is the only one.
//          Simulation console output comes from uartPC16550D's guarded $write on THR.

module uart_apb #(
    parameter XLEN          = 32,
    parameter UART_PRESCALE = 0
)(
    input  logic              PCLK,
    input  logic              PRESETn,
    input  logic              PSEL,
    input  logic [ 2:0]       PADDR,
    input  logic [XLEN-1:0]   PWDATA,
    input  logic              PWRITE,
    input  logic              PENABLE,
    output logic [XLEN-1:0]   PRDATA,
    output logic              PREADY,
    input  logic              SIN,
    output logic              SOUT,
    output logic              INTR,

    // Optional Modem & Flow Control Pins (1TOPS SoC UART RS232 driver)
    input  logic              DSRb,
    input  logic              DCDb,
    input  logic              CTSb,
    input  logic              RIb,
    output logic              RTSb,
    output logic              DTRb,
    output logic              OUT1b,
    output logic              OUT2b,
    output logic              TXRDYb,
    output logic              RXRDYb
);

    // spyglass disable_block W528
    // SMD: Variable set but not read
    // SJ: Reads, on purpose, input bits this module does not need, so they are not reported
    //     as unused (W240); this wire itself is never read (W528, waived here). Unused bits:
    //     PWDATA[31:8]: the 16550 registers are 8 bits wide.
    wire unused_ok = &{1'b0, PWDATA[31:8], 1'b0};
    // spyglass enable_block W528

    // Full bit-by-bit TI PC16550D hardware UART with baud generator & FIFOs
    logic [2:0] entry;
    logic       MEMRb, MEMWb, memread, memwrite;
    logic [7:0] Din, Dout;
    logic       BAUDOUTb;

    assign memwrite = PWRITE & PENABLE & PSEL;
    assign memread  = ~PWRITE & PENABLE & PSEL;
    assign PREADY   = 1'b1;
    assign entry    = PADDR[2:0];
    assign MEMRb    = ~memread;
    assign MEMWb    = ~memwrite;
    assign Din      = PWDATA[7:0];

    if (XLEN == 64) assign PRDATA = {8{Dout}};
    else            assign PRDATA = {4{Dout}};

    uartPC16550D #(UART_PRESCALE) uartPC (
        .PCLK(PCLK),
        .PRESETn(PRESETn),
        .A(entry),
        .Din(Din),
        .Dout(Dout),
        .MEMRb(MEMRb),
        .MEMWb(MEMWb),
        .INTR(INTR),
        .TXRDYb(TXRDYb),
        .RXRDYb(RXRDYb),
        .BAUDOUTb(BAUDOUTb),
        .RCLK(BAUDOUTb),
        .SIN(SIN),
        .DSRb(DSRb),
        .DCDb(DCDb),
        .CTSb(CTSb),
        .RIb(RIb),
        .SOUT(SOUT),
        .RTSb(RTSb),
        .DTRb(DTRb),
        .OUT1b(OUT1b),
        .OUT2b(OUT2b)
    );



endmodule
