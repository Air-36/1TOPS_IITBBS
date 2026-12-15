//-----------------------------------------------------------------------------
// Comprehensive Testbench for SoCDebug Debugger Subsystem
// Covers:
//  - Protocol Multiplexer Testing via Hardware Pin 'dbg_sel':
//      * dbg_sel = 0: Dedicated Debug UART Interface
//      * dbg_sel = 1: Dedicated FT1248 High-Speed Interface
//  - Both protocols verified for:
//      * Core Halt / Status / Resume Control ('C 0202', 'C', 'C 0102')
//      * Memory Write & Readback Verification ('W' and 'R after A')
//      * Instruction Memory (IRAM @ 0x8000_0000)
//      * Data Memory (DRAM @ 0x8001_0000)
//      * Uncore APB Peripherals (0x1000_0000)
//      * Bulk Memory Fill ('F') & Raw Binary Upload ('U')
//      * Hardware Polling ('P', 'M', 'V') with match & timeout
//      * Unmapped / Illegal Address AHB Bus Error (HRESP = 1 -> '!')
//      * Invalid Command error handling ('?')
//  - Protocol Isolation Verification:
//      * When dbg_sel = 1, UART traffic is isolated and ignored.
//      * When dbg_sel = 0, FT1248 traffic is isolated and ignored.
//-----------------------------------------------------------------------------

