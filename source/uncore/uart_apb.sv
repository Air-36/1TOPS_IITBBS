// uart_apb.sv
// Purpose: APB interface to the UART (uartPC16550D). R17 (2026-12-14): the UART is a basic
//          8N1 TX / RX UART with the 16550 register layout (no FIFOs, no modem / DMA pins);
//          its only pins are SIN, SOUT and the interrupt. Simulation console output comes
//          from uartPC16550D's guarded $write on THR.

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
    output logic              INTR
);

    logic [2:0] entry;
    logic       MEMRb, MEMWb, memread, memwrite;
    logic [7:0] Din, Dout;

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
        .SIN(SIN),
        .SOUT(SOUT)
    );

endmodule
