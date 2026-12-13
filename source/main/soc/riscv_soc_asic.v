// =============================================================================
// Module: riscv_soc_asic
// Purpose: ASIC synthesis top-level wrapper over riscv_soc_ahb.
//          Exposes physical chip I/O pins, DFT scan/macro-bypass hooks (`test_mode`,
//          `scan_enable`), and IEEE 1149.1 JTAG TAP boundary-scan ports (`tck`, `tms`,
//          `tdi`, `trst_n`, `tdo`) for synthesis tool insertion (DC BSD / Genus DFT).
//          Trims sim-only trace ports and board LED (`TrapM`, `mretM`, `PCW`,
//          `ResultW`, `core_halted_led`).
//
// Synthesis DFT / Boundary Scan Mapping Notes:
//   - JTAG TAP (`tck`, `tms`, `tdi`, `trst_n`, `tdo`): pre-declared at ASIC boundary;
//     `tdo` is tied low in RTL as a pre-DFT placeholder until `insert_dft` builds the
//     TAP controller & Boundary Scan Register (BSR) and connects the real `TDO` driver.
//   - Compliance pins: constrain `test_mode = 0` and `scan_enable = 0` for normal
//     JTAG EXTEST / SAMPLE / PRELOAD; `test_mode = 1` enables scan reset bypass and
//     hard RAM/ROM macro bypass.
//   - Bidir IO pads: `GPIOIN`/`GPIOOUT`/`GPIOEN` and `ft1248_miosio_i`/`_o`/`_oe`
//     are kept split for foundry IO pad + BSR cell insertion at chip-top wrap.
// =============================================================================

module riscv_soc_asic #(
    parameter RESET_PC        = 32'h0000_1000,
    parameter MEM_SIZE_BYTES  = 65536,
    parameter IRAM_BASE       = 32'h8000_0000,
    parameter DBG_RESET_PC    = IRAM_BASE,
    parameter IRAM_SIZE_BYTES = 32768,
    parameter DRAM_BASE       = 32'h8001_0000,
    parameter DRAM_SIZE_BYTES = 32768,
    parameter CLK_FREQ        = 100_000_000,
    parameter BAUD_RATE       = 115200,
    parameter PROMPT_CHAR     = "]",
    parameter FT_WIDTH        = 1,
    parameter FT_CLKDIV       = 8'd4
)(
    // Clock & Pad Reset
    input             clk,
    input             reset,

    // External Hardware Interrupt
    input             MExtInt,

    // GPIO
    input      [31:0] GPIOIN,
    output     [31:0] GPIOOUT,
    output     [31:0] GPIOEN,

    // 16550 UART (Serial + Modem Control/Status)
    input             UARTSin,
    output            UARTSout,
    input             UARTCTSb,
    input             UARTDSRb,
    input             UARTDCDb,
    input             UARTRIb,
    output            UARTRTSb,
    output            UARTDTRb,
    output            UARTOUT1b,
    output            UARTOUT2b,

    // SPI Master
    input             SPIIn,
    output            SPIOut,
    output     [ 3:0] SPICS,
    output            SPICLK,

    // Dual-Protocol Debugger Hardware Pins
    input             dbg_sel,
    input             uart_rx,
    output            uart_tx,
    output            ft1248_clk,
    output            ft1248_ss_n,
    input             ft1248_miso,
    input  [FT_WIDTH-1:0] ft1248_miosio_i,
    output [FT_WIDTH-1:0] ft1248_miosio_o,
    output [FT_WIDTH-1:0] ft1248_miosio_oe,

    // DFT Controls (Scan Chains / Macro Bypass)
    input             test_mode,
    input             scan_enable,

    // IEEE 1149.1 JTAG Boundary-Scan TAP Ports (connected by synthesis insert_dft)
    // spyglass disable_block W240
    // SMD: Input declared but not read
    // SJ: Pre-declared JTAG TAP pins wired by synthesis DFT/BSD insertion after compile
    input             tck,
    input             tms,
    input             tdi,
    input             trst_n,
    // spyglass enable_block W240
    output            tdo
);

    // Pre-DFT placeholder driver for TDO; synthesis BSD/insert_dft replaces this with TAP TDO
    assign tdo = 1'b0;

    // Gate scan_enable with test_mode so functional/EXTEST modes cannot accidentally inhibit RAM writes
    wire dft_scan_en_gated = test_mode & scan_enable;

    riscv_soc_ahb #(
        .RESET_PC        (RESET_PC),
        .MEM_SIZE_BYTES  (MEM_SIZE_BYTES),
        .IRAM_BASE       (IRAM_BASE),
        .DBG_RESET_PC    (DBG_RESET_PC),
        .IRAM_SIZE_BYTES (IRAM_SIZE_BYTES),
        .DRAM_BASE       (DRAM_BASE),
        .DRAM_SIZE_BYTES (DRAM_SIZE_BYTES),
        .CLK_FREQ        (CLK_FREQ),
        .BAUD_RATE       (BAUD_RATE),
        .PROMPT_CHAR     (PROMPT_CHAR),
        .FT_WIDTH        (FT_WIDTH),
        .FT_CLKDIV       (FT_CLKDIV)
    ) u_soc (
        .clk             (clk),
        .reset           (reset),
        .MExtInt         (MExtInt),

        // spyglass disable_block W287b
        // SMD: Instance output port is not connected
        // SJ: Verification/trace hooks and board-only LED omitted at ASIC chip boundary
        .TrapM           (),
        .mretM           (),
        .PCW             (),
        .ResultW         (),
        .core_halted_led (),
        // spyglass enable_block W287b

        .GPIOIN          (GPIOIN),
        .GPIOOUT         (GPIOOUT),
        .GPIOEN          (GPIOEN),

        .UARTSin         (UARTSin),
        .UARTSout        (UARTSout),
        .UARTCTSb        (UARTCTSb),
        .UARTDSRb        (UARTDSRb),
        .UARTDCDb        (UARTDCDb),
        .UARTRIb         (UARTRIb),
        .UARTRTSb        (UARTRTSb),
        .UARTDTRb        (UARTDTRb),
        .UARTOUT1b       (UARTOUT1b),
        .UARTOUT2b       (UARTOUT2b),

        .SPIIn           (SPIIn),
        .SPIOut          (SPIOut),
        .SPICS           (SPICS),
        .SPICLK          (SPICLK),

        .dbg_sel         (dbg_sel),
        .uart_rx         (uart_rx),
        .uart_tx         (uart_tx),
        .ft1248_clk      (ft1248_clk),
        .ft1248_ss_n     (ft1248_ss_n),
        .ft1248_miso     (ft1248_miso),
        .ft1248_miosio_i (ft1248_miosio_i),
        .ft1248_miosio_o (ft1248_miosio_o),
        .ft1248_miosio_oe(ft1248_miosio_oe),

        .dft_test_mode   (test_mode),
        .dft_scan_en     (dft_scan_en_gated)
    );

endmodule

