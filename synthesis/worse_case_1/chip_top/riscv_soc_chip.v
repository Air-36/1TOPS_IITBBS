// =============================================================================
// Module: riscv_soc_chip
// Purpose: Chip-top I/O pad-ring wrapper around riscv_soc_asic using TSMC 28nm
//          1.8V programmable I/O pads (tphn28hpcpgv18: PDDW08DGZ_H_G / PDUW08DGZ_H_G).
//          Merges split GPIO and FT1248 signals into physical inout chip pins and
//          provides pad cells on JTAG TAP ports for Genus boundary-scan insertion.
// =============================================================================

module riscv_soc_chip #(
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
    input                  clk,
    input                  reset,

    // External Hardware Interrupt
    input                  MExtInt,

    // 32 Bidirectional GPIO Pins
    inout  [31:0]          GPIO,

    // UART
    input                  UARTSin,
    output                 UARTSout,

    // SPI Master
    input                  SPIIn,
    output                 SPIOut,
    output [ 3:0]          SPICS,
    output                 SPICLK,

    // Dual-Protocol Debugger Hardware Pins
    input                  dbg_sel,
    input                  uart_rx,
    output                 uart_tx,
    output                 ft1248_clk,
    output                 ft1248_ss_n,
    input                  ft1248_miso,
    inout  [FT_WIDTH-1:0]  ft1248_miosio,

    // DFT Controls
    input                  test_mode,
    input                  scan_enable,

    // IEEE 1149.1 JTAG Boundary-Scan TAP Ports
    input                  tck,
    input                  tms,
    input                  tdi,
    input                  trst_n,
    output                 tdo
);

    // Core-side wires
    wire                 core_clk;
    wire                 core_reset;
    wire                 core_MExtInt;
    wire [31:0]          core_GPIOIN;
    wire [31:0]          core_GPIOOUT;
    wire [31:0]          core_GPIOEN;
    wire                 core_UARTSin;
    wire                 core_UARTSout;
    wire                 core_SPIIn;
    wire                 core_SPIOut;
    wire [ 3:0]          core_SPICS;
    wire                 core_SPICLK;
    wire                 core_dbg_sel;
    wire                 core_uart_rx;
    wire                 core_uart_tx;
    wire                 core_ft1248_clk;
    wire                 core_ft1248_ss_n;
    wire                 core_ft1248_miso;
    wire [FT_WIDTH-1:0]  core_ft1248_miosio_i;
    wire [FT_WIDTH-1:0]  core_ft1248_miosio_o;
    wire [FT_WIDTH-1:0]  core_ft1248_miosio_oe;
    wire                 core_test_mode;
    wire                 core_scan_enable;
    wire                 core_tck;
    wire                 core_tms;
    wire                 core_tdi;
    wire                 core_trst_n;
    wire                 core_tdo;

    // -------------------------------------------------------------------------
    // Input Pads (OEN = 1'b1, I = 1'b0)
    // -------------------------------------------------------------------------
    PDDW08DGZ_H_G u_pad_clk         (.I(1'b0), .OEN(1'b1), .REN(1'b1), .PAD(clk),         .C(core_clk));
    PDDW08DGZ_H_G u_pad_reset       (.I(1'b0), .OEN(1'b1), .REN(1'b1), .PAD(reset),       .C(core_reset));
    PDDW08DGZ_H_G u_pad_MExtInt     (.I(1'b0), .OEN(1'b1), .REN(1'b1), .PAD(MExtInt),     .C(core_MExtInt));
    PDDW08DGZ_H_G u_pad_UARTSin     (.I(1'b0), .OEN(1'b1), .REN(1'b1), .PAD(UARTSin),     .C(core_UARTSin));
    PDDW08DGZ_H_G u_pad_SPIIn       (.I(1'b0), .OEN(1'b1), .REN(1'b1), .PAD(SPIIn),       .C(core_SPIIn));
    PDDW08DGZ_H_G u_pad_dbg_sel     (.I(1'b0), .OEN(1'b1), .REN(1'b1), .PAD(dbg_sel),     .C(core_dbg_sel));
    PDDW08DGZ_H_G u_pad_uart_rx     (.I(1'b0), .OEN(1'b1), .REN(1'b1), .PAD(uart_rx),     .C(core_uart_rx));
    PDDW08DGZ_H_G u_pad_ft1248_miso (.I(1'b0), .OEN(1'b1), .REN(1'b1), .PAD(ft1248_miso), .C(core_ft1248_miso));

    // DFT control inputs (internal pull-down enabled via REN = 1'b0)
    PDDW08DGZ_H_G u_pad_test_mode   (.I(1'b0), .OEN(1'b1), .REN(1'b0), .PAD(test_mode),   .C(core_test_mode));
    PDDW08DGZ_H_G u_pad_scan_enable (.I(1'b0), .OEN(1'b1), .REN(1'b0), .PAD(scan_enable), .C(core_scan_enable));

    // JTAG TAP input pads (pull-up on tms/tdi/trst_n per IEEE 1149.1)
    PDDW08DGZ_H_G u_pad_tck         (.I(1'b0), .OEN(1'b1), .REN(1'b1), .PAD(tck),         .C(core_tck));
    PDUW08DGZ_H_G u_pad_tms         (.I(1'b0), .OEN(1'b1), .REN(1'b0), .PAD(tms),         .C(core_tms));
    PDUW08DGZ_H_G u_pad_tdi         (.I(1'b0), .OEN(1'b1), .REN(1'b0), .PAD(tdi),         .C(core_tdi));
    PDUW08DGZ_H_G u_pad_trst_n      (.I(1'b0), .OEN(1'b1), .REN(1'b0), .PAD(trst_n),      .C(core_trst_n));

    // -------------------------------------------------------------------------
    // Output Pads (OEN = 1'b0, REN = 1'b1)
    // -------------------------------------------------------------------------
    PDDW08DGZ_H_G u_pad_UARTSout    (.I(core_UARTSout),    .OEN(1'b0), .REN(1'b1), .PAD(UARTSout),    .C());
    PDDW08DGZ_H_G u_pad_SPIOut      (.I(core_SPIOut),      .OEN(1'b0), .REN(1'b1), .PAD(SPIOut),      .C());
    PDDW08DGZ_H_G u_pad_SPICLK      (.I(core_SPICLK),      .OEN(1'b0), .REN(1'b1), .PAD(SPICLK),      .C());
    PDDW08DGZ_H_G u_pad_uart_tx     (.I(core_uart_tx),     .OEN(1'b0), .REN(1'b1), .PAD(uart_tx),     .C());
    PDDW08DGZ_H_G u_pad_ft1248_clk  (.I(core_ft1248_clk),  .OEN(1'b0), .REN(1'b1), .PAD(ft1248_clk),  .C());
    PDDW08DGZ_H_G u_pad_ft1248_ss_n (.I(core_ft1248_ss_n), .OEN(1'b0), .REN(1'b1), .PAD(ft1248_ss_n), .C());
    PDDW08DGZ_H_G u_pad_tdo         (.I(core_tdo),         .OEN(1'b0), .REN(1'b1), .PAD(tdo),         .C());

    genvar g;
    generate
        for (g = 0; g < 4; g = g + 1) begin : gen_spics_pads
            PDDW08DGZ_H_G u_pad_spics (
                .I   (core_SPICS[g]),
                .OEN (1'b0),
                .REN (1'b1),
                .PAD (SPICS[g]),
                .C   ()
            );
        end

        // ---------------------------------------------------------------------
        // Bidirectional GPIO Pads (32 pins)
        //   - GPIO[3:0] forced to input  (OEN=1) in test_mode for scan_in[3:0]
        //   - GPIO[7:4] forced to output (OEN=0) in test_mode for scan_out[3:0]
        // ---------------------------------------------------------------------
        for (g = 0; g < 32; g = g + 1) begin : gen_gpio_pads
            wire gpio_oen = (g < 4) ? (core_test_mode ? 1'b1 : ~core_GPIOEN[g]) :
                            (g < 8) ? (core_test_mode ? 1'b0 : ~core_GPIOEN[g]) :
                                      ~core_GPIOEN[g];
            PDDW08DGZ_H_G u_pad_gpio (
                .I   (core_GPIOOUT[g]),
                .OEN (gpio_oen),
                .REN (1'b1),
                .PAD (GPIO[g]),
                .C   (core_GPIOIN[g])
            );
        end

        // ---------------------------------------------------------------------
        // Bidirectional FT1248 MIOSIO Pads
        // ---------------------------------------------------------------------
        for (g = 0; g < FT_WIDTH; g = g + 1) begin : gen_miosio_pads
            PDDW08DGZ_H_G u_pad_miosio (
                .I   (core_ft1248_miosio_o[g]),
                .OEN (~core_ft1248_miosio_oe[g]),
                .REN (1'b1),
                .PAD (ft1248_miosio[g]),
                .C   (core_ft1248_miosio_i[g])
            );
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Core ASIC SoC Instance
    // -------------------------------------------------------------------------
    riscv_soc_asic #(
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
    ) u_soc_asic (
        .clk              (core_clk),
        .reset            (core_reset),
        .MExtInt          (core_MExtInt),
        .GPIOIN           (core_GPIOIN),
        .GPIOOUT          (core_GPIOOUT),
        .GPIOEN           (core_GPIOEN),
        .UARTSin          (core_UARTSin),
        .UARTSout         (core_UARTSout),
        .SPIIn            (core_SPIIn),
        .SPIOut           (core_SPIOut),
        .SPICS            (core_SPICS),
        .SPICLK           (core_SPICLK),
        .dbg_sel          (core_dbg_sel),
        .uart_rx          (core_uart_rx),
        .uart_tx          (core_uart_tx),
        .ft1248_clk       (core_ft1248_clk),
        .ft1248_ss_n      (core_ft1248_ss_n),
        .ft1248_miso      (core_ft1248_miso),
        .ft1248_miosio_i  (core_ft1248_miosio_i),
        .ft1248_miosio_o  (core_ft1248_miosio_o),
        .ft1248_miosio_oe (core_ft1248_miosio_oe),
        .test_mode        (core_test_mode),
        .scan_enable      (core_scan_enable),
        .tck              (core_tck),
        .tms              (core_tms),
        .tdi              (core_tdi),
        .trst_n           (core_trst_n),
        .tdo              (core_tdo)
    );

endmodule

