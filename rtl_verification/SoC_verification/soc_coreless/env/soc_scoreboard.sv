// =============================================================================
// Component: soc_scoreboard
// Purpose: Multi-port Scoreboard for Coreless SoC Integration Verification
// =============================================================================

`ifndef SOC_SCOREBOARD_SV
`define SOC_SCOREBOARD_SV

`uvm_analysis_imp_decl(_ahb)
`uvm_analysis_imp_decl(_gpio)
`uvm_analysis_imp_decl(_irq)

class soc_scoreboard extends uvm_scoreboard;
    `uvm_component_utils(soc_scoreboard)

    uvm_analysis_imp_ahb  #(ahb_transfer#(32, 32), soc_scoreboard) ahb_export;
    uvm_analysis_imp_gpio #(gpio_item,             soc_scoreboard) gpio_export;
    uvm_analysis_imp_irq  #(irq_item,              soc_scoreboard) irq_export;

    int total_ahb_trans   = 0;
    int total_gpio_events = 0;
    int total_irq_events  = 0;
    int error_count       = 0;
    int unmapped_err_resp = 0;   // R11: ERROR responses from the uncore default slave (expected)

    // Shadow memory for data RAM (0x8001_0000 - 0x8001_7FFF)
    bit [31:0] shadow_dram [bit [31:0]];
    bit [3:0]  shadow_known [bit [31:0]];   // which bytes of each shadow word have been written

    // Optional test-reset awareness (6.14). A transfer that overlaps a system reset has an
    // undefined result (the slave selects are reset), so transfers completing in reset or just
    // after it are not checked, and the shadow is dropped after every reset.
    virtual soc_rst_if rst_vif;
    int unsigned       seen_resets = 0;
    int                skipped_in_reset = 0;

    function new(string name, uvm_component parent);
        super.new(name, parent);
        ahb_export  = new("ahb_export", this);
        gpio_export = new("gpio_export", this);
        irq_export  = new("irq_export", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        void'(uvm_config_db#(virtual soc_rst_if)::get(this, "", "rst_ctl_vif", rst_vif));
    endfunction

    virtual function void write_ahb(ahb_transfer#(32, 32) tr);
        total_ahb_trans++;

        if (rst_vif != null) begin
            if (rst_vif.reset_count != seen_resets) begin
                shadow_dram.delete();
                shadow_known.delete();
                seen_resets = rst_vif.reset_count;
            end
            if (rst_vif.unsettled()) begin
                // a write that straddles a reset may or may not have landed: forget that word
                if (tr.write) begin
                    shadow_dram.delete({tr.addr[31:2], 2'b00});
                    shadow_known.delete({tr.addr[31:2], 2'b00});
                end
                skipped_in_reset++;
                return;
            end
        end

        // Track DRAM write/read integrity (respecting HWSTRB byte enables). Only bytes
        // written since the start (or the last reset) are known and compared.
        if (tr.addr >= 32'h8001_0000 && tr.addr < 32'h8001_8000) begin
            bit [31:0] word_addr = {tr.addr[31:2], 2'b00};
            if (tr.write) begin
                bit [31:0] cur  = shadow_dram.exists(word_addr)  ? shadow_dram[word_addr]  : 32'h0;
                bit [3:0]  know = shadow_known.exists(word_addr) ? shadow_known[word_addr] : 4'h0;
                for (int b = 0; b < 4; b++) begin
                    if (tr.strb[b]) begin
                        cur[8*b +: 8] = tr.data[8*b +: 8];
                        know[b] = 1'b1;
                    end
                end
                shadow_dram[word_addr]  = cur;
                shadow_known[word_addr] = know;
            end else if (shadow_dram.exists(word_addr)) begin
                bit [31:0] m = {{8{shadow_known[word_addr][3]}}, {8{shadow_known[word_addr][2]}},
                                {8{shadow_known[word_addr][1]}}, {8{shadow_known[word_addr][0]}}};
                if ((tr.rdata & m) !== (shadow_dram[word_addr] & m)) begin
                    `uvm_error("SCB_DRAM_MISMATCH",
                               $sformatf("[DRAM 0x%08h] Read: 0x%08h != Expected: 0x%08h (known bytes %b)",
                                         word_addr, tr.rdata, shadow_dram[word_addr], shadow_known[word_addr]))
                    error_count++;
                end
            end
        end

        // Bus response errors (R11): the uncore default slave answers every unmapped address
        // with ERROR, which the tests use on purpose. An ERROR from a mapped window is a bug.
        if (tr.resp == 1'b1) begin
            if (is_mapped(tr.addr)) begin
                error_count++;
                `uvm_error("SCB_AHB_ERROR_RESP", $sformatf("AHB transfer to mapped address 0x%08h received ERROR response", tr.addr))
            end else begin
                unmapped_err_resp++;
            end
        end
    endfunction

    virtual function void write_gpio(gpio_item item);
        total_gpio_events++;
    endfunction

    virtual function void write_irq(irq_item item);
        total_irq_events++;
    endfunction

    // Mapped windows (remap off), same map as soc_coverage::classify and uncore.sv
    static function bit is_mapped(bit [31:0] a);
        return (a inside {[32'h0000_1000 : 32'h0000_1FFF], [32'h0200_0000 : 32'h0200_FFFF],
                          [32'h0B00_0000 : 32'h0B00_0FFF], [32'h0C00_0000 : 32'h0FFF_FFFF],
                          [32'h1000_0000 : 32'h1000_0FFF], [32'h1004_0000 : 32'h1004_0FFF],
                          [32'h1006_0000 : 32'h1006_0FFF], [32'h1008_0000 : 32'h1008_0FFF],
                          [32'h3000_0000 : 32'h30FF_FFFF], [32'h8000_0000 : 32'h8000_7FFF],
                          [32'h8001_0000 : 32'h8001_7FFF]});
    endfunction

    virtual function void report_phase(uvm_phase phase);
        super.report_phase(phase);
        `uvm_info("SOC_SCB_REPORT", "==================================================", UVM_LOW)
        `uvm_info("SOC_SCB_REPORT", $sformatf(" Total AHB Bus Transfers Monitored: %0d", total_ahb_trans), UVM_LOW)
        `uvm_info("SOC_SCB_REPORT", $sformatf(" Total GPIO Pin Events Monitored:   %0d", total_gpio_events), UVM_LOW)
        `uvm_info("SOC_SCB_REPORT", $sformatf(" Total Interrupt Events Monitored:  %0d", total_irq_events), UVM_LOW)
        `uvm_info("SOC_SCB_REPORT", $sformatf(" Transfers skipped around resets:   %0d", skipped_in_reset), UVM_LOW)
        `uvm_info("SOC_SCB_REPORT", $sformatf(" ERROR responses from unmapped:     %0d", unmapped_err_resp), UVM_LOW)
        `uvm_info("SOC_SCB_REPORT", $sformatf(" Total Scoreboard Errors:           %0d", error_count), UVM_LOW)
        `uvm_info("SOC_SCB_REPORT", "==================================================", UVM_LOW)
    endfunction

endclass : soc_scoreboard

`endif // SOC_SCOREBOARD_SV

