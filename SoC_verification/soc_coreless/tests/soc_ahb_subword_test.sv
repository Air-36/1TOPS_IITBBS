// =============================================================================
// Test: soc_ahb_subword_test
// Purpose: Verifies Subword HWSTRB Byte/Halfword Lane Isolation & UART Byte Access
// =============================================================================

`ifndef SOC_AHB_SUBWORD_TEST_SV
`define SOC_AHB_SUBWORD_TEST_SV

class soc_ahb_subword_test extends soc_base_test;
    `uvm_component_utils(soc_ahb_subword_test)

    function new(string name = "soc_ahb_subword_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
        ahb_base_seq#(32, 32) ahb_seq;
        ahb_transfer#(32, 32) tr;
        bit [31:0] half_addrs[5] = '{
            32'h0200_4000, // CLINT MTIMECMP
            32'h0200_4004, // CLINT MTIMECMPH
            32'h0200_BFF8, // CLINT MTIME
            32'h0200_BFFC, // CLINT MTIMEH
            32'h1008_0004  // SYSCTRL RESET_VEC
        };

        phase.raise_objection(this);
        ahb_seq = ahb_base_seq#(32, 32)::type_id::create("ahb_seq");

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " STARTING AHB SUBWORD / HWSTRB BYTE-LANE TEST     ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        ahb_seq.start(env.ahb_ag.sequencer);

        // 1. DRAM Byte-Lane Isolation (0x8001_0010)
        ahb_seq.write_word(32'h8001_0010, 32'hAABB_CCDD);
        ahb_seq.write_word(32'h8001_0010, 32'h0000_0011, 4'b0001);
        ahb_seq.read_check(32'h8001_0010, 32'hAABB_CC11, 32'hFFFF_FFFF, "DRAM Byte 0 strb");

        ahb_seq.write_word(32'h8001_0010, 32'h0000_2200, 4'b0010);
        ahb_seq.read_check(32'h8001_0010, 32'hAABB_2211, 32'hFFFF_FFFF, "DRAM Byte 1 strb");

        ahb_seq.write_word(32'h8001_0010, 32'h0033_0000, 4'b0100);
        ahb_seq.read_check(32'h8001_0010, 32'hAA33_2211, 32'hFFFF_FFFF, "DRAM Byte 2 strb");

        ahb_seq.write_word(32'h8001_0010, 32'h4400_0000, 4'b1000);
        ahb_seq.read_check(32'h8001_0010, 32'h4433_2211, 32'hFFFF_FFFF, "DRAM Byte 3 strb");

        // 2. IRAM Halfword-Lane Isolation (0x8000_0010)
        ahb_seq.write_word(32'h8000_0010, 32'h1234_5678);
        ahb_seq.write_word(32'h8000_0010, 32'h0000_BEEF, 4'b0011);
        ahb_seq.read_check(32'h8000_0010, 32'h1234_BEEF, 32'hFFFF_FFFF, "IRAM Low Halfword strb");

        ahb_seq.write_word(32'h8000_0010, 32'hDEAD_0000, 4'b1100);
        ahb_seq.read_check(32'h8000_0010, 32'hDEAD_BEEF, 32'hFFFF_FFFF, "IRAM High Halfword strb");

        // 3. 16550 UART 8-bit Scratchpad Access (0x1000_0007)
        // uart_apb reads/writes 8-bit registers on PWDATA[7:0]/PRDATA[7:0]
        tr = ahb_transfer#(32, 32)::type_id::create("uart_wr");
        ahb_seq.start_item(tr);
        tr.addr  = 32'h1000_0007;
        tr.data  = 32'h5A5A_5A5A;
        tr.strb  = 4'b1000;
        tr.write = 1'b1;
        tr.trans = ahb_transfer#(32, 32)::TR_NONSEQ;
        tr.size  = ahb_transfer#(32, 32)::SZ_BYTE;
        tr.burst = ahb_transfer#(32, 32)::BURST_SINGLE;
        ahb_seq.finish_item(tr);

        tr = ahb_transfer#(32, 32)::type_id::create("uart_rd");
        ahb_seq.start_item(tr);
        tr.addr  = 32'h1000_0007;
        tr.write = 1'b0;
        tr.trans = ahb_transfer#(32, 32)::TR_NONSEQ;
        tr.size  = ahb_transfer#(32, 32)::SZ_BYTE;
        tr.burst = ahb_transfer#(32, 32)::BURST_SINGLE;
        ahb_seq.finish_item(tr);
        if (tr.rdata[7:0] !== 8'h5A) begin
            `uvm_error("TEST", $sformatf("UART SCR byte read mismatch: got 0x%02h exp 0x5A (full=0x%08h)", tr.rdata[7:0], tr.rdata))
        end

        // 4. Halfword-Lane (SZ_HALF) APB Accesses: CLINT (MTIMECMP/MTIME) & SYSCTRL (RESET_VEC)
        // Covers soc_bus_cg::cp_size.half_sz, uncore_cov::cg_strb <apb,h0>/<apb,h1>,
        // clint_cov::cg_wr partial strobes, and sysctrl_apb byte-strobed RESET_VEC.
        foreach (half_addrs[idx]) begin
            // Lower halfword (h0: strb = 4'b0011)
            tr = ahb_transfer#(32, 32)::type_id::create("apb_h0_wr");
            ahb_seq.start_item(tr);
            tr.addr  = half_addrs[idx];
            tr.data  = 32'h0000_1234;
            tr.strb  = 4'b0011;
            tr.write = 1'b1;
            tr.trans = ahb_transfer#(32, 32)::TR_NONSEQ;
            tr.size  = ahb_transfer#(32, 32)::SZ_HALFWORD;
            tr.burst = ahb_transfer#(32, 32)::BURST_SINGLE;
            ahb_seq.finish_item(tr);

            // Upper halfword (h1: strb = 4'b1100)
            tr = ahb_transfer#(32, 32)::type_id::create("apb_h1_wr");
            ahb_seq.start_item(tr);
            tr.addr  = half_addrs[idx] + 32'h2;
            tr.data  = 32'h5678_0000;
            tr.strb  = 4'b1100;
            tr.write = 1'b1;
            tr.trans = ahb_transfer#(32, 32)::TR_NONSEQ;
            tr.size  = ahb_transfer#(32, 32)::SZ_HALFWORD;
            tr.burst = ahb_transfer#(32, 32)::BURST_SINGLE;
            ahb_seq.finish_item(tr);
        end
        // Halfword read from SYSCTRL RESET_VEC
        tr = ahb_transfer#(32, 32)::type_id::create("apb_h_rd");
        ahb_seq.start_item(tr);
        tr.addr  = 32'h1008_0004;
        tr.write = 1'b0;
        tr.trans = ahb_transfer#(32, 32)::TR_NONSEQ;
        tr.size  = ahb_transfer#(32, 32)::SZ_HALFWORD;
        tr.burst = ahb_transfer#(32, 32)::BURST_SINGLE;
        ahb_seq.finish_item(tr);
        // Restore CLINT MTIMECMPH and SYSCTRL RESET_VEC
        ahb_seq.write_word(32'h0200_4004, 32'hFFFF_FFFF);
        ahb_seq.write_word(32'h1008_0004, 32'h0000_1000);

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " AHB SUBWORD / HWSTRB BYTE-LANE TEST PASSED!      ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        #100;
        phase.drop_objection(this);
    endtask

endclass : soc_ahb_subword_test

`endif // SOC_AHB_SUBWORD_TEST_SV
