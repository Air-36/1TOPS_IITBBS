// =============================================================================
// Test: spi_unit_test
// Purpose: UVM Test for SPI Controller APB Peripheral
// =============================================================================

`ifndef SPI_UNIT_TEST_SV
`define SPI_UNIT_TEST_SV

class spi_unit_test extends uvm_test;
    `uvm_component_utils(spi_unit_test)

    spi_unit_env env;

    localparam [7:0] SPI_SCKDIV =  8'h00;
    localparam [7:0] SPI_SCKMODE = 8'h04;
    localparam [7:0] SPI_CSID =    8'h10;
    localparam [7:0] SPI_CSDEF =   8'h14;
    localparam [7:0] SPI_CSMODE =  8'h18;
    localparam [7:0] SPI_DELAY0 =  8'h28;
    localparam [7:0] SPI_DELAY1 =  8'h2C;
    localparam [7:0] SPI_FMT =     8'h40;
    localparam [7:0] SPI_TXDATA =  8'h48;
    localparam [7:0] SPI_RXDATA =  8'h4C;
    localparam [7:0] SPI_TXMARK =  8'h50;
    localparam [7:0] SPI_RXMARK =  8'h54;
    localparam [7:0] SPI_IE =      8'h70;
    localparam [7:0] SPI_IP =      8'h74;

    function new(string name = "spi_unit_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        env = spi_unit_env::type_id::create("env", this);
    endfunction

    virtual task run_phase(uvm_phase phase);
        apb_base_seq#(32, 32) apb_seq;

        phase.raise_objection(this);
        apb_seq = apb_base_seq#(32, 32)::type_id::create("apb_seq");

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " STARTING SPI IP UNIT TESTBENCH                   ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        apb_seq.start(env.apb_ag.sequencer);

        // Phase 1: Clock Divider Register R/W
        `uvm_info("TEST", "--- Phase 1: Clock Divider Configuration ---", UVM_LOW)
        apb_seq.read_check(SPI_SCKDIV, 32'h03, 32'hFFF, "Default SCKDIV");
        apb_seq.write(SPI_SCKDIV, 32'h0A);
        apb_seq.read_check(SPI_SCKDIV, 32'h0A, 32'hFFF, "Updated SCKDIV");

        // Phase 2: Chip Select & Mode Registers
        `uvm_info("TEST", "--- Phase 2: Chip Select & Mode Registers ---", UVM_LOW)
        apb_seq.write(SPI_CSID, 32'd2);
        apb_seq.read_check(SPI_CSID, 32'd2, 32'h3, "Chip Select ID 2");

        apb_seq.write(SPI_CSDEF, 32'hF);
        apb_seq.read_check(SPI_CSDEF, 32'hF, 32'hF, "Chip Select Default");

        apb_seq.write(SPI_CSMODE, 32'd1); // Hold CS
        apb_seq.read_check(SPI_CSMODE, 32'd1, 32'h3, "Chip Select Mode");

        // Phase 3: Watermark & Interrupt Configuration
        `uvm_info("TEST", "--- Phase 3: Watermark & Interrupts ---", UVM_LOW)
        apb_seq.write(SPI_TXMARK, 32'd4);
        apb_seq.read_check(SPI_TXMARK, 32'd4, 32'h7, "TX Watermark");

        apb_seq.write(SPI_RXMARK, 32'd2);
        apb_seq.read_check(SPI_RXMARK, 32'd2, 32'h7, "RX Watermark");

        apb_seq.write(SPI_IE, 32'd3);
        apb_seq.read_check(SPI_IE, 32'd3, 32'h3, "Interrupt Enable");

        // Phase 4: Functional Frame, Controller State, and FIFO Coverage
        `uvm_info("TEST", "--- Phase 4: SPI Modes, Lengths, CS Modes, Delays & FIFOs ---", UVM_LOW)
        begin
            bit [31:0] rxv;
            bit slverr;
            int unsigned divs[4] = '{0, 1, 2, 16};
            // Helper loop: sweep all 4 modes x 2 bit orders, lengths 1..8, CSID 0..3, CSDEF 0/1, delays
            // 4a. Sweep SCKMODE (0..3) x endian (0/1) x SCKDIV (0,1,2,16) in AUTO mode
            apb_seq.write(SPI_CSMODE, 32'd0); // AUTO
            apb_seq.write(SPI_CSDEF,  32'hF);
            apb_seq.write(SPI_DELAY0, 32'h0001_0001); // cssck=1, sckcs=1
            apb_seq.write(SPI_DELAY1, 32'h0000_0001); // intercs=1, interxfr=0
            for (int m = 0; m < 4; m++) begin
                apb_seq.write(SPI_SCKMODE, m);
                for (int e = 0; e < 2; e++) begin
                    apb_seq.write(SPI_SCKDIV, divs[(m * 2 + e) % 4]);
                    // len = 1..8 across iterations
                    apb_seq.write(SPI_FMT, ((((m * 2 + e) + 1) & 4'hF) << 16) | (e << 2));
                    apb_seq.write(SPI_CSID, (m * 2 + e) & 3);
                    apb_seq.write(SPI_TXDATA, 32'h5A + m * 8 + e);
                    #15000;
                end
            end

            // 4b. Zero delays in AUTO mode + back-to-back frames (INACTIVE->TRANSMIT, INTERCS->TRANSMIT, TRANSMIT->INACTIVE)
            apb_seq.write(SPI_SCKDIV, 32'd0);
            apb_seq.write(SPI_SCKMODE, 32'd0);
            apb_seq.write(SPI_FMT, (32'd8 << 16));
            apb_seq.write(SPI_CSDEF, 32'h0);          // CSDEF = 0
            apb_seq.write(SPI_CSID, 32'd1);
            apb_seq.write(SPI_DELAY0, 32'h0000_0000); // cssck=0, sckcs=0
            apb_seq.write(SPI_DELAY1, 32'h0000_0000); // intercs=0, interxfr=0
            apb_seq.write(SPI_TXDATA, 32'hA1);
            apb_seq.write(SPI_TXDATA, 32'hB2);
            #1500;
            // With sckcs=0 and intercs=1, hit XMIT -> INTERCS -> CSSCK/XMIT
            apb_seq.write(SPI_DELAY1, 32'h0000_0001);
            apb_seq.write(SPI_TXDATA, 32'hC3);
            apb_seq.write(SPI_TXDATA, 32'hD4);
            #1500;
            apb_seq.write(SPI_CSDEF, 32'hF);

            // 4c. HOLD mode & OFF mode across CSID 0..3 and INTERXFR = 0 / nonzero
            apb_seq.write(SPI_DELAY0, 32'h0001_0001);
            apb_seq.write(SPI_DELAY1, 32'h0001_0001); // interxfr=1, intercs=1
            apb_seq.write(SPI_CSMODE, 32'd2);         // HOLD
            for (int id = 0; id < 4; id++) begin
                apb_seq.write(SPI_CSID, id);
                apb_seq.write(SPI_TXDATA, 32'h10 + id);
                apb_seq.write(SPI_TXDATA, 32'h20 + id);
                #1500;
            end
            apb_seq.write(SPI_CSMODE, 32'd3);         // OFF
            for (int id = 0; id < 4; id++) begin
                apb_seq.write(SPI_CSID, id);
                apb_seq.write(SPI_TXDATA, 32'h30 + id);
                #1000;
            end
            apb_seq.write(SPI_DELAY1, 32'h0000_0001); // interxfr=0 in HOLD/OFF
            apb_seq.write(SPI_TXDATA, 32'h44);
            apb_seq.write(SPI_CSMODE, 32'd2);         // HOLD with interxfr=0
            apb_seq.write(SPI_TXDATA, 32'h55);
            #1000;
            apb_seq.write(SPI_CSMODE, 32'd0);         // back to AUTO

            // 4d. FIFO empty read, TX FIFO overflow drop, TXMARK=0/7, RXMARK=7
            // Drain RX FIFO first, then read empty once
            for (int k = 0; k < 20; k++) apb_seq.read(SPI_RXDATA, rxv, slverr);
            apb_seq.read(SPI_RXDATA, rxv, slverr);    // cp_rx_empty

            apb_seq.write(SPI_TXMARK, 32'd0);
            apb_seq.write(SPI_RXMARK, 32'd7);
            apb_seq.write(SPI_SCKDIV, 32'd16);        // slow down shifting so TX FIFO fills
            for (int k = 0; k < 10; k++) begin
                apb_seq.write(SPI_TXDATA, 32'h80 + k); // 9th/10th hit TransmitFIFOFull -> cp_tx_drop
            end
            #80000;                                   // let >=8 frames finish so RX entries reach RXMARK=7
            for (int k = 0; k < 12; k++) apb_seq.read(SPI_RXDATA, rxv, slverr);
        end

        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", " SPI IP UNIT VERIFICATION PASSED SUCCESSFULLY!    ", UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)

        #100;
        phase.drop_objection(this);
    endtask

endclass : spi_unit_test

`endif // SPI_UNIT_TEST_SV

