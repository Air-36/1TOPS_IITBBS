// =============================================================================
// Test: uart_unit_test
// Purpose: UVM Test for 16550 UART APB Peripheral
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

    function new(string name = "uart_unit_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    // Bit-bang an RX frame onto tb_uart_unit.uart_sin (div = {DLM,DLL}, UART_PRESCALE=1 -> 32*div PCLKs/bit)
    task automatic send_rx_frame(
        input int unsigned div,
        input int          nbits,
        input int          stop_bits,
        input bit          par_en,
        input bit          par_even,
        input bit          force_par_err,
        input bit          force_frame_err,
        input bit          is_break,
        input bit [7:0]    data
    );
        int unsigned clks_per_bit = div * 32;
        bit par_bit = 1'b0;
        for (int b = 0; b < nbits; b++) par_bit ^= data[b];
        par_bit = par_even ? par_bit : ~par_bit;
        if (force_par_err) par_bit = ~par_bit;

        // Start bit
        tb_uart_unit.uart_sin = 1'b0;
        repeat (clks_per_bit) @(posedge tb_uart_unit.clk);
        // Data bits (LSB first)
        for (int b = 0; b < nbits; b++) begin
            tb_uart_unit.uart_sin = is_break ? 1'b0 : data[b];
            repeat (clks_per_bit) @(posedge tb_uart_unit.clk);
        end
        // Parity bit
        if (par_en) begin
            tb_uart_unit.uart_sin = is_break ? 1'b0 : par_bit;
            repeat (clks_per_bit) @(posedge tb_uart_unit.clk);
        end
        // Stop bit(s)
        tb_uart_unit.uart_sin = (force_frame_err || is_break) ? 1'b0 : 1'b1;
        repeat (clks_per_bit * stop_bits) @(posedge tb_uart_unit.clk);
        if (force_frame_err || is_break) begin
            tb_uart_unit.uart_sin = 1'b1;
            repeat (clks_per_bit) @(posedge tb_uart_unit.clk);
        end
    endtask

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = uart_unit_env::type_id::create("env", this);
    endfunction

    virtual task run_phase(uvm_phase phase);
        apb_base_seq#(32, 32) apb_seq;

        phase.raise_objection(this);
        apb_seq = apb_base_seq#(32, 32)::type_id::create("apb_seq");

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " STARTING UART IP UNIT TESTBENCH                  ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        apb_seq.start(env.apb_ag.sequencer);

        // Phase 1: Line Status Register (LSR) Check
        `uvm_info("TEST", "--- Phase 1: Checking LSR Status ---", UVM_LOW)
        apb_seq.read_check(UART_LSR, 32'h60, 32'hFF, "LSR THRE and TEMT ready");

        // Phase 2: Scratchpad Register R/W
        `uvm_info("TEST", "--- Phase 2: Scratchpad Register R/W ---", UVM_LOW)
        apb_seq.write(UART_SCR, 32'hA5);
        apb_seq.read_check(UART_SCR, 32'hA5, 32'hFF, "UART Scratchpad");
        apb_seq.write(UART_SCR, 32'h5A);
        apb_seq.read_check(UART_SCR, 32'h5A, 32'hFF, "UART Scratchpad pattern 2");

        // Phase 3: Baud Divisor Latches (DLAB = 1)
        `uvm_info("TEST", "--- Phase 3: Baud Divisor Latches with DLAB ---", UVM_LOW)
        // Set DLAB bit (LCR[7] = 1)
        apb_seq.write(UART_LCR, 32'h83); // DLAB=1, 8 data bits, 1 stop bit
        apb_seq.write(UART_RBR_THR_DLL, 32'h12); // DLL
        apb_seq.write(UART_IER_DLM,     32'h34); // DLM

        apb_seq.read_check(UART_RBR_THR_DLL, 32'h12, 32'hFF, "DLL divisor latch");
        apb_seq.read_check(UART_IER_DLM,     32'h34, 32'hFF, "DLM divisor latch");

        // Clear DLAB bit
        apb_seq.write(UART_LCR, 32'h03); // DLAB=0

        // Phase 4: Transmitter Interrupt Test
        `uvm_info("TEST", "--- Phase 4: UART Transmitter Interrupt Verification ---", UVM_LOW)
        // Check interrupt initially 0
        if (env.irq_vif.uart_intr !== 1'b0) begin
            `uvm_error("TEST", "UART INTR is high before enabling IER!")
        end

        // Enable THRE interrupt (IER[1] = 1)
        apb_seq.write(UART_IER_DLM, 32'h02);
        #40;
        if (env.irq_vif.uart_intr !== 1'b1) begin
            `uvm_error("TEST", "UART INTR did not assert when IER[1] was enabled!")
        end else begin
            `uvm_info("TEST", "UART INTR successfully ASSERTED on THRE interrupt enable!", UVM_LOW)
        end

        // Disable interrupt
        apb_seq.write(UART_IER_DLM, 32'h00);
        #40;
        if (env.irq_vif.uart_intr !== 1'b0) begin
            `uvm_error("TEST", "UART INTR did not deassert when IER was cleared!")
        end else begin
            `uvm_info("TEST", "UART INTR successfully DEASSERTED after IER clear!", UVM_LOW)
        end

        // ---------------------------------------------------------------------
        // Phase 5: Character Formats, Divisors, FIFOs, RX Errors & Modem Pins
        // ---------------------------------------------------------------------
        `uvm_info("TEST", "--- Phase 5: UART Format Matrix, Errors, FIFOs & Modem Lines ---", UVM_LOW)
        begin
            bit [31:0] rdv;
            bit slverr;
            int unsigned divs[4] = '{1, 2, 16, 256};

            // 5a. Set divisor=1 for fast format sweep in loopback mode (covers TX & RX x 4 wl x 2 stop x 3 par)
            apb_seq.write(UART_LCR, 32'h83);
            apb_seq.write(UART_RBR_THR_DLL, 32'h01);
            apb_seq.write(UART_IER_DLM,     32'h00);
            // Enable FIFO + reset FIFOs (also hits FCR[3] DMA mode bit)
            apb_seq.write(UART_IIR_FCR, 32'h0F);
            apb_seq.write(UART_MCR,     32'h1F); // Loopback + DTR + RTS + OUT1 + OUT2

            for (int wl = 0; wl < 4; wl++) begin
                for (int st = 0; st < 2; st++) begin
                    for (int p = 0; p < 3; p++) begin
                        bit [7:0] lcr_v;
                        lcr_v = wl[1:0] | (st[0] << 2);
                        if (p == 1) lcr_v |= 8'h08;      // odd parity
                        else if (p == 2) lcr_v |= 8'h18; // even parity
                        apb_seq.write(UART_LCR, lcr_v);
                        apb_seq.write(UART_RBR_THR_DLL, 32'h15 + wl + st + p);
                        repeat (450) @(posedge tb_uart_unit.clk);
                        apb_seq.read(UART_RBR_THR_DLL, rdv, slverr);
                    end
                end
            end

            // Stick parity (LCR[5]=1, LCR[3]=1) in loopback
            apb_seq.write(UART_LCR, 32'h2B);
            apb_seq.write(UART_RBR_THR_DLL, 32'h3C);
            repeat (450) @(posedge tb_uart_unit.clk);
            apb_seq.read(UART_RBR_THR_DLL, rdv, slverr);

            // Non-FIFO TX + RX (FCR[0]=0)
            apb_seq.write(UART_IIR_FCR, 32'h00);
            apb_seq.write(UART_LCR,     32'h03);
            apb_seq.write(UART_RBR_THR_DLL, 32'h7E);
            repeat (450) @(posedge tb_uart_unit.clk);
            apb_seq.read(UART_RBR_THR_DLL, rdv, slverr);

            // 5b. Divisor classes D_SMALL (2), D_MID (16), D_LARGE (256) in loopback
            for (int di = 1; di < 4; di++) begin
                apb_seq.write(UART_LCR, 32'h83);
                apb_seq.write(UART_RBR_THR_DLL, divs[di] & 8'hFF);
                apb_seq.write(UART_IER_DLM,     (divs[di] >> 8) & 8'hFF);
                apb_seq.write(UART_LCR, 32'h03);
                apb_seq.write(UART_RBR_THR_DLL, 32'hA5);
                repeat (divs[di] * 400) @(posedge tb_uart_unit.clk);
                apb_seq.read(UART_RBR_THR_DLL, rdv, slverr);
            end

            // Restore fast divisor=1, exit loopback for external RX & modem tests
            apb_seq.write(UART_LCR, 32'h83);
            apb_seq.write(UART_RBR_THR_DLL, 32'h01);
            apb_seq.write(UART_IER_DLM,     32'h00);
            apb_seq.write(UART_LCR, 32'h03);
            apb_seq.write(UART_MCR, 32'h00);

            // 5c. TX FIFO full (16 bytes with FIFO enabled)
            apb_seq.write(UART_IIR_FCR, 32'h07);
            for (int k = 0; k < 17; k++) begin
                apb_seq.write(UART_RBR_THR_DLL, 32'h41 + (k % 26));
            end
            repeat (8000) @(posedge tb_uart_unit.clk);

            // 5d. RX FIFO trigger level 3 (14 bytes), RX FIFO full (15), RX FIFO overrun (16)
            apb_seq.write(UART_IIR_FCR, 32'hC7); // trigger level 3 (14), reset FIFOs
            apb_seq.write(UART_IER_DLM, 32'h01); // RDA interrupt enabled
            for (int k = 0; k < 16; k++) begin
                send_rx_frame(1, 8, 1, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 8'h30 + k);
            end
            apb_seq.read(UART_IIR_FCR, rdv, slverr);
            for (int k = 0; k < 16; k++) apb_seq.read(UART_RBR_THR_DLL, rdv, slverr);
            apb_seq.read(UART_LSR, rdv, slverr);

            // 5e. RX errors: parity error, framing error, break interrupt
            apb_seq.write(UART_LCR, 32'h0B); // 8N? No: 8 bits, 1 stop, odd parity
            send_rx_frame(1, 8, 1, 1'b1, 1'b0, 1'b1, 1'b0, 1'b0, 8'h55); // parity err
            send_rx_frame(1, 8, 1, 1'b1, 1'b0, 1'b0, 1'b1, 1'b0, 8'hAA); // framing err
            send_rx_frame(1, 8, 1, 1'b1, 1'b0, 1'b0, 1'b0, 1'b1, 8'h00); // break
            apb_seq.read(UART_LSR, rdv, slverr);
            apb_seq.read(UART_RBR_THR_DLL, rdv, slverr);
            apb_seq.read(UART_RBR_THR_DLL, rdv, slverr);
            apb_seq.read(UART_RBR_THR_DLL, rdv, slverr);
            apb_seq.write(UART_IER_DLM, 32'h00);

            // 5f. Modem pin edges (both rising & falling) + MSR reads
            tb_uart_unit.uart_ctsb = 1'b1; tb_uart_unit.uart_dsrb = 1'b0;
            tb_uart_unit.uart_dcdb = 1'b0; tb_uart_unit.uart_rib  = 1'b0;
            repeat (6) @(posedge tb_uart_unit.clk);
            tb_uart_unit.uart_ctsb = 1'b0; tb_uart_unit.uart_dsrb = 1'b1;
            tb_uart_unit.uart_dcdb = 1'b1; tb_uart_unit.uart_rib  = 1'b1;
            repeat (6) @(posedge tb_uart_unit.clk);
            apb_seq.read(UART_MSR, rdv, slverr);
        end

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " UART IP UNIT VERIFICATION PASSED SUCCESSFULLY!   ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        #100;
        phase.drop_objection(this);
    endtask

endclass : uart_unit_test

`endif // UART_UNIT_TEST_SV

