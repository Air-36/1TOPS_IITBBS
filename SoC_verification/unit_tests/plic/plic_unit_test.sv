// =============================================================================
// Test: plic_unit_test
// Purpose: UVM Test for Platform-Level Interrupt Controller (PLIC) Routing & Priority
// =============================================================================

`ifndef PLIC_UNIT_TEST_SV
`define PLIC_UNIT_TEST_SV

class plic_unit_test extends uvm_test;
    `uvm_component_utils(plic_unit_test)

    plic_unit_env env;

    localparam [23:0] PLIC_PRIORITY_SRC1 = 24'h000004; // UART
    localparam [23:0] PLIC_PRIORITY_SRC2 = 24'h000008; // GPIO
    localparam [23:0] PLIC_PRIORITY_SRC3 = 24'h00000C; // SPI
    localparam [23:0] PLIC_PRIORITY_SRC4 = 24'h000010; // SDC
    localparam [23:0] PLIC_PENDING       = 24'h001000;
    localparam [23:0] PLIC_ENABLE        = 24'h002000;
    localparam [23:0] PLIC_THRESHOLD     = 24'h200000;
    localparam [23:0] PLIC_CLAIM         = 24'h200004;

    function new(string name = "plic_unit_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = plic_unit_env::type_id::create("env", this);
    endfunction

    virtual task run_phase(uvm_phase phase);
        apb_base_seq#(32, 32) apb_seq;
        bit [31:0] rd_data;
        bit slverr;

        phase.raise_objection(this);
        apb_seq = apb_base_seq#(32, 32)::type_id::create("apb_seq");

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " STARTING PLIC IP UNIT TESTBENCH (IRQ & PRIORITY) ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        apb_seq.start(env.apb_ag.sequencer);

        // ---------------------------------------------------------------------
        // Phase 1: Reset Values Check
        // ---------------------------------------------------------------------
        `uvm_info("TEST", "--- Phase 1: Checking Reset Values ---", UVM_LOW)
        apb_seq.read_check(PLIC_PRIORITY_SRC1, 32'd1, 32'h7, "Reset Prio UART");
        apb_seq.read_check(PLIC_PRIORITY_SRC2, 32'd1, 32'h7, "Reset Prio GPIO");
        apb_seq.read_check(PLIC_ENABLE,        32'd0, 32'h1F, "Reset Enables");
        apb_seq.read_check(PLIC_THRESHOLD,     32'd0, 32'h7, "Reset Threshold");
        apb_seq.read_check(PLIC_CLAIM,         32'd0, 32'h7, "Reset Claim ID");

        if (env.irq_vif.mext_int !== 1'b0) begin
            `uvm_error("TEST", "MExtInt asserted at reset!")
        end else begin
            `uvm_info("TEST", "MExtInt is 0 at reset as expected.", UVM_LOW)
        end

        // ---------------------------------------------------------------------
        // Phase 2: Masking / Disabled Interrupt Check
        // ---------------------------------------------------------------------
        `uvm_info("TEST", "--- Phase 2: Interrupt Masking Test ---", UVM_LOW)
        // Assert GPIOIntr while enables = 0
        @(negedge tb_plic_unit.clk);
        env.irq_vif.gpio_intr = 1'b1;
        #40;
        if (env.irq_vif.mext_int !== 1'b0) begin
            `uvm_error("TEST", "MExtInt asserted when interrupt source was disabled!")
        end else begin
            `uvm_info("TEST", "MExtInt correctly stayed 0 when source was disabled.", UVM_LOW)
        end

        // Read PLIC_PENDING: bit 2 must be 1 even though disabled
        apb_seq.read_check(PLIC_PENDING, 32'h0000_0004, 32'h0000_0004, "PLIC_PENDING bit 2");

        // ---------------------------------------------------------------------
        // Phase 3: Single Interrupt Enable & Claim
        // ---------------------------------------------------------------------
        `uvm_info("TEST", "--- Phase 3: Single Interrupt Enable & Claim Test ---", UVM_LOW)
        // Enable GPIO (source 2)
        apb_seq.write(PLIC_ENABLE, 32'h0000_0004);
        #40;
        if (env.irq_vif.mext_int !== 1'b1) begin
            `uvm_error("TEST", "MExtInt did NOT assert after enabling GPIO interrupt!")
        end else begin
            `uvm_info("TEST", "MExtInt successfully ASSERTED for GPIO interrupt!", UVM_LOW)
        end

        // Read PLIC_CLAIM to verify claimed interrupt is source 2 (GPIO)
        apb_seq.read_check(PLIC_CLAIM, 32'd2, 32'h7, "Claimed Interrupt ID == 2 (GPIO)");

        // Deassert GPIOIntr
        @(negedge tb_plic_unit.clk);
        env.irq_vif.gpio_intr = 1'b0;
        #40;
        if (env.irq_vif.mext_int !== 1'b0) begin
            `uvm_error("TEST", "MExtInt did not deassert when GPIOIntr was cleared!")
        end else begin
            `uvm_info("TEST", "MExtInt successfully DEASSERTED after peripheral event cleared!", UVM_LOW)
        end

        // ---------------------------------------------------------------------
        // Phase 4: Priority Arbitration (Multiple Simultaneous Interrupts)
        // ---------------------------------------------------------------------
        `uvm_info("TEST", "--- Phase 4: Priority Arbitration Test ---", UVM_LOW)
        // Enable both UART (source 1) and GPIO (source 2)
        apb_seq.write(PLIC_ENABLE, 32'h0000_0006);
        // Set UART priority = 2, GPIO priority = 5
        apb_seq.write(PLIC_PRIORITY_SRC1, 32'd2);
        apb_seq.write(PLIC_PRIORITY_SRC2, 32'd5);

        // Assert both UART and GPIO interrupts simultaneously
        @(negedge tb_plic_unit.clk);
        env.irq_vif.uart_intr = 1'b1;
        env.irq_vif.gpio_intr = 1'b1;
        #40;

        if (env.irq_vif.mext_int !== 1'b1) begin
            `uvm_error("TEST", "MExtInt did not assert for simultaneous interrupts!")
        end

        // Claim must return GPIO (source 2) because priority 5 > 2
        apb_seq.read_check(PLIC_CLAIM, 32'd2, 32'h7, "Priority Winner: GPIO (prio 5 > 2)");

        // Now change UART priority to 6 (higher than GPIO's 5)
        apb_seq.write(PLIC_PRIORITY_SRC1, 32'd6);
        #40;

        // Claim must now return UART (source 1) because priority 6 > 5
        apb_seq.read_check(PLIC_CLAIM, 32'd1, 32'h7, "Priority Winner: UART (prio 6 > 5)");

        // ---------------------------------------------------------------------
        // Phase 5: Threshold Filtering
        // ---------------------------------------------------------------------
        `uvm_info("TEST", "--- Phase 5: Threshold Filtering Test ---", UVM_LOW)
        // Set threshold = 6. Since UART is 6 (not > 6) and GPIO is 5 (not > 6), both are masked!
        apb_seq.write(PLIC_THRESHOLD, 32'd6);
        #40;
        if (env.irq_vif.mext_int !== 1'b0) begin
            `uvm_error("TEST", "MExtInt was NOT masked by PLIC threshold = 6!")
        end else begin
            `uvm_info("TEST", "MExtInt correctly MASKED by PLIC threshold = 6!", UVM_LOW)
        end

        // Lower threshold = 5: UART (prio 6 > 5) should pass through
        apb_seq.write(PLIC_THRESHOLD, 32'd5);
        #40;
        if (env.irq_vif.mext_int !== 1'b1) begin
            `uvm_error("TEST", "MExtInt did NOT unmask when threshold was lowered to 5!")
        end else begin
            `uvm_info("TEST", "MExtInt correctly UNMASKED when threshold lowered below priority!", UVM_LOW)
        end

        // Clean up
        @(negedge tb_plic_unit.clk);
        env.irq_vif.uart_intr = 1'b0;
        env.irq_vif.gpio_intr = 1'b0;
        #40;

        // ---------------------------------------------------------------------
        // Phase 6: UART-two win, SPI win, 3-Source Contention & Equal-Prio Tie
        // ---------------------------------------------------------------------
        `uvm_info("TEST", "--- Phase 6: 3-Source Arbitration, SPI Win, and Tie-Breaking ---", UVM_LOW)
        // 6a: Fresh rising transition with UART(6) > GPIO(5) -> <uart, two>
        @(negedge tb_plic_unit.clk);
        env.irq_vif.uart_intr = 1'b1;
        env.irq_vif.gpio_intr = 1'b1;
        #40;
        apb_seq.read_check(PLIC_CLAIM, 32'd1, 32'h7, "2-source winner: UART (prio 6 > 5)");
        @(negedge tb_plic_unit.clk);
        env.irq_vif.uart_intr = 1'b0;
        env.irq_vif.gpio_intr = 1'b0;
        #40;

        // 6b: Enable all 3 sources (UART=1, GPIO=2, SPI=3), SPI highest (prio 7)
        apb_seq.write(PLIC_THRESHOLD, 32'd0);
        apb_seq.write(PLIC_ENABLE, 32'h0000_000E);
        apb_seq.write(PLIC_PRIORITY_SRC1, 32'd2);
        apb_seq.write(PLIC_PRIORITY_SRC2, 32'd4);
        apb_seq.write(PLIC_PRIORITY_SRC3, 32'd7);
        @(negedge tb_plic_unit.clk);
        env.irq_vif.uart_intr = 1'b1;
        env.irq_vif.gpio_intr = 1'b1;
        env.irq_vif.spi_intr  = 1'b1;
        #40;
        apb_seq.read_check(PLIC_CLAIM, 32'd3, 32'h7, "3-source winner: SPI (prio 7)");

        // Clear all, then equal-priority tie: SRC1=3, SRC2=3, SRC3=3 -> lowest ID (UART=1) wins
        @(negedge tb_plic_unit.clk);
        env.irq_vif.uart_intr = 1'b0;
        env.irq_vif.gpio_intr = 1'b0;
        env.irq_vif.spi_intr  = 1'b0;
        #40;
        apb_seq.write(PLIC_PRIORITY_SRC1, 32'd3);
        apb_seq.write(PLIC_PRIORITY_SRC2, 32'd3);
        apb_seq.write(PLIC_PRIORITY_SRC3, 32'd3);
        @(negedge tb_plic_unit.clk);
        env.irq_vif.uart_intr = 1'b1;
        env.irq_vif.gpio_intr = 1'b1;
        env.irq_vif.spi_intr  = 1'b1;
        #40;
        apb_seq.read_check(PLIC_CLAIM, 32'd1, 32'h7, "Tie-break lowest ID: UART (id 1)");

        @(negedge tb_plic_unit.clk);
        env.irq_vif.uart_intr = 1'b0;
        env.irq_vif.gpio_intr = 1'b0;
        env.irq_vif.spi_intr  = 1'b0;
        #40;

        // ---------------------------------------------------------------------
        // Phase 7 (functional coverage closure, plic_cov): every source wins against 1..4
        // candidates (incl. source 4, the accelerator), masking by threshold / enable /
        // priority 0, priority and threshold value classes, enable on/off per source,
        // the register map and the MExtInt line. plic_cov checks every claim ID against
        // its reference arbiter; the claim reads are checked here as well.
        // ---------------------------------------------------------------------
        `uvm_info("TEST", "--- Phase 7: Arbitration sweep, enables, register map ---", UVM_LOW)
        begin
            bit [31:0] prio_addr[5] = '{32'h0, PLIC_PRIORITY_SRC1, PLIC_PRIORITY_SRC2,
                                        PLIC_PRIORITY_SRC3, PLIC_PRIORITY_SRC4};
            bit [31:0] regs[9] = '{PLIC_PRIORITY_SRC1, PLIC_PRIORITY_SRC2, PLIC_PRIORITY_SRC3,
                                   PLIC_PRIORITY_SRC4, PLIC_PENDING, PLIC_ENABLE, PLIC_THRESHOLD,
                                   PLIC_CLAIM, 32'h0000_0014};
            // 7a. enable each source on and off
            apb_seq.write(PLIC_ENABLE, 32'h0000_001E);
            apb_seq.write(PLIC_ENABLE, 32'h0000_0000);
            // 7b. winner w against n candidates: w gets priority 7, the others 1..3, threshold 0
            apb_seq.write(PLIC_THRESHOLD, 32'd0);
            apb_seq.write(PLIC_ENABLE, 32'h0000_001E);
            for (int w = 1; w <= 4; w++) begin
                for (int n = 1; n <= 4; n++) begin
                    bit [4:1] cand;
                    int       k;
                    cand = '0; cand[w] = 1'b1; k = 1;
                    for (int s = 1; s <= 4 && k < n; s++)
                        if (s != w) begin cand[s] = 1'b1; k++; end
                    for (int s = 1; s <= 4; s++)
                        apb_seq.write(prio_addr[s], (s == w) ? 32'd7 : s);
                    drive_sources(cand);
                    #40;
                    apb_seq.read_check(PLIC_CLAIM, w, 32'h7, $sformatf("winner %0d of %0d", w, n));
                    if (env.irq_vif.mext_int !== 1'b1) `uvm_error("TEST", "MExtInt low with a winner")
                    drive_sources(4'b0000);
                    #40;
                    if (env.irq_vif.mext_int !== 1'b0) `uvm_error("TEST", "MExtInt high with nothing pending")
                end
            end
            apb_seq.read_check(PLIC_CLAIM, 32'd0, 32'h7, "claim with nothing pending");
            // 7c. masking: by threshold (prio 3 <= threshold 4), by enable, by priority 0
            apb_seq.write(PLIC_PRIORITY_SRC1, 32'd3);
            apb_seq.write(PLIC_THRESHOLD, 32'd4);
            drive_sources(4'b0001);
            #40;
            apb_seq.read_check(PLIC_CLAIM, 32'd0, 32'h7, "masked by threshold");
            drive_sources(4'b0000);
            apb_seq.write(PLIC_THRESHOLD, 32'd0);
            apb_seq.write(PLIC_ENABLE, 32'h0000_0000);
            drive_sources(4'b0010);
            #40;
            apb_seq.read_check(PLIC_CLAIM, 32'd0, 32'h7, "masked by enable");
            drive_sources(4'b0000);
            apb_seq.write(PLIC_ENABLE, 32'h0000_001E);
            apb_seq.write(PLIC_PRIORITY_SRC3, 32'd0);
            drive_sources(4'b0100);
            #40;
            apb_seq.read_check(PLIC_CLAIM, 32'd0, 32'h7, "priority 0 never interrupts");
            drive_sources(4'b0000);
            // 7d. equal-priority tie between sources 2 and 4
            apb_seq.write(PLIC_PRIORITY_SRC2, 32'd5);
            apb_seq.write(PLIC_PRIORITY_SRC4, 32'd5);
            drive_sources(4'b1010);
            #40;
            apb_seq.read_check(PLIC_CLAIM, 32'd2, 32'h7, "tie 2/4: lowest ID");
            drive_sources(4'b0000);
            // 7e. priority classes 0 / mid / 7 per source, threshold classes 0 / mid / 7
            for (int s = 1; s <= 4; s++) begin
                apb_seq.write(prio_addr[s], 32'd0);
                apb_seq.write(prio_addr[s], 32'd4);
                apb_seq.write(prio_addr[s], 32'd7);
                apb_seq.read_check(prio_addr[s], 32'd7, 32'h7, "priority 7 kept");
            end
            apb_seq.write(PLIC_THRESHOLD, 32'd7);
            apb_seq.write(PLIC_THRESHOLD, 32'd3);
            apb_seq.write(PLIC_THRESHOLD, 32'd0);
            // 7f. register map: every register and a hole read; PENDING, CLAIM and the hole
            //     written (ignored: claim/complete is not implemented)
            foreach (regs[i]) apb_seq.read(regs[i], rd_data, slverr);
            apb_seq.write(PLIC_PENDING, 32'h0000_001E);
            apb_seq.write(PLIC_CLAIM,   32'h0000_0001);
            apb_seq.write(32'h0000_0014, 32'hFFFF_FFFF);
            apb_seq.read_check(PLIC_PENDING, 32'h0, 32'h1F, "PENDING is read-only");
            apb_seq.read_check(32'h0000_0014, 32'h0, 32'hFFFF_FFFF, "unmapped offset reads 0");
            apb_seq.write(PLIC_ENABLE, 32'h0000_0000);
        end

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " PLIC IP UNIT VERIFICATION PASSED SUCCESSFULLY!   ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        #100;
        phase.drop_objection(this);
    endtask

    // interrupt request lines of sources 1..4 (UART, GPIO, SPI, accelerator)
    task drive_sources(bit [4:1] p);
        env.irq_vif.uart_intr = p[1];
        env.irq_vif.gpio_intr = p[2];
        env.irq_vif.spi_intr  = p[3];
        env.irq_vif.sdc_intr  = p[4];
    endtask

endclass : plic_unit_test

`endif // PLIC_UNIT_TEST_SV