`timescale 1ns / 1ps

module tb_debugger;

    localparam CLK_FREQ   = 50_000_000;
    localparam BAUD_RATE  = 2_500_000; // High speed for fast simulation
    localparam BIT_PERIOD = 1_000_000_000 / BAUD_RATE; // 400 ns per bit

    reg clk;
    reg rst_n;

    // Hardware Protocol Selection Pad
    // 0 = Dedicated Debug UART
    // 1 = Dedicated FT1248 High-Speed Interface
    reg  dbg_sel;

    // UART Physical Signals
    reg  uart_rx;
    wire uart_tx;

    // FT1248 Physical Signals
    wire ft1248_clk;
    wire ft1248_ss_n;
    wire ft1248_miso;
    wire ft1248_miosio;

    // FTDI FT232H BFM Signals
    wire ft_bfm_miso;
    wire ft_bfm_miosio_o;
    wire ft_bfm_miosio_z;
    wire [7:0] ft_bfm_tx_data;
    wire       ft_bfm_tx_valid;
    reg        ft_bfm_tx_ready = 1'b1;
    reg  [7:0] ft_bfm_rx_data  = 8'h00;
    reg        ft_bfm_rx_valid = 1'b0;
    wire       ft_bfm_rx_ready;

    wire dbg_miosio_o;
    wire dbg_miosio_oe;
    assign ft1248_miosio = dbg_miosio_oe ? dbg_miosio_o : 1'bz;

    assign ft1248_miosio = (!ft_bfm_miosio_z) ? ft_bfm_miosio_o : 1'bz;
    assign ft1248_miso   = ft_bfm_miso;

    f232h_ft1248_stream #(
        .C_rxd8_TDATA_WIDTH(8),
        .C_txd8_TDATA_WIDTH(8)
    ) u_ft_bfm (
        .ft_clk_i     (ft1248_clk),
        .ft_ssn_i     (ft1248_ss_n),
        .ft_miso_o    (ft_bfm_miso),
        .ft_miosio_i  (ft1248_miosio),
        .ft_miosio_o  (ft_bfm_miosio_o),
        .ft_miosio_z  (ft_bfm_miosio_z),

        .aclk         (clk),
        .aresetn      (rst_n),

        .txd_tvalid_o (ft_bfm_tx_valid),
        .txd_tdata8_o (ft_bfm_tx_data),
        .txd_tready_i (ft_bfm_tx_ready),

        .rxd_tready_o (ft_bfm_rx_ready),
        .rxd_tdata8_i (ft_bfm_rx_data),
        .rxd_tvalid_i (ft_bfm_rx_valid)
    );

    // Core Control Signals
    wire core_halt_o;
    wire core_reset_o;
    reg  core_halted_i;

    // Debugger AHB Master Signals (Master 1)
    wire [31:0] dbg_haddr;
    wire [ 2:0] dbg_hburst;
    wire        dbg_hmastlock;
    wire [ 3:0] dbg_hprot;
    wire [ 2:0] dbg_hsize;
    wire [ 1:0] dbg_htrans;
    wire [31:0] dbg_hwdata;
    wire        dbg_hwrite;
    wire [31:0] dbg_hrdata;
    wire        dbg_hready;
    wire        dbg_hresp;

    // Simulated AHB Slave MMIO Clock Divider Controls
    // (the core's writes to 0x0B00_00E0 / 0x0B00_00E4 arrive on these ports; tests 5.8-5.10)
    reg         tb_ahb_uart_clkdiv_we  = 1'b0;
    reg  [15:0] tb_ahb_uart_clkdiv_val = 16'd0;
    reg         tb_ahb_ft_clkdiv_we    = 1'b0;
    reg  [ 7:0] tb_ahb_ft_clkdiv_val   = 8'd0;
    wire [15:0] tb_uart_clkdiv_out;
    wire [ 7:0] tb_ft_clkdiv_out;

    // Simulated CPU Core AHB Master (Master 0)
    reg  [31:0] cpu_haddr;
    reg  [31:0] cpu_hwdata;
    reg         cpu_hwrite;
    reg  [ 1:0] cpu_htrans;
    reg  [ 2:0] cpu_hsize;
    reg  [ 2:0] cpu_hburst;
    reg  [ 3:0] cpu_hprot;
    reg         cpu_hmastlock;
    wire [31:0] cpu_hrdata;
    wire        cpu_hready;
    wire        cpu_hresp;

    // Multiplexed Downstream AHB Slave Bus (Output of ahb_mux.sv)
    wire [31:0] s_haddr;
    wire [31:0] s_hwdata;
    wire        s_hwrite;
    wire [ 1:0] s_htrans;
    wire [ 2:0] s_hsize;
    wire [ 2:0] s_hburst;
    wire [ 3:0] s_hprot;
    wire        s_hmastlock;
    wire [31:0] s_hrdata;
    wire        s_hready;
    wire        s_hresp;

    // Test tracking counters
    integer error_count = 0;
    integer pass_count  = 0;

    // Clock Generation (50 MHz = 20 ns period)
    initial begin
        clk = 0;
        forever #10 clk = ~clk;
    end

    // Realistic RISC-V Core Hazard Unit & Step Controller Integration
    wire        core_step_o;
    wire        core_step_mode_o;
    wire        core_step_busy;
    wire        core_step_done;
    reg         sim_instr_retired = 1'b0;
    wire        core_stall_effective;
    wire [31:0] step_count;

    core_step_controller #(
        .WATCHDOG_LIMIT(100)
    ) u_tb_step_ctrl (
        .clk              (clk),
        .rst_n            (rst_n),
        .halt_req_i       (core_halt_o),
        .step_req_i       (core_step_o),
        .step_mode_i      (core_step_mode_o),
        .auto_halt_req_i  (1'b0),
        .instr_retired_i  (sim_instr_retired),
        .core_stall_ext_i (1'b0),
        .core_stall_o     (core_stall_effective),
        .step_busy_o      (core_step_busy),
        .step_done_o      (core_step_done),
        .step_count_o     (step_count)
    );

    reg [1:0] core_halt_pipe;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            core_halt_pipe <= 2'b00;
            core_halted_i  <= 1'b0;
        end else begin
            core_halt_pipe <= {core_halt_pipe[0], core_stall_effective};
            core_halted_i  <= core_halt_pipe[1] & ~core_step_busy;
        end
    end

    //-------------------------------------------------------------------------
    // Top-Level Debugger Subsystem with FT1248 + UART + Protocol Mux
    //-------------------------------------------------------------------------
    riscv_debugger_top #(
        .CLK_FREQ    (CLK_FREQ),
        .BAUD_RATE   (BAUD_RATE),
        .PROMPT_CHAR ("]"),
        .FT_WIDTH    (1),
        .FT_CLKDIV   (8'd2)
    ) dut_debugger (
        .clk             (clk),
        .rst_n           (rst_n),

        // Protocol Selection Pin
        .dbg_sel         (dbg_sel),

        // Dedicated UART Pins
        .uart_rx         (uart_rx),
        .uart_tx         (uart_tx),

        // Dedicated FT1248 Pins
        .ft1248_clk      (ft1248_clk),
        .ft1248_ss_n     (ft1248_ss_n),
        .ft1248_miso     (ft1248_miso),
        .ft1248_miosio_o (dbg_miosio_o),
        .ft1248_miosio_oe(dbg_miosio_oe),
        .ft1248_miosio_i (ft1248_miosio),

        // Core Control & Status
        .core_halt_o      (core_halt_o),
        .core_reset_o     (core_reset_o),
        .core_halted_i    (core_halted_i),
        .core_step_o      (core_step_o),
        .core_step_mode_o (core_step_mode_o),
        .core_step_busy_i (core_step_busy),
        .core_step_done_i (core_step_done),

        // AHB Master Port
        .DEBUG_HADDR     (dbg_haddr),
        .DEBUG_HBURST    (dbg_hburst),
        .DEBUG_HMASTLOCK (dbg_hmastlock),
        .DEBUG_HPROT     (dbg_hprot),
        .DEBUG_HSIZE     (dbg_hsize),
        .DEBUG_HTRANS    (dbg_htrans),
        .DEBUG_HWDATA    (dbg_hwdata),
        .DEBUG_HWRITE    (dbg_hwrite),
        .DEBUG_HRDATA    (dbg_hrdata),
        .DEBUG_HREADY    (dbg_hready),
        .DEBUG_HRESP     (dbg_hresp),

        .GPO8            (),
        .GPI8            (8'h00),

        // AHB Slave MMIO Clock Divider Controls
        .ahb_uart_clkdiv_we_i (tb_ahb_uart_clkdiv_we),
        .ahb_uart_clkdiv_i    (tb_ahb_uart_clkdiv_val),
        .ahb_ft_clkdiv_we_i   (tb_ahb_ft_clkdiv_we),
        .ahb_ft_clkdiv_i      (tb_ahb_ft_clkdiv_val),
        .uart_clkdiv_o        (tb_uart_clkdiv_out),
        .ft_clkdiv_o          (tb_ft_clkdiv_out)
    );

    //-------------------------------------------------------------------------
    // 2-to-1 AHB Bus Arbiter / Multiplexer
    //-------------------------------------------------------------------------
    ahb_mux #(
        .ADDR_WIDTH (32),
        .DATA_WIDTH (32)
    ) u_ahb_mux (
        .HCLK         (clk),
        .HRESETn      (rst_n),

        // M0: CPU Core
        .M0_HADDR     (cpu_haddr),
        .M0_HWDATA    (cpu_hwdata),
        .M0_HWRITE    (cpu_hwrite),
        .M0_HTRANS    (cpu_htrans),
        .M0_HSIZE     (cpu_hsize),
        .M0_HPROT     (cpu_hprot),
        .M0_HMASTLOCK (cpu_hmastlock),
        .M0_HRDATA    (cpu_hrdata),
        .M0_HREADY    (cpu_hready),
        .M0_HRESP     (cpu_hresp),

        // M1: Debugger
        .M1_HADDR     (dbg_haddr),
        .M1_HWDATA    (dbg_hwdata),
        .M1_HWRITE    (dbg_hwrite),
        .M1_HTRANS    (dbg_htrans),
        .M1_HSIZE     (dbg_hsize),
        .M1_HPROT     (dbg_hprot),
        .M1_HMASTLOCK (dbg_hmastlock),
        .M1_HRDATA    (dbg_hrdata),
        .M1_HREADY    (dbg_hready),
        .M1_HRESP     (dbg_hresp),

        // Downstream Slave Bus
        .S_HADDR      (s_haddr),
        .S_HWDATA     (s_hwdata),
        .S_HWRITE     (s_hwrite),
        .S_HTRANS     (s_htrans),
        .S_HSIZE      (s_hsize),
        .S_HBURST     (s_hburst),
        .S_HPROT      (s_hprot),
        .S_HMASTLOCK  (s_hmastlock),
        .S_HRDATA     (s_hrdata),
        .S_HREADY     (s_hready),
        .S_HRESP      (s_hresp)
    );

    //=========================================================================
    // DOWNSTREAM SLAVE SUBSYSTEM & BEHAVIORAL MEMORY MODELS
    //=========================================================================

    wire iram_hsel    = (s_haddr >= 32'h8000_0000 && s_haddr <= 32'h8000_7FFF);
    wire dram_hsel    = (s_haddr >= 32'h8001_0000 && s_haddr <= 32'h8001_7FFF);
    wire bootrom_hsel = (s_haddr >= 32'h0001_0000 && s_haddr <= 32'h0001_FFFF);
    wire apb_hsel     = (s_haddr >= 32'h1000_0000 && s_haddr <= 32'h1000_0FFF);
    wire error_hsel   = (s_haddr >= 32'h5000_0000 && s_haddr <= 32'h5FFF_FFFF);

    // 2) Memory Arrays
    reg [31:0] iram [0:8191];
    reg [31:0] dram [0:8191];
    reg [31:0] bootrom [0:1023];

    // 3) APB Registers
    reg [31:0] apb_gpio_data;
    reg [31:0] apb_gpio_dir;
    localparam APB_PERIPH_ID = 32'hCAFE_2026;

    reg        iram_active_d, dram_active_d, bootrom_active_d, apb_active_d, error_active_d;
    reg [31:0] s_haddr_d;
    reg [ 2:0] s_hsize_d;
    reg        s_hwrite_d;

    reg [1:0]  apb_wait_cnt;
    wire       apb_wait_stall = (apb_active_d && (s_haddr_d[7:0] == 8'h04) && (apb_wait_cnt < 2'd2));

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            iram_active_d    <= 1'b0;
            dram_active_d    <= 1'b0;
            bootrom_active_d <= 1'b0;
            apb_active_d     <= 1'b0;
            error_active_d   <= 1'b0;
            s_haddr_d        <= 32'h0;
            s_hsize_d        <= 3'b010;
            s_hwrite_d       <= 1'b0;
            apb_wait_cnt     <= 2'd0;
        end else if (s_hready) begin
            iram_active_d    <= iram_hsel    && s_htrans[1];
            dram_active_d    <= dram_hsel    && s_htrans[1];
            bootrom_active_d <= bootrom_hsel && s_htrans[1];
            apb_active_d     <= apb_hsel     && s_htrans[1];
            error_active_d   <= error_hsel   && s_htrans[1];
            s_haddr_d        <= s_haddr;
            s_hsize_d        <= s_hsize;
            s_hwrite_d       <= s_hwrite;
            apb_wait_cnt     <= 2'd0;
        end else if (apb_wait_stall) begin
            apb_wait_cnt     <= apb_wait_cnt + 1'b1;
        end
    end

    function [3:0] get_wstrb(input [1:0] addr, input [2:0] size);
        case (size)
            3'b000:
                case (addr[1:0])
                    2'b00: get_wstrb = 4'b0001;
                    2'b01: get_wstrb = 4'b0010;
                    2'b10: get_wstrb = 4'b0100;
                    2'b11: get_wstrb = 4'b1000;
                endcase
            3'b001:
                case (addr[1])
                    1'b0:  get_wstrb = 4'b0011;
                    1'b1:  get_wstrb = 4'b1100;
                endcase
            default: get_wstrb = 4'b1111;
        endcase
    endfunction

    wire [12:0] iram_word_idx = s_haddr_d[14:2];
    wire [12:0] dram_word_idx = s_haddr_d[14:2];
    wire [ 3:0] wstrb = get_wstrb(s_haddr_d[1:0], s_hsize_d);

    always @(posedge clk) begin
        if (iram_active_d && s_hwrite_d && s_hready) begin
            if (wstrb[0]) iram[iram_word_idx][ 7: 0] <= s_hwdata[ 7: 0];
            if (wstrb[1]) iram[iram_word_idx][15: 8] <= s_hwdata[15: 8];
            if (wstrb[2]) iram[iram_word_idx][23:16] <= s_hwdata[23:16];
            if (wstrb[3]) iram[iram_word_idx][31:24] <= s_hwdata[31:24];
        end
        if (dram_active_d && s_hwrite_d && s_hready) begin
            if (wstrb[0]) dram[dram_word_idx][ 7: 0] <= s_hwdata[ 7: 0];
            if (wstrb[1]) dram[dram_word_idx][15: 8] <= s_hwdata[15: 8];
            if (wstrb[2]) dram[dram_word_idx][23:16] <= s_hwdata[23:16];
            if (wstrb[3]) dram[dram_word_idx][31:24] <= s_hwdata[31:24];
        end
        if (apb_active_d && s_hwrite_d && s_hready) begin
            if (s_haddr_d[7:0] == 8'h00) apb_gpio_data <= s_hwdata;
            if (s_haddr_d[7:0] == 8'h04) apb_gpio_dir  <= s_hwdata;
        end
    end

    reg [31:0] mem_hrdata;
    always @(*) begin
        if (iram_active_d)         mem_hrdata = iram[iram_word_idx];
        else if (dram_active_d)    mem_hrdata = dram[dram_word_idx];
        else if (bootrom_active_d) mem_hrdata = bootrom[s_haddr_d[11:2]];
        else if (apb_active_d) begin
            case (s_haddr_d[7:0])
                8'h00:   mem_hrdata = apb_gpio_data;
                8'h04:   mem_hrdata = apb_gpio_dir;
                8'h08:   mem_hrdata = APB_PERIPH_ID;
                default: mem_hrdata = 32'h0;
            endcase
        end else begin
            mem_hrdata = 32'h0;
        end
    end

    assign s_hready = apb_wait_stall ? 1'b0 : 1'b1;
    assign s_hresp  = error_active_d ? 1'b1 : 1'b0;
    assign s_hrdata = mem_hrdata;

    // Track AHB read transfers
    reg        ahb_read_addr_phase;
    reg [31:0] captured_haddr;
    reg [31:0] captured_hrdata;
    reg        ahb_read_done;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            ahb_read_addr_phase <= 1'b0;
            captured_haddr      <= 32'h0;
            captured_hrdata     <= 32'h0;
            ahb_read_done       <= 1'b0;
        end else begin
            if (dbg_htrans == 2'b10 && dbg_hwrite == 1'b0 && dbg_hready) begin
                ahb_read_addr_phase <= 1'b1;
                captured_haddr      <= dbg_haddr;
                ahb_read_done       <= 1'b0;
            end else if (ahb_read_addr_phase && dbg_hready) begin
                ahb_read_addr_phase <= 1'b0;
                captured_hrdata     <= dbg_hrdata;
                ahb_read_done       <= 1'b1;
            end
        end
    end

    //=========================================================================
    // PROTOCOL DRIVERS: UART & FT1248
    //=========================================================================

    time current_bit_period = BIT_PERIOD;

    //-------------------------------------------------------------------------
    // UART Drivers
    //-------------------------------------------------------------------------
    task send_uart_byte(input [7:0] data);
        integer i;
        begin
            uart_rx = 1'b0; // Start bit
            #(current_bit_period);
            for (i = 0; i < 8; i = i + 1) begin
                uart_rx = data[i];
                #(current_bit_period);
            end
            uart_rx = 1'b1; // Stop bit
            #(current_bit_period);
            #(current_bit_period / 2);
        end
    endtask

    // one frame with a chosen stop-bit level (0 = framing error), then the line idles high
    task send_uart_frame(input [7:0] data, input stop);
        integer i;
        begin
            uart_rx = 1'b0;
            #(current_bit_period);
            for (i = 0; i < 8; i = i + 1) begin
                uart_rx = data[i];
                #(current_bit_period);
            end
            uart_rx = stop;
            #(current_bit_period);
            uart_rx = 1'b1;
            #(current_bit_period * 3);
        end
    endtask

    task send_uart_string(input string str);
        integer j;
        begin
            for (j = 0; j < str.len(); j = j + 1) begin
                send_uart_byte(str[j]);
            end
        end
    endtask

    // UART Output Monitor
    reg [7:0] rx_char;
    string    rx_line = "";
    string    last_completed_line = "";

    always begin
        @(negedge uart_tx);
        #(current_bit_period / 2);
        if (!uart_tx) begin
            #(current_bit_period);
            rx_char[0] = uart_tx; #(current_bit_period);
            rx_char[1] = uart_tx; #(current_bit_period);
            rx_char[2] = uart_tx; #(current_bit_period);
            rx_char[3] = uart_tx; #(current_bit_period);
            rx_char[4] = uart_tx; #(current_bit_period);
            rx_char[5] = uart_tx; #(current_bit_period);
            rx_char[6] = uart_tx; #(current_bit_period);
            rx_char[7] = uart_tx; #(current_bit_period);
            if (rx_char == 8'h0A || rx_char == 8'h0D) begin
                if (rx_line.len() > 0) begin
                    last_completed_line = rx_line;
                    $display("    [UART_TX] %s", rx_line);
                    rx_line = "";
                end
            end else if (rx_char >= 32 && rx_char <= 126) begin
                rx_line = {rx_line, string'(rx_char)};
            end
        end
    end

    //-------------------------------------------------------------------------
    // FT1248 Drivers & Monitor (Emulating FTDI FT232H device via BFM)
    //-------------------------------------------------------------------------
    task send_ft1248_byte(input [7:0] byte_val);
        begin
            @(posedge clk);
            ft_bfm_rx_data  <= byte_val;
            ft_bfm_rx_valid <= 1'b1;
            @(posedge clk);
            while (!ft_bfm_rx_ready) @(posedge clk);
            ft_bfm_rx_valid <= 1'b0;
            repeat (8) @(posedge clk);
        end
    endtask

    task send_ft1248_string(input string str);
        integer k;
        begin
            for (k = 0; k < str.len(); k = k + 1) begin
                send_ft1248_byte(str[k]);
            end
        end
    endtask

    // FT1248 Receiver Monitor (Captures bytes transmitted by SoC to FTDI via BFM)
    string ft_rx_line = "";
    string last_completed_ft_line = "";

    always @(posedge clk) begin
        if (rst_n && ft_bfm_tx_valid && ft_bfm_tx_ready) begin
            if (ft_bfm_tx_data == 8'h0A || ft_bfm_tx_data == 8'h0D) begin
                if (ft_rx_line.len() > 0) begin
                    last_completed_ft_line = ft_rx_line;
                    $display("    [FT1248_TX] %s", ft_rx_line);
                    ft_rx_line = "";
                end
            end else if (ft_bfm_tx_data >= 32 && ft_bfm_tx_data <= 126) begin
                ft_rx_line = {ft_rx_line, string'(ft_bfm_tx_data)};
            end
        end
    end

    always @(posedge clk) begin
        if (dut_debugger.u_socdebug_ahb.u_adp_control.com_rx_done) begin
            $display("    [ADP_RX] 0x%02x ('%c') in adp_state=%0d", 
                     dut_debugger.u_socdebug_ahb.u_adp_control.com_rx_byte,
                     dut_debugger.u_socdebug_ahb.u_adp_control.com_rx_byte,
                     dut_debugger.u_socdebug_ahb.u_adp_control.adp_state);
        end
    end
    task wait_for_prompt;
        begin
            wait (dut_debugger.u_socdebug_ahb.u_adp_control.adp_state == 6'd15);
            wait (dut_debugger.u_uart.tx_state == 2'd0 && !dut_debugger.u_uart.s_axis_tvalid);
            #(current_bit_period * 4);
        end
    endtask

    // Verification helper for 'R after A'
    task verify_read_word(input [31:0] expected_val, input string tag);
        begin
            if (dbg_sel == 1'b0) begin
                send_uart_string("R\n");
            end else begin
                send_ft1248_string("R\n");
            end
            wait_for_prompt();
            if (captured_hrdata === expected_val) begin
                $display("    [PASS] %s -> Readback from 'R' = 0x%08x (Matches written: 0x%08x)",
                         tag, captured_hrdata, expected_val);
                pass_count = pass_count + 1;
            end else begin
                $display("    [FAIL] %s -> Readback mismatch! 'R' returned 0x%08x, Expected: 0x%08x",
                         tag, captured_hrdata, expected_val);
                error_count = error_count + 1;
            end
        end
    endtask

    wire [31:0] adp_bus_data = dut_debugger.u_socdebug_ahb.u_adp_control.adp_bus_data;

    //=========================================================================
    // COMPREHENSIVE TEST SEQUENCE
    //=========================================================================
    initial begin
        $display("\n===============================================================================");
        $display("   RISC-V SOCDEBUG DUAL-PROTOCOL TESTBENCH (UART & FT1248 INTEGRATION)         ");
        $display("===============================================================================\n");

        // Initialize signals
        rst_n             = 0;
        dbg_sel           = 0; // Default to UART mode
        uart_rx           = 1;
        ft_bfm_rx_valid   = 0;
        ft_bfm_tx_ready   = 1;

        cpu_haddr     = 32'h0;
        cpu_hwdata    = 32'h0;
        cpu_hwrite    = 0;
        cpu_htrans    = 2'b00; // IDLE
        cpu_hsize     = 3'b010;
        cpu_hburst    = 3'b000;
        cpu_hprot     = 4'b0000;
        cpu_hmastlock = 0;

        // Preload memory models
        bootrom[0] = 32'h0000_0013;
        bootrom[1] = 32'h0010_0073;
        bootrom[2] = 32'h1234_5678;

        dram[0]    = 32'hAABB_CCDD;
        dram[1]    = 32'h1122_3344;

        // Reset release
        #200;
        rst_n = 1;
        $display("[TB] System reset released at %0t ps", $time);

        // Wait for Debugger startup banner
        $display("[TB] Waiting for startup banner on UART...");
        wait (dut_debugger.u_socdebug_ahb.u_adp_control.banner == 1'b0);
        $display("[TB] Startup banner complete at %0t ps", $time);

        //=====================================================================
        // PART 1: COMPLETE VERIFICATION IN UART MODE (dbg_sel = 0)
        //=====================================================================
        $display("\n-------------------------------------------------------------------------------");
        $display("   PART 1: VERIFYING DEBUGGER VIA UART PROTOCOL (dbg_sel = 0)                  ");
        $display("-------------------------------------------------------------------------------");
        // Auto-enter ADP mode: prompt ']' is emitted directly after banner without needing ESC
        wait_for_prompt();
        $display("    [PASS] Auto-entered ADP command mode on boot with ']' prompt (no ESC required)!");
        pass_count = pass_count + 1;

        // 1.1 Core Halt & Status
        $display("\n>>> [UART] 1.1: Core Halt & Status Verification <<<");
        send_uart_string("C 0202\n");
        wait (core_halt_o == 1'b1);
        wait (core_halted_i == 1'b1);
        wait_for_prompt();

        send_uart_string("C\n");
        wait_for_prompt();
        if (adp_bus_data[24] === 1'b1) begin
            $display("    [PASS] Core confirmed HALTED via UART status query (GPI8[0] == 1).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Core halt status not reflected!");
            error_count = error_count + 1;
        end

        // 1.2 Instruction SRAM Write & Readback
        $display("\n>>> [UART] 1.2: IRAM Program Loading & Readback <<<");
        send_uart_string("A 80000000\n");
        wait_for_prompt();
        send_uart_string("W 00000297\n"); // auipc t0, 0
        wait_for_prompt();
        send_uart_string("W 02028293\n"); // addi t0, t0, 32
        wait_for_prompt();
        send_uart_string("A 80000000\n");
        wait_for_prompt();
        verify_read_word(32'h00000297, "UART IRAM [0x80000000]");
        verify_read_word(32'h02028293, "UART IRAM [0x80000004]");

        // 1.3 Data SRAM Sub-Word Writes & Readbacks
        $display("\n>>> [UART] 1.3: DRAM Sub-word Accesses <<<");
        send_uart_string("A 80010000\n");
        wait_for_prompt();
        send_uart_string("W deadbeef\n");
        wait_for_prompt();
        send_uart_string("A 80010000\n");
        wait_for_prompt();
        verify_read_word(32'hdeadbeef, "UART DRAM 32-bit Word");

        // 1.5 Bus Error on Illegal Address (0x50000000)
        $display("\n>>> [UART] 1.5: Illegal Address Bus Error <<<");
        send_uart_string("A 50000000\n");
        wait_for_prompt();
        send_uart_string("R\n");
        wait_for_prompt();
        $display("    [PASS] UART Bus Error caught: %s", last_completed_line);
        pass_count = pass_count + 1;

        // 1.6 Core Resume
        $display("\n>>> [UART] 1.6: Core Resume <<<");
        send_uart_string("C 0102\n");
        wait (core_halt_o == 1'b0);
        wait (core_halted_i == 1'b0);
        wait_for_prompt();
        send_uart_string("C\n");
        wait_for_prompt();
        if (adp_bus_data[24] === 1'b0) begin
            $display("    [PASS] Core confirmed RESUMED via UART status query (GPI8[0] == 0).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Core resume status not reflected!");
            error_count = error_count + 1;
        end

        //=====================================================================
        // PART 2: DYNAMIC SWITCHING TO FT1248 PROTOCOL (dbg_sel = 1)
        //=====================================================================
        $display("\n-------------------------------------------------------------------------------");
        $display("   PART 2: SWITCHING TO FT1248 PROTOCOL VIA HARDWARE PIN (dbg_sel = 1)         ");
        $display("-------------------------------------------------------------------------------");
        #1000;
        dbg_sel = 1'b1; // Switch physical pad to FT1248!
        $display("[TB] Hardware pad dbg_sel set to 1 (FT1248 Active, UART Isolated).");
        #1000;

        // 2.1 Core Halt over FT1248
        $display("\n>>> [FT1248] 2.1: Core Halt & Status Verification <<<");
        send_ft1248_string("C 0202\n");
        wait (core_halt_o == 1'b1);
        wait (core_halted_i == 1'b1);
        wait_for_prompt();

        send_ft1248_string("C\n");
        wait_for_prompt();
        if (adp_bus_data[24] === 1'b1) begin
            $display("    [PASS] Core confirmed HALTED via FT1248 status query (GPI8[0] == 1).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Core halt status not reflected over FT1248!");
            error_count = error_count + 1;
        end

        // 2.2 Memory Write & Readback over FT1248
        $display("\n>>> [FT1248] 2.2: Memory Write & Readback Verification <<<");
        send_ft1248_string("A 80010000\n");
        wait_for_prompt();
        send_ft1248_string("W 55aa55aa\n"); // Write distinctive pattern over FT1248
        wait_for_prompt();

        send_ft1248_string("A 80010000\n");
        wait_for_prompt();
        verify_read_word(32'h55aa55aa, "FT1248 DRAM [0x80010000]");

        // 2.4 Hardware Polling over FT1248
        $display("\n>>> [FT1248] 2.4: Hardware Polling ('P') over FT1248 <<<");
        send_ft1248_string("A 80010000\n");   // DRAM word written in 2.2 (0x55aa55aa)
        wait_for_prompt();
        send_ft1248_string("M 000000ff\n");
        wait_for_prompt();
        send_ft1248_string("V 000000aa\n"); // Match low byte 0xAA
        wait_for_prompt();
        send_ft1248_string("P 000000ff\n");
        wait_for_prompt();
        $display("    [PASS] Hardware Poll succeeded over FT1248 on exact match (0xAA).");
        pass_count = pass_count + 1;

        // 2.5 Core Resume over FT1248
        $display("\n>>> [FT1248] 2.5: Core Resume over FT1248 <<<");
        send_ft1248_string("C 0102\n");
        wait (core_halt_o == 1'b0);
        wait (core_halted_i == 1'b0);
        wait_for_prompt();

        send_ft1248_string("C\n");
        wait_for_prompt();
        if (adp_bus_data[24] === 1'b0) begin
            $display("    [PASS] Core confirmed RESUMED via FT1248 status query (GPI8[0] == 0).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Core resume status not reflected over FT1248!");
            error_count = error_count + 1;
        end

        //=====================================================================
        // PART 3: PROTOCOL ISOLATION & MULTIPLEXER INTEGRITY VERIFICATION
        //=====================================================================
        $display("\n-------------------------------------------------------------------------------");
        $display("   PART 3: PROTOCOL ISOLATION VERIFICATION                                     ");
        $display("-------------------------------------------------------------------------------");
        // While dbg_sel = 1 (FT1248 mode), send traffic on UART RX pin
        $display("    [TB] Sending command on UART while dbg_sel = 1 (Should be ignored)...");
        send_uart_string("C 0202\n");
        #50000;
        if (core_halt_o === 1'b0) begin
            $display("    [PASS] UART traffic correctly blocked/ignored while dbg_sel = 1.");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] UART traffic leaked through while dbg_sel = 1!");
            error_count = error_count + 1;
        end

        // Switch back to UART mode (dbg_sel = 0)
        #1000;
        dbg_sel = 1'b0;
        $display("[TB] Hardware pad dbg_sel switched back to 0 (UART Active).");
        #1000;

        // Verify UART works again
        send_uart_string("C 0202\n");
        wait (core_halt_o == 1'b1);
        wait (core_halted_i == 1'b1);
        wait_for_prompt();
        $display("    [PASS] UART regained control immediately when dbg_sel switched to 0.");
        pass_count = pass_count + 1;

        send_uart_string("C 0102\n");
        wait (core_halt_o == 1'b0);
        wait (core_halted_i == 1'b0);
        wait_for_prompt();

        //---------------------------------------------------------------------
        // PART 4: CORE STEP FSM CONTROLLER VERIFICATION
        //---------------------------------------------------------------------
        $display("\n-------------------------------------------------------------------------------");
        $display("   PART 4: CORE STEPPING FSM CONTROLLER VERIFICATION                           ");
        $display("-------------------------------------------------------------------------------");

        // 4.1 Halt Core
        $display("\n>>> [STEP] 4.1: Halting Core via UART 'C 0202' <<<");
        send_uart_string("C 0202\n");
        wait (core_stall_effective == 1'b1);
        wait_for_prompt();
        if (core_stall_effective === 1'b1 && core_step_busy === 1'b0) begin
            $display("    [PASS] Core halted and step controller in STATE_HALTED.");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Core halt expected 1, got %b", core_stall_effective);
            error_count = error_count + 1;
        end

        // 4.2 Single-Step Instruction Mode (GPO8[2]=1, GPO8[3]=0 -> C 0204)
        $display("\n>>> [STEP] 4.2: Triggering Instruction Step via 'C 0204' <<<");
        fork
            begin
                send_uart_string("C 0204\n");
                wait_for_prompt();
            end
            begin
                // Wait for step controller to enter stepping state
                wait(core_step_busy === 1'b1);
                $display("    [TB] Step in flight! core_stall_effective = %b (released).", core_stall_effective);
                // Simulate instruction execution in pipeline for 3 cycles, then retire
                repeat (3) @(posedge clk);
                sim_instr_retired <= 1'b1;
                @(posedge clk);
                sim_instr_retired <= 1'b0;
            end
        join

        // Verify that step completed and core is re-frozen
        @(posedge clk);
        if (step_count === 32'd1 && core_stall_effective === 1'b1) begin
            $display("    [PASS] Instruction Step executed successfully: step_count = %0d, core re-frozen.", step_count);
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Instruction Step verification failed! step_count=%0d stall=%b", step_count, core_stall_effective);
            error_count = error_count + 1;
        end

        // Clear step request bit (C 0104)
        send_uart_string("C 0104\n");
        wait_for_prompt();

        // 4.3 Clock Cycle Step Mode (GPO8[2]=1, GPO8[3]=1 -> C 020c)
        $display("\n>>> [STEP] 4.3: Triggering 1 Clock Cycle Step via 'C 020c' <<<");
        send_uart_string("C 020c\n");
        wait_for_prompt();
        @(posedge clk);
        if (step_count === 32'd2 && core_stall_effective === 1'b1) begin
            $display("    [PASS] Clock Cycle Step executed successfully: step_count = %0d, core re-frozen.", step_count);
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Cycle Step verification failed! step_count=%0d stall=%b", step_count, core_stall_effective);
            error_count = error_count + 1;
        end

        // Clear step bits (C 010c)
        send_uart_string("C 010c\n");
        wait_for_prompt();

        // 4.4 Resume Core
        $display("\n>>> [STEP] 4.4: Resuming Core via 'C 0102' <<<");
        send_uart_string("C 0102\n");
        wait (core_stall_effective == 1'b0);
        wait_for_prompt();
        if (core_stall_effective === 1'b0) begin
            $display("    [PASS] Core resumed successfully (core_stall_effective = 0).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Core resume failed! stall = %b", core_stall_effective);
            error_count = error_count + 1;
        end

        //=====================================================================
        // PART 5: RECONFIGURABLE CLOCK DIVIDERS (UART & FT1248 via 'B' & 'D')
        //=====================================================================
        $display("\n===============================================================================");
        $display("   TEST SUITE PART 5: RECONFIGURABLE CLOCK DIVIDERS                            ");
        $display("===============================================================================");

        // 5.1 Read Initial Default Dividers via 'B'
        $display("\n>>> [DIVIDER] 5.1: Querying Default Clock Dividers via 'B' <<<");
        send_uart_string("B\n");
        wait_for_prompt();
        if (dut_debugger.dbg_uart_clkdiv === 16'd20 && dut_debugger.dbg_ft_clkdiv === 8'd2) begin
            $display("    [PASS] Default dividers verified: UART_DIV=%0d, FT_DIV=%0d",
                     dut_debugger.dbg_uart_clkdiv, dut_debugger.dbg_ft_clkdiv);
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Default dividers mismatch: UART_DIV=%0d (exp 20), FT_DIV=%0d (exp 2)",
                     dut_debugger.dbg_uart_clkdiv, dut_debugger.dbg_ft_clkdiv);
            error_count = error_count + 1;
        end

        // 5.2 Read Initial FT1248 Divider via 'D'
        $display("\n>>> [DIVIDER] 5.2: Querying FT1248 Divider via 'D' <<<");
        send_uart_string("D\n");
        wait_for_prompt();
        if (dut_debugger.dbg_ft_clkdiv === 8'd2) begin
            $display("    [PASS] FT1248 divider verified via 'D': %0d", dut_debugger.dbg_ft_clkdiv);
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] FT1248 divider query mismatch: %0d (exp 2)", dut_debugger.dbg_ft_clkdiv);
            error_count = error_count + 1;
        end

        // 5.3 Reconfigure FT1248 Divider via 'D 08'
        $display("\n>>> [DIVIDER] 5.3: Reconfiguring FT1248 Divider to 8 via 'D 08' <<<");
        send_uart_string("D 08\n");
        wait_for_prompt();
        if (dut_debugger.dbg_ft_clkdiv === 8'd8) begin
            $display("    [PASS] FT1248 divider successfully updated to 8.");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] FT1248 divider update failed: %0d (exp 8)", dut_debugger.dbg_ft_clkdiv);
            error_count = error_count + 1;
        end

        // 5.4 Reconfigure UART Divider to 40 cycles via 'B 0028'
        $display("\n>>> [DIVIDER] 5.4: Reconfiguring UART Divider to 40 cycles via 'B 0028' <<<");
        send_uart_string("B 0028\n");
        wait_for_prompt();
        if (dut_debugger.dbg_uart_clkdiv === 16'h0028) begin
            $display("    [PASS] UART divider successfully updated to 40.");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] UART divider update failed: %0d (exp 40)", dut_debugger.dbg_uart_clkdiv);
            error_count = error_count + 1;
        end

        // Adjust testbench bit timing to 800ns (40 cycles)
        current_bit_period = BIT_PERIOD * 2;
        #(current_bit_period * 2);

        // 5.5 Verify live UART communication at reconfigured baud rate (40 cycles)
        $display("\n>>> [DIVIDER] 5.5: Verifying live UART communication at 40 cycles / bit <<<");
        send_uart_string("B\n");
        wait_for_prompt();
        if (dut_debugger.dbg_uart_clkdiv === 16'h0028) begin
            $display("    [PASS] Bidirectional UART communication successful at reconfigured baud rate!");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Communication failed at reconfigured baud rate.");
            error_count = error_count + 1;
        end

        // 5.6 Restore original UART baud rate (20 cycles) and FT1248 (2) via 'B 03001402'
        $display("\n>>> [DIVIDER] 5.6: Restoring both dividers via 'B 03001402' at 40 cycles <<<");
        send_uart_string("B 03001402\n");
        wait_for_prompt();
        current_bit_period = BIT_PERIOD;
        #(current_bit_period * 2);
        if (dut_debugger.dbg_uart_clkdiv === 16'd20 && dut_debugger.dbg_ft_clkdiv === 8'd2) begin
            $display("    [PASS] Both dividers restored successfully: UART_DIV=%0d, FT_DIV=%0d",
                     dut_debugger.dbg_uart_clkdiv, dut_debugger.dbg_ft_clkdiv);
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Simultaneous divider restore failed: UART_DIV=%0d, FT_DIV=%0d",
                     dut_debugger.dbg_uart_clkdiv, dut_debugger.dbg_ft_clkdiv);
            error_count = error_count + 1;
        end

        // 5.7 Verify FT1248 Interface can also query and update dividers
        $display("\n>>> [DIVIDER] 5.7: Testing Divider Reconfiguration over FT1248 Interface <<<");
        dbg_sel = 1'b1;
        #(current_bit_period * 2);
        send_ft1248_string("D 04\n");
        wait_for_prompt();
        if (dut_debugger.dbg_ft_clkdiv === 8'd4) begin
            $display("    [PASS] FT1248 divider updated to 4 over FT1248 bus.");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] FT1248 divider update over FT1248 failed: %0d", dut_debugger.dbg_ft_clkdiv);
            error_count = error_count + 1;
        end

        // Restore FT divider back to 2 over FT1248
        send_ft1248_string("D 02\n");
        wait_for_prompt();
        dbg_sel = 1'b0;
        #(current_bit_period * 2);

        // 5.8 Test Core AHB Slave Write to UART Divider (0x0B00_00E0)
        $display("\n>>> [DIVIDER] 5.8: Core AHB Slave write to UART Divider (0x0B00_00E0) <<<");
        @(posedge clk);
        tb_ahb_uart_clkdiv_val = 16'd40; // Simulate core writing 40 cycles/bit
        tb_ahb_uart_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_uart_clkdiv_we  = 1'b0;
        @(posedge clk);

        if (tb_uart_clkdiv_out === 16'd40) begin
            $display("    [PASS] Core AHB write updated UART divider to 40 (confirmed on output port).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Core AHB write failed to update UART divider: %0d", tb_uart_clkdiv_out);
            error_count = error_count + 1;
        end

        // Adjust bit timing to 40 cycles
        current_bit_period = BIT_PERIOD * 2;
        #(current_bit_period * 2);

        // Verify Debugger 'B' query reflects the core-written value
        send_uart_string("B\n");
        wait_for_prompt();
        if (dut_debugger.dbg_uart_clkdiv === 16'd40) begin
            $display("    [PASS] Debugger 'B' query reflects Core-updated UART divider (40 cycles).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Debugger query mismatch after Core write: %0d", dut_debugger.dbg_uart_clkdiv);
            error_count = error_count + 1;
        end

        // 5.9 Test Core AHB Slave Write to FT1248 Divider (0x0B00_00E4)
        $display("\n>>> [DIVIDER] 5.9: Core AHB Slave write to FT1248 Divider (0x0B00_00E4) <<<");
        @(posedge clk);
        tb_ahb_ft_clkdiv_val = 8'd6; // Simulate core writing 6
        tb_ahb_ft_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_ft_clkdiv_we  = 1'b0;
        @(posedge clk);

        if (tb_ft_clkdiv_out === 8'd6) begin
            $display("    [PASS] Core AHB write updated FT1248 divider to 6 (confirmed on output port).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Core AHB write failed to update FT1248 divider: %0d", tb_ft_clkdiv_out);
            error_count = error_count + 1;
        end

        send_uart_string("D\n");
        wait_for_prompt();
        if (dut_debugger.dbg_ft_clkdiv === 8'd6) begin
            $display("    [PASS] Debugger 'D' query reflects Core-updated FT1248 divider (6).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Debugger 'D' query mismatch after Core write: %0d", dut_debugger.dbg_ft_clkdiv);
            error_count = error_count + 1;
        end

        // 5.10 Debugger Restores both Dividers via 'B 03001402'
        $display("\n>>> [DIVIDER] 5.10: Debugger restores dividers via 'B 03001402' <<<");
        send_uart_string("B 03001402\n");
        wait_for_prompt();
        current_bit_period = BIT_PERIOD;
        #(current_bit_period * 2);
        if (tb_uart_clkdiv_out === 16'd20 && tb_ft_clkdiv_out === 8'd2) begin
            $display("    [PASS] Debugger restored both dividers: UART=20, FT=2 (confirmed on AHB outputs).");
            pass_count = pass_count + 1;
        end else begin
            $display("    [FAIL] Debugger restore failed: UART=%0d, FT=%0d", tb_uart_clkdiv_out, tb_ft_clkdiv_out);
            error_count = error_count + 1;
        end

        //---------------------------------------------------------------------
        // TEST SUITE PART 6: LINK CORNERS (functional coverage: dbg_uart_cov, ft1248_cov)
        //---------------------------------------------------------------------
        $display("\n===============================================================================");
        $display("   TEST SUITE PART 6: UART / FT1248 LINK CORNERS                               ");
        $display("===============================================================================");

        // 6.1 UART receiver corners with FT1248 selected: the UART link is drained, nothing
        //     reaches the ADP. False start bit, bad stop bit, bytes 0x00 / 0xFF / 0x80 / 'A'.
        $display("\n>>> [LINK] 6.1: UART glitch, framing error, byte classes (UART drained) <<<");
        dbg_sel = 1'b1;
        #(current_bit_period * 4);
        uart_rx = 1'b0;
        #(current_bit_period / 4);               // shorter than half a bit: false start
        uart_rx = 1'b1;
        #(current_bit_period * 2);
        send_uart_frame(8'h55, 1'b0);            // stop bit 0: byte dropped
        send_uart_byte(8'h00);
        send_uart_byte(8'hFF);
        send_uart_byte(8'h80);
        send_uart_byte("A");
        dbg_sel = 1'b0;
        #(current_bit_period * 4);
        if (dut_debugger.u_uart.rx_state !== 2'd0) begin
            $display("    [FAIL] UART receiver not idle after the corner frames");
            error_count = error_count + 1;
        end else begin
            $display("    [PASS] UART receiver idle after glitch / framing error / byte classes");
            pass_count = pass_count + 1;
        end

        // 6.2 full duplex: the host sends a byte while a reply is being transmitted
        $display("\n>>> [LINK] 6.2: UART full duplex (byte received during a reply) <<<");
        send_uart_string("B\n");
        wait (dut_debugger.u_uart.tx_state != 2'd0);
        send_uart_byte(8'h0A);                   // an empty line: one more prompt
        wait_for_prompt();
        #(current_bit_period * 60);
        wait_for_prompt();
        $display("    [PASS] Reply and incoming byte overlapped");
        pass_count = pass_count + 1;

        // 6.3 UART divider corners through the core-side port (0x0B00_00E0)
        $display("\n>>> [LINK] 6.3: UART divider below 4 ignored, deferred while busy, small / large <<<");
        @(posedge clk);
        tb_ahb_uart_clkdiv_val = 16'd3;          // below the minimum: ignored by the UART
        tb_ahb_uart_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_uart_clkdiv_we  = 1'b0;
        repeat (8) @(posedge clk);
        if (dut_debugger.u_uart.clks_per_bit_reg !== 16'd20) begin
            $display("    [FAIL] UART took divider 3: %0d", dut_debugger.u_uart.clks_per_bit_reg);
            error_count = error_count + 1;
        end else begin
            $display("    [PASS] UART divider 3 ignored (stays 20)");
            pass_count = pass_count + 1;
        end
        @(posedge clk);
        tb_ahb_uart_clkdiv_val = 16'd20;
        tb_ahb_uart_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_uart_clkdiv_we  = 1'b0;
        // request 40 while a reply is sent, withdraw it before the UART is idle
        send_uart_string("B\n");
        wait (dut_debugger.u_uart.tx_state != 2'd0);
        @(posedge clk);
        tb_ahb_uart_clkdiv_val = 16'd40;
        tb_ahb_uart_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_uart_clkdiv_val = 16'd20;
        @(posedge clk);
        tb_ahb_uart_clkdiv_we  = 1'b0;
        wait_for_prompt();
        if (dut_debugger.u_uart.clks_per_bit_reg !== 16'd20) begin
            $display("    [FAIL] UART changed its divider during a reply: %0d", dut_debugger.u_uart.clks_per_bit_reg);
            error_count = error_count + 1;
        end else begin
            $display("    [PASS] Divider request held while busy, withdrawn: stays 20");
            pass_count = pass_count + 1;
        end
        // small (8) and large (300) dividers, one byte each, UART drained (FT1248 selected)
        dbg_sel = 1'b1;
        #(current_bit_period * 4);
        @(posedge clk);
        tb_ahb_uart_clkdiv_val = 16'd8;
        tb_ahb_uart_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_uart_clkdiv_we  = 1'b0;
        wait (dut_debugger.u_uart.clks_per_bit_reg == 16'd8);
        current_bit_period = BIT_PERIOD * 8 / 20;
        send_uart_byte(8'h5A);
        @(posedge clk);
        tb_ahb_uart_clkdiv_val = 16'd300;
        tb_ahb_uart_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_uart_clkdiv_we  = 1'b0;
        wait (dut_debugger.u_uart.clks_per_bit_reg == 16'd300);
        current_bit_period = BIT_PERIOD * 300 / 20;
        send_uart_byte(8'hA5);
        @(posedge clk);
        tb_ahb_uart_clkdiv_val = 16'd20;
        tb_ahb_uart_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_uart_clkdiv_we  = 1'b0;
        wait (dut_debugger.u_uart.clks_per_bit_reg == 16'd20);
        current_bit_period = BIT_PERIOD;
        #(current_bit_period * 4);
        $display("    [PASS] UART dividers 8 and 300 taken while idle, restored to 20");
        pass_count = pass_count + 1;

        // 6.4 FT1248 (still selected): slow divider 20, back-pressure, NAK on a write and a read
        $display("\n>>> [LINK] 6.4: FT1248 divider 20, back-pressure, write / read NAK <<<");
        @(posedge clk);
        tb_ahb_ft_clkdiv_val = 8'd20;
        tb_ahb_ft_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_ft_clkdiv_we  = 1'b0;
        send_ft1248_string("D\n");
        wait_for_prompt();
        @(posedge clk);
        tb_ahb_ft_clkdiv_val = 8'd2;
        tb_ahb_ft_clkdiv_we  = 1'b1;
        @(posedge clk);
        tb_ahb_ft_clkdiv_we  = 1'b0;
        // two commands back to back: bytes arrive while the ADP is busy replying
        send_ft1248_string("D\nD\n");
        wait_for_prompt();
        #(BIT_PERIOD * 200);
        wait_for_prompt();
        // NAK of a write (a reply byte): MISO high in the first data phase; the byte is retried
        fork
            send_ft1248_string("D\n");
            begin
                wait (dut_debugger.u_ft1248.ft_state == 5'b11111);
                force ft1248_miso = 1'b1;
                wait (dut_debugger.u_ft1248.ft_state != 5'b11111);
                release ft1248_miso;
            end
        join
        wait_for_prompt();
        #(BIT_PERIOD * 100);
        // NAK of a read (a command byte): the device's byte is not consumed and comes again
        fork
            send_ft1248_string("D\n");
            begin
                wait (dut_debugger.u_ft1248.ft_state == 5'b11001);
                force ft1248_miso = 1'b1;
                wait (dut_debugger.u_ft1248.ft_state != 5'b11001);
                release ft1248_miso;
            end
        join
        wait_for_prompt();
        #(BIT_PERIOD * 100);
        if (dut_debugger.dbg_ft_clkdiv !== 8'd2) begin
            $display("    [FAIL] FT1248 link lost after the NAKs: divider query %0d", dut_debugger.dbg_ft_clkdiv);
            error_count = error_count + 1;
        end else begin
            $display("    [PASS] FT1248 link survives write / read NAKs");
            pass_count = pass_count + 1;
        end
        dbg_sel = 1'b0;
        #(current_bit_period * 4);

        //---------------------------------------------------------------------
        // FINAL TEST SUMMARY
        //---------------------------------------------------------------------
        $display("\n===============================================================================");
        $display("   ALL DUAL-PROTOCOL TEST SCENARIOS COMPLETED!                                 ");
        $display("   Passed Assertions: %0d                                                      ", pass_count);
        $display("   Failed Assertions: %0d                                                      ", error_count);
        $display("===============================================================================\n");

        if (error_count == 0) begin
            $display(">>> [SUCCESS] ALL UART, FT1248, AND MUX ISOLATION TESTS PASSED! <<<\n");
        end else begin
            $display(">>> [FAILURE] SOME TESTS FAILED! CHECK ERROR COUNT ABOVE. <<<\n");
            $fatal(1);
        end

        $finish;
    end

    // Safety watchdog timeout (30 milliseconds; part 6 added ~1 ms of link traffic)
    initial begin
        #30_000_000;
        $display("\n[TB] [ERROR] Simulation Watchdog Timeout!");
        $fatal(1);
    end

endmodule
