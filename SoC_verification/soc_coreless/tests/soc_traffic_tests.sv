// =============================================================================
// Tests: soc_traffic_test_base, soc_reset_traffic_test, soc_longrun_traffic_test
// Purpose: Checklist 6.14 (random/stress traffic, resets during traffic, wait states)
//          and 6.18 (no deadlock in long runs).
//
//  soc_traffic_test_base : self-checking random AHB traffic. One transfer per operation:
//      writes/reads to a pool of IRAM/DRAM words, writes/reads of RW peripheral registers,
//      reads of unmapped holes (AHB ERROR + 0xDEADC0DE, R11), idle gaps. A reference model is kept;
//      a result is compared only if no reset touched the transfer. After every system
//      reset the register model returns to the reset values (so registers are checked
//      right after each reset) and the RAM model is dropped (RAM storage is not reset).
//
//  soc_reset_traffic_test : +RESETS=<n> (default 20) system resets at random points while
//      traffic runs, 1..16 cycles long, a quarter of them back-to-back double resets.
//      After each reset: reset values, bus alive, unmapped reads, then the next round.
//      Ends with a clean phase that must have zero mismatches. Build with
//      +define+SOC_RAM_LATENCY=<n> to reset in the middle of RAM wait states.
//
//  soc_longrun_traffic_test : +TRANSFERS=<n> (default 300000) random transfers with
//      interrupt sources toggling, no resets. The liveness checker in the testbench
//      (soc_liveness_checker) asserts that the bus never hangs.
// =============================================================================

`ifndef SOC_TRAFFIC_TESTS_SV
`define SOC_TRAFFIC_TESTS_SV

class soc_traffic_test_base extends soc_check_test_base;
    `uvm_component_utils(soc_traffic_test_base)

    localparam int POOL = 256;
    bit [31:0] pool_addr [POOL];      // IRAM / DRAM word addresses used by the traffic
    bit [31:0] pool_val  [POOL];
    bit        pool_valid[POOL];

    // RW registers exercised by the traffic: address, mask, reset value
    // R12: SYSCTRL RESET_VEC replaces the removed SCRATCHPAD (no core here: no side effect)
    bit [31:0] reg_addr [6] = '{32'h1008_0004, 32'h1006_000C, 32'h1000_0007, 32'h0C20_0000, 32'h1004_0050, 32'h0200_4004};
    bit [31:0] reg_mask [6] = '{32'hFFFF_FFFF, 32'hFFFF_FFFF, 32'h0000_00FF, 32'h0000_0007, 32'h0000_0007, 32'hFFFF_FFFF};
    bit [31:0] reg_reset[6] = '{32'h0000_1000, 32'h0,         32'h0,         32'h0,         32'h0,         32'hFFFF_FFFF};
    bit [31:0] reg_val  [6];
    bit        reg_valid[6];          // 0 after a write that overlapped a reset (value uncertain)

    bit [31:0] holes[6] = '{32'h0000_0000, 32'h2000_0000, 32'h4000_0000, 32'h8000_8000, 32'h8001_8000, 32'hFFFF_FFFC};

    int unsigned model_resets;
    int unsigned n_ops, n_compared, n_skipped;

    function new(string name = "soc_traffic_test_base", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    function void init_model();
        int unsigned off = $urandom_range(0, 8191);
        for (int i = 0; i < POOL; i++) begin
            // half IRAM, half DRAM; distinct words spread over each 32 KB window (stride 61 is
            // coprime with 8192 words, so no two pool entries alias the same word)
            pool_addr[i]  = (i < POOL/2 ? 32'h8000_0000 : 32'h8001_0000) | ((((i % (POOL/2)) * 61 + off) % 8192) << 2);
            pool_valid[i] = 1'b0;
        end
        foreach (reg_val[r]) begin reg_val[r] = reg_reset[r]; reg_valid[r] = 1'b1; end
        model_resets = rst_vif.reset_count;
    endfunction

    // After a system reset: registers are back at their reset values, RAM contents are
    // whatever they were (storage is not reset) but writes near the reset are uncertain.
    function void sync_model();
        if (rst_vif.reset_count != model_resets) begin
            foreach (pool_valid[i]) pool_valid[i] = 1'b0;
            foreach (reg_val[r])    begin reg_val[r] = reg_reset[r]; reg_valid[r] = 1'b1; end
            model_resets = rst_vif.reset_count;
        end
    endfunction

    // 1 if no reset was active or started from 'r0' (count at start) until now
    function bit quiet_since(int unsigned r0, bit q0);
        return q0 && !rst_vif.unsettled() && (rst_vif.reset_count == r0);
    endfunction

    function void compare(bit [31:0] got, bit [31:0] exp, string what);
        n_compared++;
        expect_eq(got, exp, what);
    endfunction

    // One random transfer
    task traffic_op();
        int unsigned r0, k, i;
        bit          q0, resp;
        bit [31:0]   d, got;
        sync_model();
        r0 = rst_vif.reset_count;
        q0 = !rst_vif.unsettled();
        k  = $urandom_range(0, 99);
        n_ops++;
        if (k < 33) begin                                   // RAM write
            i = $urandom_range(0, POOL-1);
            d = $urandom();
            s.write_word(pool_addr[i], d);
            pool_val[i]   = d;
            pool_valid[i] = quiet_since(r0, q0);
        end else if (k < 66) begin                          // RAM read
            i = $urandom_range(0, POOL-1);
            s.read_word(pool_addr[i], got, resp);
            if (pool_valid[i] && quiet_since(r0, q0))
                compare(got, pool_val[i], $sformatf("RAM 0x%08h", pool_addr[i]));
            else n_skipped++;
        end else if (k < 76) begin                          // register write
            i = $urandom_range(0, 5);
            d = $urandom() & reg_mask[i];
            if (reg_addr[i] == 32'h1000_0007) s.write_word(reg_addr[i], {4{d[7:0]}});
            else                              s.write_word(reg_addr[i], d);
            reg_val[i]   = d;
            reg_valid[i] = quiet_since(r0, q0);
        end else if (k < 90) begin                          // register read
            i = $urandom_range(0, 5);
            s.read_word(reg_addr[i], got, resp);
            if (reg_valid[i] && quiet_since(r0, q0))
                compare(got & reg_mask[i], reg_val[i], $sformatf("register 0x%08h", reg_addr[i]));
            else n_skipped++;
        end else if (k < 95) begin                          // unmapped hole
            i = $urandom_range(0, 5);
            s.read_word(holes[i], got, resp);
            if (quiet_since(r0, q0)) begin
                compare(got, 32'hDEAD_C0DE, $sformatf("unmapped 0x%08h", holes[i]));
                compare({31'd0, resp}, 32'd1, $sformatf("unmapped 0x%08h: ERROR response", holes[i]));
            end
            else n_skipped++;
        end else begin                                      // idle gap
            clk($urandom_range(1, 12));
        end
    endtask

    function void traffic_report(string what);
        `uvm_info("TEST", $sformatf("%s: %0d operations, %0d results compared, %0d skipped (overlapped a reset)",
                                    what, n_ops, n_compared, n_skipped), UVM_NONE)
    endfunction

