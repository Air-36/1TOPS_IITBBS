////////////////////////////////////////////////////////////////////////////////
// tops_soc_zcu102_top.sv
//
// Top-level FPGA wrapper for the 1TOPS SoC on the AMD ZCU102 (xczu9eg-ffvb1156-2-e).
// Port of the Basys 3 top (fpga/top/tops_soc_fpga_top.sv): same SoC, same 100 MHz clock,
// same debugger and SPI boot. Only the board resources change. The board is local
// (buttons, switches, LEDs, USB-UART used directly); Vivado runs on a remote server and
// programs it through hw_server (see ../Makefile, ../README.md).
//
// Port names are the UG1182 schematic net names, so constrs/zcu102_pinmap.xdc is the
// UG1182 master XDC lines unchanged.
//
//   Basys 3                                ZCU102
//   -------------------------------------  ---------------------------------------------
//   clk 100 MHz (W5) -> MMCM -> 100 MHz     CLK_125 (G21/F21) -> MMCM -> 100 MHz
//                                           (or USER_SI570 300 MHz: define ZCU102_CLK_SI570,
//                                            CLK_SRC=SI570 in the Makefile)
//   reset_btn  btnC (U18)                   CPU_RESET  SW20 (AM13)
//   dbg_sel    SW0  (V17)                   GPIO_DIP_SW0  SW13.1 (AN14)
//   (boot_mode removed 2026-12-10, R12: no boot pins; SW13.2 / AP14 unused)
//   uart_rx/tx USB-UART (B18/A18)           CP2108 ch.2 on micro-USB J83 (E13 rx / F13 tx)
//   UARTSin/out PMOD JA 1/2                 PMOD1_0 / PMOD1_1  (J87.1 / J87.3)
//   UART RTS#/CTS# JA 3/4                   PMOD1_2 / PMOD1_3  (J87.5 / J87.7)   (R13)
//   UART DTR#/DSR# JA 7/8                   PMOD1_4 / PMOD1_5  (J87.2 / J87.4)   (R13)
//   UART DCD#/RI#  JA 9/10                  PMOD1_6 / PMOD1_7  (J87.6 / J87.8)   (R13)
//   UART OUT1#/OUT2# LED2/LED3              GPIO_LED_3 / ILA probe2 bit 5        (R13)
//   SPI         PMOD JC 1-4                 PMOD0_0..3         (J55.1/.3/.5/.7)
//   FT1248      PMOD JB 1-4                 PMOD0_4..7         (J55.2/.4/.6/.8)
//   LED0/1/15                               GPIO_LED_0..7 (DS37..DS44), see below
////////////////////////////////////////////////////////////////////////////////

