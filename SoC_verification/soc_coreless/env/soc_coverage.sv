// =============================================================================
// Component: soc_coverage
// Purpose: Functional Coverage Collector for Coreless SoC Integration
// =============================================================================

`ifndef SOC_COVERAGE_SV
`define SOC_COVERAGE_SV

class soc_coverage extends uvm_subscriber #(ahb_transfer#(32, 32));
    `uvm_component_utils(soc_coverage)

    ahb_transfer#(32, 32) curr_tr;

    // Address region of a transfer (remap off). UNMAPPED covers every hole in the map (6.7):
    // an access there gets the AHB ERROR response (R11), reads with data 0xDEADC0DE.
    typedef enum {REG_BOOTROM, REG_CLINT, REG_COREDBG, REG_PLIC, REG_UART, REG_SPI, REG_GPIO,
                  REG_SYSCTRL, REG_EXT, REG_IRAM, REG_DRAM, REG_UNMAPPED} region_e;
    region_e curr_region;
    bit      curr_unmapped_ok;   // unmapped access answered ERROR (reads: + 0xDEADC0DE)

    static function region_e classify(bit [31:0] a);
        if (a inside {[32'h0000_1000 : 32'h0000_1FFF]}) return REG_BOOTROM;
        if (a inside {[32'h0200_0000 : 32'h0200_FFFF]}) return REG_CLINT;
        if (a inside {[32'h0B00_0000 : 32'h0B00_0FFF]}) return REG_COREDBG;
        if (a inside {[32'h0C00_0000 : 32'h0FFF_FFFF]}) return REG_PLIC;
        if (a inside {[32'h1000_0000 : 32'h1000_0FFF]}) return REG_UART;
        if (a inside {[32'h1004_0000 : 32'h1004_0FFF]}) return REG_SPI;
        if (a inside {[32'h1006_0000 : 32'h1006_0FFF]}) return REG_GPIO;
        if (a inside {[32'h1008_0000 : 32'h1008_0FFF]}) return REG_SYSCTRL;
        if (a inside {[32'h3000_0000 : 32'h30FF_FFFF]}) return REG_EXT;
        if (a inside {[32'h8000_0000 : 32'h8000_7FFF]}) return REG_IRAM;
        if (a inside {[32'h8001_0000 : 32'h8001_7FFF]}) return REG_DRAM;
        return REG_UNMAPPED;
    endfunction

    covergroup soc_bus_cg;
        // 1. Slave Address Decode Coverage
        cp_slave_target: coverpoint curr_tr.addr {
            bins boot_rom    = {[32'h0000_1000 : 32'h0000_1FFF]};
            bins clint       = {[32'h0200_0000 : 32'h0200_FFFF]};
            bins core_dbg    = {[32'h0B00_0000 : 32'h0B00_0FFF]};
            bins plic        = {[32'h0C00_0000 : 32'h0FFF_FFFF]};
            bins uart        = {[32'h1000_0000 : 32'h1000_0FFF]};
            bins spi         = {[32'h1004_0000 : 32'h1004_0FFF]};
            bins gpio        = {[32'h1006_0000 : 32'h1006_0FFF]};
            bins sysctrl     = {[32'h1008_0000 : 32'h1008_0FFF]};
            bins ext_socket  = {[32'h3000_0000 : 32'h30FF_FFFF]};
            bins ram_instr   = {[32'h8000_0000 : 32'h8000_7FFF]};
            bins ram_data    = {[32'h8001_0000 : 32'h8001_7FFF]};
        }

        // 2. Access Direction
        cp_rw: coverpoint curr_tr.write {
            bins read  = {1'b0};
            bins write = {1'b1};
        }

        // 3. Transfer Size
        cp_size: coverpoint curr_tr.size {
            bins byte_sz = {ahb_transfer#(32, 32)::SZ_BYTE};
            bins half_sz = {ahb_transfer#(32, 32)::SZ_HALFWORD};
            bins word_sz = {ahb_transfer#(32, 32)::SZ_WORD};
        }

        // 4. Cross Coverage: Target Slave x Read/Write
        cross_slave_rw: cross cp_slave_target, cp_rw;

        // 5. Region incl. unmapped holes (6.7), crossed with direction
        cp_region: coverpoint curr_region;
        cross_region_rw: cross cp_region, cp_rw;

        // 6. Unmapped accesses answered with the AHB ERROR response (R11), reads and writes
        cp_unmapped_err: coverpoint curr_unmapped_ok iff (curr_region == REG_UNMAPPED) {
            bins error_resp = {1'b1};
        }
        cross_unmapped_rw: cross cp_unmapped_err, cp_rw;

    endgroup

    function new(string name, uvm_component parent);
        super.new(name, parent);
        soc_bus_cg = new();
    endfunction

    virtual function void write(ahb_transfer#(32, 32) t);
        curr_tr          = t;
        curr_region      = classify(t.addr);
        curr_unmapped_ok = (t.resp == 1'b1) && (t.write || t.rdata == 32'hDEAD_C0DE);
        soc_bus_cg.sample();
    endfunction

    virtual function void report_phase(uvm_phase phase);
        super.report_phase(phase);
        `uvm_info("SOC_COV", $sformatf("Overall SoC Bus Functional Coverage: %0.2f%%", soc_bus_cg.get_inst_coverage()), UVM_LOW)
    endfunction

endclass : soc_coverage

`endif // SOC_COVERAGE_SV

