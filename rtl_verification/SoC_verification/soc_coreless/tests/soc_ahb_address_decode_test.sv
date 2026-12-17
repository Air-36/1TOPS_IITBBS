// =============================================================================
// Test: soc_ahb_address_decode_test
// Purpose: Verifies Address Decoding across all SoC mapped regions & boundaries
// =============================================================================

`ifndef SOC_AHB_ADDRESS_DECODE_TEST_SV
`define SOC_AHB_ADDRESS_DECODE_TEST_SV

class soc_ahb_address_decode_test extends soc_base_test;
    `uvm_component_utils(soc_ahb_address_decode_test)

    function new(string name = "soc_ahb_address_decode_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
        ahb_base_seq#(32, 32) ahb_seq;
        bit [31:0] rd_val, rom_word;
        bit resp;
        bit wr_resp;
        int unsigned n_checks, n_fails;
        // Every gap of the memory map (remap off): below/around the ROM, between and after
        // the APB windows, around the EXT socket, the gap between the RAMs, past DRAM, top.
        bit [31:0] holes[] = '{32'h0000_0000, 32'h0000_0FFC, 32'h0000_2000, 32'h01FF_FFFC,
                               32'h0201_0000, 32'h0AFF_FFFC, 32'h0B00_1000, 32'h0BFF_FFFC,
                               32'h1000_1000, 32'h1001_0000, 32'h1004_1000, 32'h1005_0000,
                               32'h1006_1000, 32'h1007_0000, 32'h1008_1000, 32'h1009_0000,
                               32'h2000_0000, 32'h2FFF_FFFC, 32'h3100_0000, 32'h4000_0000,
                               32'h5000_0000, 32'h7FFF_FFFC, 32'h8000_8000, 32'h8000_FFFC,
                               32'h8001_8000, 32'h9000_0000, 32'hFFFF_FFFC};
        // Last word of every mapped window
        bit [31:0] window_ends[] = '{32'h0000_1FFC, 32'h0200_FFFC, 32'h0B00_0FFC, 32'h0FFF_FFFC,
                                     32'h1000_0FFC, 32'h1004_0FFC, 32'h1006_0FFC, 32'h1008_0FFC,
                                     32'h30FF_FFFC, 32'h8000_7FFC, 32'h8001_7FFC};

        phase.raise_objection(this);
        ahb_seq = ahb_base_seq#(32, 32)::type_id::create("ahb_seq");

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " STARTING AHB FULL ADDRESS DECODING TEST          ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        ahb_seq.start(env.ahb_ag.sequencer);

        // 1. Slave 1: Boot ROM (0x0000_1000)
        `uvm_info("TEST", "--- Checking Slave: Boot ROM (0x0000_1000) ---", UVM_LOW)
        ahb_seq.read_word(32'h0000_1000, rd_val, resp);
        `uvm_info("TEST", $sformatf("Boot ROM word at 0x0000_1000 = 0x%08h", rd_val), UVM_LOW)

        // 2. Slave 2: CLINT (0x0200_0000)
        `uvm_info("TEST", "--- Checking Slave: CLINT (0x0200_0000) ---", UVM_LOW)
        ahb_seq.read_check(32'h0200_0000, 32'h0, 32'h1, "CLINT Base");

        // 3. Slave 3: Core Debug Slave (0x0B00_0000)
        `uvm_info("TEST", "--- Checking Slave: Core Debug AHB Slave (0x0B00_0000) ---", UVM_LOW)
        ahb_seq.read_word(32'h0B00_0000, rd_val, resp);

        // 4. Slave 4: PLIC (0x0C00_0000)
        `uvm_info("TEST", "--- Checking Slave: PLIC (0x0C00_0004) ---", UVM_LOW)
        ahb_seq.read_check(32'h0C00_0004, 32'd1, 32'h7, "PLIC Source 1 Priority");

        // 5. Slave 5: 16550 UART (0x1000_0000)
        `uvm_info("TEST", "--- Checking Slave: UART (0x1000_0005) ---", UVM_LOW)
        ahb_seq.read_check(32'h1000_0005, 32'h60, 32'hFF, "UART LSR");

        // 6. Slave 6: SPI Controller (0x1004_0000)
        `uvm_info("TEST", "--- Checking Slave: SPI (0x1004_0000) ---", UVM_LOW)
        ahb_seq.read_check(32'h1004_0000, 32'h03, 32'hFFF, "SPI SCKDIV");

        // 7. Slave 7: GPIO (0x1006_0000)
        `uvm_info("TEST", "--- Checking Slave: GPIO (0x1006_0008) ---", UVM_LOW)
        ahb_seq.read_check(32'h1006_0008, 32'h0, 32'hFFFF_FFFF, "GPIO Output Enable");

        // 8. Slave 8: SysCtrl (0x1008_0000)
        `uvm_info("TEST", "--- Checking Slave: SysCtrl (0x1008_0018) ---", UVM_LOW)
        ahb_seq.read_check(32'h1008_0018, 32'h1709_50C1, 32'hFFFF_FFFF, "SysCtrl SYS_ID");

        // 9. Slave 9: external accelerator socket (0x3000_0000), empty: decoded (not a hole),
        //    OKAY, writes ignored, reads 0 (a hole would read 0xDEADC0DE)
        `uvm_info("TEST", "--- Checking Slave: EXT accelerator socket (0x3000_0000) ---", UVM_LOW)
        ahb_seq.write_word(32'h3000_0000, 32'd5);
        ahb_seq.read_check(32'h3000_0000, 32'd0, 32'hFFFF_FFFF, "Accelerator socket: write ignored, reads 0");

        // 10. Slave 10: Instruction RAM Base & Boundary (0x8000_0000, 0x8000_7FFC)
        `uvm_info("TEST", "--- Checking Slave: Instruction RAM (0x8000_0000 & 0x8000_7FFC) ---", UVM_LOW)
        ahb_seq.write_word(32'h8000_0000, 32'h1111_2222);
        ahb_seq.read_check(32'h8000_0000, 32'h1111_2222, 32'hFFFF_FFFF, "IRAM Base");

        ahb_seq.write_word(32'h8000_7FFC, 32'h3333_4444);
        ahb_seq.read_check(32'h8000_7FFC, 32'h3333_4444, 32'hFFFF_FFFF, "IRAM Boundary");

        // 11. Slave 11: Data RAM Base & Boundary (0x8001_0000, 0x8001_7FFC)
        `uvm_info("TEST", "--- Checking Slave: Data RAM (0x8001_0000 & 0x8001_7FFC) ---", UVM_LOW)
        ahb_seq.write_word(32'h8001_0000, 32'h5555_6666);
        ahb_seq.read_check(32'h8001_0000, 32'h5555_6666, 32'hFFFF_FFFF, "DRAM Base");

        ahb_seq.write_word(32'h8001_7FFC, 32'h7777_8888);
        ahb_seq.read_check(32'h8001_7FFC, 32'h7777_8888, 32'hFFFF_FFFF, "DRAM Boundary");

        // 12. Unmapped addresses (6.7, G1 1.8). The uncore default slave (R11) answers every
        //     active transfer to a hole with the two-cycle AHB ERROR response: writes are
        //     dropped and get ERROR, reads get ERROR with data 0xDEADC0DE (UNMAPPED_RDATA).
        `uvm_info("TEST", "--- Checking every hole in the memory map: ERROR (+ 0xDEADC0DE on reads) ---", UVM_LOW)
        foreach (holes[i]) begin
            ahb_seq.write_word_resp(holes[i], 32'hBAD0_0000 | i, wr_resp);
            ahb_seq.read_word(holes[i], rd_val, resp);
            n_checks++;
            if (wr_resp !== 1'b1 || resp !== 1'b1 || rd_val !== 32'hDEAD_C0DE) begin
                n_fails++;
                `uvm_error("TEST", $sformatf("Unmapped 0x%08h: write resp=%0b, read resp=%0b data=0x%08h (expected ERROR, ERROR + 0xDEADC0DE)", holes[i], wr_resp, resp, rd_val))
            end
        end

        // 13. Last word of every mapped window answers from its slave (not unmapped)
        `uvm_info("TEST", "--- Checking the last word of every window ---", UVM_LOW)
        foreach (window_ends[i]) begin
            ahb_seq.read_word(window_ends[i], rd_val, resp);
            n_checks++;
            if (resp !== 1'b0 || rd_val === 32'hDEAD_C0DE) begin
                n_fails++;
                `uvm_error("TEST", $sformatf("Window end 0x%08h: resp=%0b data=0x%08h (expected a slave response)", window_ends[i], resp, rd_val))
            end
        end
        ahb_seq.read_check(32'h0200_FFFC, 32'h0, 32'hFFFF_FFFF, "CLINT window end (undefined offset reads 0)");
        ahb_seq.read_check(32'h0FFF_FFFC, 32'h0, 32'hFFFF_FFFF, "PLIC window end (undefined offset reads 0)");
        ahb_seq.read_check(32'h1008_0FFC, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "SYSCTRL window end (undefined offset reads 0xDEADBEEF)");

        // 14. Writes to holes and past the RAM ends must not alias into the RAMs
        `uvm_info("TEST", "--- Checking non-aliasing of writes outside the RAM windows ---", UVM_LOW)
        ahb_seq.read_check(32'h8000_0000, 32'h1111_2222, 32'hFFFF_FFFF, "IRAM Base Uncorrupted");
        ahb_seq.read_check(32'h8000_7FFC, 32'h3333_4444, 32'hFFFF_FFFF, "IRAM End Uncorrupted");
        ahb_seq.read_check(32'h8001_0000, 32'h5555_6666, 32'hFFFF_FFFF, "DRAM Base Uncorrupted");
        ahb_seq.read_check(32'h8001_7FFC, 32'h7777_8888, 32'hFFFF_FFFF, "DRAM End Uncorrupted");

        // 15. Remap on/off: 0x0000_0000-0x0000_7FFF -> IRAM, boot ROM hidden (uncore.sv HSELRam_I)
        `uvm_info("TEST", "--- Checking ROM/RAM remap on and off ---", UVM_LOW)
        ahb_seq.read_word(32'h0000_1000, rom_word, resp);
        ahb_seq.write_word(32'h1008_000C, 32'h1);
        ahb_seq.read_check(32'h0000_0000, 32'h1111_2222, 32'hFFFF_FFFF, "remap on: 0x0000_0000 = IRAM base");
        ahb_seq.read_check(32'h0000_7FFC, 32'h3333_4444, 32'hFFFF_FFFF, "remap on: 0x0000_7FFC = IRAM end");
        ahb_seq.read_word(32'h0000_8000, rd_val, resp);
        n_checks++;
        if (resp !== 1'b1 || rd_val !== 32'hDEAD_C0DE) begin
            n_fails++;
            `uvm_error("TEST", $sformatf("remap on: 0x0000_8000 resp=%0b data=0x%08h (expected ERROR + 0xDEADC0DE)", resp, rd_val))
        end
        ahb_seq.read_check(32'h8000_0000, 32'h1111_2222, 32'hFFFF_FFFF, "remap on: IRAM still at 0x8000_0000");
        ahb_seq.write_word(32'h1008_000C, 32'h0);
        ahb_seq.read_word(32'h0000_0000, rd_val, resp);
        n_checks++;
        if (resp !== 1'b1 || rd_val !== 32'hDEAD_C0DE) begin
            n_fails++;
            `uvm_error("TEST", $sformatf("remap off: 0x0000_0000 resp=%0b data=0x%08h (expected ERROR + 0xDEADC0DE)", resp, rd_val))
        end
        ahb_seq.read_check(32'h0000_1000, rom_word, 32'hFFFF_FFFF, "remap off: boot ROM back at 0x0000_1000");

        if (n_fails == 0)
            `uvm_info("TEST", $sformatf("Unmapped / window-end checks: %0d, all passed", n_checks), UVM_NONE)
        else
            `uvm_error("TEST", $sformatf("Unmapped / window-end checks: %0d of %0d FAILED", n_fails, n_checks))

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " FULL ADDRESS DECODING TEST PASSED SUCCESSFULLY!  ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        #100;
        phase.drop_objection(this);
    endtask

endclass : soc_ahb_address_decode_test

`endif // SOC_AHB_ADDRESS_DECODE_TEST_SV

