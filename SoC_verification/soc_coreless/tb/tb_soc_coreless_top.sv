// =============================================================================
// Testbench: tb_soc_coreless_top
// Purpose: Top-level Testbench for Whole Coreless SoC UVM Verification
//          Connects:
//            - AMBA 3 AHB-Lite Master VIP to SoC Master Test Port
//            - GPIO VIP to SoC GPIO pins
//            - Interrupt Observation VIP to CLINT, PLIC, and Peripheral IRQs
//            - SPI Flash Behavioral Model to SoC SPI pins
//            - SVA AHB Protocol Checker for Formal Protocol Validation
// =============================================================================

`timescale 1ns/1ps

import uvm_pkg::*;
`include "uvm_macros.svh"
import ahb_lite_pkg::*;
import apb_pkg::*;
import gpio_pkg::*;
import irq_pkg::*;
import soc_coreless_env_pkg::*;
import soc_test_pkg::*;

module tb_soc_coreless_top;

    import uvm_pkg::*;
    `include "uvm_macros.svh"
    import ahb_lite_pkg::*;
    import apb_pkg::*;
    import gpio_pkg::*;
    import irq_pkg::*;
    import soc_coreless_env_pkg::*;
    import soc_test_pkg::*;

    logic clk;
    logic rst_n;

    // 50 MHz Master Clock
    initial clk = 0;
    always #10 clk = ~clk;

    // System Reset Sequence (power-on). The VIPs see only this reset (they synchronise to it once).
    initial begin
        rst_n = 0;
        #60;
        rst_n = 1;
    end

    // Test-controlled system reset (6.14 reset-during-traffic tests): tests drive
    // rst_ctl_vif.test_reset; the pad reset is power-on OR test reset. The AHB master VIP keeps
    // issuing transfers while the SoC is in reset, which is exactly "reset while traffic is there".
    // R12: the pad reset goes into SYSCTRL, which releases the system reset (sys_rst_n) 2 + 16
    // clocks later. dut_reset is the reset the fabric really sees: pad reset OR not yet released.
    soc_rst_if rst_ctl_vif (.clk(clk));
    wire  pad_reset = ~rst_n | rst_ctl_vif.test_reset;
    wire  reset     = pad_reset;
    wire  sys_rst_n;                       // from the DUT's SYSCTRL
    wire  dut_reset = ~sys_rst_n;
    assign rst_ctl_vif.dut_reset = dut_reset;

    // VIP reset: power-on only (the VIPs synchronise to it once), released when the SoC's
    // system reset is released for the first time, so no transfer is issued into a bus in reset.
    logic vip_rst_n = 1'b0;
    always @(posedge clk) if (rst_n && sys_rst_n) vip_rst_n <= 1'b1;

`ifdef SOC_RAM_LATENCY
    // Wait-state build variant (6.14): both on-chip RAMs insert SOC_RAM_LATENCY wait cycles per
    // access. defparam overrides the instance value; no RTL change. (APB slaves are always
    // zero-wait: PREADY is tied to 1 in every peripheral.)
    defparam dut.u_uncore.ram_i.RAM_LATENCY = `SOC_RAM_LATENCY;
    defparam dut.u_uncore.ram_d.RAM_LATENCY = `SOC_RAM_LATENCY;
    initial $display("[TB] RAM wait-state build: RAM_LATENCY = %0d", `SOC_RAM_LATENCY);
`endif

    // -------------------------------------------------------------------------
    // VIP Interfaces Instantiation
    // -------------------------------------------------------------------------
    ahb_lite_if #(32, 32) ahb_vif  (clk, vip_rst_n);
    gpio_if               gpio_vif (clk, vip_rst_n);
    irq_if                irq_vif  (clk, vip_rst_n);

    // Peripheral Wire Connections
    wire        uart_sout;
    wire        spi_out;
    wire [ 3:0] spi_cs;
    wire        spi_clk;
    wire        spi_in;

    // -------------------------------------------------------------------------
    // DUT: Coreless 1TOPS SoC
    // -------------------------------------------------------------------------
    riscv_soc_ahb_coreless #(
        .MEM_SIZE_BYTES(65536),
        .IRAM_BASE(32'h8000_0000),
        .IRAM_SIZE_BYTES(32768),
        .DRAM_BASE(32'h8001_0000),
        .DRAM_SIZE_BYTES(32768),
        .XLEN(32)
    ) dut (
        .clk(clk),
        .reset(reset),

        // AHB-Lite Master Test Port (from UVM Master VIP)
        .test_HADDR(ahb_vif.HADDR),
        .test_HWDATA(ahb_vif.HWDATA),
        .test_HWSTRB(ahb_vif.HWSTRB),
        .test_HWRITE(ahb_vif.HWRITE),
        .test_HTRANS(ahb_vif.HTRANS),
        .test_HSIZE(ahb_vif.HSIZE),
        .test_HBURST(ahb_vif.HBURST),
        .test_HPROT(ahb_vif.HPROT),
        .test_HMASTLOCK(ahb_vif.HMASTLOCK),
        .test_HRDATA(ahb_vif.HRDATA),
        .test_HREADY(ahb_vif.HREADY),
        .test_HRESP(ahb_vif.HRESP),

        // GPIO
        .GPIOIN(gpio_vif.gpio_in),
        .GPIOOUT(gpio_vif.gpio_out),
        .GPIOEN(gpio_vif.gpio_en),

        // UART
        .UARTSin(1'b1),
        .UARTSout(uart_sout),

        // SPI
        .SPIIn(spi_in),
        .SPIOut(spi_out),
        .SPICS(spi_cs),
        .SPICLK(spi_clk),

        // Interrupt Outputs to IRQ VIP
        .MTimerInt(irq_vif.mtimer_int),
        .MSwInt(irq_vif.msw_int),
        .MExtInt(irq_vif.mext_int),
        .GPIOIntr(irq_vif.gpio_intr),
        .UARTIntr(irq_vif.uart_intr),
        .SPIIntr(irq_vif.spi_intr),

        // Telemetry
        .sys_rst_n(sys_rst_n),
        .core_rst_n(),
        .periph_rst_n(),
        .remap_en(),
        .reset_vector()
    );

    // Feed GPIOIntr also to gpio_vif
    assign gpio_vif.gpio_intr = irq_vif.gpio_intr;
    assign irq_vif.sext_int   = 1'b0;
    assign irq_vif.sdc_intr   = 1'b0;

    // -------------------------------------------------------------------------
    // External SPI Flash Model
    // -------------------------------------------------------------------------
    spi_flash_model u_spi_flash (
        .sclk(spi_clk),
        .cs_n(spi_cs[0]),
        .mosi(spi_out),
        .miso(spi_in)
    );

    // -------------------------------------------------------------------------
    // SVA: Formal AHB Protocol Checker
    // -------------------------------------------------------------------------
    ahb_protocol_checker u_ahb_checker (
        .HCLK(clk),
        .HRESETn(~dut_reset),
        .HADDR(ahb_vif.HADDR),
        .HWDATA(ahb_vif.HWDATA),
        .HWSTRB(ahb_vif.HWSTRB),
        .HWRITE(ahb_vif.HWRITE),
        .HSIZE(ahb_vif.HSIZE),
        .HTRANS(ahb_vif.HTRANS),
        .HRDATA(ahb_vif.HRDATA),
        .HREADY(ahb_vif.HREADY),
        .HRESP(ahb_vif.HRESP),
        .HSEL_SLAVES(4'b0001)
    );

    // -------------------------------------------------------------------------
    // SVA: Liveness / no-deadlock checker (6.18)
    // -------------------------------------------------------------------------
    soc_liveness_checker #(
        .MAX_HREADY_LOW (64),      // longest legal wait: RAM_LATENCY <= 8 here
        .MAX_APB_ACCESS (16)       // APB access phase (PENABLE) must finish (PREADY is 1)
    ) u_liveness (
        .clk     (clk),
        .rst_n   (~dut_reset),
        .HTRANS  (ahb_vif.HTRANS),
        .HREADY  (ahb_vif.HREADY),
        .PENABLE (dut.u_uncore.PENABLE),
        .PSEL_ANY(|dut.u_uncore.PSEL),
        .retired (1'b0),           // no core in this testbench
        .core_run(1'b0)
    );

    // -------------------------------------------------------------------------
    // Testbench Registration and Start
    // -------------------------------------------------------------------------
    initial begin
        uvm_config_db#(virtual soc_rst_if)::set(null, "*", "rst_ctl_vif", rst_ctl_vif);
        uvm_config_db#(virtual ahb_lite_if#(32, 32))::set(null, "uvm_test_top.env.ahb_ag*",  "vif", ahb_vif);
        uvm_config_db#(virtual gpio_if)::set(null,          "uvm_test_top.env.gpio_ag*", "vif", gpio_vif);
        uvm_config_db#(virtual irq_if)::set(null,          "uvm_test_top.env.irq_ag*",  "vif", irq_vif);

        uvm_config_db#(virtual ahb_lite_if#(32, 32))::set(null, "uvm_test_top.env", "ahb_vif",  ahb_vif);
        uvm_config_db#(virtual gpio_if)::set(null,          "uvm_test_top.env", "gpio_vif", gpio_vif);
        uvm_config_db#(virtual irq_if)::set(null,          "uvm_test_top.env", "irq_vif",  irq_vif);

        run_test();
    end

endmodule
