// =============================================================================
// Module: tb_soc_full_top
// Purpose: Top-level Testbench for Full 1TOPS RISC-V SoC Verification
//          Integrates:
//          - Full SoC with Pipelined RISC-V Core & Uncore Subsystem
//          - Instruction Memory & Data Memory Preloading (.hex/.mem)
//          - GPIO UVM VIP (Bidirectional Stimulus & Checking)
//          - IRQ UVM VIP (CLINT Timer/SW & PLIC External Interrupts)
//          - UART UVM VIP & Console Stream Monitor
//          - SPI Flash Behavioral Model (firmware tests) or the suite-09 SPI boot
//            partner serving a make_image.py "BOOT" stream (boot ROM tests)
//          - CPU Execution & Mailbox Signature Monitor
//          - AHB & APB SystemVerilog Assertions (SVA)
// =============================================================================

`timescale 1ns/1ps

import uvm_pkg::*;
`include "uvm_macros.svh"

import gpio_pkg::*;
import irq_pkg::*;
import uart_pkg::*;
import soc_full_env_pkg::*;
import soc_full_tests_pkg::*;   // registers the test classes with the UVM factory (+UVM_TESTNAME)

module tb_soc_full_top #(
    parameter bit        USE_BOOTROM = 0,
    parameter bit [31:0] RESET_PC    = USE_BOOTROM ? 32'h0000_1000 : 32'h8000_0000
);

    // -------------------------------------------------------------------------
    // Clock and Reset Generation
    // -------------------------------------------------------------------------
    logic clk;
    logic por;              // power-on reset (the VIPs synchronise to it once)
    wire  reset;            // SoC reset = power-on reset | test reset (6.14)
    logic boot_ext_rom;     // R12: no boot pin; only says which stream the SPI partner serves

    // 100 MHz System Clock (10 ns period)
    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    // Power-On Reset Sequence
    initial begin
        por = 1;
        #100;
        @(posedge clk);
        por = 0;
    end

    // Boot stream kind (R12: the SoC has no boot pin; the boot ROM always loads from SPI and
    // the stream content decides the flow)
    initial begin
        boot_ext_rom = $test$plusargs("BOOT_EXT_ROM");
        if (boot_ext_rom) $display("[TB_TOP] Boot stream: [ext boot ROM][test]");
        else              $display("[TB_TOP] Boot stream: [test]");
    end

    // -------------------------------------------------------------------------
    // VIP Interfaces
    // -------------------------------------------------------------------------
    gpio_if     gpio_vif (.clk(clk), .rst_n(~por));
    irq_if      irq_vif  (.clk(clk), .rst_n(~por));
    uart_if     uart_vif (.clk(clk), .rst_n(~por));
    soc_ctrl_if ctrl_vif (.clk(clk), .reset(reset));

    assign reset = por | ctrl_vif.test_reset;

`ifdef SOC_RAM_LATENCY
    // Wait-state build variant (6.14 / 6.18): both on-chip RAMs insert SOC_RAM_LATENCY wait
    // cycles per access (instruction fetches and loads/stores). defparam, no RTL change.
    defparam u_dut.uncore.ram_i.RAM_LATENCY = `SOC_RAM_LATENCY;
    defparam u_dut.uncore.ram_d.RAM_LATENCY = `SOC_RAM_LATENCY;
    initial $display("[TB_TOP] RAM wait-state build: RAM_LATENCY = %0d", `SOC_RAM_LATENCY);
