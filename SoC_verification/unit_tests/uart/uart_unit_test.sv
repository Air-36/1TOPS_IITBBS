// =============================================================================
// Test: uart_unit_test
// Purpose: UVM test of the UART APB peripheral. R17 (2026-12-14): the UART is a basic 8N1
//          TX / RX UART with the 16550 register layout (no FIFOs, no modem pins, no parity /
//          word-length / stop-bit options). Checked here:
//            1. reset values of every register
//            2. SCR read / write
//            3. divisor latches (DLAB); LCR keeps only DLAB and reads 8N1
//            4. IER bits 1:0; THR-empty interrupt and IIR
//            5. a transmitted byte on SOUT: start, 8 data bits LSB first, stop
//            6. a received byte: LSR.DR, RX-data interrupt, IIR, RBR, DR cleared by the read
//            7. overrun (second byte before RBR is read), cleared by reading LSR
//            8. framing error (stop bit 0), cleared by reading LSR
//            9. FCR / MCR / MSR / LSR writes are ignored
// =============================================================================

`ifndef UART_UNIT_TEST_SV
`define UART_UNIT_TEST_SV

class uart_unit_test extends uvm_test;
    `uvm_component_utils(uart_unit_test)

    uart_unit_env env;

    localparam [2:0] UART_RBR_THR_DLL = 3'b000;
    localparam [2:0] UART_IER_DLM     = 3'b001;
    localparam [2:0] UART_IIR_FCR     = 3'b010;
    localparam [2:0] UART_LCR         = 3'b011;
    localparam [2:0] UART_MCR         = 3'b100;
    localparam [2:0] UART_LSR         = 3'b101;
    localparam [2:0] UART_MSR         = 3'b110;
    localparam [2:0] UART_SCR         = 3'b111;

    // UART_PRESCALE = 1 in tb_uart_unit: one bit lasts 2 x 16 x divisor PCLKs
    localparam int unsigned DIV          = 1;
    localparam int unsigned CLKS_PER_BIT = 32 * DIV;

    function new(string name = "uart_unit_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = uart_unit_env::type_id::create("env", this);
    endfunction

    // Bit-bang one 8N1 frame onto tb_uart_unit.uart_sin; stop = 0 makes a framing error
    task automatic send_rx_frame(input bit [7:0] data, input bit stop = 1'b1);
        tb_uart_unit.uart_sin = 1'b0;                                  // start bit
        repeat (CLKS_PER_BIT) @(posedge tb_uart_unit.clk);
        for (int b = 0; b < 8; b++) begin                              // data, LSB first
            tb_uart_unit.uart_sin = data[b];
            repeat (CLKS_PER_BIT) @(posedge tb_uart_unit.clk);
        end
        tb_uart_unit.uart_sin = stop;                                  // stop bit
        repeat (CLKS_PER_BIT) @(posedge tb_uart_unit.clk);
        tb_uart_unit.uart_sin = 1'b1;                                  // line idle
        repeat (2 * CLKS_PER_BIT) @(posedge tb_uart_unit.clk);
    endtask

    // Capture one frame from tb_uart_unit.uart_sout, sampling the middle of each bit
    task automatic capture_tx_frame(output bit [7:0] data, output bit start_ok, output bit stop_ok);
        @(negedge tb_uart_unit.uart_sout);
        repeat (CLKS_PER_BIT / 2) @(posedge tb_uart_unit.clk);
        start_ok = (tb_uart_unit.uart_sout === 1'b0);
        for (int b = 0; b < 8; b++) begin
            repeat (CLKS_PER_BIT) @(posedge tb_uart_unit.clk);
            data[b] = tb_uart_unit.uart_sout;
        end
        repeat (CLKS_PER_BIT) @(posedge tb_uart_unit.clk);
        stop_ok = (tb_uart_unit.uart_sout === 1'b1);
    endtask

    virtual task run_phase(uvm_phase phase);
        apb_base_seq#(32, 32) apb_seq;
        bit [31:0] rdv;
        bit        slverr;

        phase.raise_objection(this);
        apb_seq = apb_base_seq#(32, 32)::type_id::create("apb_seq");

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " STARTING UART IP UNIT TESTBENCH (8N1 TX / RX)    ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        apb_seq.start(env.apb_ag.sequencer);

        // Phase 1: reset values
        `uvm_info("TEST", "--- Phase 1: Reset values ---", UVM_LOW)
        apb_seq.read_check(UART_RBR_THR_DLL, 32'h00, 32'hFF, "RBR empty");
        apb_seq.read_check(UART_IER_DLM,     32'h00, 32'hFF, "IER");
        apb_seq.read_check(UART_IIR_FCR,     32'h01, 32'hFF, "IIR: no interrupt pending");
        apb_seq.read_check(UART_LCR,         32'h03, 32'hFF, "LCR: 8N1");
        apb_seq.read_check(UART_MCR,         32'h00, 32'hFF, "MCR reads 0");
        apb_seq.read_check(UART_LSR,         32'h60, 32'hFF, "LSR: THRE and TEMT");
        apb_seq.read_check(UART_MSR,         32'h00, 32'hFF, "MSR reads 0");
        apb_seq.read_check(UART_SCR,         32'h00, 32'hFF, "SCR");
        if (env.irq_vif.uart_intr !== 1'b0) `uvm_error("TEST", "UART INTR high after reset")

        // Phase 2: scratch register
        `uvm_info("TEST", "--- Phase 2: SCR read / write ---", UVM_LOW)
        apb_seq.write(UART_SCR, 32'hA5);
        apb_seq.read_check(UART_SCR, 32'hA5, 32'hFF, "SCR = 0xA5");
        apb_seq.write(UART_SCR, 32'h5A);
        apb_seq.read_check(UART_SCR, 32'h5A, 32'hFF, "SCR = 0x5A");

        // Phase 3: divisor latches and LCR
        `uvm_info("TEST", "--- Phase 3: Divisor latches (DLAB), LCR ---", UVM_LOW)
        apb_seq.write(UART_LCR, 32'h83);
        apb_seq.read_check(UART_LCR, 32'h83, 32'hFF, "LCR with DLAB");
        apb_seq.write(UART_RBR_THR_DLL, 32'h12);
        apb_seq.write(UART_IER_DLM,     32'h34);
        apb_seq.read_check(UART_RBR_THR_DLL, 32'h12, 32'hFF, "DLL");
        apb_seq.read_check(UART_IER_DLM,     32'h34, 32'hFF, "DLM");
        apb_seq.write(UART_RBR_THR_DLL, DIV);                  // fast divisor for the frames below
        apb_seq.write(UART_IER_DLM,     32'h00);
        apb_seq.write(UART_LCR, 32'h7F);                       // format bits are ignored
        apb_seq.read_check(UART_LCR, 32'h03, 32'hFF, "LCR keeps only DLAB (8N1)");
        apb_seq.read_check(UART_IER_DLM, 32'h00, 32'hFF, "IER not changed by the DLM writes");

        // Phase 4: IER and the THR-empty interrupt
        `uvm_info("TEST", "--- Phase 4: IER, THR-empty interrupt, IIR ---", UVM_LOW)
        apb_seq.write(UART_IER_DLM, 32'h0F);
        apb_seq.read_check(UART_IER_DLM, 32'h03, 32'hFF, "IER keeps bits 1:0");
        #40;
        if (env.irq_vif.uart_intr !== 1'b1) `uvm_error("TEST", "INTR not raised by IER[1] with THR empty")
        apb_seq.read_check(UART_IIR_FCR, 32'h02, 32'hFF, "IIR: THR empty");
        apb_seq.write(UART_IER_DLM, 32'h00);
        #40;
        if (env.irq_vif.uart_intr !== 1'b0) `uvm_error("TEST", "INTR not cleared with IER = 0")

        // Phase 5: transmit one byte
        `uvm_info("TEST", "--- Phase 5: Transmit frame on SOUT ---", UVM_LOW)
        begin
            bit [7:0] txd;
            bit       st, sp;
            fork
                apb_seq.write(UART_RBR_THR_DLL, 32'hA5);
                capture_tx_frame(txd, st, sp);
            join
            if (!st || !sp || txd !== 8'hA5)
                `uvm_error("TEST", $sformatf("TX frame: start %0b stop %0b data 0x%02h (expected 0xA5)", st, sp, txd))
            else
                `uvm_info("TEST", "TX frame 0xA5: start, 8 data bits LSB first, stop", UVM_LOW)
            repeat (2 * CLKS_PER_BIT) @(posedge tb_uart_unit.clk);
            apb_seq.read_check(UART_LSR, 32'h60, 32'h60, "LSR: THRE and TEMT after the frame");
        end

        // Phase 6: receive one byte, RX-data interrupt
        `uvm_info("TEST", "--- Phase 6: Receive frame, RX-data interrupt ---", UVM_LOW)
        apb_seq.write(UART_IER_DLM, 32'h01);
        send_rx_frame(8'h3C);
        apb_seq.read_check(UART_LSR, 32'h01, 32'h0B, "LSR: DR set, no OE / FE");
        if (env.irq_vif.uart_intr !== 1'b1) `uvm_error("TEST", "INTR not raised by received data with IER[0]")
        apb_seq.read_check(UART_IIR_FCR, 32'h04, 32'hFF, "IIR: RX data available");
        apb_seq.read_check(UART_RBR_THR_DLL, 32'h3C, 32'hFF, "RBR = 0x3C");
        apb_seq.read_check(UART_LSR, 32'h00, 32'h01, "LSR: DR cleared by the RBR read");
        #40;
        if (env.irq_vif.uart_intr !== 1'b0) `uvm_error("TEST", "INTR not cleared after the RBR read")
        apb_seq.write(UART_IER_DLM, 32'h00);

        // Phase 7: overrun
        `uvm_info("TEST", "--- Phase 7: Overrun ---", UVM_LOW)
        send_rx_frame(8'h11);
        send_rx_frame(8'h22);                                   // RBR not read in between
        apb_seq.read_check(UART_LSR, 32'h03, 32'h0B, "LSR: DR and OE");
        apb_seq.read_check(UART_LSR, 32'h01, 32'h0B, "LSR: OE cleared by the LSR read");
        apb_seq.read_check(UART_RBR_THR_DLL, 32'h22, 32'hFF, "RBR holds the newer byte");

        // Phase 8: framing error
        `uvm_info("TEST", "--- Phase 8: Framing error ---", UVM_LOW)
        send_rx_frame(8'h55, 1'b0);
        apb_seq.read_check(UART_LSR, 32'h09, 32'h0B, "LSR: DR and FE");
        apb_seq.read_check(UART_LSR, 32'h01, 32'h0B, "LSR: FE cleared by the LSR read");
        apb_seq.read_check(UART_RBR_THR_DLL, 32'h55, 32'hFF, "RBR = 0x55 (kept with FE)");

        // Phase 9: registers that do not exist any more, read-only LSR
        `uvm_info("TEST", "--- Phase 9: FCR / MCR / MSR / LSR writes ignored ---", UVM_LOW)
        apb_seq.write(UART_IIR_FCR, 32'hC7);
        apb_seq.read_check(UART_IIR_FCR, 32'h01, 32'hFF, "IIR unchanged by an FCR write");
        apb_seq.write(UART_MCR, 32'h1F);
        apb_seq.read_check(UART_MCR, 32'h00, 32'hFF, "MCR write ignored");
        apb_seq.write(UART_MSR, 32'hFF);
        apb_seq.read_check(UART_MSR, 32'h00, 32'hFF, "MSR write ignored");
        apb_seq.write(UART_LSR, 32'h00);
        apb_seq.read_check(UART_LSR, 32'h60, 32'hFF, "LSR write ignored");
        apb_seq.read(UART_RBR_THR_DLL, rdv, slverr);

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " UART IP UNIT VERIFICATION PASSED SUCCESSFULLY!   ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        #100;
        phase.drop_objection(this);
    endtask

endclass : uart_unit_test

`endif // UART_UNIT_TEST_SV
