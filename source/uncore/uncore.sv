
module uncore #(
    parameter MEM_SIZE_BYTES    = 65536,
    parameter IRAM_BASE         = 32'h8000_0000,
    parameter IRAM_SIZE_BYTES   = 32768,
    parameter DRAM_BASE         = 32'h8001_0000,
    parameter DRAM_SIZE_BYTES   = 32768,
    parameter XLEN              = 32,
    parameter BOOTROM_SUPPORTED = 1,
    parameter SPI_SUPPORTED     = 1,
    parameter CLINT_SUPPORTED   = 1,
    parameter PLIC_SUPPORTED    = 1,
    parameter UART_SUPPORTED    = 1,
    parameter GPIO_SUPPORTED    = 1
)(
    input  logic                 HCLK,
    input  logic                 HRESETn,

    // AHB Bus Master Interface (connected to CPU Core)
    input  logic [31:0]          HADDR,
    input  logic [XLEN-1:0]      HWDATA,
    input  logic [XLEN/8-1:0]    HWSTRB,
    input  logic                 HWRITE,
    input  logic [ 1:0]          HTRANS,
    input  logic                 HREADY,
    output logic [XLEN-1:0]      HRDATA,
    output logic                 HREADYOUT,
    output logic                 HRESP,

    // External AHB Slave / Accelerator Interface (EXT_MEM: 0x3000_0000 - 0x30FF_FFFF)
    output logic                 HSELEXT,
    input  logic [XLEN-1:0]      HRDATAEXT,
    input  logic                 HREADYEXT,
    input  logic                 HRESPEXT,

    // Core Post-Mortem Debug Interface (0x0B00_0000 - 0x0B00_0FFF)
    output logic                 HSELCOREDBG,
    input  logic [XLEN-1:0]      HRDATACOREDBG,
    input  logic                 HREADYCOREDBG,
    input  logic                 HRESPCOREDBG,

    // Interrupt & Timer Signals to Core
    output logic                 MTimerInt,
    output logic                 MSwInt,
    output logic                 MExtInt,
    output logic [63:0]          MTIME_CLINT,

    // Peripheral I/O Pins
    input  logic [31:0]          GPIOIN,
    output logic [31:0]          GPIOOUT,
    output logic [31:0]          GPIOEN,
    input  logic                 UARTSin,
    output logic                 UARTSout,
    // R13: 16550 modem control / status pins (active low, as on the PC16550D)
    input  logic                 UARTCTSb,        // clear to send
    input  logic                 UARTDSRb,        // data set ready
    input  logic                 UARTDCDb,        // data carrier detect
    input  logic                 UARTRIb,         // ring indicator
    output logic                 UARTRTSb,        // request to send   (MCR[1])
    output logic                 UARTDTRb,        // data terminal ready (MCR[0])
    output logic                 UARTOUT1b,       // user output 1     (MCR[2])
    output logic                 UARTOUT2b,       // user output 2     (MCR[3])
    input  logic                 SPIIn,
    output logic                 SPIOut,
    output logic [3:0]           SPICS,
    output logic                 SPICLK,

    // From the SoC reset controller (sysctrl_apb, instantiated at the SoC top; R12)
    input  logic                 PERIPH_RESETn,   // resets CLINT, PLIC, UART, SPI, GPIO
    input  logic                 remap_en,        // SYSCTRL REMAP_CTRL[0]

    // APB slot 5 (SYSCTRL at 0x1008_0000) exported to the SoC top
    output logic                 PSEL_SYSCTRL,
    output logic [7:0]           PADDR_SYSCTRL,
    output logic [XLEN-1:0]      PWDATA_SYSCTRL,
    output logic [XLEN/8-1:0]    PSTRB_SYSCTRL,
    output logic                 PWRITE_SYSCTRL,
    output logic                 PENABLE_SYSCTRL,
    input  logic [XLEN-1:0]      PRDATA_SYSCTRL,
    input  logic                 PREADY_SYSCTRL,
    
    // Inside the uncore instantiation (Section 2):
     input logic  		 ACCELINTR,

    // DFT controls: blocks SRAM/RAM writes during scan shift and enables RAM/ROM macro bypass
    input  logic                 scan_en_i,
    input  logic                 test_mode_i
);

    // =========================================================================
    // 1. AHB Address Decoding
    // =========================================================================
    wire remap_en_wire = remap_en;   // from SYSCTRL REMAP_CTRL[0] (sysctrl_apb at the SoC top)

    wire HSELRam_I      = (HADDR >= IRAM_BASE && HADDR < (IRAM_BASE + IRAM_SIZE_BYTES)) ||
                          (remap_en_wire && (HADDR >= 32'h0000_0000 && HADDR < 32'h0000_8000));
    wire HSELRam_D      = (HADDR >= DRAM_BASE && HADDR < (DRAM_BASE + DRAM_SIZE_BYTES));
    wire HSELEXT_int    = (HADDR >= 32'h3000_0000 && HADDR <= 32'h30FF_FFFF);
    wire HSELBootRom    = (!remap_en_wire) && (HADDR >= 32'h0000_1000 && HADDR <= 32'h0000_1FFF);
    wire HSELCLINT      = (HADDR >= 32'h0200_0000 && HADDR <= 32'h0200_FFFF);
    wire HSELPLIC       = (HADDR >= 32'h0C00_0000 && HADDR <= 32'h0FFF_FFFF);
    wire HSELUART       = (HADDR >= 32'h1000_0000 && HADDR <= 32'h1000_0FFF);
    wire HSELSPI        = (HADDR >= 32'h1004_0000 && HADDR <= 32'h1004_0FFF);
    wire HSELGPIO       = (HADDR >= 32'h1006_0000 && HADDR <= 32'h1006_0FFF);
    wire HSELSYSCTRL    = (HADDR >= 32'h1008_0000 && HADDR <= 32'h1008_0FFF);
    wire HSELCOREDBG_int= (HADDR >= 32'h0B00_0000 && HADDR <= 32'h0B00_0FFF);

    assign HSELEXT     = HSELEXT_int;
    assign HSELCOREDBG = HSELCOREDBG_int;

    localparam APB_PERIPHS = 6;
    wire [APB_PERIPHS-1:0] HSEL_APB = {HSELSYSCTRL, HSELGPIO, HSELSPI, HSELUART, HSELPLIC, HSELCLINT};
    wire                   HSELBRIDGE = |HSEL_APB;

    // =========================================================================
    // 2. Address Decoder Delay Registers for AHB Data Phase
    // =========================================================================
    logic HSELRam_ID, HSELRam_DD, HSELEXTD, HSELBootRomD, HSELBRIDGED, HSELCOREDBGD;

    always_ff @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            HSELRam_ID    <= 1'b0;
            HSELRam_DD    <= 1'b0;
            HSELEXTD      <= 1'b0;
            HSELBootRomD  <= 1'b0;
            HSELBRIDGED   <= 1'b0;
            HSELCOREDBGD  <= 1'b0;
        end else if (HREADY) begin
            HSELRam_ID    <= HSELRam_I;
            HSELRam_DD    <= HSELRam_D;
            HSELEXTD      <= HSELEXT_int;
            HSELBootRomD  <= HSELBootRom;
            HSELBRIDGED   <= HSELBRIDGE;
            HSELCOREDBGD  <= HSELCOREDBG_int;
        end
    end

    // =========================================================================
    // 2b. Default slave: AHB ERROR response for unmapped addresses (R11)
    // =========================================================================
    // An active transfer (NONSEQ/SEQ) whose address no slave decodes gets the AHB-Lite
    // two-cycle ERROR response:
    //   data-phase cycle 1: HREADYOUT = 0, HRESP = 1
    //   data-phase cycle 2: HREADYOUT = 1, HRESP = 1
    // An IDLE (or BUSY) transfer to an unmapped address gets the normal zero-wait OKAY, as
    // AHB-Lite requires. Writes are dropped; reads return UNMAPPED_RDATA (0xDEADC0DE) during
    // the response, so the value is recognisable in waveforms and in the debugger's "R!" reply.
    // The core turns the ERROR into an access fault (R10: cause 1 fetch, 5 load, 7 store);
    // the debugger prints '!' in its reply.
    wire  HSELNone = !(HSELRam_I | HSELRam_D | HSELEXT_int | HSELBootRom | HSELBRIDGE | HSELCOREDBG_int);
    logic DefErrD;      // data phase of an active transfer to an unmapped address
    logic DefErr2;      // second cycle of its ERROR response

    always_ff @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            DefErrD <= 1'b0;
            DefErr2 <= 1'b0;
        end else begin
            if (HREADY) DefErrD <= HSELNone & HTRANS[1];   // address phase accepted
            DefErr2 <= DefErrD & ~DefErr2;                 // cycle 1 -> cycle 2 (HREADY is low in cycle 1)
        end
    end

    // =========================================================================
    // 3. AHB On-Chip Instruction RAM (ram_i: 0x8000_0000)
    // =========================================================================
    logic [XLEN-1:0] HRDATA_RAM_I;
    logic            HREADYOUT_RAM_I, HRESP_RAM_I;

    ram_ahb #(
        .XLEN(XLEN),
        .PA_BITS(32),
        .ADDR_RANGE(IRAM_SIZE_BYTES - 1),
        .BASE_ADDR(IRAM_BASE),
        .PRELOAD(0),
        .MEMFILE("test_instr.mem"),
        .RAM_LATENCY(0)
    ) ram_i (
        .HCLK(HCLK),
        .HRESETn(HRESETn),
        .HSELRam(HSELRam_I),
        .HADDR(HADDR),
        .HWRITE(HWRITE),
        .HREADY(HREADY),
        .HTRANS(HTRANS),
        .HWDATA(HWDATA),
        .HWSTRB(HWSTRB),
        .scan_en_i(scan_en_i),
        .test_mode_i(test_mode_i),
        .HREADRam(HRDATA_RAM_I),
        .HRESPRam(HRESP_RAM_I),
        .HREADYRam(HREADYOUT_RAM_I)
    );

    // =========================================================================
    // 4. AHB On-Chip Data RAM (ram_d: 0x8001_0000)
    // =========================================================================
    logic [XLEN-1:0] HRDATA_RAM_D;
    logic            HREADYOUT_RAM_D, HRESP_RAM_D;

    ram_ahb #(
        .XLEN(XLEN),
        .PA_BITS(32),
        .ADDR_RANGE(DRAM_SIZE_BYTES - 1),
        .BASE_ADDR(DRAM_BASE),
        .PRELOAD(0),
        .MEMFILE("test_data.mem"),
        .RAM_LATENCY(0)
    ) ram_d (
        .HCLK(HCLK),
        .HRESETn(HRESETn),
        .HSELRam(HSELRam_D),
        .HADDR(HADDR),
        .HWRITE(HWRITE),
        .HREADY(HREADY),
        .HTRANS(HTRANS),
        .HWDATA(HWDATA),
        .HWSTRB(HWSTRB),
        .scan_en_i(scan_en_i),
        .test_mode_i(test_mode_i),
        .HREADRam(HRDATA_RAM_D),
        .HRESPRam(HRESP_RAM_D),
        .HREADYRam(HREADYOUT_RAM_D)
    );

    // =========================================================================
    // 5. Optional AHB Boot ROM (0x0000_1000 - 0x0000_1FFF)
    // =========================================================================
    logic [XLEN-1:0] HRDATA_BOOTROM;
    logic            HREADYOUT_BOOTROM, HRESP_BOOTROM;

    generate
        if (BOOTROM_SUPPORTED) begin : gen_bootrom
            rom_ahb #(
                .XLEN(XLEN),
                .PA_BITS(32),
                .ADDR_RANGE(4095),
                .PRELOAD(0),
                .MEMFILE("")
            ) bootrom (
                .HCLK(HCLK),
                .HRESETn(HRESETn),
                .HSELRom(HSELBootRom),
                .HADDR(HADDR),
                .HREADY(HREADY),
                .HTRANS(HTRANS),
                .test_mode_i(test_mode_i),
                .HREADRom(HRDATA_BOOTROM),
                .HRESPRom(HRESP_BOOTROM),
                .HREADYRom(HREADYOUT_BOOTROM)
            );
        end else begin : gen_no_bootrom
            assign HRDATA_BOOTROM    = '0;
            assign HRESP_BOOTROM     = 1'b0;
            assign HREADYOUT_BOOTROM = 1'b1;
        end
    endgenerate

    // =========================================================================
    // 6. AHB to APB Bridge
    // =========================================================================
    logic [XLEN-1:0] HRDATA_BRIDGE;
    logic            HREADYOUT_BRIDGE, HRESP_BRIDGE;

    logic            PCLK;
    logic [APB_PERIPHS-1:0] PSEL;
    logic            PWRITE, PENABLE;
    logic [31:0]     PADDR;
    logic [XLEN-1:0] PWDATA;
    logic [XLEN/8-1:0] PSTRB;
    logic [APB_PERIPHS-1:0] PREADY_PERIPHS;
    logic [APB_PERIPHS*XLEN-1:0] PRDATA_PERIPHS;

    ahbapbbridge #(
        .XLEN(XLEN),
        .PERIPHS(APB_PERIPHS)
    ) bridge (
        .HCLK(HCLK),
        .HRESETn(HRESETn),
        .HSEL(HSEL_APB),
        .HADDR(HADDR),
        .HWDATA(HWDATA),
        .HWSTRB(HWSTRB),
        .HWRITE(HWRITE),
        .HTRANS(HTRANS),
        .HREADY(HREADY),
        .HRDATA(HRDATA_BRIDGE),
        .HRESP(HRESP_BRIDGE),
        .HREADYOUT(HREADYOUT_BRIDGE),
        .PCLK(PCLK),
        .PSEL(PSEL),
        .PWRITE(PWRITE),
        .PENABLE(PENABLE),
        .PADDR(PADDR),
        .PWDATA(PWDATA),
        .PSTRB(PSTRB),
        .PREADY(PREADY_PERIPHS),
        .PRDATA(PRDATA_PERIPHS)
    );

    // =========================================================================
    // 7. APB Peripherals (CLINT, PLIC, UART, SPI, GPIO, SYSCTRL)
    // =========================================================================
    logic [XLEN-1:0] PRDATA_CLINT, PRDATA_PLIC, PRDATA_UART, PRDATA_SPI, PRDATA_GPIO;
    logic            PREADY_CLINT, PREADY_PLIC, PREADY_UART, PREADY_SPI, PREADY_GPIO;
    logic            UARTIntr, GPIOIntr, SPIIntr;

    generate
    // Peripheral 0: CLINT (Base: 0x0200_0000, APB Slot 0)
    if (CLINT_SUPPORTED) begin : gen_clint
        clint_apb #(XLEN) clint (
            .PCLK(PCLK),
            .PRESETn(PERIPH_RESETn),   // R12: peripheral reset from SYSCTRL
            .PSEL(PSEL[0]),
            .PADDR(PADDR[15:0]),
            .PWDATA(PWDATA),
            .PSTRB(PSTRB),
            .PWRITE(PWRITE),
            .PENABLE(PENABLE),
            .PRDATA(PRDATA_CLINT),
            .PREADY(PREADY_CLINT),
            .MTIME(MTIME_CLINT),
            .MTimerInt(MTimerInt),
            .MSwInt(MSwInt)
        );
    end else begin : gen_no_clint
        assign PRDATA_CLINT = '0;
        assign PREADY_CLINT = 1'b1;
        assign MTIME_CLINT  = '0;
        assign MTimerInt    = 1'b0;
        assign MSwInt       = 1'b0;
    end

    // Peripheral 1: PLIC (Base: 0x0C00_0000, APB Slot 1)
    if (PLIC_SUPPORTED) begin : gen_plic
        plic_apb #(XLEN) plic (
            .PCLK(PCLK),
            .PRESETn(PERIPH_RESETn),   // R12: peripheral reset from SYSCTRL
            .PSEL(PSEL[1]),
            .PADDR(PADDR[27:0]),
            .PWDATA(PWDATA),
            .PWRITE(PWRITE),
            .PENABLE(PENABLE),
            .PRDATA(PRDATA_PLIC),
            .PREADY(PREADY_PLIC),
            .UARTIntr(UARTIntr),
            .GPIOIntr(GPIOIntr),
            .SPIIntr(SPIIntr),
            .SDCIntr(ACCELINTR),
            .MExtInt(MExtInt)
        );
    end else begin : gen_no_plic
        assign PRDATA_PLIC = '0;
        assign PREADY_PLIC = 1'b1;
        assign MExtInt     = 1'b0;
    end

    // Peripheral 2: 16550 UART (Base: 0x1000_0000, APB Slot 2)
    if (UART_SUPPORTED) begin : gen_uart
        uart_apb #(
            .XLEN(XLEN),
            .UART_PRESCALE(0)   // R12: baud = clk / (16 x divisor); 115200 at 50 MHz: divisor 27 (+0.5 %)
        ) uart (
            .PCLK(PCLK),
            .PRESETn(PERIPH_RESETn),   // R12: peripheral reset from SYSCTRL
            .PSEL(PSEL[2]),
            .PADDR(PADDR[2:0]),
            .PWDATA(PWDATA),
            .PWRITE(PWRITE),
            .PENABLE(PENABLE),
            .PRDATA(PRDATA_UART),
            .PREADY(PREADY_UART),
            .SIN(UARTSin),
            .SOUT(UARTSout),
            .INTR(UARTIntr),
            // R13: full modem interface on SoC pins (the 16550 synchronises the inputs)
            .DSRb(UARTDSRb),
            .DCDb(UARTDCDb),
            .CTSb(UARTCTSb),
            .RIb(UARTRIb),
            .RTSb(UARTRTSb),
            .DTRb(UARTDTRb),
            .OUT1b(UARTOUT1b),
            .OUT2b(UARTOUT2b),
            // spyglass disable_block W287b
            // SMD: Instance output port is not connected
            // SJ: TXRDYb / RXRDYb are the PC16550D DMA request lines (FCR[3] DMA mode 1). The SoC
            //     has no DMA controller; software uses LSR polling or INTR. The modem pins are
            //     all connected (R13).
            .TXRDYb(),
            .RXRDYb()
            // spyglass enable_block W287b
        );
    end else begin : gen_no_uart
        assign PRDATA_UART = '0;
        assign PREADY_UART = 1'b1;
        assign UARTSout    = 1'b1;
        assign UARTIntr    = 1'b0;
        assign UARTRTSb    = 1'b1;
        assign UARTDTRb    = 1'b1;
        assign UARTOUT1b   = 1'b1;
        assign UARTOUT2b   = 1'b1;
    end

    // Peripheral 3: SPI Controller (Base: 0x1004_0000, APB Slot 3)
    if (SPI_SUPPORTED) begin : gen_spi
        spi_apb #(
            .XLEN(XLEN),
            .SPI_LOOPBACK_TEST(0)
        ) spi (
            .PCLK(PCLK),
            .PRESETn(PERIPH_RESETn),   // R12: peripheral reset from SYSCTRL
            .PSEL(PSEL[3]),
            .PADDR(PADDR[7:0]),
            .PWDATA(PWDATA),
            .PWRITE(PWRITE),
            .PENABLE(PENABLE),
            .PREADY(PREADY_SPI),
            .PRDATA(PRDATA_SPI),
            .SPIOut(SPIOut),
            .SPIIn(SPIIn),
            .SPICS(SPICS),
            .SPIIntr(SPIIntr),
            .SPICLK(SPICLK)
        );
    end else begin : gen_no_spi
        assign PRDATA_SPI = '0;
        assign PREADY_SPI = 1'b1;
        assign SPIOut     = 1'b0;
        assign SPICS      = 4'hF;
        assign SPIIntr    = 1'b0;
        assign SPICLK     = 1'b0;
    end

    // Peripheral 4: GPIO (Base: 0x1006_0000, APB Slot 4)
    if (GPIO_SUPPORTED) begin : gen_gpio
        gpio_apb #(XLEN) gpio (
            .PCLK(PCLK),
            .PRESETn(PERIPH_RESETn),   // R12: peripheral reset from SYSCTRL
            .PSEL(PSEL[4]),
            .PADDR(PADDR[7:0]),
            .PWDATA(PWDATA),
            .PWRITE(PWRITE),
            .PENABLE(PENABLE),
            .PRDATA(PRDATA_GPIO),
            .PREADY(PREADY_GPIO),
            .GPIOIN(GPIOIN),
            .GPIOOUT(GPIOOUT),
            .GPIOEN(GPIOEN),
            .GPIOIntr(GPIOIntr)
        );
    end else begin : gen_no_gpio
        assign PRDATA_GPIO = '0;
        assign PREADY_GPIO = 1'b1;
        assign GPIOOUT     = 32'd0;
        assign GPIOEN      = 32'd0;
        assign GPIOIntr    = 1'b0;
    end

    endgenerate

    // Peripheral 5: System Control (Base: 0x1008_0000, APB Slot 5). R12: sysctrl_apb is the SoC
    // reset controller and generates the resets of this uncore, so it is instantiated at the SoC
    // top (riscv_soc_ahb); its APB port is exported here.
    assign PSEL_SYSCTRL    = PSEL[5];
    assign PADDR_SYSCTRL   = PADDR[7:0];
    assign PWDATA_SYSCTRL  = PWDATA;
    assign PSTRB_SYSCTRL   = PSTRB;
    assign PWRITE_SYSCTRL  = PWRITE;
    assign PENABLE_SYSCTRL = PENABLE;


    // Pack APB Peripheral responses into bus arrays (Slots 5, 4, 3, 2, 1, 0)
    assign PREADY_PERIPHS = {PREADY_SYSCTRL, PREADY_GPIO, PREADY_SPI, PREADY_UART, PREADY_PLIC, PREADY_CLINT};
    assign PRDATA_PERIPHS = {PRDATA_SYSCTRL, PRDATA_GPIO, PRDATA_SPI, PRDATA_UART, PRDATA_PLIC, PRDATA_CLINT};

    // =========================================================================
    // 8. AHB Read Multiplexer & Response Logic
    // =========================================================================
    // Unmapped address (no slave selected): read data during the ERROR response of the
    // default slave (section 2b), and for IDLE transfers to a hole. Recognisable on purpose.
    localparam logic [XLEN-1:0] UNMAPPED_RDATA = 32'hDEAD_C0DE;

    assign HRDATA = HSELRam_ID    ? HRDATA_RAM_I      :
                    HSELRam_DD    ? HRDATA_RAM_D      :
                    HSELEXTD      ? HRDATAEXT         :
                    HSELBootRomD  ? HRDATA_BOOTROM    :
                    HSELBRIDGED   ? HRDATA_BRIDGE     :
                    HSELCOREDBGD  ? HRDATACOREDBG     : UNMAPPED_RDATA;

    assign HREADYOUT = HSELRam_ID    ? HREADYOUT_RAM_I   :
                       HSELRam_DD    ? HREADYOUT_RAM_D   :
                       HSELEXTD      ? HREADYEXT         :
                       HSELBootRomD  ? HREADYOUT_BOOTROM :
                       HSELBRIDGED   ? HREADYOUT_BRIDGE  :
                       HSELCOREDBGD  ? HREADYCOREDBG     :
                       DefErrD       ? DefErr2           : 1'b1;   // R11: ERROR cycle 1 waits

    assign HRESP = HSELRam_ID    ? HRESP_RAM_I    :
                   HSELRam_DD    ? HRESP_RAM_D    :
                   HSELEXTD      ? HRESPEXT       :
                   HSELBootRomD  ? HRESP_BOOTROM  :
                   HSELBRIDGED   ? HRESP_BRIDGE   :
                   HSELCOREDBGD  ? HRESPCOREDBG   :
                   DefErrD;                                    // R11: ERROR, both cycles

endmodule
