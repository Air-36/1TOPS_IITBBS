// =============================================================================
// Class: soc_full_rconvcotm_test
// Purpose: Full SoC rconvcotm AHB Accelerator Integration, PLIC IRQ & Corners
// =============================================================================

`ifndef SOC_FULL_RCONVCOTM_TEST_SV
`define SOC_FULL_RCONVCOTM_TEST_SV

class soc_full_rconvcotm_test extends soc_full_base_test;
    `uvm_component_utils(soc_full_rconvcotm_test)

    function new(string name = "soc_full_rconvcotm_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
        virtual irq_if irq_vif;
        int sdc_rises = 0;
        int sdc_falls = 0;

        phase.raise_objection(this);
        `uvm_info(get_name(), "Starting Full SoC rconvcotm Integration, PLIC IRQ & Corner Test...", UVM_LOW)

        if (!uvm_config_db#(virtual irq_if)::get(this, "", "irq_vif", irq_vif)) begin
            `uvm_fatal(get_name(), "irq_vif not found in uvm_config_db")
        end

        fork
            begin : mon_sdc_irq
                bit prev = 1'b0;
                forever begin
                    @(posedge irq_vif.clk);
                    if (irq_vif.rst_n === 1'b1) begin
                        if (irq_vif.sdc_intr && !prev)  sdc_rises++;
                        if (!irq_vif.sdc_intr && prev)  sdc_falls++;
                        prev = irq_vif.sdc_intr;
                    end else begin
                        prev = 1'b0;
                    end
                end
            end
        join_none

        wait_for_completion(500000);
        disable mon_sdc_irq;

        // Expect 1 irq_error + 14 irq_result = 15 accelerator interrupt cycles
        `uvm_info(get_name(), $sformatf("Observed rconvcotm PLIC source-4 IRQ transitions: %0d rises, %0d falls",
                                        sdc_rises, sdc_falls), UVM_LOW)
        if (sdc_rises < 15 || sdc_falls < 15) begin
            `uvm_error(get_name(), $sformatf("Expected >=15 rconvcotm IRQ cycles, saw %0d rises / %0d falls",
                                             sdc_rises, sdc_falls))
        end

        `uvm_info(get_name(), "Completed Full SoC rconvcotm Integration Test.", UVM_LOW)
        phase.drop_objection(this);
    endtask

endclass : soc_full_rconvcotm_test

`endif
