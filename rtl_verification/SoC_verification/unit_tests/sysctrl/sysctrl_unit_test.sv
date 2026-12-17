// =============================================================================
// Test: sysctrl_unit_test
// Purpose: UVM Test for System Control Block (SysCtrl)
// =============================================================================

`ifndef SYSCTRL_UNIT_TEST_SV
`define SYSCTRL_UNIT_TEST_SV

class sysctrl_unit_test extends uvm_test;
    `uvm_component_utils(sysctrl_unit_test)

    sysctrl_unit_env env;

    localparam [7:0] REG_RESET_CTRL  = 8'h00;
    localparam [7:0] REG_RESET_VEC   = 8'h04;
    localparam [7:0] REG_REMAP_CTRL  = 8'h0C;
    localparam [7:0] REG_SYS_ID      = 8'h18;
    // R12: 0x08 BOOT_STATUS, 0x10 CLK_CTRL, 0x14 SCRATCHPAD removed -> read 0xDEAD_BEEF

    localparam [31:0] SYS_ID_VAL     = 32'h1709_50C1;

    function new(string name = "sysctrl_unit_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = sysctrl_unit_env::type_id::create("env", this);
    endfunction

    virtual task run_phase(uvm_phase phase);
        apb_base_seq#(32, 32) apb_seq;

        phase.raise_objection(this);
        apb_seq = apb_base_seq#(32, 32)::type_id::create("apb_seq");

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " STARTING SYSCTRL IP UNIT TESTBENCH                ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        apb_seq.start(env.apb_ag.sequencer);

        // Phase 1: Read-Only System ID Check
        `uvm_info("TEST", "--- Phase 1: Checking Read-Only SYS_ID ---", UVM_LOW)
        apb_seq.read_check(REG_SYS_ID, SYS_ID_VAL, 32'hFFFF_FFFF, "SYS_ID");

        // Try writing to SYS_ID and verify it is RO
        apb_seq.write(REG_SYS_ID, 32'hDEAD_BEEF);
        apb_seq.read_check(REG_SYS_ID, SYS_ID_VAL, 32'hFFFF_FFFF, "SYS_ID should remain unchanged");

        // Phase 2: RESET_CTRL reset value and W1C cause flag
        `uvm_info("TEST", "--- Phase 2: RESET_CTRL reset value / POR flag ---", UVM_LOW)
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0010, 32'hFFFF_FFFF, "RESET_CTRL reset value (POR=1)");
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0010);   // W1C the POR flag
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0000, 32'hFFFF_FFFF, "POR flag cleared");

        // Phase 3: Programmable Reset Vector
        `uvm_info("TEST", "--- Phase 3: Programmable Reset Vector Test ---", UVM_LOW)
        apb_seq.read_check(REG_RESET_VEC, 32'h0000_1000, 32'hFFFF_FFFF, "Default Reset Vector");
        apb_seq.write(REG_RESET_VEC, 32'h8000_0000);
        apb_seq.read_check(REG_RESET_VEC, 32'h8000_0000, 32'hFFFF_FFFF, "Updated Reset Vector");

        // Phase 4: Remap Control
        `uvm_info("TEST", "--- Phase 4: ROM/RAM Remap Control Test ---", UVM_LOW)
        apb_seq.read_check(REG_REMAP_CTRL, 32'h0, 32'h1, "Default Remap Disabled");
        apb_seq.write(REG_REMAP_CTRL, 32'h1);
        apb_seq.read_check(REG_REMAP_CTRL, 32'h1, 32'h1, "Remap Enabled");

        // Phase 5: peripheral reset (RW) and soft core reset (self-clearing 16-cycle pulse)
        `uvm_info("TEST", "--- Phase 5: Peripheral / soft core reset ---", UVM_LOW)
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0002);
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0002, 32'h0000_0003, "PERIPH_RST held");
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0000);
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0000, 32'h0000_0003, "PERIPH_RST released");
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0001);
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0001, 32'h0000_0001, "CORE_RST pulse running");
        #400;                                            // > 16 PCLK cycles (20 ns period)
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0000, 32'h0000_0001, "CORE_RST pulse self-cleared");

        // Phase 6: removed registers decode as unmapped
        `uvm_info("TEST", "--- Phase 6: Removed offsets read 0xDEAD_BEEF ---", UVM_LOW)
        apb_seq.write(8'h14, 32'hCAFE_BABE);
        apb_seq.read_check(8'h08, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "0x08 (was BOOT_STATUS)");
        apb_seq.read_check(8'h10, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "0x10 (was CLK_CTRL)");
        apb_seq.read_check(8'h14, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "0x14 (was SCRATCHPAD)");

        // Phase 7: Byte-strobed RESET_VEC, Debugger Core Reset W1C & DbgBoot clear
        `uvm_info("TEST", "--- Phase 7: Byte-strobed RESET_VEC & Debugger Core Reset ---", UVM_LOW)
        apb_seq.write(REG_RESET_VEC, 32'h0000_00AA, 4'b0001);
        apb_seq.write(REG_RESET_VEC, 32'h0000_BB00, 4'b0010);
        apb_seq.write(REG_RESET_VEC, 32'h00CC_0000, 4'b0100);
        apb_seq.write(REG_RESET_VEC, 32'hDD00_0000, 4'b1000);
        apb_seq.read_check(REG_RESET_VEC, 32'hDDCC_BBAA, 32'hFFFF_FFFF, "Byte-strobed RESET_VEC");

        // Pulse debugger core reset, verify DBG flag & W1C, then clear core_boot_dbg via soft reset
        @(negedge tb_sysctrl_unit.clk);
        tb_sysctrl_unit.dbg_core_rst = 1'b1;
        @(negedge tb_sysctrl_unit.clk);
        tb_sysctrl_unit.dbg_core_rst = 1'b0;
        if (tb_sysctrl_unit.dut.core_boot_dbg_o !== 1'b1)
            `uvm_error("TEST", "debugger core reset: DbgBoot not set")
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0020, 32'h0000_0020, "DBG reset flag set");
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0020); // W1C DBG flag -> cp_w1c_dbg
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0000, 32'h0000_0020, "DBG reset flag cleared");
        if (tb_sysctrl_unit.dut.core_boot_dbg_o !== 1'b1)
            `uvm_error("TEST", "W1C of the DBG flag must not clear DbgBoot (only a soft core reset does)")
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0001); // soft core reset clears core_boot_dbg -> cp_dbgboot_clr
        repeat (2) @(posedge tb_sysctrl_unit.clk);    // core_rst_n_q is registered: one clock after the write
        #1;
        if (tb_sysctrl_unit.dut.core_boot_dbg_o !== 1'b0)
            `uvm_error("TEST", "debugger reset then soft core reset: DbgBoot not cleared")
        if (tb_sysctrl_unit.dut.core_rst_n_o !== 1'b0)
            `uvm_error("TEST", "soft core reset after a debugger reset: core reset not asserted")
        #400;
        if (tb_sysctrl_unit.dut.core_rst_n_o !== 1'b1 || tb_sysctrl_unit.dut.core_boot_dbg_o !== 1'b0)
            `uvm_error("TEST", "after the soft reset pulse: core must be released with DbgBoot = 0")

        // ---------------------------------------------------------------------
        // Phase 8 (functional coverage closure, sysctrl_cov): soft reset re-triggered while
        // its pulse runs, soft and debugger core reset in the same cycle, RESET_CTRL written
        // without byte lane 0, DFT test mode (resets follow the pad)
        // ---------------------------------------------------------------------
        `uvm_info("TEST", "--- Phase 8: Reset corners and test mode ---", UVM_LOW)
        // 8a. re-trigger: the second write lands inside the 16-cycle pulse and extends it
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0001);
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0001);
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0001, 32'h0000_0001, "CORE_RST pulse running after re-trigger");
        #400;
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0000, 32'h0000_0001, "CORE_RST pulse ended");
        // 8b. RESET_CTRL written without byte lane 0: no soft reset, no peripheral reset
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0003, 4'b1110);
        apb_seq.read_check(REG_RESET_CTRL, 32'h0000_0000, 32'h0000_0003, "RESET_CTRL write without lane 0 ignored");
        // 8c. soft core reset and debugger core reset in the same cycle: DbgBoot is set
        fork
            apb_seq.write(REG_RESET_CTRL, 32'h0000_0001);
            begin
                wait (tb_sysctrl_unit.dut.apb_wr === 1'b1);
                tb_sysctrl_unit.dbg_core_rst = 1'b1;
                @(posedge tb_sysctrl_unit.clk);
                #1 tb_sysctrl_unit.dbg_core_rst = 1'b0;
            end
        join
        #20;
        if (tb_sysctrl_unit.dut.core_boot_dbg_o !== 1'b1)
            `uvm_error("TEST", "simultaneous soft + debugger reset: DbgBoot not set")
        #400;
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0020);     // clear the DBG flag
        apb_seq.write(REG_RESET_CTRL, 32'h0000_0001);     // soft reset clears DbgBoot again
        #400;
        // 8d. DFT test mode: every reset output follows the pad reset (last: it resets the block)
        @(negedge tb_sysctrl_unit.clk);
        tb_sysctrl_unit.test_mode = 1'b1;
        #60;
        tb_sysctrl_unit.rst_n = 1'b0;
        #60;
        if (tb_sysctrl_unit.dut.core_rst_n_o !== 1'b0 || tb_sysctrl_unit.dut.periph_rst_n_o !== 1'b0)
            `uvm_error("TEST", "test mode: resets do not follow the pad reset (asserted)")
        tb_sysctrl_unit.rst_n = 1'b1;
        #60;
        if (tb_sysctrl_unit.dut.core_rst_n_o !== 1'b1 || tb_sysctrl_unit.dut.periph_rst_n_o !== 1'b1)
            `uvm_error("TEST", "test mode: resets do not follow the pad reset (released)")
        @(negedge tb_sysctrl_unit.clk);
        tb_sysctrl_unit.test_mode = 1'b0;
        #1000;                                            // system reset re-synchronised (18 cycles)

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " SYSCTRL IP UNIT VERIFICATION PASSED SUCCESSFULLY!", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        #100;
        phase.drop_objection(this);
    endtask

endclass : sysctrl_unit_test

`endif // SYSCTRL_UNIT_TEST_SV