endclass : soc_traffic_test_base

// -----------------------------------------------------------------------------
class soc_reset_traffic_test extends soc_traffic_test_base;
    `uvm_component_utils(soc_reset_traffic_test)

    function new(string name = "soc_reset_traffic_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    task post_reset_checks(int round);
        string t = $sformatf("round %0d after reset:", round);
        chk(32'h1008_0000, 32'h10, 32'h33, {t, " SYSCTRL RESET_CTRL = POR"});
        chk(32'h1008_0018, 32'h1709_50C1, 32'hFFFF_FFFF, {t, " SYSCTRL SYS_ID"});
        chk(32'h1008_0004, 32'h0000_1000, 32'hFFFF_FFFF, {t, " SYSCTRL RESET_VEC reset"});
        chk(32'h1006_000C, 32'h0, 32'hFFFF_FFFF, {t, " GPIO OUTPUT_VAL reset"});
        chk(32'h0C20_0000, 32'h0, 32'hFFFF_FFFF, {t, " PLIC THRESHOLD reset"});
        chk(32'h1004_0050, 32'h0, 32'hFFFF_FFFF, {t, " SPI TXMARK reset"});
        chk(32'h0200_4004, 32'hFFFF_FFFF, 32'hFFFF_FFFF, {t, " CLINT MTIMECMPH reset"});
        chk8(32'h1000_0007, 8'h00, 8'hFF, {t, " UART SCR reset"});
        chk_err(32'h4000_0000, {t, " unmapped read"});
        wr(32'h8001_7FF0, 32'hA000_0000 | round);
        chk(32'h8001_7FF0, 32'hA000_0000 | round, 32'hFFFF_FFFF, {t, " DRAM write/read"});
        wr(32'h8000_7FF0, 32'hB000_0000 | round);
        chk(32'h8000_7FF0, 32'hB000_0000 | round, 32'hFFFF_FFFF, {t, " IRAM write/read"});
    endtask

    virtual task run_phase(uvm_phase phase);
        int unsigned n_resets;
        bit          stop;
        phase.raise_objection(this);
        if (!$value$plusargs("RESETS=%d", n_resets)) n_resets = 20;
        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", $sformatf(" SOC RESET-DURING-TRAFFIC TEST (6.14): %0d resets", n_resets), UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)
        start_ahb();
        clk(5);
        init_model();

        for (int round = 0; round < n_resets; round++) begin
            int unsigned delay = $urandom_range(20, 1500);
            int unsigned len   = $urandom_range(1, 16);
            bit          dbl   = ($urandom_range(0, 3) == 0);
            stop = 0;
            fork
                begin
                    while (!stop) traffic_op();
                end
                begin
                    clk(delay);
                    stop = 1;                       // traffic stops after the transfer in flight
                    rst_vif.pulse_reset(len);
                    if (dbl) begin                  // back-to-back reset
                        clk($urandom_range(0, 4));
                        rst_vif.pulse_reset($urandom_range(1, 8));
                    end
                end
            join
            wait (!rst_vif.dut_reset);      // R12: system reset released 2 + 16 clocks after the pad
            clk(5);
            `uvm_info("TEST", $sformatf("round %0d: reset after %0d cycles, %0d cycles long%s",
                                        round, delay, len, dbl ? ", then a second reset" : ""), UVM_LOW)
            post_reset_checks(round);
        end

        // Clean phase: traffic without resets, every result is compared
        `uvm_info("TEST", "--- Clean traffic phase after the last reset ---", UVM_LOW)
        for (int i = 0; i < 2000; i++) traffic_op();

        traffic_report("Reset-during-traffic");
        expect_true(rst_vif.reset_count >= n_resets, $sformatf("%0d test resets applied", rst_vif.reset_count));
        summary("Reset-during-traffic test");
        #100;
        phase.drop_objection(this);
    endtask

endclass : soc_reset_traffic_test

// -----------------------------------------------------------------------------
class soc_longrun_traffic_test extends soc_traffic_test_base;
    `uvm_component_utils(soc_longrun_traffic_test)

    gpio_base_seq gpio_seq;

    function new(string name = "soc_longrun_traffic_test", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    virtual task run_phase(uvm_phase phase);
        int unsigned n_tr;
        longint unsigned t0;
        bit stop;
        phase.raise_objection(this);
        if (!$value$plusargs("TRANSFERS=%d", n_tr)) n_tr = 300000;
        `uvm_info("TEST", "==================================================", UVM_NONE)
        `uvm_info("TEST", $sformatf(" SOC LONG-RUN NO-DEADLOCK TEST (6.18): %0d transfers", n_tr), UVM_NONE)
        `uvm_info("TEST", "==================================================", UVM_NONE)
        start_ahb();
        gpio_seq = gpio_base_seq::type_id::create("gpio_seq");
        gpio_seq.start(env.gpio_ag.sequencer);
        clk(5);
        init_model();
        // interrupt sources active during the run: GPIO edges -> PLIC -> MExtInt, CLINT timer
        wr(32'h1006_0004, 32'hFFFF_FFFF);                    // GPIO inputs enabled
        wr(32'h1006_0018, 32'h0000_00FF);                    // rising-edge interrupts on pins 7:0
        wr(32'h0C00_0008, 32'd5); wr(32'h0C00_2000, 32'h04); // PLIC: GPIO source enabled
        t0 = $time;
        stop = 0;
        fork
            begin
                for (int unsigned i = 0; i < n_tr; i++) begin
                    traffic_op();
                    if (i % 50000 == 49999)
                        `uvm_info("TEST", $sformatf("%0d transfers done, %0d compared", i + 1, n_compared), UVM_LOW)
                end
                stop = 1;
            end
            begin
                while (!stop) begin
                    gpio_seq.drive_pattern($urandom(), 32'h0000_00FF, $urandom_range(20, 400));
                end
            end
        join
        wr(32'h1006_001C, 32'hFFFF_FFFF);
        wr(32'h0C00_2000, 32'h0);
        traffic_report("Long run");
        `uvm_info("TEST", $sformatf("Long run lasted %0d ns (%0d cycles at 50 MHz)", $time - t0, ($time - t0) / 20), UVM_NONE)
        expect_true(n_compared > n_tr / 4, "most transfers were checked");
        summary("Long-run no-deadlock test");
        #100;
        phase.drop_objection(this);
    endtask

endclass : soc_longrun_traffic_test

`endif // SOC_TRAFFIC_TESTS_SV
