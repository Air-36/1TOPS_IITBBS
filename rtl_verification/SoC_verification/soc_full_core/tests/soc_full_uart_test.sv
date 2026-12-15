// =============================================================================
// Class: soc_full_uart_test
// Purpose: Full SoC UART verification (R17: basic 8N1 UART, 16550 register layout).
//          fw_uart_stream prints HELLO_1TOPS_RISCV_SOC_UART_OK\n; the bench decodes the serial
//          line (+UART_SERIAL_CHECK, set by make test_uart) and the test checks that the same
//          string was written to THR and appeared on UARTSout.
// =============================================================================

`ifndef SOC_FULL_UART_TEST_SV
`define SOC_FULL_UART_TEST_SV

class soc_full_uart_test extends soc_full_base_test;
    `uvm_component_utils(soc_full_uart_test)

    localparam string EXPECTED = "HELLO_1TOPS_RISCV_SOC_UART_OK\n";

    function new(string name = "soc_full_uart_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
        phase.raise_objection(this);
        `uvm_info(get_name(), "Starting Full SoC UART Stream Test...", UVM_LOW)

        wait_for_completion(80000);

        // THR writes (hierarchical sniffer) and the decoded serial line must both carry the string
        if (env.scb.uart_char_count > 0) begin
            `uvm_info(get_name(), $sformatf("UART Monitor captured %0d characters: \"%s\"",
                      env.scb.uart_char_count, env.scb.uart_buffer), UVM_LOW)
        end else begin
            `uvm_error(get_name(), "No UART characters captured by monitor!")
        end
        if (env.scb.uart_buffer != EXPECTED)
            `uvm_error(get_name(), $sformatf("THR writes \"%s\", expected \"%s\"", env.scb.uart_buffer, EXPECTED))
        if ($test$plusargs("UART_SERIAL_CHECK")) begin
            if (env.scb.uart_serial_buffer != EXPECTED)
                `uvm_error(get_name(), $sformatf("Serial line carried \"%s\" (%0d bytes), expected \"%s\"",
                           env.scb.uart_serial_buffer, env.scb.uart_serial_count, EXPECTED))
            else
                `uvm_info(get_name(), $sformatf("Serial line carried the expected %0d bytes", env.scb.uart_serial_count), UVM_LOW)
        end

        `uvm_info(get_name(), "Completed Full SoC UART Test.", UVM_LOW)
        phase.drop_objection(this);
    endtask

endclass : soc_full_uart_test

`endif