module tops_soc_zcu102_top #(
  parameter CLK_FREQ    = 100_000_000,  // 100 MHz SoC clock from the MMCM
  parameter BAUD_RATE   = 115200,       // Debugger UART baud rate
  parameter PROMPT_CHAR = "]",          // ADP CLI prompt
  parameter FT_WIDTH    = 1,            // FT1248 bus width (1-bit on PMOD0)
  parameter FT_CLKDIV   = 8'd1,         // FT1248 SCLK = 100 MHz / (2 * (1 + 1)) = 25.0 MHz
  parameter ACCEL_MAX_CLAUSEN = 140     // rconvcotm clause columns; build_zcu102.tcl sets it (ACCEL_CLAUSEN)
) (
  // 1. Clock: one board oscillator, selected at build time (only that pair exists as ports,
  //    so only its constraints/IOSTANDARD are applied: constrs/zcu102_clk125.xdc or _si570.xdc)
`ifdef ZCU102_CLK_SI570
  input  logic        USER_SI570_P,     // AL8  300 MHz default (U42), DIFF_SSTL12, bank 64
  input  logic        USER_SI570_N,     // AL7
`else
  input  logic        CLK_125_P,        // G21  125 MHz (U69 SI5341B), LVDS_25, bank 47
  input  logic        CLK_125_N,        // F21
`endif

  // 2. Reset and configuration switches (all active high)
  input  logic        CPU_RESET,        // SW20 pushbutton (btnC equivalent)
  input  logic        GPIO_DIP_SW0,     // SW13 position 1: dbg_sel (0 = UART, 1 = FT1248)

  // 3. Debugger UART: CP2108 channel 2 (PL-side), micro-USB J83 -> HTerm on the PC
  input  logic        UART2_TXD_O_FPGA_RXD, // E13: CP2108 TX -> FPGA RX (uart_rx)
  output logic        UART2_RXD_I_FPGA_TXD, // F13: FPGA TX -> CP2108 RX (uart_tx)

  // 4. SPI boot interface on PMOD0 top row (J55.1/.3/.5/.7) -> SPI boot partner (Pi 4 / Pico)
  output logic        PMOD0_0,          // spi_cs_n (registered)   -> Pi 4 GPIO24 (pin 18) / Pico GP17 CSn
  output logic        PMOD0_1,          // spi_mosi                -> Pi 4 GPIO22 (pin 15) / Pico GP16 RX
  input  logic        PMOD0_2,          // spi_miso (pull-up)      <- Pi 4 GPIO23 (pin 16) / Pico GP19 TX
  output logic        PMOD0_3,          // spi_sclk (mode 3)       -> Pi 4 GPIO25 (pin 22) / Pico GP18 SCK

  // 5. FT1248 debugger interface on PMOD0 bottom row (J55.2/.4/.6/.8)
  output logic        PMOD0_4,          // ft1248_clk
  output logic        PMOD0_5,          // ft1248_ss_n
  input  logic        PMOD0_6,          // ft1248_miso (pull-up)
  inout  wire         PMOD0_7,          // ft1248_miosio (pull-up)

  // 6. Application 16550 UART on PMOD1 (J87.1 / J87.3) -> external USB-UART dongle
  input  logic        PMOD1_0,          // UARTSin  (from dongle TXD)
  output logic        PMOD1_1,          // UARTSout (to dongle RXD)
  // 6.1 16550 modem pins on the rest of PMOD1 (R13), active low   (Basys: PMOD JA 3/4/7/8/9/10)
  output logic        PMOD1_2,          // J87.5: RTS#  (MCR[1])
  input  logic        PMOD1_3,          // J87.7: CTS#  (pull-down: asserted when open)
  output logic        PMOD1_4,          // J87.2: DTR#  (MCR[0])
  input  logic        PMOD1_5,          // J87.4: DSR#  (pull-up)
  input  logic        PMOD1_6,          // J87.6: DCD#  (pull-up)
  input  logic        PMOD1_7,          // J87.8: RI#   (pull-up)

  // 7. Status LEDs (DS37..DS44)
  output logic        GPIO_LED_0,       // core halted            (Basys LED0)
  output logic        GPIO_LED_1,       // dbg_sel = SW13.1       (Basys LED1)
  output logic        GPIO_LED_2,       // UART RX activity / ']' (Basys LED15)
  output logic        GPIO_LED_3,       // 16550 OUT1# asserted (MCR[2], R13; Basys LED2). OUT2# is on the ILA only
  output logic        GPIO_LED_4,       // MMCM locked (clock OK)
  output logic        GPIO_LED_5,       // trap seen since the last reset
  output logic        GPIO_LED_6,       // SPI activity (CS asserted, ~200 ms blink)
  output logic        GPIO_LED_7        // heartbeat (~1.5 Hz while the 100 MHz clock runs)
);

  // Basys 3 signal names used by the shared logic below
  wire reset_btn = CPU_RESET;
  wire dbg_sel   = GPIO_DIP_SW0;
  wire uart_rx   = UART2_TXD_O_FPGA_RXD;
  wire uart_tx;
  assign UART2_RXD_I_FPGA_TXD = uart_tx;

  // -------------------------------------------------------------------------
  // On-chip clock generation: board oscillator -> MMCME4 -> 100 MHz SoC clock
  //   CLK125: 125 MHz x 8 = 1000 MHz VCO / 10 = 100 MHz
  //   SI570 : 300 MHz x 4 = 1200 MHz VCO / 12 = 100 MHz
  // -------------------------------------------------------------------------
  wire clk_soc;
  wire mmcm_locked;

`ifdef SYNTHESIS
`ifdef ZCU102_CLK_SI570
  localparam real  IN_PERIOD = 3.333;   // 300 MHz
  localparam real  MULT      = 4.0;     // VCO 1200 MHz
  localparam real  DIV0      = 12.0;    // 100 MHz
`else
  localparam real  IN_PERIOD = 8.000;   // 125 MHz
  localparam real  MULT      = 8.0;     // VCO 1000 MHz
  localparam real  DIV0      = 10.0;    // 100 MHz
`endif

  wire clk_ibuf;                        // after the differential input buffer
  wire clk_in;                          // after the BUFG, into the MMCM
  wire clk_soc_unbuf;
  wire clk_fb;

`ifdef ZCU102_CLK_SI570
  IBUFDS u_ibufds (.I(USER_SI570_P), .IB(USER_SI570_N), .O(clk_ibuf));
`else
  IBUFDS u_ibufds (.I(CLK_125_P), .IB(CLK_125_N), .O(clk_ibuf));
`endif
  // CLK_125 (bank 47) is an HD bank: no dedicated clock route to an MMCM, so the placer rejects
  // a direct IBUFDS -> MMCM connection (Place 30-681). A BUFG in between is the documented
  // workaround; harmless for the SI570 input as well.
  BUFG u_bufg_in (.I(clk_ibuf), .O(clk_in));

  MMCME4_BASE #(
    .BANDWIDTH          ("OPTIMIZED"),
    .CLKFBOUT_MULT_F    (MULT),
    .CLKFBOUT_PHASE     (0.0),
    .CLKIN1_PERIOD      (IN_PERIOD),
    .CLKOUT0_DIVIDE_F   (DIV0),
    .CLKOUT0_DUTY_CYCLE (0.5),
    .CLKOUT0_PHASE      (0.0),
    .DIVCLK_DIVIDE      (1),
    .REF_JITTER1        (0.010),
    .STARTUP_WAIT       ("FALSE")
  ) u_mmcm (
    .CLKOUT0   (clk_soc_unbuf), .CLKOUT0B (), .CLKOUT1 (), .CLKOUT1B (), .CLKOUT2 (), .CLKOUT2B (),
    .CLKOUT3   (), .CLKOUT3B (), .CLKOUT4 (), .CLKOUT5 (), .CLKOUT6 (),
    .CLKFBOUT  (clk_fb), .CLKFBOUTB (),
    .LOCKED    (mmcm_locked),
    .CLKIN1    (clk_in),
    .PWRDWN    (1'b0),
    .RST       (reset_btn),
    .CLKFBIN   (clk_fb)
  );

  BUFG u_bufg_soc (.I(clk_soc_unbuf), .O(clk_soc));
`else
  // Simulation: the testbench drives the 100 MHz SoC clock on CLK_125_P directly (as on Basys 3)
  assign clk_soc     = CLK_125_P;
  assign mmcm_locked = 1'b1;
`endif

  // Active-high SoC reset: CPU_RESET pressed OR MMCM not locked (same as Basys btnC)
  wire reset_ext = reset_btn | (~mmcm_locked);

  // -------------------------------------------------------------------------
  // Status LEDs carried over from the Basys 3 top
  // -------------------------------------------------------------------------
  wire led_core_halted;
  wire led_rx_detect;
  assign GPIO_LED_0 = led_core_halted;
  assign GPIO_LED_1 = dbg_sel;
  assign GPIO_LED_2 = led_rx_detect;

  // >>> Copied verbatim from fpga/top/tops_soc_fpga_top.sv (Basys 3), lines 107-238
  // -------------------------------------------------------------------------
  // Synchronous UART RX Monitor & Activity / Character ']' Detector
  // -------------------------------------------------------------------------
  // Baud timing: at 100 MHz SoC clock and 115200 baud, bit period is 868 cycles.
  localparam int UART_CLKS_PER_BIT = CLK_FREQ / BAUD_RATE; // 100_000_000 / 115200 = 868
  localparam int UART_HALF_BIT     = UART_CLKS_PER_BIT / 2; // 434
  localparam int CLK_CNT_W         = $clog2(UART_CLKS_PER_BIT + 1);
  localparam int PULSE_CYCLES      = CLK_FREQ / 5;          // ~200 ms visible blink (20,000,000 cycles)
  localparam int PULSE_CNT_W       = $clog2(PULSE_CYCLES + 1);
  localparam [7:0] TARGET_CHAR     = 8'h5D;                 // ASCII ']' (0x5D)

  // 1. Two-stage synchronizer to prevent metastability on asynchronous uart_rx input
  logic [1:0] rx_sync;
  always_ff @(posedge clk_soc) begin
    if (reset_btn) begin
      rx_sync <= 2'b11; // UART idle line state is high
    end else begin
      rx_sync <= {rx_sync[0], uart_rx};
    end
  end
  wire rx_clean = rx_sync[1];

  // 2. Dedicated UART RX Byte Deserializer
  typedef enum logic [1:0] {
    RX_IDLE  = 2'd0,
    RX_START = 2'd1,
    RX_DATA  = 2'd2,
    RX_STOP  = 2'd3
  } rx_state_t;

  rx_state_t              rx_state;
  logic [CLK_CNT_W-1:0]   rx_clk_cnt;
  logic [2:0]             rx_bit_idx;
  logic [7:0]             rx_shift_reg;
  logic [7:0]             rx_byte;
  logic                   rx_byte_valid;

  always_ff @(posedge clk_soc) begin
    if (reset_btn || !mmcm_locked) begin
      rx_state      <= RX_IDLE;
      rx_clk_cnt    <= '0;
      rx_bit_idx    <= '0;
      rx_shift_reg  <= 8'h00;
      rx_byte       <= 8'h00;
      rx_byte_valid <= 1'b0;
    end else begin
      rx_byte_valid <= 1'b0; // Default single-cycle strobe

      case (rx_state)
        RX_IDLE: begin
          rx_clk_cnt <= '0;
          rx_bit_idx <= '0;
          if (!rx_clean) begin // Falling edge indicates potential start bit
            rx_state <= RX_START;
          end
        end

        RX_START: begin
          if (rx_clk_cnt == UART_HALF_BIT) begin
            if (!rx_clean) begin // Valid start bit sampled at midpoint
              rx_clk_cnt <= '0;
              rx_state   <= RX_DATA;
            end else begin
              rx_state   <= RX_IDLE; // Glitch rejection: return to idle
            end
          end else begin
            rx_clk_cnt <= rx_clk_cnt + 1'b1;
          end
        end

        RX_DATA: begin
          if (rx_clk_cnt < UART_CLKS_PER_BIT - 1) begin
            rx_clk_cnt <= rx_clk_cnt + 1'b1;
          end else begin
            rx_clk_cnt   <= '0;
            rx_shift_reg <= {rx_clean, rx_shift_reg[7:1]}; // LSB first
            if (rx_bit_idx < 3'd7) begin
              rx_bit_idx <= rx_bit_idx + 1'b1;
            end else begin
              rx_bit_idx <= '0;
              rx_state   <= RX_STOP;
            end
          end
        end

        RX_STOP: begin
          if (rx_clk_cnt < UART_CLKS_PER_BIT - 1) begin
            rx_clk_cnt <= rx_clk_cnt + 1'b1;
          end else begin
            rx_clk_cnt <= '0;
            rx_state   <= RX_IDLE;
            if (rx_clean) begin // Valid stop bit received (High)
              rx_byte       <= rx_shift_reg;
              rx_byte_valid <= 1'b1;
            end
          end
        end

        default: rx_state <= RX_IDLE;
      endcase
    end
  end

  // 3. LED Detection Logic
  // - Glows / latches solidly ON when target character ']' (0x5D) is received
  // - Stretches a ~200ms blink whenever ANY valid UART byte is received for immediate visual feedback
  wire char_match = rx_byte_valid && (rx_byte == TARGET_CHAR);
  wire any_byte   = rx_byte_valid;

  logic [PULSE_CNT_W-1:0] pulse_timer;
  logic        sticky_match;

  always_ff @(posedge clk_soc) begin
    if (reset_btn || !mmcm_locked) begin
      pulse_timer  <= '0;
      sticky_match <= 1'b0;
    end else begin
      // Latch HIGH if target character ']' was detected (sticky until reset)
      if (char_match) begin
        sticky_match <= 1'b1;
      end

      // Pulse stretcher: keeps LED ON for ~200ms when any byte arrives
      if (any_byte) begin
        pulse_timer <= PULSE_CYCLES[PULSE_CNT_W-1:0];
      end else if (pulse_timer > 0) begin
        pulse_timer <= pulse_timer - 1'b1;
      end
    end
  end

  // Drive LED: Solid ON if ']' detected; Blinks ~200ms on any UART activity
  assign led_rx_detect = sticky_match | (pulse_timer != '0);
  // <<< end of Basys 3 block

  // -------------------------------------------------------------------------
  // Extra ZCU102 LEDs (the board has 8): clock, trap, SPI, heartbeat (LED3 unused)
  // -------------------------------------------------------------------------
  wire TrapM;
  wire uart_out1_b, uart_out2_b;              // 16550 OUT1# / OUT2# (R13)
  logic       trap_seen;
  logic [25:0] heartbeat = '0;                // free-running; FPGA registers power up at 0
  logic [PULSE_CNT_W-1:0] spi_pulse;
  always_ff @(posedge clk_soc) begin
    heartbeat <= heartbeat + 1'b1;
    if (reset_ext) begin
      trap_seen <= 1'b0;
      spi_pulse <= '0;
    end else begin
      if (TrapM) trap_seen <= 1'b1;
      if (!PMOD0_0)              spi_pulse <= PULSE_CYCLES[PULSE_CNT_W-1:0];   // CS asserted
      else if (spi_pulse != '0)  spi_pulse <= spi_pulse - 1'b1;
    end
  end
  assign GPIO_LED_3 = ~uart_out1_b;            // R13: lit while OUT1# is asserted
  assign GPIO_LED_4 = mmcm_locked;
  assign GPIO_LED_5 = trap_seen;
  assign GPIO_LED_6 = (spi_pulse != '0);
  assign GPIO_LED_7 = heartbeat[25];          // 100 MHz / 2^26 = ~1.5 Hz

  // -------------------------------------------------------------------------
  // SPI boot interface (PMOD0 top row). CS is decoded combinationally from the SPI
  // controller state inside spi_apb, so it is re-registered: a glitch on CS would reset
  // the SPI partner's bit position. (Same as Basys 3.)
  // -------------------------------------------------------------------------
  wire        SPIOut;
  wire [3:0]  SPICS;
  wire        SPICLK;
  wire [31:0] PCW;

  logic spi_cs_n_q;
  always_ff @(posedge clk_soc) begin
    if (reset_ext) spi_cs_n_q <= 1'b1;          // CS idle (high) during reset
    else           spi_cs_n_q <= SPICS[0];
  end
  assign PMOD0_0 = spi_cs_n_q;
  assign PMOD0_1 = SPIOut;
  assign PMOD0_3 = SPICLK;

  // -------------------------------------------------------------------------
  // 1TOPS SoC (source/main/soc/riscv_soc_ahb.v), same parameters as Basys 3
  // -------------------------------------------------------------------------
  // FT1248 MIOSIO pad signals (the tristate buffer is in this top, below the SoC instance)
  wire ft1248_miosio_i;
  wire ft1248_miosio_o;
  wire ft1248_miosio_oe;

  riscv_soc_ahb #(
    .CLK_FREQ    (CLK_FREQ),
    .BAUD_RATE   (BAUD_RATE),
    .PROMPT_CHAR (PROMPT_CHAR),
    .FT_WIDTH    (FT_WIDTH),
    .FT_CLKDIV   (FT_CLKDIV),
    .ACCEL_MAX_CLAUSEN (ACCEL_MAX_CLAUSEN)
  ) soc (
    .clk              (clk_soc),
    .reset            (reset_ext),
    .MExtInt          (1'b0),
    .TrapM            (TrapM),
    .mretM            (),
    .PCW              (PCW),
    .ResultW          (),
    .GPIOIN           (32'b0),
    .GPIOOUT          (),
    .GPIOEN           (),
    .UARTSin          (PMOD1_0),
    .UARTSout         (PMOD1_1),
    .UARTRTSb         (PMOD1_2),
    .UARTCTSb         (PMOD1_3),
    .UARTDTRb         (PMOD1_4),
    .UARTDSRb         (PMOD1_5),
    .UARTDCDb         (PMOD1_6),
    .UARTRIb          (PMOD1_7),
    .UARTOUT1b        (uart_out1_b),
    .UARTOUT2b        (uart_out2_b),
    .SPIIn            (PMOD0_2),
    .SPIOut           (SPIOut),
    .SPICS            (SPICS),
    .SPICLK           (SPICLK),

    // Debugger subsystem
    .dbg_sel          (dbg_sel),
    .uart_rx          (uart_rx),
    .uart_tx          (uart_tx),
    .ft1248_clk       (PMOD0_4),
    .ft1248_ss_n      (PMOD0_5),
    .ft1248_miso      (PMOD0_6),
    .ft1248_miosio_i  (ft1248_miosio_i),
    .ft1248_miosio_o  (ft1248_miosio_o),
    .ft1248_miosio_oe (ft1248_miosio_oe),
    .core_halted_led  (led_core_halted)
  );

  // Bidirectional I/O tristate mux for FT1248 MIOSIO pad (PMOD0_7); wires declared above the SoC
  assign PMOD0_7         = ft1248_miosio_oe ? ft1248_miosio_o : 1'bz;
  assign ft1248_miosio_i = PMOD0_7;

`ifdef ZCU102_ILA
  // -------------------------------------------------------------------------
  // Integrated Logic Analyzer (viewed from the remote Vivado over hw_server; probes in .ltx)
  // Defined by build_zcu102.tcl when ENABLE_ILA=1.
  // -------------------------------------------------------------------------
  ila_boot u_ila (
    .clk    (clk_soc),
    .probe0 ({PMOD0_0, PMOD0_1, PMOD0_2, PMOD0_3,          // SPI: cs_n, mosi, miso, sclk
              uart_rx, uart_tx,                            // debugger UART
              PMOD1_0, PMOD1_1}),                          // application UART
    .probe1 (PCW),                                         // write-back PC
    .probe2 ({reset_ext, mmcm_locked, uart_out2_b, dbg_sel, // bit 5: 16550 OUT2# (R13; was boot_mode)
              trap_seen, led_core_halted, TrapM, 1'b0})    // status
  );
`endif

endmodule
