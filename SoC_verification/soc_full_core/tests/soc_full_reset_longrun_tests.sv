// =============================================================================
// Tests: soc_full_reset_stress_test, soc_full_longrun_test
//
//  soc_full_reset_stress_test (checklist 6.14): the CPU runs a firmware image
//      (fw_nested_irq_stress: timer + software interrupts, memory traffic) and the SoC is
//      reset +RESETS=<n> times (default 8) at random points, 1..20 cycles long, a quarter of
//      them as back-to-back double resets. During each reset the testbench reloads the RAM
//      images, so every reset restarts the program from a clean image. After the last reset
//      the program must run to PASS. The AHB/APB protocol checkers and the liveness checker
//      run throughout; reset in the middle of bus wait states is covered by the
//      RAM_LATENCY build variant (make test_reset_stress_ws).
//
//  soc_full_longrun_test (checklist 6.18): fw_longrun_stress for about 10 M cycles
//      (+LONGRUN_ITERS=<n> to change), with continuous timer and software interrupts,
//      under soc_liveness_checker (bus never hangs, instructions keep retiring,
//      pending enabled interrupts are taken). Must end with PASS.
// =============================================================================

`ifndef SOC_FULL_RESET_LONGRUN_TESTS_SV
`define SOC_FULL_RESET_LONGRUN_TESTS_SV

class soc_full_reset_stress_test extends soc_full_base_test;
    `uvm_component_utils(soc_full_reset_stress_test)

    function new(string name = "soc_full_reset_stress_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
        int unsigned n_resets, expected;
        phase.raise_objection(this);
        if (!$value$plusargs("RESETS=%d", n_resets)) n_resets = 8;
        `uvm_info(get_name(), $sformatf("Full SoC reset stress: %0d resets while the CPU runs", n_resets), UVM_LOW)
        expected = 0;
        for (int r = 0; r < n_resets; r++) begin
            int unsigned delay = $urandom_range(200, 25000);
            int unsigned len   = $urandom_range(1, 20);
            bit          dbl   = ($urandom_range(0, 3) == 0);
            repeat (delay) @(posedge ctrl_vif.clk);
            `uvm_info(get_name(), $sformatf("reset %0d after %0d cycles (%0d cycles long%s), program %s",
                      r, delay, len, dbl ? ", double" : "", ctrl_vif.test_passed ? "had passed" : "running"), UVM_LOW)
            ctrl_vif.pulse_reset(len);
            expected++;
            if (dbl) begin
                repeat ($urandom_range(0, 6)) @(posedge ctrl_vif.clk);
                ctrl_vif.pulse_reset($urandom_range(1, 8));
                expected++;
            end
            if (ctrl_vif.test_failed)
                `uvm_error(get_name(), "program reported FAIL before a reset")
        end
        if (ctrl_vif.reset_count != expected)
            `uvm_error(get_name(), $sformatf("%0d resets counted, %0d expected", ctrl_vif.reset_count, expected))
        `uvm_info(get_name(), "Last reset done: the program must now run to PASS", UVM_LOW)
        wait_for_completion(400000);
        phase.drop_objection(this);
    endtask
endclass : soc_full_reset_stress_test

class soc_full_longrun_test extends soc_full_base_test;
    `uvm_component_utils(soc_full_longrun_test)

    function new(string name = "soc_full_longrun_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
        int unsigned max_cycles;
        longint unsigned t0;
        phase.raise_objection(this);
        if (!$value$plusargs("LONGRUN_MAX_CYCLES=%d", max_cycles)) max_cycles = 60_000_000;
        `uvm_info(get_name(), $sformatf("Long run (6.18): up to %0d cycles under the liveness checker", max_cycles), UVM_LOW)
        t0 = $time;
        wait_for_completion(max_cycles);
        `uvm_info(get_name(), $sformatf("Long run finished after %0d cycles", ($time - t0) / 10), UVM_LOW)
        phase.drop_objection(this);
    endtask
endclass : soc_full_longrun_test

`endif
