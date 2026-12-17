// =============================================================================
// Class: soc_check_test_base
// Purpose: Common helpers for the self-checking coreless tests added for the
//          G6 sign-off items (6.3 registers, 6.7 decode, 6.14 reset/wait stress,
//          6.18 long random run): counted read/compare checks, byte-lane writes
//          for the 16550 UART, clock waits and the test-reset handle.
// =============================================================================

`ifndef SOC_TEST_HELPERS_SV
`define SOC_TEST_HELPERS_SV

class soc_check_test_base extends soc_base_test;
    `uvm_component_utils(soc_check_test_base)

    ahb_base_seq#(32, 32) s;
    virtual soc_rst_if    rst_vif;
    int unsigned          n_checks, n_fails;

    function new(string name = "soc_check_test_base", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        if (!uvm_config_db#(virtual soc_rst_if)::get(this, "", "rst_ctl_vif", rst_vif))
            `uvm_fatal(get_name(), "rst_ctl_vif not found in uvm_config_db")
    endfunction

    // Create and start the AHB helper sequence (call once at the start of run_phase)
    task start_ahb();
        s = ahb_base_seq#(32, 32)::type_id::create("s");
        s.start(env.ahb_ag.sequencer);
    endtask

    task clk(int unsigned n = 1);
        repeat (n) @(posedge env.ahb_vif.HCLK);
    endtask

    task wr(bit [31:0] a, bit [31:0] d, bit [3:0] strb = 4'hF);
        s.write_word(a, d, strb);
    endtask

    task rd(bit [31:0] a, output bit [31:0] d);
        bit resp;
        s.read_word(a, d, resp);
        if (resp !== 1'b0) begin
            n_fails++;
            `uvm_error("CHK", $sformatf("ERROR response reading 0x%08h", a))
        end
    endtask

    // Counted check of a read value (masked)
    task chk(bit [31:0] a, bit [31:0] exp, bit [31:0] mask, string desc);
        bit [31:0] d;
        rd(a, d);
        expect_eq(d & mask, exp & mask, $sformatf("%s [0x%08h] read 0x%08h", desc, a, d));
    endtask

    // R11: counted check that an unmapped address answers with the AHB ERROR response
    // (uncore default slave); the read data during the response is 0xDEADC0DE.
    task chk_err(bit [31:0] a, string desc);
        bit [31:0] d;
        bit        resp;
        s.read_word(a, d, resp);
        n_checks++;
        if (resp !== 1'b1 || d !== 32'hDEAD_C0DE) begin
            n_fails++;
            `uvm_error("CHK", $sformatf("FAIL %s [0x%08h]: resp=%0b data=0x%08h (expected ERROR + 0xDEADC0DE)", desc, a, resp, d))
        end else begin
            `uvm_info("CHK", $sformatf("ok   %s [0x%08h] ERROR", desc, a), UVM_HIGH)
        end
    endtask

    function void expect_eq(bit [31:0] got, bit [31:0] exp, string desc);
        n_checks++;
        if (got !== exp) begin
            n_fails++;
            `uvm_error("CHK", $sformatf("FAIL %s: got 0x%08h, expected 0x%08h", desc, got, exp))
        end else begin
            `uvm_info("CHK", $sformatf("ok   %s", desc), UVM_HIGH)
        end
    endfunction

    function void expect_true(bit cond, string desc);
        n_checks++;
        if (!cond) begin
            n_fails++;
            `uvm_error("CHK", $sformatf("FAIL %s", desc))
        end else begin
            `uvm_info("CHK", $sformatf("ok   %s", desc), UVM_HIGH)
        end
    endfunction

    // 16550 UART: byte registers at byte offsets; data is replicated on all byte lanes, as a
    // RISC-V sb does, so the APB slave sees it on PWDATA[7:0].
    task wr8(bit [31:0] a, bit [7:0] b);
        s.write_word(a, {4{b}});
    endtask

    task chk8(bit [31:0] a, bit [7:0] exp, bit [7:0] mask, string desc);
        bit [31:0] d;
        rd(a, d);
        expect_eq({24'd0, d[7:0] & mask}, {24'd0, exp & mask}, $sformatf("%s [0x%08h] read 0x%02h", desc, a, d[7:0]));
    endtask

    function void summary(string what);
        if (n_fails == 0)
            `uvm_info("TEST", $sformatf("%s: %0d checks, all passed", what, n_checks), UVM_NONE)
        else
            `uvm_error("TEST", $sformatf("%s: %0d of %0d checks FAILED", what, n_fails, n_checks))
    endfunction

endclass : soc_check_test_base

`endif // SOC_TEST_HELPERS_SV
