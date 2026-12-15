// =============================================================================
// Test: soc_reg_all_test
// Purpose: Checklist 6.2 / 6.3. Every register of every SoC peripheral through the real
//          AHB -> APB fabric:
//            1. reset value of every register
//            2. read/write of every RW field with several patterns, unused bits read 0
//            3. read-only registers ignore writes; write-1-to-clear behaviour (GPIO IP)
//            4. byte strobes where the peripheral uses PSTRB (SYSCTRL, CLINT)
//            5. side effects: GPIO pins, interrupt lines (CLINT, GPIO, PLIC, UART, SPI),
//               SPI TX/RX FIFOs and watermarks, SYSCTRL remap
//            6. every field value class of soc_reg_field_cov (all bins hit)
//            7. a system reset, then all reset values again (every register really resets)
//          Peripherals: SYSCTRL, GPIO, CLINT, PLIC, UART (16550 register layout, 8N1 TX / RX
//          only since R17), SPI. The empty accelerator socket at 0x3000_0000 has no registers.
// =============================================================================

`ifndef SOC_REG_ALL_TEST_SV
`define SOC_REG_ALL_TEST_SV

class soc_reg_all_test extends soc_check_test_base;
    `uvm_component_utils(soc_reg_all_test)

    localparam bit [31:0] SYS   = 32'h1008_0000;
    localparam bit [31:0] GPIO  = 32'h1006_0000;
    localparam bit [31:0] CLINT = 32'h0200_0000;
    localparam bit [31:0] PLIC  = 32'h0C00_0000;
    localparam bit [31:0] UART  = 32'h1000_0000;
    localparam bit [31:0] SPI   = 32'h1004_0000;

    gpio_base_seq gpio_seq;

    function new(string name = "soc_reg_all_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    // -------------------------------------------------------------------------
    // 1. Reset values (also used again after a system reset)
    // -------------------------------------------------------------------------
    task check_reset_values(string tag);
        bit [31:0] t0, t1;
        `uvm_info("TEST", {"--- Reset values (", tag, ") ---"}, UVM_LOW)
        // SYSCTRL
        chk(SYS + 32'h00, 32'h0000_0010, 32'hFFFF_FFFF, {tag, " SYSCTRL RESET_CTRL (POR flag, no resets held)"});
        chk(SYS + 32'h04, 32'h0000_1000, 32'hFFFF_FFFF, {tag, " SYSCTRL RESET_VEC"});
        chk(SYS + 32'h0C, 32'h0000_0000, 32'hFFFF_FFFF, {tag, " SYSCTRL REMAP_CTRL"});
        chk(SYS + 32'h18, 32'h1709_50C1, 32'hFFFF_FFFF, {tag, " SYSCTRL SYS_ID"});
        // R12: BOOT_STATUS (0x08), CLK_CTRL (0x10), SCRATCHPAD (0x14) removed -> undefined offsets
        chk(SYS + 32'h08, 32'hDEAD_BEEF, 32'hFFFF_FFFF, {tag, " SYSCTRL 0x08 (was BOOT_STATUS)"});
        chk(SYS + 32'h10, 32'hDEAD_BEEF, 32'hFFFF_FFFF, {tag, " SYSCTRL 0x10 (was CLK_CTRL)"});
        chk(SYS + 32'h14, 32'hDEAD_BEEF, 32'hFFFF_FFFF, {tag, " SYSCTRL 0x14 (was SCRATCHPAD)"});
        // GPIO (inputs disabled: LOW_IP is the live level ~(GPIOIN & INPUT_EN) = all ones)
        chk(GPIO + 32'h00, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO INPUT_VAL"});
        chk(GPIO + 32'h04, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO INPUT_EN"});
        chk(GPIO + 32'h08, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO OUTPUT_EN"});
        chk(GPIO + 32'h0C, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO OUTPUT_VAL"});
        chk(GPIO + 32'h18, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO RISE_IE"});
        chk(GPIO + 32'h1C, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO RISE_IP"});
        chk(GPIO + 32'h20, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO FALL_IE"});
        chk(GPIO + 32'h24, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO FALL_IP"});
        chk(GPIO + 32'h28, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO HIGH_IE"});
        chk(GPIO + 32'h2C, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO HIGH_IP"});
        chk(GPIO + 32'h30, 32'h0, 32'hFFFF_FFFF, {tag, " GPIO LOW_IE"});
        chk(GPIO + 32'h34, 32'hFFFF_FFFF, 32'hFFFF_FFFF, {tag, " GPIO LOW_IP (live level)"});
        // CLINT
        chk(CLINT + 32'h0000, 32'h0, 32'hFFFF_FFFF, {tag, " CLINT MSIP"});
        chk(CLINT + 32'h4000, 32'hFFFF_FFFF, 32'hFFFF_FFFF, {tag, " CLINT MTIMECMP"});
        chk(CLINT + 32'h4004, 32'hFFFF_FFFF, 32'hFFFF_FFFF, {tag, " CLINT MTIMECMPH"});
        chk(CLINT + 32'hBFFC, 32'h0, 32'hFFFF_FFFF, {tag, " CLINT MTIMEH"});
        rd(CLINT + 32'hBFF8, t0); clk(10); rd(CLINT + 32'hBFF8, t1);
        expect_true(t1 > t0 && t0 < 32'd100000, $sformatf("%s CLINT MTIME counts up from reset (%0d -> %0d)", tag, t0, t1));
        // PLIC
        chk(PLIC + 32'h0004, 32'd1, 32'hFFFF_FFFF, {tag, " PLIC PRIORITY UART"});
        chk(PLIC + 32'h0008, 32'd1, 32'hFFFF_FFFF, {tag, " PLIC PRIORITY GPIO"});
        chk(PLIC + 32'h000C, 32'd1, 32'hFFFF_FFFF, {tag, " PLIC PRIORITY SPI"});
        chk(PLIC + 32'h0010, 32'd1, 32'hFFFF_FFFF, {tag, " PLIC PRIORITY SDC"});
        chk(PLIC + 32'h1000, 32'h0, 32'hFFFF_FFFF, {tag, " PLIC PENDING"});
        chk(PLIC + 32'h2000, 32'h0, 32'hFFFF_FFFF, {tag, " PLIC ENABLE"});
        chk(PLIC + 32'h20_0000, 32'h0, 32'hFFFF_FFFF, {tag, " PLIC THRESHOLD"});
        chk(PLIC + 32'h20_0004, 32'h0, 32'hFFFF_FFFF, {tag, " PLIC CLAIM"});
        // UART (R17: 16550 register layout, 8N1 TX / RX only; every register read as a full byte)
        chk8(UART + 0, 8'h00, 8'hFF, {tag, " UART RBR"});
        chk8(UART + 1, 8'h00, 8'hFF, {tag, " UART IER"});
        chk8(UART + 2, 8'h01, 8'hFF, {tag, " UART IIR (no interrupt pending, no FIFO bits)"});
        chk8(UART + 3, 8'h03, 8'hFF, {tag, " UART LCR (8N1)"});
        chk8(UART + 4, 8'h00, 8'hFF, {tag, " UART MCR (reads 0)"});
        chk8(UART + 5, 8'h60, 8'hFF, {tag, " UART LSR (THRE, TEMT)"});
        chk8(UART + 6, 8'h00, 8'hFF, {tag, " UART MSR (no modem pins since R17: reads 0)"});
        chk8(UART + 7, 8'h00, 8'hFF, {tag, " UART SCR"});
        // SPI
        chk(SPI + 32'h00, 32'h0000_0003, 32'hFFFF_FFFF, {tag, " SPI SCKDIV"});
        chk(SPI + 32'h04, 32'h0, 32'hFFFF_FFFF, {tag, " SPI SCKMODE"});
        chk(SPI + 32'h10, 32'h0, 32'hFFFF_FFFF, {tag, " SPI CSID"});
        chk(SPI + 32'h14, 32'h0000_000F, 32'hFFFF_FFFF, {tag, " SPI CSDEF"});
        chk(SPI + 32'h18, 32'h0, 32'hFFFF_FFFF, {tag, " SPI CSMODE"});
        chk(SPI + 32'h28, 32'h0001_0001, 32'hFFFF_FFFF, {tag, " SPI DELAY0"});
        chk(SPI + 32'h2C, 32'h0000_0001, 32'hFFFF_FFFF, {tag, " SPI DELAY1"});
        chk(SPI + 32'h40, 32'h0008_0000, 32'hFFFF_FFFF, {tag, " SPI FMT (8 bits, MSB first)"});
        chk(SPI + 32'h48, 32'h0, 32'h8000_0000, {tag, " SPI TXDATA (FIFO not full)"});
        chk(SPI + 32'h4C, 32'h8000_0000, 32'h8000_00FF, {tag, " SPI RXDATA (FIFO empty)"});
        chk(SPI + 32'h50, 32'h0, 32'hFFFF_FFFF, {tag, " SPI TXMARK"});
        chk(SPI + 32'h54, 32'h0, 32'hFFFF_FFFF, {tag, " SPI RXMARK"});
        chk(SPI + 32'h70, 32'h0, 32'hFFFF_FFFF, {tag, " SPI IE"});
        chk(SPI + 32'h74, 32'h0, 32'hFFFF_FFFF, {tag, " SPI IP"});
        // Interrupt lines
        expect_true(env.irq_vif.mtimer_int === 1'b0 && env.irq_vif.msw_int === 1'b0 &&
                    env.irq_vif.mext_int === 1'b0 && env.irq_vif.gpio_intr === 1'b0 &&
                    env.irq_vif.uart_intr === 1'b0 && env.irq_vif.spi_intr === 1'b0,
                    {tag, " all interrupt lines low"});
    endtask

    // -------------------------------------------------------------------------
    // 2. SYSCTRL
    // -------------------------------------------------------------------------
    task test_sysctrl();
        bit [31:0] rom_word, d;
        bit [31:0] pats[4] = '{32'hFFFF_FFFF, 32'h0000_0000, 32'hA5A5_5A5A, 32'h8000_0000};
        `uvm_info("TEST", "--- SYSCTRL ---", UVM_LOW)
        foreach (pats[i]) begin
            wr(SYS + 32'h04, pats[i]); chk(SYS + 32'h04, pats[i], 32'hFFFF_FFFF, "SYSCTRL RESET_VEC r/w");
        end
        wr(SYS + 32'h04, 32'h1122_3344);
        wr(SYS + 32'h04, 32'hAABB_CCDD, 4'b0101);
        chk(SYS + 32'h04, 32'h11BB_33DD, 32'hFFFF_FFFF, "SYSCTRL RESET_VEC byte strobes 0101");
        wr(SYS + 32'h04, 32'h0000_1000);

        // RESET_CTRL (R12): [0] CORE_RST W1 -> 16-cycle core reset pulse (self-clearing),
        // [1] PERIPH_RST RW (1 = peripherals held in reset), [4] POR W1C, [5] DBG W1C
        wr(GPIO + 32'h0C, 32'hFFFF_FFFF);                              // dirty a peripheral
        wr(SYS + 32'h00, 32'h0000_0002); chk(SYS + 32'h00, 32'h12, 32'h33, "RESET_CTRL: PERIPH_RST held, POR kept without W1C");
        wr(SYS + 32'h00, 32'h0000_0010); chk(SYS + 32'h00, 32'h00, 32'h33, "RESET_CTRL: POR cleared by W1C, PERIPH_RST released");
        chk(GPIO + 32'h0C, 32'h0, 32'hFFFF_FFFF, "PERIPH_RST reset the GPIO OUTPUT_VAL");
        chk(SYS + 32'h04, 32'h0000_1000, 32'hFFFF_FFFF, "PERIPH_RST does not reset SYSCTRL RESET_VEC");
        wr(SYS + 32'h00, 32'h0000_0001); chk(SYS + 32'h00, 32'h01, 32'h33, "RESET_CTRL: CORE_RST pulse running");
        clk(20);                                                       // > 16 cycles
        chk(SYS + 32'h00, 32'h00, 32'h33, "RESET_CTRL: CORE_RST pulse self-cleared");
        wr(SYS + 32'h00, 32'h0000_0020); chk(SYS + 32'h00, 32'h00, 32'h33, "RESET_CTRL: DBG W1C (no debugger: stays 0)");

        // read-only register and removed registers ignore writes
        wr(SYS + 32'h18, 32'h0000_0000); chk(SYS + 32'h18, 32'h1709_50C1, 32'hFFFF_FFFF, "SYSCTRL SYS_ID is read-only");
        wr(SYS + 32'h08, 32'hFFFF_FFFF); chk(SYS + 32'h08, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "SYSCTRL 0x08 (was BOOT_STATUS) not stored");
        wr(SYS + 32'h10, 32'h0000_005A); chk(SYS + 32'h10, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "SYSCTRL 0x10 (was CLK_CTRL) not stored");
        wr(SYS + 32'h14, 32'hCAFE_BABE); chk(SYS + 32'h14, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "SYSCTRL 0x14 (was SCRATCHPAD) not stored");
        // undefined offsets
        wr(SYS + 32'h1C, 32'h1234_5678); chk(SYS + 32'h1C, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "SYSCTRL undefined offset 0x1C");
        chk(SYS + 32'hFC, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "SYSCTRL undefined offset 0xFC");

        // REMAP: 0x0000_0000-0x7FFF -> instruction RAM, boot ROM hidden
        rd(32'h0000_1000, rom_word);
        wr(32'h8000_0010, 32'hC0DE_0010);
        wr(32'h8000_1000, 32'h1111_1000);
        wr(SYS + 32'h0C, 32'h1); chk(SYS + 32'h0C, 32'h1, 32'hFFFF_FFFF, "REMAP_CTRL = 1");
        chk(32'h0000_0010, 32'hC0DE_0010, 32'hFFFF_FFFF, "remap on: 0x0000_0010 reads IRAM");
        chk(32'h0000_1000, 32'h1111_1000, 32'hFFFF_FFFF, "remap on: 0x0000_1000 reads IRAM, not the ROM");
        wr(32'h0000_0020, 32'h5555_0020);
        chk(32'h8000_0020, 32'h5555_0020, 32'hFFFF_FFFF, "remap on: write to 0x0000_0020 lands in IRAM");
        chk_err(32'h0000_8000, "remap on: 0x0000_8000 still unmapped");
        wr(SYS + 32'h0C, 32'h0); chk(SYS + 32'h0C, 32'h0, 32'hFFFF_FFFF, "REMAP_CTRL = 0");
        chk_err(32'h0000_0010, "remap off: 0x0000_0010 unmapped again");
        chk(32'h0000_1000, rom_word, 32'hFFFF_FFFF, "remap off: boot ROM visible again");
        wr(SYS + 32'h0C, 32'hFFFF_FFFE); chk(SYS + 32'h0C, 32'h0, 32'hFFFF_FFFF, "REMAP_CTRL only bit 0 is stored");
    endtask

    // -------------------------------------------------------------------------
    // 3. GPIO
    // -------------------------------------------------------------------------
    task test_gpio();
        bit [31:0] pats[3] = '{32'hFFFF_FFFF, 32'h5A5A_A5A5, 32'h0000_0000};
        bit [31:0] rw_regs[7] = '{32'h04, 32'h08, 32'h0C, 32'h18, 32'h20, 32'h28, 32'h30};
        `uvm_info("TEST", "--- GPIO ---", UVM_LOW)
        foreach (rw_regs[r]) foreach (pats[i]) begin
            wr(GPIO + rw_regs[r], pats[i]);
            chk(GPIO + rw_regs[r], pats[i], 32'hFFFF_FFFF, $sformatf("GPIO reg 0x%02h r/w", rw_regs[r]));
        end
        // pins
        wr(GPIO + 32'h0C, 32'hCAFE_F00D); wr(GPIO + 32'h08, 32'h0F0F_F0F0); clk(2);
        expect_eq(env.gpio_vif.gpio_out, 32'hCAFE_F00D, "GPIO OUTPUT_VAL drives GPIOOUT");
        expect_eq(env.gpio_vif.gpio_en,  32'h0F0F_F0F0, "GPIO OUTPUT_EN drives GPIOEN");
        wr(GPIO + 32'h0C, 32'h0); wr(GPIO + 32'h08, 32'h0);

        // inputs: INPUT_VAL = GPIOIN & INPUT_EN; HIGH_IP / LOW_IP are the live levels
        gpio_seq.drive_pattern(32'hA5A5_0F0F, 32'hFFFF_FFFF, 4);
        wr(GPIO + 32'h04, 32'hFFFF_0000); clk(4);
        chk(GPIO + 32'h00, 32'hA5A5_0000, 32'hFFFF_FFFF, "GPIO INPUT_VAL = GPIOIN & INPUT_EN");
        wr(GPIO + 32'h00, 32'h1234_5678);
        chk(GPIO + 32'h00, 32'hA5A5_0000, 32'hFFFF_FFFF, "GPIO INPUT_VAL is read-only");
        chk(GPIO + 32'h2C, 32'hA5A5_0000, 32'hFFFF_FFFF, "GPIO HIGH_IP = level");
        chk(GPIO + 32'h34, 32'h5A5A_FFFF, 32'hFFFF_FFFF, "GPIO LOW_IP = inverted level");
        chk(GPIO + 32'h1C, 32'hA5A5_0000, 32'hFFFF_FFFF, "GPIO RISE_IP set by enabling high inputs");
        wr(GPIO + 32'h1C, 32'h0000_0000);
        chk(GPIO + 32'h1C, 32'hA5A5_0000, 32'hFFFF_FFFF, "GPIO RISE_IP: writing 0 clears nothing");
        wr(GPIO + 32'h1C, 32'h0005_0000);
        chk(GPIO + 32'h1C, 32'hA5A0_0000, 32'hFFFF_FFFF, "GPIO RISE_IP: W1C clears only written bits");
        wr(GPIO + 32'h1C, 32'hFFFF_FFFF);
        chk(GPIO + 32'h1C, 32'h0, 32'hFFFF_FFFF, "GPIO RISE_IP: W1C all");
        gpio_seq.drive_pattern(32'h0000_0000, 32'hFFFF_FFFF, 4); clk(4);
        chk(GPIO + 32'h24, 32'hA5A5_0000, 32'hFFFF_FFFF, "GPIO FALL_IP set by falling inputs");
        wr(GPIO + 32'h24, 32'h0000_FFFF);
        chk(GPIO + 32'h24, 32'hA5A5_0000, 32'hFFFF_FFFF, "GPIO FALL_IP: W1C of clear bits has no effect");
        wr(GPIO + 32'h24, 32'hFFFF_FFFF);
        chk(GPIO + 32'h24, 32'h0, 32'hFFFF_FFFF, "GPIO FALL_IP: W1C all");
        // level IPs: a write clears for one cycle, the next cycle shows the level again
        wr(GPIO + 32'h2C, 32'hFFFF_FFFF); wr(GPIO + 32'h2C, 32'h0000_00FF); wr(GPIO + 32'h2C, 32'h0);
        wr(GPIO + 32'h34, 32'hFFFF_FFFF); wr(GPIO + 32'h34, 32'h0000_00FF); wr(GPIO + 32'h34, 32'h0);
        chk(GPIO + 32'h34, 32'hFFFF_FFFF, 32'hFFFF_FFFF, "GPIO LOW_IP shows the level again after a write");

        // interrupt: rising edge on pin 16 with RISE_IE[16]
        wr(GPIO + 32'h18, 32'h0001_0000); clk(2);
        expect_true(env.irq_vif.gpio_intr === 1'b0, "GPIOIntr low before the edge");
        gpio_seq.drive_pattern(32'h0001_0000, 32'hFFFF_FFFF, 4); clk(4);
        expect_true(env.irq_vif.gpio_intr === 1'b1, "GPIOIntr on a rising edge with RISE_IE");
        wr(GPIO + 32'h1C, 32'h0001_0000); clk(2);
        expect_true(env.irq_vif.gpio_intr === 1'b0, "GPIOIntr cleared by W1C of RISE_IP");
        // restore
        gpio_seq.drive_pattern(32'h0000_0000, 32'hFFFF_FFFF, 2);
        foreach (rw_regs[r]) wr(GPIO + rw_regs[r], 32'h0);
        wr(GPIO + 32'h1C, 32'hFFFF_FFFF); wr(GPIO + 32'h24, 32'hFFFF_FFFF);
    endtask

    // -------------------------------------------------------------------------
    // 4. CLINT
    // -------------------------------------------------------------------------
    task test_clint();
        bit [31:0] t;
        `uvm_info("TEST", "--- CLINT ---", UVM_LOW)
        wr(CLINT + 32'h0, 32'h1); chk(CLINT + 32'h0, 32'h1, 32'hFFFF_FFFF, "CLINT MSIP = 1"); clk(2);
        expect_true(env.irq_vif.msw_int === 1'b1, "MSwInt follows MSIP");
        wr(CLINT + 32'h0, 32'hFFFF_FFFE); chk(CLINT + 32'h0, 32'h0, 32'hFFFF_FFFF, "CLINT MSIP only bit 0"); clk(2);
        expect_true(env.irq_vif.msw_int === 1'b0, "MSwInt cleared");

        wr(CLINT + 32'h4000, 32'hA5A5_5A5A); chk(CLINT + 32'h4000, 32'hA5A5_5A5A, 32'hFFFF_FFFF, "MTIMECMP r/w");
        wr(CLINT + 32'h4004, 32'h5A5A_A5A5); chk(CLINT + 32'h4004, 32'h5A5A_A5A5, 32'hFFFF_FFFF, "MTIMECMPH r/w");
        wr(CLINT + 32'h4000, 32'hFFFF_FFFF);
        wr(CLINT + 32'h4000, 32'h0000_0000, 4'b0100);
        chk(CLINT + 32'h4000, 32'hFF00_FFFF, 32'hFFFF_FFFF, "MTIMECMP byte strobe 0100");
        wr(CLINT + 32'h4000, 32'h8000_0000); chk(CLINT + 32'h4000, 32'h8000_0000, 32'hFFFF_FFFF, "MTIMECMP r/w 2");

        // MTIME is writable and keeps counting
        wr(CLINT + 32'hBFFC, 32'h0000_0005); chk(CLINT + 32'hBFFC, 32'h5, 32'hFFFF_FFFF, "MTIMEH r/w");
        wr(CLINT + 32'hBFFC, 32'h0);
        wr(CLINT + 32'hBFF8, 32'h0);
        wr(CLINT + 32'hBFF8, 32'h0000_1000); rd(CLINT + 32'hBFF8, t);
        expect_true(t >= 32'h1000 && t < 32'h1100, $sformatf("MTIME written then counting (0x%08h)", t));

        // timer interrupt: MTIME >= MTIMECMP
        wr(CLINT + 32'h4004, 32'hFFFF_FFFF); wr(CLINT + 32'h4000, 32'h0); clk(2);
        expect_true(env.irq_vif.mtimer_int === 1'b0, "no timer interrupt while MTIMECMPH is max");
        wr(CLINT + 32'h4004, 32'h0); clk(2);
        expect_true(env.irq_vif.mtimer_int === 1'b1, "timer interrupt when MTIME >= MTIMECMP");
        wr(CLINT + 32'h4004, 32'h1); clk(2);
        expect_true(env.irq_vif.mtimer_int === 1'b0, "timer interrupt cleared by a later MTIMECMP");
        wr(CLINT + 32'h4000, 32'hFFFF_FFFF); wr(CLINT + 32'h4004, 32'hFFFF_FFFF);
    endtask

    // -------------------------------------------------------------------------
    // 5. PLIC
    // -------------------------------------------------------------------------
    task test_plic();
        bit [31:0] prio_off[4] = '{32'h4, 32'h8, 32'hC, 32'h10};
        `uvm_info("TEST", "--- PLIC ---", UVM_LOW)
        foreach (prio_off[s_]) for (int p = 0; p < 8; p++) begin
            wr(PLIC + prio_off[s_], {29'h1FFF_FFFF, p[2:0]});
            chk(PLIC + prio_off[s_], p, 32'hFFFF_FFFF, $sformatf("PLIC priority source %0d = %0d", s_ + 1, p));
        end
        wr(PLIC + 32'h2000, 32'h1F); chk(PLIC + 32'h2000, 32'h1F, 32'hFFFF_FFFF, "PLIC ENABLE all");
        wr(PLIC + 32'h2000, 32'h0A); chk(PLIC + 32'h2000, 32'h0A, 32'hFFFF_FFFF, "PLIC ENABLE 0x0A");
        wr(PLIC + 32'h2000, 32'hFFFF_FFE0); chk(PLIC + 32'h2000, 32'h0, 32'hFFFF_FFFF, "PLIC ENABLE only bits 4:0");
        for (int t = 0; t < 8; t++) begin
            wr(PLIC + 32'h20_0000, t); chk(PLIC + 32'h20_0000, t, 32'hFFFF_FFFF, $sformatf("PLIC THRESHOLD = %0d", t));
        end
        wr(PLIC + 32'h1000, 32'hFFFF_FFFF);   chk(PLIC + 32'h1000, 32'h0, 32'hFFFF_FFFF, "PLIC PENDING is read-only");
        wr(PLIC + 32'h20_0004, 32'h2);        chk(PLIC + 32'h20_0004, 32'h0, 32'hFFFF_FFFF, "PLIC CLAIM write has no effect");

        // routing: GPIO level-low interrupt (inputs disabled -> LOW_IP all ones) on source 2
        wr(PLIC + 32'h8, 32'd3); wr(PLIC + 32'h2000, 32'h04); wr(PLIC + 32'h20_0000, 32'd0);
        wr(GPIO + 32'h30, 32'h0000_0001); clk(4);
        chk(PLIC + 32'h1000, 32'h4, 32'h1E, "PLIC PENDING shows the GPIO source");
        chk(PLIC + 32'h20_0004, 32'd2, 32'hFFFF_FFFF, "PLIC CLAIM = 2 (GPIO)");
        expect_true(env.irq_vif.mext_int === 1'b1, "MExtInt asserted for an enabled source above threshold");
        wr(PLIC + 32'h20_0000, 32'd3); clk(4);
        chk(PLIC + 32'h20_0004, 32'd0, 32'hFFFF_FFFF, "PLIC CLAIM = 0 when priority <= threshold");
        expect_true(env.irq_vif.mext_int === 1'b0, "MExtInt masked by the threshold");
        wr(PLIC + 32'h20_0000, 32'd2); clk(4);
        expect_true(env.irq_vif.mext_int === 1'b1, "MExtInt again with threshold below priority");
        wr(PLIC + 32'h2000, 32'h0); clk(4);
        expect_true(env.irq_vif.mext_int === 1'b0, "MExtInt off when the source is disabled");
        // restore
        wr(GPIO + 32'h30, 32'h0);
        foreach (prio_off[s_]) wr(PLIC + prio_off[s_], 32'd1);
        wr(PLIC + 32'h20_0000, 32'd0);
    endtask

    // -------------------------------------------------------------------------
    // 6. UART (R17: 16550 register layout, 8N1 TX / RX only: no FIFOs, no modem registers)
    // -------------------------------------------------------------------------
    task test_uart();
        bit [7:0] fcr[5] = '{8'h00, 8'h07, 8'h41, 8'h81, 8'hC1};
        `uvm_info("TEST", "--- UART ---", UVM_LOW)
        // every LCR value: only DLAB (bit 7) is kept, the format always reads 8N1 (0x03)
        for (int v = 0; v < 256; v++) begin
            wr8(UART + 3, v[7:0]);
            chk8(UART + 3, {v[7], 7'h03}, 8'hFF, $sformatf("UART LCR written 0x%02h", v));
        end
        // divisor latch (DLAB = 1)
        wr8(UART + 3, 8'h83);
        wr8(UART + 0, 8'h00); chk8(UART + 0, 8'h00, 8'hFF, "UART DLL = 0x00");
        wr8(UART + 0, 8'h05); chk8(UART + 0, 8'h05, 8'hFF, "UART DLL = 0x05");
        wr8(UART + 0, 8'h80); chk8(UART + 0, 8'h80, 8'hFF, "UART DLL = 0x80");
        wr8(UART + 1, 8'h00); chk8(UART + 1, 8'h00, 8'hFF, "UART DLM = 0x00");
        wr8(UART + 1, 8'h01); chk8(UART + 1, 8'h01, 8'hFF, "UART DLM = 0x01");
        wr8(UART + 3, 8'h03);
        chk8(UART + 1, 8'h00, 8'h0F, "UART IER unchanged by DLM writes");
        // IER (DLAB = 0): bits 1:0 only; ETBEI raises the interrupt while THR is empty
        for (int v = 0; v < 16; v++) begin
            wr8(UART + 1, v[7:0]);
            chk8(UART + 1, v[7:0] & 8'h03, 8'hFF, $sformatf("UART IER written 0x%0h", v));
            clk(2);
            expect_true(env.irq_vif.uart_intr === v[1], $sformatf("UART INTR = IER.ETBEI (IER 0x%0h)", v));
        end
        wr8(UART + 1, 8'h00);
        // FCR writes are ignored (no FIFOs); IIR keeps reporting "no interrupt pending"
        foreach (fcr[i]) begin
            wr8(UART + 2, fcr[i]);
            chk8(UART + 2, 8'h01, 8'h0F, $sformatf("UART IIR after FCR = 0x%02h", fcr[i]));
        end
        wr8(UART + 2, 8'h00);
        // MCR / MSR do not exist any more (no modem pins): writes ignored, read 0
        wr8(UART + 4, 8'h1F); chk8(UART + 4, 8'h00, 8'hFF, "UART MCR write ignored");
        wr8(UART + 4, 8'h0A); chk8(UART + 4, 8'h00, 8'hFF, "UART MCR write ignored");
        wr8(UART + 4, 8'h00); chk8(UART + 4, 8'h00, 8'hFF, "UART MCR reads 0");
        wr8(UART + 7, 8'h00); chk8(UART + 7, 8'h00, 8'hFF, "UART SCR = 0x00");
        wr8(UART + 7, 8'hFF); chk8(UART + 7, 8'hFF, 8'hFF, "UART SCR = 0xFF");
        wr8(UART + 7, 8'h5A); chk8(UART + 7, 8'h5A, 8'hFF, "UART SCR = 0x5A");
        wr8(UART + 5, 8'h00); chk8(UART + 5, 8'h60, 8'h60, "UART LSR is read-only");
        wr8(UART + 6, 8'hFF); chk8(UART + 6, 8'h00, 8'hFF, "UART MSR write ignored, reads 0");
        // transmit: control, printable and high bytes (set divisor = 1 for fast TX drain);
        // single holding register: back-to-back THR writes overwrite a waiting byte
        wr8(UART + 3, 8'h83); wr8(UART + 0, 8'h01); wr8(UART + 1, 8'h00); wr8(UART + 3, 8'h03);
        wr8(UART + 0, 8'h4F); wr8(UART + 0, 8'h4B); wr8(UART + 0, 8'h0A); wr8(UART + 0, 8'hC8);
        chk8(UART + 5, 8'h00, 8'h60, "UART LSR: transmitter busy after THR writes");
        begin
            bit [31:0] lsr_d;
            int tmo = 0;
            do begin
                rd(UART + 5, lsr_d);
                tmo++;
            end while (((lsr_d[7:0] & 8'h60) != 8'h60) && (tmo < 5000));
        end
        chk8(UART + 5, 8'h60, 8'h60, "UART LSR: transmitter empty after TX drain");
        chk8(UART + 0, 8'h00, 8'hFF, "UART RBR (no receive data)");
        wr8(UART + 7, 8'h00);
    endtask

    // -------------------------------------------------------------------------
    // 7. SPI
    // -------------------------------------------------------------------------
    task test_spi();
        bit [31:0] d;
        bit [11:0] divs[5] = '{12'd0, 12'd2, 12'd50, 12'd200, 12'hFFF};
        bit [1:0]  csm[4]  = '{2'd0, 2'd2, 2'd3, 2'd1};
        int        i;
        `uvm_info("TEST", "--- SPI ---", UVM_LOW)
        foreach (divs[k]) begin
            wr(SPI + 32'h00, divs[k]); chk(SPI + 32'h00, divs[k], 32'hFFFF_FFFF, $sformatf("SPI SCKDIV = %0d", divs[k]));
        end
        wr(SPI + 32'h00, 32'hFFFF_F123); chk(SPI + 32'h00, 32'h123, 32'hFFFF_FFFF, "SPI SCKDIV only bits 11:0");
        wr(SPI + 32'h00, 32'd3);
        // SCKMODE x CSMODE
        foreach (csm[c]) begin
            wr(SPI + 32'h18, csm[c]); chk(SPI + 32'h18, csm[c], 32'hFFFF_FFFF, $sformatf("SPI CSMODE = %0d", csm[c]));
            for (int m = 0; m < 4; m++) begin
                wr(SPI + 32'h04, m); chk(SPI + 32'h04, m, 32'hFFFF_FFFF, $sformatf("SPI SCKMODE = %0d (CSMODE %0d)", m, csm[c]));
            end
        end
        wr(SPI + 32'h04, 32'h0); wr(SPI + 32'h18, 32'h0);
        for (int c = 0; c < 4; c++) begin
            wr(SPI + 32'h10, c); chk(SPI + 32'h10, c, 32'hFFFF_FFFF, $sformatf("SPI CSID = %0d", c));
        end
        wr(SPI + 32'h10, 32'h0);
        wr(SPI + 32'h14, 32'hE); chk(SPI + 32'h14, 32'hE, 32'hFFFF_FFFF, "SPI CSDEF = 0xE");
        wr(SPI + 32'h14, 32'h0); chk(SPI + 32'h14, 32'h0, 32'hFFFF_FFFF, "SPI CSDEF = 0x0");
        wr(SPI + 32'h14, 32'hFFFF_FFFF); chk(SPI + 32'h14, 32'hF, 32'hFFFF_FFFF, "SPI CSDEF only bits 3:0");
        // delays: fields [7:0] and [23:16]
        wr(SPI + 32'h28, 32'h0000_0000); chk(SPI + 32'h28, 32'h0000_0000, 32'hFFFF_FFFF, "SPI DELAY0 = 0");
        wr(SPI + 32'h28, 32'h00FF_0002); chk(SPI + 32'h28, 32'h00FF_0002, 32'hFFFF_FFFF, "SPI DELAY0 = 0x00FF_0002");
        wr(SPI + 32'h28, 32'hFFFF_FFFF); chk(SPI + 32'h28, 32'h00FF_00FF, 32'hFFFF_FFFF, "SPI DELAY0 only its fields");
        wr(SPI + 32'h28, 32'h0001_0001);
        wr(SPI + 32'h2C, 32'h0000_0000); chk(SPI + 32'h2C, 32'h0000_0000, 32'hFFFF_FFFF, "SPI DELAY1 = 0");
        wr(SPI + 32'h2C, 32'h0002_00FF); chk(SPI + 32'h2C, 32'h0002_00FF, 32'hFFFF_FFFF, "SPI DELAY1 = 0x0002_00FF");
        wr(SPI + 32'h2C, 32'h0001_0001); chk(SPI + 32'h2C, 32'h0001_0001, 32'hFFFF_FFFF, "SPI DELAY1 = 0x0001_0001");
        wr(SPI + 32'h2C, 32'h0000_0001);
        // FMT: length [19:16], endianness [2]
        for (int l = 0; l < 10; l++) for (int e = 0; e < 2; e++) begin
            wr(SPI + 32'h40, (l << 16) | (e << 2));
            chk(SPI + 32'h40, (l << 16) | (e << 2), 32'hFFFF_FFFF, $sformatf("SPI FMT len %0d endian %0d", l, e));
        end
        wr(SPI + 32'h40, 32'h0008_0000);
        for (int m = 0; m < 8; m++) begin
            wr(SPI + 32'h50, m); chk(SPI + 32'h50, m, 32'hFFFF_FFFF, $sformatf("SPI TXMARK = %0d", m));
            wr(SPI + 32'h54, m); chk(SPI + 32'h54, m, 32'hFFFF_FFFF, $sformatf("SPI RXMARK = %0d", m));
        end
        wr(SPI + 32'h50, 32'h0); wr(SPI + 32'h54, 32'h0);
        for (int m = 0; m < 4; m++) begin
            wr(SPI + 32'h70, m); chk(SPI + 32'h70, m, 32'hFFFF_FFFF, $sformatf("SPI IE = %0d", m));
        end
        wr(SPI + 32'h70, 32'h0);
        // TX watermark: TX FIFO empty (0 entries) < TXMARK = 1 -> IP[0]; with IE[0] -> SPIIntr
        wr(SPI + 32'h50, 32'd1); clk(2);
        chk(SPI + 32'h74, 32'h1, 32'h3, "SPI IP.txwm with TXMARK = 1 and an empty TX FIFO");
        wr(SPI + 32'h70, 32'h1); clk(2);
        expect_true(env.irq_vif.spi_intr === 1'b1, "SPIIntr = IP & IE (txwm)");
        wr(SPI + 32'h70, 32'h0); clk(2);
        expect_true(env.irq_vif.spi_intr === 1'b0, "SPIIntr off with IE = 0");
        wr(SPI + 32'h50, 32'd0);
        wr(SPI + 32'h74, 32'h3); chk(SPI + 32'h74, 32'h0, 32'h3, "SPI IP is read-only");
        // TX -> RX: 3 frames to CS0, RX watermark (count > RXMARK = 2) when all 3 are in
        wr(SPI + 32'h54, 32'd2);
        wr(SPI + 32'h48, 32'h0000_0000); wr(SPI + 32'h48, 32'h0000_00FF); wr(SPI + 32'h48, 32'h0000_005A);
        i = 0;
        do begin rd(SPI + 32'h74, d); i++; end while (!d[1] && i < 3000);
        expect_true(d[1] === 1'b1, $sformatf("SPI IP.rxwm after 3 frames (%0d polls)", i));
        for (int k = 0; k < 3; k++) chk(SPI + 32'h4C, 32'h0, 32'h8000_0000, $sformatf("SPI RXDATA frame %0d present", k));
        chk(SPI + 32'h4C, 32'h8000_0000, 32'h8000_0000, "SPI RXDATA empty after 3 reads");
        chk(SPI + 32'h48, 32'h0, 32'h8000_0000, "SPI TXDATA: FIFO not full");
        wr(SPI + 32'h4C, 32'h0000_0012); chk(SPI + 32'h4C, 32'h8000_0000, 32'h8000_0000, "SPI RXDATA write ignored");
        wr(SPI + 32'h54, 32'd0);
    endtask

    virtual task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " SOC ALL-REGISTER TEST (6.2 / 6.3)                 ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)
        start_ahb();
        gpio_seq = gpio_base_seq::type_id::create("gpio_seq");
        gpio_seq.start(env.gpio_ag.sequencer);
        clk(5);

        check_reset_values("power-on");
        test_sysctrl();
        test_gpio();
        test_clint();
        test_plic();
        test_uart();
        test_spi();

        // Every register really resets: dirty them, system reset, check all reset values again
        wr(SYS + 32'h00, 32'h0000_0010); wr(SYS + 32'h04, 32'h8000_0000); wr(GPIO + 32'h0C, 32'hFFFF_FFFF);
        wr(PLIC + 32'h2000, 32'h1E); wr(SPI + 32'h00, 32'd77); wr8(UART + 7, 8'hA5); wr(CLINT + 32'h4000, 32'h0);
        `uvm_info("TEST", "--- System reset (test reset, 8 cycles) ---", UVM_LOW)
        rst_vif.pulse_reset(8);
        wait (!rst_vif.dut_reset);      // R12: SYSCTRL releases the system reset 2 + 16 clocks later
        clk(5);
        check_reset_values("after reset");

        summary("All-register test");
        #100;
        phase.drop_objection(this);
    endtask

endclass : soc_reg_all_test

`endif // SOC_REG_ALL_TEST_SV
