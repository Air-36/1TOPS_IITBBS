// =============================================================================
// tb_gls_jtag.sv - IEEE 1149.1 JTAG / boundary-scan test for GLS of riscv_soc_chip
//
// Nothing about the TAP is hard-coded: the test finds the instruction length, the
// length of the data register behind every opcode, the boundary register, and which
// boundary cell belongs to which pin. Opcodes from the BSDL can be passed to check
// them exactly (netlist/soc_synth.bsdl: INSTRUCTION_LENGTH, INSTRUCTION_OPCODE).
//
// Checks:
//   1. trst_n reset and TMS reset (5 x TMS=1) select IDCODE or BYPASS, tdo has no X
//   2. Capture-IR gives ...01 in the two lowest bits; instruction length found
//   3. BYPASS (all ones): 1-bit register, captures 0, data comes out one TCK later
//   4. every opcode: length of its data register (1 = bypass, 32 = IDCODE, L = boundary)
//   5. SAMPLE: the boundary register captures with no X; every input pin
//      (and every GPIO / ft1248_miosio as input) moves its own boundary cell
//   6. EXTEST: every output pin can be driven to 0 and to 1 from the boundary register,
//      every bidirectional pin also released to Z; then a full pattern and its inverse
//      are driven on all pins at once and read back on the pins and through the
//      GPIO input cells (loopback inside the pad ring)
//   7. back to normal: TAP reset, chip reset released, debugger prompt ']' on uart_tx
//
// The core clock is stopped while JTAG runs (chip held in reset), so the run is quick.
//
// Plusargs:
//   +IR_LEN=<n>          instruction length (default: found by the test)
//   +OP_EXTEST=<bin>     EXTEST opcode, e.g. +OP_EXTEST=0000 (default: found by the test)
//   +OP_SAMPLE=<bin>     SAMPLE/PRELOAD opcode (default: found by the test)
//   +MAX_DR=<n>          longest data register looked for (default 1024)
//   +HALF_CLK=<ns>       core clock half-period (default 1.25 = 400 MHz)
// =============================================================================
`timescale 1ns/1ps

module tb_gls_jtag;

    // ------------------------------------------------------------------ clocks
    real half_clk_ns = 1.25;
    reg  clk = 1'b0, clk_en = 1'b1;
    always #(half_clk_ns) clk = clk_en ? ~clk : 1'b0;

    reg tck = 1'b0;
    always #50.0 tck = ~tck;            // 10 MHz TCK, as in the synthesis constraints

    // ------------------------------------------------------------------ pins
    localparam NI = 7;                  // inputs only
    localparam NO = 10;                 // outputs only
    localparam NB = 33;                 // bidirectional: GPIO[31:0], ft1248_miosio
    reg  [NI-1:0] in_v = '0;            // reset, MExtInt, UARTSin, SPIIn, dbg_sel, uart_rx, ft1248_miso
    reg  [NB-1:0] bd_v = '0;            // value the testbench drives on a bidir pin
    reg           bd_drive = 1'b0;      // 1: testbench drives the bidir pins, 0: Z
    wire [NO-1:0] out_w;
    wire [NB-1:0] bd_w;

    wire        reset = in_v[0];
    wire [31:0] GPIO;
    wire [ 0:0] ft1248_miosio;
    assign bd_w[31:0]    = GPIO;
    assign bd_w[32]      = ft1248_miosio[0];
    assign GPIO          = bd_drive ? bd_v[31:0] : 32'hz;
    assign ft1248_miosio = bd_drive ? bd_v[32]   : 1'bz;

    reg test_mode = 1'b0, scan_enable = 1'b0;
    reg tms = 1'b1, tdi = 1'b0, trst_n = 1'b0;
    wire tdo;

    riscv_soc_chip u_dut (
        .clk(clk), .reset(in_v[0]), .MExtInt(in_v[1]), .GPIO(GPIO),
        .UARTSin(in_v[2]), .UARTSout(out_w[0]),
        .SPIIn(in_v[3]), .SPIOut(out_w[1]), .SPICS(out_w[5:2]), .SPICLK(out_w[6]),
        .dbg_sel(in_v[4]), .uart_rx(in_v[5]), .uart_tx(out_w[7]),
        .ft1248_clk(out_w[8]), .ft1248_ss_n(out_w[9]), .ft1248_miso(in_v[6]),
        .ft1248_miosio(ft1248_miosio),
        .test_mode(test_mode), .scan_enable(scan_enable),
        .tck(tck), .tms(tms), .tdi(tdi), .trst_n(trst_n), .tdo(tdo)
    );

    function automatic string in_name(input integer i);
        case (i)
            0: in_name = "reset";   1: in_name = "MExtInt"; 2: in_name = "UARTSin";
            3: in_name = "SPIIn";   4: in_name = "dbg_sel"; 5: in_name = "uart_rx";
            default: in_name = "ft1248_miso";
        endcase
    endfunction
    function automatic string out_name(input integer i);
        case (i)
            0: out_name = "UARTSout"; 1: out_name = "SPIOut";
            2: out_name = "SPICS[0]"; 3: out_name = "SPICS[1]"; 4: out_name = "SPICS[2]"; 5: out_name = "SPICS[3]";
            6: out_name = "SPICLK";   7: out_name = "uart_tx";  8: out_name = "ft1248_clk";
            default: out_name = "ft1248_ss_n";
        endcase
    endfunction
    function automatic string bd_name(input integer i);
        if (i == 32) bd_name = "ft1248_miosio"; else bd_name = $sformatf("GPIO[%0d]", i);
    endfunction

    // ------------------------------------------------------------------ checks
    integer passes = 0, fails = 0;
    task automatic chk(input bit ok, input string name, input [31:0] got, input [31:0] exp);
        begin
            if (ok) passes = passes + 1; else fails = fails + 1;
            $display("[GLS %s] %s  got=%08h expected=%08h  t=%0t", ok ? "PASS" : "FAIL", name, got, exp, $time);
        end
    endtask

    // ------------------------------------------------------------------ TAP access
    localparam MAXL = 4096;
    integer   max_dr = 1024;
    reg       sin  [0:MAXL-1];          // bits to shift in  (index 0 goes in first)
    reg       sout [0:MAXL-1];          // bits shifted out  (index 0 = cell next to tdo)
    integer   tdo_x = 0;

    task automatic step(input bit m, input bit d);   // one TCK with TMS/TDI set at the falling edge
        begin @(negedge tck); tms = m; tdi = d; @(posedge tck); end
    endtask

    task automatic tap_reset_trst;
        begin
            @(negedge tck); trst_n = 1'b0; tms = 1'b1;
            repeat (3) @(posedge tck);
            @(negedge tck); trst_n = 1'b1;
            step(0, 0);                                     // Run-Test/Idle
        end
    endtask

    task automatic tap_reset_tms;
        begin repeat (5) step(1, 0); step(0, 0); end       // Test-Logic-Reset, then Run-Test/Idle
    endtask

    // From Run-Test/Idle: shift n bits through IR (ir=1) or DR (ir=0), Update, back to RTI
    task automatic shift(input bit ir, input integer n);
        integer k;
        begin
            step(1, 0);                                     // Select-DR
            if (ir) step(1, 0);                             // Select-IR
            step(0, 0);                                     // Capture
            step(0, 0);                                     // Shift
            for (k = 0; k < n; k = k + 1) begin
                @(negedge tck); tms = (k == n - 1); tdi = sin[k];
                @(posedge tck); sout[k] = tdo;
                if (tdo !== 1'b0 && tdo !== 1'b1) tdo_x = tdo_x + 1;
            end
            step(1, 0);                                     // Update
            step(0, 0);                                     // Run-Test/Idle
        end
    endtask

    // Length of IR (ir=1) or of the selected DR: flush with zeros, then ones, find the first 1
    task automatic measure(input bit ir, output integer len);
        integer k, z;
        begin
            z = ir ? 64 : max_dr + 8;
            for (k = 0; k < z + max_dr + 8; k = k + 1) sin[k] = (k >= z);
            shift(ir, z + max_dr + 8);
            len = -1;
            for (k = z; k < z + max_dr + 8 && len < 0; k = k + 1) if (sout[k] === 1'b1) len = k - z;
        end
    endtask

    integer ir_len = 0;
    task automatic load_ir(input [15:0] op);
        integer k;
        begin
            for (k = 0; k < ir_len; k = k + 1) sin[k] = op[k];
            shift(1, ir_len);
        end
    endtask

    // ------------------------------------------------------------------ boundary register
    integer bsr_len = 0;
    reg [15:0] op_extest, op_sample, op_bypass;
    bit        have_extest = 0, have_sample = 0;
    reg        cap  [0:MAXL-1];
    reg        base [0:MAXL-1];
    reg        base2 [0:MAXL-1];        // EXTEST capture with all bidir pins at 0
    reg        keep [0:MAXL-1];

    task automatic bsr_shift_const(input bit v);   // load the boundary register with all v
        integer k;
        begin for (k = 0; k < bsr_len; k = k + 1) sin[k] = v; shift(0, bsr_len); end
    endtask

    task automatic bsr_capture;                    // Capture-DR, keep the shift stage's old data
        integer k;
        begin
            for (k = 0; k < bsr_len; k = k + 1) sin[k] = 1'b0;
            shift(0, bsr_len);
            for (k = 0; k < bsr_len; k = k + 1) cap[k] = sout[k];
        end
    endtask

    // ------------------------------------------------------------------ tests
    reg [31:0] idcode_v;
    bit        has_idcode;

    task automatic t_default_dr(input string how);
        integer k;
        reg [31:0] v;
        begin
            tdo_x = 0;
            for (k = 0; k < 40; k = k + 1) sin[k] = 1'b0;
            shift(0, 40);
            for (k = 0; k < 32; k = k + 1) v[k] = sout[k];
            chk(tdo_x == 0, {"tdo has no X after ", how}, tdo_x, 0);
            if (v[0] === 1'b1) begin
                $display("[GLS] %s: default register is IDCODE = %08h (version %0h, part %04h, maker %03h)",
                         how, v, v[31:28], v[27:12], v[11:1]);
                chk(v !== 32'hFFFF_FFFF && v[11:1] !== 11'h7F, {"IDCODE value is legal after ", how}, v, v);
                has_idcode = 1; idcode_v = v;
            end else begin
                $display("[GLS] %s: default register is BYPASS (no IDCODE in this TAP)", how);
                chk(v[0] === 1'b0, {"BYPASS captures 0 after ", how}, v[0], 0);
                has_idcode = 0;
            end
        end
    endtask

    task automatic t_ir;
        integer k, l;
        reg [15:0] c;
        begin
            measure(1, l);
            if ($value$plusargs("IR_LEN=%d", k)) begin
                chk(l == k, "instruction length matches +IR_LEN", l, k);
                l = k;
            end
            chk(l >= 2 && l <= 16, "instruction register length found", l, l);
            ir_len = (l >= 2 && l <= 16) ? l : 4;
            for (k = 0; k < 64; k = k + 1) sin[k] = 1'b1;   // capture again, load BYPASS
            shift(1, ir_len);
            c = 0; for (k = 0; k < ir_len; k = k + 1) c[k] = sout[k];
            $display("[GLS] instruction length %0d, Capture-IR value %0h (lowest two bits %b)", ir_len, c, c[1:0]);
            chk(c[1:0] === 2'b01, "Capture-IR gives 01 in the two lowest bits (IEEE 1149.1)", c, 1);
            op_bypass = (16'h1 << ir_len) - 1;
        end
    endtask

    task automatic t_bypass;
        integer k, l, bad;
        reg [31:0] pat;
        begin
            load_ir(op_bypass);
            measure(0, l);
            chk(l == 1, "BYPASS register is 1 bit", l, 1);
            pat = 32'hA55A_3CC3;
            for (k = 0; k < 33; k = k + 1) sin[k] = (k < 32) ? pat[k] : 1'b0;
            shift(0, 33);
            bad = (sout[0] !== 1'b0);
            for (k = 0; k < 32; k = k + 1) if (sout[k+1] !== pat[k]) bad = bad + 1;
            chk(bad == 0, "BYPASS: captures 0, data on tdo one TCK after tdi", bad, 0);
        end
    endtask

    task automatic t_opcodes;
        integer op, n_ops, l, n_bsr, n_byp, n_id, n_other, lens [0:63];
        string  s;
        begin
            n_ops = (ir_len > 6) ? 64 : (1 << ir_len);
            n_bsr = 0; n_byp = 0; n_id = 0; n_other = 0; bsr_len = 0;
            for (op = 0; op < n_ops; op = op + 1) begin
                load_ir(op);
                measure(0, l);
                lens[op] = l;
                if (l > 32 && l > bsr_len) bsr_len = l;
            end
            for (op = 0; op < n_ops; op = op + 1) begin
                l = lens[op];
                if (l == 1) begin s = "BYPASS"; n_byp = n_byp + 1; end
                else if (l == 32) begin s = "32 bits (IDCODE)"; n_id = n_id + 1; end
                else if (l == bsr_len) begin s = "boundary register"; n_bsr = n_bsr + 1; end
                else if (l < 0) begin s = $sformatf("longer than %0d", max_dr); n_other = n_other + 1; end
                else begin s = $sformatf("%0d bits", l); n_other = n_other + 1; end
                $display("[GLS] opcode %b : %s", op[5:0], s);
            end
            $display("[GLS] opcodes: %0d bypass, %0d IDCODE, %0d boundary, %0d other; boundary register %0d cells",
                     n_byp, n_id, n_bsr, n_other, bsr_len);
            chk(bsr_len > 0, "boundary register found", bsr_len, bsr_len);
            chk(n_bsr >= 2, "at least 2 opcodes select it (EXTEST, SAMPLE/PRELOAD)", n_bsr, 2);
            chk(lens[n_ops-1] == 1, "all-ones opcode is BYPASS", lens[n_ops-1], 1);
            if (n_ops == (1 << ir_len)) chk(lens[0] == bsr_len || lens[0] == 1, "all-zeros opcode is EXTEST or BYPASS", lens[0], bsr_len);
            // which boundary opcodes drive the pins? (EXTEST does, SAMPLE/PRELOAD does not)
            for (op = 0; op < n_ops; op = op + 1) if (lens[op] == bsr_len) begin : cls
                reg [NO+NB-1:0] p0, p1;
                load_ir(op);
                bsr_shift_const(1'b0); #200; p0 = {bd_w, out_w};
                bsr_shift_const(1'b1); #200; p1 = {bd_w, out_w};
                if (p0 !== p1) begin
                    $display("[GLS] opcode %b drives the pins: EXTEST", op[5:0]);
                    if (!have_extest) begin op_extest = op; have_extest = 1; end
                end else begin
                    $display("[GLS] opcode %b does not drive the pins: SAMPLE/PRELOAD", op[5:0]);
                    if (!have_sample) begin op_sample = op; have_sample = 1; end
                end
            end
            tap_reset_trst;
        end
    endtask

    integer in_bit [0:NI+NB-1];         // boundary cell of each input (inputs, then bidir inputs)

    task automatic t_sample;
        integer i, k, k1, nd, ok, xs, nbd;
        string  nm;
        begin
            $display("[GLS] === SAMPLE: opcode %b ===", op_sample[5:0]);
            load_ir(op_sample);
            in_v = 7'b0000001;           // reset stays 1, others 0
            bd_v = '0; bd_drive = 1'b1;
            #500;
            bsr_capture;
            xs = 0;
            for (k = 0; k < bsr_len; k = k + 1) begin base[k] = cap[k]; if (cap[k] !== 1'b0 && cap[k] !== 1'b1) xs = xs + 1; end
            if (xs) begin
                $write("[GLS] cells with X:");
                for (k = 0; k < bsr_len; k = k + 1) if (cap[k] !== 1'b0 && cap[k] !== 1'b1) $write(" %0d", k);
                $display("");
            end
            chk(xs == 0, "SAMPLE capture has no X (chip held in reset)", xs, 0);
            nbd = 0;
            ok = 0;
            for (i = 0; i < NI + NB; i = i + 1) begin
                if (i < NI) nm = in_name(i); else nm = bd_name(i - NI);
                if (i < NI) in_v[i] = ~in_v[i]; else bd_v[i-NI] = 1'b1;
                #500;
                bsr_capture;
                nd = 0; k1 = -1;
                for (k = 0; k < bsr_len; k = k + 1) if (cap[k] !== base[k]) begin nd = nd + 1; k1 = k; end
                if (i < NI) in_v[i] = ~in_v[i]; else bd_v[i-NI] = 1'b0;
                if (i < NI) begin
                    in_bit[i] = (nd == 1) ? k1 : -1;
                    if (nd == 1) begin ok = ok + 1; $display("[GLS] input  %-14s cell %0d", nm, k1); end
                    else $display("[GLS FAIL] input %s changed %0d boundary cells (expected 1)", nm, nd);
                end else begin
                    if (nd == 1) nbd = nbd + 1;
                end
            end
            chk(ok == NI, "every input-only pin moves exactly one boundary cell", ok, NI);
            $display("[GLS] note: in SAMPLE, %0d of %0d bidirectional pins are seen as inputs (checked in EXTEST below)", nbd, NB);
            for (i = 0; i < NI; i = i + 1) for (k = i + 1; k < NI; k = k + 1)
                if (in_bit[i] >= 0 && in_bit[i] == in_bit[k]) begin
                    fails = fails + 1;
                    $display("[GLS FAIL] two inputs on the same cell %0d", in_bit[i]);
                end
            bd_drive = 1'b0;
        end
    endtask

    // ---- EXTEST: walk one cell at a time from an all-0 and an all-1 register
    integer      dat_bit [0:NO+NB-1], dat_inv [0:NO+NB-1];   // data cell of each output, 1: pin = ~cell
    integer      ctl_bit [0:NO+NB-1], ctl_on  [0:NO+NB-1];   // control cell, value that enables the pin
    bit          seen0 [0:NO+NB-1], seen1 [0:NO+NB-1], seenz [0:NO+NB-1];
    integer      pin_x = 0;

    task automatic look(input reg [NO+NB-1:0] p);
        integer j;
        begin
            for (j = 0; j < NO + NB; j = j + 1) begin
                if (p[j] === 1'b0) seen0[j] = 1;
                else if (p[j] === 1'b1) seen1[j] = 1;
                else if (p[j] === 1'bz) seenz[j] = 1;
                else pin_x = pin_x + 1;
            end
        end
    endtask

    task automatic t_extest;
        integer b, i, j, k, ok;
        reg [NO+NB-1:0] p0, p;
        reg [NO+NB-1:0] pat;
        string iv;
        begin
            $display("[GLS] === EXTEST: opcode %b ===", op_extest[5:0]);
            for (j = 0; j < NO + NB; j = j + 1) begin
                dat_bit[j] = -1; ctl_bit[j] = -1; seen0[j] = 0; seen1[j] = 0; seenz[j] = 0;
            end
            bd_drive = 1'b0;
            // preload with SAMPLE/PRELOAD first, so the pins never see random values
            if (have_sample) begin load_ir(op_sample); bsr_shift_const(1'b0); end
            load_ir(op_extest);
            for (b = 0; b < 2; b = b + 1) begin
                bsr_shift_const(b[0]); #200; p0 = {bd_w, out_w}; look(p0);
                for (i = 0; i < bsr_len; i = i + 1) begin
                    for (k = 0; k < bsr_len; k = k + 1) sin[k] = (k == i) ? ~b[0] : b[0];
                    shift(0, bsr_len);
                    #200; p = {bd_w, out_w}; look(p);
                    for (j = 0; j < NO + NB; j = j + 1) if (p[j] !== p0[j]) begin
                        if ((p[j] === 1'bz) != (p0[j] === 1'bz)) begin
                            if (ctl_bit[j] < 0) begin ctl_bit[j] = i; if (p[j] === 1'bz) ctl_on[j] = b; else ctl_on[j] = 1 - b; end
                        end else if (dat_bit[j] < 0 && (p[j] === 1'b0 || p[j] === 1'b1)) begin
                            dat_bit[j] = i; dat_inv[j] = (p[j] === b[0]) ? 1 : 0;
                        end
                    end
                end
            end
            chk(pin_x == 0, "no X on any pin during the EXTEST walk", pin_x, 0);
            ok = 0;
            for (j = 0; j < NO + NB; j = j + 1) begin
                if (dat_bit[j] >= 0 && dat_inv[j]) iv = " (inverted)"; else iv = "";
                if (j < NO) begin
                    if (seen0[j] && seen1[j] && dat_bit[j] >= 0) ok = ok + 1;
                    else $display("[GLS FAIL] %s: driven 0=%0d 1=%0d, data cell %0d", out_name(j), seen0[j], seen1[j], dat_bit[j]);
                    if (ctl_bit[j] >= 0)
                        $display("[GLS] output %-14s data cell %0d%s, control cell %0d (enable=%0d)", out_name(j), dat_bit[j],
                                 iv, ctl_bit[j], ctl_on[j]);
                    else
                        $display("[GLS] output %-14s data cell %0d%s", out_name(j), dat_bit[j], iv);
                end else begin
                    if (seen0[j] && seen1[j] && seenz[j] && dat_bit[j] >= 0 && ctl_bit[j] >= 0) ok = ok + 1;
                    else $display("[GLS FAIL] %s: driven 0=%0d 1=%0d Z=%0d, data cell %0d, control cell %0d",
                                  bd_name(j-NO), seen0[j], seen1[j], seenz[j], dat_bit[j], ctl_bit[j]);
                    $display("[GLS] bidir  %-14s data cell %0d%s, control cell %0d (enable=%0d)",
                             bd_name(j-NO), dat_bit[j], iv, ctl_bit[j], ctl_on[j]);
                end
            end
            chk(ok == NO + NB, "every output pin driven to 0 and 1 (bidir pins also to Z)", ok, NO + NB);

            // bidirectional pins as inputs: EXTEST with every bidir driver off, the testbench drives the pins
            begin : bd_in
                integer nd, k1, okb;
                for (k = 0; k < bsr_len; k = k + 1) sin[k] = base[k];
                for (j = NO; j < NO + NB; j = j + 1) begin
                    if (ctl_bit[j] >= 0) sin[ctl_bit[j]] = 1 - ctl_on[j];
                    if (dat_bit[j] >= 0) sin[dat_bit[j]] = 1'b0;
                end
                for (k = 0; k < bsr_len; k = k + 1) keep[k] = sin[k];
                shift(0, bsr_len);                         // update: drivers off
                bd_v = '0; bd_drive = 1'b1; #500;
                for (k = 0; k < bsr_len; k = k + 1) sin[k] = keep[k];
                shift(0, bsr_len);                         // capture with all bidir pins at 0
                for (k = 0; k < bsr_len; k = k + 1) base2[k] = sout[k];
                okb = 0;
                for (i = 0; i < NB; i = i + 1) begin
                    bd_v[i] = 1'b1; #500;
                    for (k = 0; k < bsr_len; k = k + 1) sin[k] = keep[k];
                    shift(0, bsr_len);
                    bd_v[i] = 1'b0;
                    nd = 0; k1 = -1;
                    for (k = 0; k < bsr_len; k = k + 1) if (sout[k] !== base2[k]) begin nd = nd + 1; k1 = k; end
                    in_bit[NI+i] = (nd == 1) ? k1 : -1;
                    if (nd == 1) begin okb = okb + 1; $display("[GLS] bidir  %-14s input seen in cell %0d", bd_name(i), k1); end
                    else $display("[GLS FAIL] bidir %s as input changed %0d boundary cells (expected 1)", bd_name(i), nd);
                end
                bd_drive = 1'b0;
                chk(okb == NB, "EXTEST: every bidirectional pin read as input (drivers off)", okb, NB);
            end

            // all pins at once: a pattern and its inverse, read on the pins and in the input cells
            for (b = 0; b < 2; b = b + 1) begin : allpins
                integer bad_pin, bad_cap, n_rb;
                pat = {11{4'b0110}};
                if (b) pat = ~pat;
                for (k = 0; k < bsr_len; k = k + 1) sin[k] = base[k];
                for (j = 0; j < NO + NB; j = j + 1) begin
                    if (ctl_bit[j] >= 0) sin[ctl_bit[j]] = ctl_on[j];
                    if (dat_bit[j] >= 0) sin[dat_bit[j]] = pat[j] ^ dat_inv[j];
                end
                shift(0, bsr_len);                         // update: pins take the pattern
                #200; p = {bd_w, out_w};
                bad_pin = 0;
                for (j = 0; j < NO + NB; j = j + 1) if (p[j] !== pat[j]) bad_pin = bad_pin + 1;
                shift(0, bsr_len);                         // capture: GPIO input cells see the pins
                bad_cap = 0; n_rb = 0;
                for (j = 0; j < NB; j = j + 1) if (in_bit[NI+j] >= 0) n_rb = n_rb + 1;
                for (j = 0; j < NB; j = j + 1)
                    if (in_bit[NI+j] >= 0 && sout[in_bit[NI+j]] !== (pat[NO+j] ^ base2[in_bit[NI+j]]))  // base: cell value with the pin at 0
                        bad_cap = bad_cap + 1;
                chk(bad_pin == 0, b ? "EXTEST inverse pattern on all pins" : "EXTEST pattern on all pins", bad_pin, 0);
                if (b == 0) $display("[GLS] readback uses %0d bidir input cells", n_rb);
                chk(bad_cap == 0 && n_rb == NB, b ? "inverse pattern read back in the bidir input cells" : "pattern read back in the bidir input cells", bad_cap, 0);
            end
            if (have_sample) begin load_ir(op_sample); bsr_shift_const(1'b0); end
        end
    endtask

    // ------------------------------------------------------------------ back to normal
    integer prompt_seen = 0;
    always begin : uart_mon
        reg [7:0] ch;
        integer k;
        @(negedge out_w[7]);
        if (!reset && clk_en && trst_n) begin
            #(868 * 2.0 * half_clk_ns * 1.5);
            for (k = 0; k < 8; k = k + 1) begin ch[k] = out_w[7]; #(868 * 2.0 * half_clk_ns); end
            if (ch == "]") prompt_seen = prompt_seen + 1;
        end
    end

    task automatic t_functional;
        integer t;
        begin
            $display("[GLS] === back to functional mode ===");
            tap_reset_trst;
            in_v = 7'b0100101;           // reset=1, UARTSin=1, uart_rx=1 (idle), others 0
            bd_drive = 1'b0;
            clk_en = 1'b1;
            repeat (200) @(posedge clk);
            @(negedge clk) in_v[0] = 1'b0;
            t = 0;
            while (prompt_seen == 0 && t < 400) begin #5000; t = t + 1; end
            chk(prompt_seen > 0, "debugger prompt ']' on uart_tx after leaving JTAG", prompt_seen, 1);
            chk(out_w[7] === 1'b1, "uart_tx idle high", out_w[7], 1);
        end
    endtask

    // ------------------------------------------------------------------ main
    initial begin
        reg [15:0] o;
        void'($value$plusargs("HALF_CLK=%f", half_clk_ns));
        void'($value$plusargs("MAX_DR=%d", max_dr));
        if (max_dr > MAXL / 2 - 16) max_dr = MAXL / 2 - 16;
        $display("[GLS] === JTAG / boundary scan ===");
        in_v = 7'b0100101;               // chip in reset, UART lines idle
        repeat (300) @(posedge clk);
        clk_en = 1'b0;                   // core clock stopped: only the TAP runs

        tap_reset_trst;
        t_default_dr("trst_n reset");
        t_ir;
        load_ir(op_bypass);
        tap_reset_tms;
        t_default_dr("TMS reset");
        t_bypass;
        t_opcodes;
        if ($value$plusargs("OP_EXTEST=%b", o)) begin
            if (have_extest) chk(o == op_extest, "EXTEST opcode matches +OP_EXTEST", op_extest, o);
            op_extest = o; have_extest = 1;
        end
        if ($value$plusargs("OP_SAMPLE=%b", o)) begin op_sample = o; have_sample = 1; end
        chk(have_sample, "SAMPLE/PRELOAD opcode found", have_sample, 1);
        chk(have_extest, "EXTEST opcode found", have_extest, 1);
        if (have_sample) t_sample;
        if (have_extest && have_sample) t_extest;
        t_functional;

        $display("[GLS] %0d checks passed, %0d failed, t=%0t", passes, fails, $time);
        if (fails == 0 && passes > 0) $display("[GLS RESULT] PASSED");
        else                          $display("[GLS RESULT] FAILED");
        $finish;
    end

    initial begin #50_000_000; $display("[GLS FAIL] timeout"); $display("[GLS RESULT] FAILED"); $finish; end
endmodule
