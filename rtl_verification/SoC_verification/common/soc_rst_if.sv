// =============================================================================
// Interface: soc_rst_if
// Purpose: Test-controlled system reset for the coreless SoC testbench (6.14).
//          The testbench drives the DUT with  reset = power-on reset | test_reset.
//          Tests call pulse_reset() at any time, also while AHB traffic is running.
//          reset_count / last_release let checkers ignore transfers that straddle a
//          reset (their result is undefined by AHB: the slave select is reset).
// =============================================================================

`ifndef SOC_RST_IF_SV
`define SOC_RST_IF_SV

`timescale 1ns/1ps

interface soc_rst_if (input logic clk);
    logic        test_reset = 1'b0;   // driven by tests
    logic        dut_reset;           // driven by the testbench top (power-on | test reset)
    int unsigned reset_count = 0;     // test resets asserted so far
    realtime     last_release = 0;    // time the DUT reset was last released

    always @(posedge test_reset) reset_count++;
    always @(negedge dut_reset)  last_release = $realtime;

    // Assert the system reset for 'cycles' clock cycles (changes on the falling edge,
    // so it is asynchronous to nothing the DUT samples on the rising edge).
    task automatic pulse_reset(int unsigned cycles);
        @(negedge clk);
        test_reset = 1'b1;
        repeat (cycles) @(negedge clk);
        test_reset = 1'b0;
    endtask

    // 1 while the DUT is in reset, or within 'settle' after the release of a test reset
    // (the power-on reset needs no settle window: no transfer can straddle it)
    function automatic bit unsettled(realtime settle = 100ns);
        return dut_reset || (reset_count != 0 && ($realtime - last_release) < settle);
    endfunction
endinterface : soc_rst_if

`endif