`endif

    wire test_passed, test_failed, plic_armed;
    wire [31:0] error_code;

    assign ctrl_vif.test_passed   = test_passed;
    assign ctrl_vif.test_failed   = test_failed;
    assign ctrl_vif.plic_armed    = plic_armed;
    assign ctrl_vif.error_code    = error_code;
    assign ctrl_vif.boot_ext_rom  = boot_ext_rom;

    // -------------------------------------------------------------------------
    // SoC Peripheral Wires
    // -------------------------------------------------------------------------
    wire [31:0] GPIOOUT, GPIOEN;
    wire [31:0] GPIOIN = gpio_vif.gpio_in;
    assign gpio_vif.gpio_out = GPIOOUT;
    assign gpio_vif.gpio_en   = GPIOEN;                 // gpio_if names it gpio_en
    assign gpio_vif.gpio_intr = u_dut.uncore.GPIOIntr;  // sampled by the GPIO monitor

    wire UARTSout;
    wire UARTSin = uart_vif.sin;
    assign uart_vif.sout = UARTSout;

    wire        SPICLK;
    wire [3:0]  SPICS;
    wire        SPIOut;
    wire        SPIIn;

    wire [31:0] PCW, ResultW;
    wire        TrapM, mretM;

    // -------------------------------------------------------------------------
    // DUT: riscv_soc_ahb
    // -------------------------------------------------------------------------
    riscv_soc_ahb #(
        .RESET_PC(RESET_PC),
        .MEM_SIZE_BYTES(65536)
    ) u_dut (
        .clk(clk),
        .reset(reset),

        // Interrupts
        .MExtInt(1'b0), // top pin external interrupt
        .TrapM(TrapM),
        .mretM(mretM),

        // Execution hooks
        .PCW(PCW),
        .ResultW(ResultW),

        // Peripherals
        .GPIOIN(GPIOIN),
        .GPIOOUT(GPIOOUT),
        .GPIOEN(GPIOEN),
        .UARTSin(UARTSin),
        .UARTSout(UARTSout),
        .SPIIn(SPIIn),
        .SPIOut(SPIOut),
        .SPICS(SPICS),
        .SPICLK(SPICLK),

        // Debugger (idle in default testbench)
        .dbg_sel(1'b0),
        .uart_rx(1'b1),
        .uart_tx(),
        .ft1248_clk(),
        .ft1248_ss_n(),
        .ft1248_miso(1'b1),
        .ft1248_miosio_i(1'b1),
        .ft1248_miosio_o(),
        .ft1248_miosio_oe(),
        .core_halted_led()
    );

    // -------------------------------------------------------------------------
    // Connect IRQ VIP Interface to Uncore Interrupt Lines
    // -------------------------------------------------------------------------
    // Bit 0: MTimerInt (CLINT)
    // Bit 1: MSwInt (CLINT)
    // Bit 2: MExtInt (PLIC Core line)
    // Bit 3: GPIOIntr (GPIO peripheral line)
    // Bit 4: UARTIntr (UART peripheral line)
    // Bit 5: SPIIntr (SPI peripheral line)
    // irq_if has one named signal per line (no irq_lines bus)
    assign irq_vif.mtimer_int = u_dut.MTimerInt;
    assign irq_vif.msw_int    = u_dut.MSwInt;
    assign irq_vif.mext_int   = u_dut.core_MExtInt;
    assign irq_vif.sext_int   = 1'b0;
    assign irq_vif.gpio_intr  = u_dut.uncore.GPIOIntr;
    assign irq_vif.uart_intr  = u_dut.uncore.UARTIntr;
    assign irq_vif.spi_intr   = u_dut.uncore.SPIIntr;
    assign irq_vif.sdc_intr   = u_dut.uncore.ACCELINTR;

    // -------------------------------------------------------------------------
    // SPI slave on CS0
    //   Firmware tests (USE_BOOTROM = 0): behavioural SPI flash (fw_spi_loopback).
    //   Boot tests     (USE_BOOTROM = 1): the SPI boot partner of suite 09 serving a
    //   make_image.py stream (+STREAM=<file>, default mode0.bin). The boot ROM is the
    //   generated "BOOT"-stream loader in source/uncore/rom_ahb.sv; the boot mode is
    //   decided by the stream content (mode0.bin = [test], mode1.bin = [ext ROM][test]).
    // -------------------------------------------------------------------------
    generate
        if (USE_BOOTROM) begin : g_boot_partner
            spi_partner_model u_partner (
                .cs_n(SPICS[0]),
                .sclk(SPICLK),
                .miso(SPIIn)
            );
            reg [8*256-1:0] stream_file;
            initial begin
                if (!$value$plusargs("STREAM=%s", stream_file)) stream_file = "mode0.bin";
                u_partner.load(stream_file);
                u_partner.reload();
                $display("[TB_TOP] SPI boot partner armed with stream %0s (%0d bytes)", stream_file, u_partner.len);
            end
        end else begin : g_spi_flash
            spi_flash_model u_spi_flash (
                .sclk(SPICLK),
                .cs_n(SPICS[0]),
                .mosi(SPIOut),
                .miso(SPIIn)
            );
        end
    endgenerate

    // -------------------------------------------------------------------------
    // CPU Execution & Verification Mailbox Monitor
    // -------------------------------------------------------------------------
    cpu_exec_monitor u_cpu_mon (
        .clk(clk),
        .reset(reset),
        .PCW(PCW),
        .ResultW(ResultW),
        .TrapM(TrapM),
        .mretM(mretM),
        .HADDR(u_dut.HADDR),
        .HWDATA(u_dut.HWDATA),
        .HWRITE(u_dut.HWRITE),
        .HTRANS(u_dut.HTRANS),
        .HREADY(u_dut.HREADY),
        .test_passed(test_passed),
        .test_failed(test_failed),
        .plic_armed(plic_armed),
        .error_code(error_code)
    );

    // -------------------------------------------------------------------------
    // Memory Preloading (.mem files into IRAM & DRAM)
    // -------------------------------------------------------------------------
    string instr_mem_file = "fw_boot_bringup_instr.mem";
    string data_mem_file  = "fw_boot_bringup_data.mem";

    int unsigned longrun_iters;

    task automatic preload_rams();
        $readmemh(instr_mem_file, u_dut.uncore.ram_i.mem);
        $readmemh(data_mem_file,  u_dut.uncore.ram_d.mem);
        // fw_longrun_stress: outer iteration count at DRAM + 0x6000 (0 = firmware default)
        if ($value$plusargs("LONGRUN_ITERS=%d", longrun_iters) && longrun_iters != 0)
            u_dut.uncore.ram_d.mem[32'h6000 >> 2] = longrun_iters;
    endtask

    initial begin
        void'($value$plusargs("INSTR_MEM=%s", instr_mem_file));
        void'($value$plusargs("DATA_MEM=%s", data_mem_file));

        #1;
        if (!USE_BOOTROM) begin
            preload_rams();
            $display("[TB_TOP] Successfully preloaded IRAM from %s", instr_mem_file);
            $display("[TB_TOP] Successfully preloaded DRAM from %s", data_mem_file);
        end else begin
            $display("[TB_TOP] Running Boot ROM test: PC boots at 0x0000_1000");
        end
    end

    // Test reset with a preloaded program: reload the images while the SoC is held in reset,
    // so the program restarts from a clean image (as after a real power cycle + loader).
    always @(posedge ctrl_vif.test_reset) begin
        if (!USE_BOOTROM) begin
            #1;
            preload_rams();
            $display("[TB_TOP] @%0t test reset #%0d: RAM images reloaded", $time, ctrl_vif.reset_count);
        end
    end

    // -------------------------------------------------------------------------
    // UART Character Sniffer -> UVM analysis port
    // -------------------------------------------------------------------------
    uvm_root root_h;
    soc_full_env env_h;
    // Explicit reference to the tests package: a bare wildcard import may be optimized away by vopt,
    // and then no test class is registered with the UVM factory (+UVM_TESTNAME ... not found).
    soc_full_tests_pkg::soc_full_base_test keep_tests_pkg_h;

    // R17: the UART is a basic 8N1 UART (16550 register layout, single holding register);
    // a THR write (APB write to offset 0 with LCR.DLAB = 0) is a character sent
    logic [7:0] thr_q[$];                       // THR writes not yet seen on the serial line
    always @(posedge clk) begin
        if (reset) thr_q.delete();
        if (!reset && u_dut.uncore.gen_uart.uart.memwrite) begin
            if (u_dut.uncore.gen_uart.uart.PADDR == 3'b000 && !u_dut.uncore.gen_uart.uart.uartPC.DLAB) begin
                thr_q.push_back(u_dut.uncore.gen_uart.uart.Din);
                root_h = uvm_root::get();
                if ($cast(env_h, root_h.find("uvm_test_top.env"))) begin
                    env_h.uart_agt.monitor.record_char(u_dut.uncore.gen_uart.uart.Din);
                end
            end
        end
    end

    // R17: serial-line check (+UART_SERIAL_CHECK). Every 8N1 frame on UARTSout is decoded at the
    // programmed divisor (bit = 16 x {DLM,DLL} PCLKs: UART_PRESCALE = 0 in the uncore) and must
    // equal the oldest THR write still waiting. The firmware must poll THRE before each write
    // (a write to a full holding register replaces the waiting byte, which is never sent).
    initial begin : uart_serial_check
        int unsigned bit_clks;
        logic [7:0]  b, e;
        bit          ok;
        if ($test$plusargs("UART_SERIAL_CHECK")) begin
            $display("[TB_TOP] UART serial-line check on");
            forever begin
                @(negedge UARTSout);
                if (reset) continue;
                bit_clks = 16 * {u_dut.uncore.gen_uart.uart.uartPC.DLM, u_dut.uncore.gen_uart.uart.uartPC.DLL};
                repeat (bit_clks / 2) @(posedge clk);
                if (UARTSout !== 1'b0) continue;                    // not a start bit
                for (int i = 0; i < 8; i++) begin
                    repeat (bit_clks) @(posedge clk);
                    b[i] = UARTSout;
                end
                repeat (bit_clks) @(posedge clk);
                ok = 1'b1;
                if (UARTSout !== 1'b1) begin
                    $error("[TB_TOP] UART serial line: byte 0x%02h without a stop bit", b);
                    ok = 1'b0;
                end
                if (thr_q.size() == 0) begin
                    $error("[TB_TOP] UART serial line: byte 0x%02h sent without a THR write", b);
                    ok = 1'b0;
                end else begin
                    e = thr_q.pop_front();
                    if (b !== e) begin
                        $error("[TB_TOP] UART serial line: byte 0x%02h, THR write was 0x%02h", b, e);
                        ok = 1'b0;
                    end
                end
                root_h = uvm_root::get();
                if ($cast(env_h, root_h.find("uvm_test_top.env"))) env_h.scb.record_serial(b, ok);
            end
        end
    end

    // -------------------------------------------------------------------------
    // Protocol Checkers (SVA)
    // -------------------------------------------------------------------------
    ahb_protocol_checker u_ahb_chk (
        .HCLK(clk),
        .HRESETn(u_dut.HRESETn),       // R12: the synchronised system reset from SYSCTRL
        .HADDR(u_dut.HADDR),
        .HTRANS(u_dut.HTRANS),
        .HWRITE(u_dut.HWRITE),
        .HSIZE(3'b010),
        .HREADY(u_dut.HREADY),
        .HRESP(u_dut.HRESP),
        .HWDATA(u_dut.HWDATA)
    );

    apb_protocol_checker u_apb_chk (
        .PCLK(clk),
        .PRESETn(~reset),
        .PSEL(|u_dut.uncore.PSEL),                       // PSEL is one bit per peripheral
        .PENABLE(u_dut.uncore.PENABLE),
        .PADDR(u_dut.uncore.PADDR),
        .PWRITE(u_dut.uncore.PWRITE),
        .PWDATA(u_dut.uncore.PWDATA),
        // Ready of the SELECTED peripheral, as the AHB-APB bridge uses it (PREADY[sel_idx]).
        // An AND of all PREADYs would stall the checker whenever an idle peripheral is not ready.
        .PREADY(|(u_dut.uncore.PSEL & u_dut.uncore.PREADY_PERIPHS)),
        .PSEL_PERIPHERALS(u_dut.uncore.PSEL[3:0])
    );

    // -------------------------------------------------------------------------
    // Liveness / no-deadlock checker (6.18)
    // -------------------------------------------------------------------------
    soc_liveness_checker #(
        .MAX_HREADY_LOW (64),
        .MAX_APB_ACCESS (16),
        .MAX_NO_RETIRE  (20000),
        .MAX_IRQ_WAIT   (2000)
    ) u_liveness (
        .clk      (clk),
        .rst_n    (u_dut.HRESETn),     // R12: system reset as the fabric sees it
        .HTRANS   (u_dut.HTRANS),
        .HREADY   (u_dut.HREADY),
        .PENABLE  (u_dut.uncore.PENABLE),
        .PSEL_ANY (|u_dut.uncore.PSEL),
        .retired  (u_dut.core_instr_retired),
        .core_run (u_dut.core_HRESETn & ~u_dut.core_stall_effective),
        .irq_ready(u_dut.cpu.dp.csr_inst.mstatus[3] &
                   (|(u_dut.cpu.dp.csr_inst.mip[11:0] & u_dut.cpu.dp.csr_inst.mie[11:0]))),
        .trap     (TrapM)
    );

    // -------------------------------------------------------------------------
    // UVM Configuration & Start
    // -------------------------------------------------------------------------
    initial begin
        // Set virtual interfaces
        uvm_config_db#(virtual gpio_if)::set(null, "*gpio_agt*", "vif", gpio_vif);
        uvm_config_db#(virtual gpio_if)::set(null, "*", "gpio_vif", gpio_vif);

        uvm_config_db#(virtual irq_if)::set(null, "*irq_agt*", "vif", irq_vif);
        uvm_config_db#(virtual irq_if)::set(null, "*", "irq_vif", irq_vif);

        uvm_config_db#(virtual uart_if)::set(null, "*uart_agt*", "vif", uart_vif);
        uvm_config_db#(virtual uart_if)::set(null, "*", "uart_vif", uart_vif);
        // The VIP monitors look up "vif" (same as the coreless env's tb top)
        uvm_config_db#(virtual gpio_if)::set(null, "uvm_test_top.env.gpio_agt*", "vif", gpio_vif);
        uvm_config_db#(virtual irq_if)::set(null,  "uvm_test_top.env.irq_agt*",  "vif", irq_vif);
        uvm_config_db#(virtual uart_if)::set(null, "uvm_test_top.env.uart_agt*", "vif", uart_vif);

        uvm_config_db#(virtual soc_ctrl_if)::set(null, "*", "ctrl_vif", ctrl_vif);

        // Run selected UVM test
        run_test();
    end

endmodule

