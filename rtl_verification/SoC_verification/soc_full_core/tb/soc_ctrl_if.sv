// =============================================================================
// Interface: soc_ctrl_if
// Purpose: Control & status interface connecting TB top signals to UVM tests
// =============================================================================

`timescale 1ns/1ps

interface soc_ctrl_if (
    input logic clk,
    input logic reset
);
    logic        test_passed;
    logic        test_failed;
    logic        plic_armed;
    logic [31:0] error_code;
    logic        boot_ext_rom;      // stream is [ext boot ROM][test] (+BOOT_EXT_ROM); was boot_mode_pin

    // Test-controlled system reset (6.14): the testbench resets the SoC with
    // power-on reset OR test_reset, and reloads the RAM images during each test reset.
    logic        test_reset = 1'b0;
    int unsigned reset_count = 0;
    always @(posedge test_reset) reset_count++;

    task automatic pulse_reset(int unsigned cycles);
        @(negedge clk);
        test_reset = 1'b1;
        repeat (cycles) @(negedge clk);
        test_reset = 1'b0;
    endtask

endinterface : soc_ctrl_if

