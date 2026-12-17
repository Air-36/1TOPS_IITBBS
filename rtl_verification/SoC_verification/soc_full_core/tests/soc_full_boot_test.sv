// =============================================================================
// Class: soc_full_boot_test
// Purpose: Verifies synthesizable Boot ROM execution with both SPI stream kinds
//          ([test] and [ext boot ROM][test]); R12: no boot pin, the stream decides the flow
// =============================================================================

`ifndef SOC_FULL_BOOT_TEST_SV
`define SOC_FULL_BOOT_TEST_SV

class soc_full_boot_test extends soc_full_base_test;
    `uvm_component_utils(soc_full_boot_test)

    function new(string name = "soc_full_boot_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
        int max_cycles;
        phase.raise_objection(this);
        `uvm_info(get_name(), "Starting Full SoC Boot ROM Bring-Up Test...", UVM_LOW)

        if (ctrl_vif.boot_ext_rom) begin
            env.cov.sample_boot(2'd1); // SPI boot, stream with the external boot ROM
            `uvm_info(get_name(), "Testing stream [ext ROM][test] -> second-stage ROM at 0x8000_7C00 -> test", UVM_LOW)
        end else begin
            env.cov.sample_boot(2'd0); // SPI boot, test image only
            `uvm_info(get_name(), "Testing stream [test] -> loader copies it to RAM -> test", UVM_LOW)
        end

        // The generated boot ROM pulls a make_image.py stream from the SPI partner at
        // 100 MHz / (2 * (SCKDIV 99 + 1)) = 500 kHz, about 200 cycles per bit:
        // mode0.bin (248 B) needs ~0.4 M cycles, mode1.bin (620 B) ~1 M cycles.
        // boot_e2e.S then writes 0x600DB007 to 0x8001_4000 (see cpu_exec_monitor).
        if (!$value$plusargs("BOOT_MAX_CYCLES=%d", max_cycles)) max_cycles = 3_000_000;
        wait_for_completion(max_cycles);

        `uvm_info(get_name(), "Completed Full SoC Boot ROM Test.", UVM_LOW)
        phase.drop_objection(this);
    endtask

endclass : soc_full_boot_test

`endif

