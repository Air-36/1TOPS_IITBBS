`timescale 1ns/1ps
// =============================================================================
// tb_decoder_legality: exhaustive check of illegal-instruction detection (bug N2)
//
// DUT: controller (main_decoder + alu_decoder + priv_decoder), the RTL that goes to
// synthesis. A reference model written here from the RISC-V unprivileged / privileged
// specs decides for every 32-bit word whether it is a legal instruction for this core:
// RV32I + Zicsr + Zifencei, machine mode only, no C/M/A/F/D.
//
// Sweeps (about 2.6 million words):
//   1. every opcode x funct3 x funct7 (128 x 8 x 128), twice: register/immediate
//      fields random, and all-zero
//   2. every SYSTEM funct12 x funct3 with rs1/rd in {x0, x1, x31}
//   3. a named list of corner encodings (0x00000000, 0xFFFFFFFF, compressed, M-extension,
//      FENCE variants, read-only CSR writes, ...)
//   4. +RANDOM=<n> random words (default 1,000,000), +SEED=<n>
//
// For every word it checks:
//   - IllegalInstrD equals the reference
//   - an illegal word decodes to no side effect at all: RegWrite, MemWrite, Branch,
//     Jump, Jalr, CSRRead, CSRWrite, FenceID, mret/wfi/ecall/ebreak all 0, ResultSrc = 0
//   - a legal word decodes to the right class (load / store / branch / jal / jalr /
//     register write / CSR / fence.i / system)
// CSR address existence is not checked by the core (an unimplemented CSR reads 0 and
// ignores writes); only writes to read-only CSRs (csr[11:10] = 11) are illegal.
// =============================================================================
module tb_decoder_legality;

    reg  [31:0] instr;
    wire [2:0]  ResultSrc;
    wire        MemWrite, ALUSrc, RegWrite, Branch, Jump, Jalr;
    wire [1:0]  ImmSrc;
    wire [3:0]  ALUControl;
    wire        CSRRead, CSRWrite, mretD, wfiD, ecallD, ebreakD, IllegalInstrD, FenceID;

    controller dut (
        .InstrD(instr), .ResultSrc(ResultSrc), .MemWrite(MemWrite), .ALUSrc(ALUSrc),
        .RegWrite(RegWrite), .Branch(Branch), .Jump(Jump), .Jalr(Jalr), .ImmSrc(ImmSrc),
        .ALUControl(ALUControl), .CSRRead(CSRRead), .CSRWrite(CSRWrite), .mretD(mretD),
        .ecallD(ecallD), .ebreakD(ebreakD), .IllegalInstrD(IllegalInstrD),
        .FenceID(FenceID)
    );
    // R12: wfiD is no longer a controller output (WFI is a NOP, nothing used it); the decode is
    // still checked, from inside the privileged decoder
    assign wfiD = dut.pd.wfiD;

    // ------------------------------------------------------------------ reference model
    // instruction classes
    localparam C_ILLEGAL = 0, C_LOAD = 1, C_STORE = 2, C_BRANCH = 3, C_JAL = 4, C_JALR = 5,
               C_ALU = 6, C_UPPER = 7, C_FENCE = 8, C_FENCEI = 9, C_CSR = 10, C_PRIV = 11;

    function automatic integer ref_class(input [31:0] w);
        reg [6:0]  op;  reg [2:0] f3; reg [6:0] f7; reg [11:0] f12; reg [4:0] rs1, rd;
        reg        csr_writes;
        begin
            op = w[6:0]; f3 = w[14:12]; f7 = w[31:25]; f12 = w[31:20]; rs1 = w[19:15]; rd = w[11:7];
            ref_class = C_ILLEGAL;
            case (op)
                7'h37, 7'h17: ref_class = C_UPPER;                                   // LUI, AUIPC
                7'h6F:        ref_class = C_JAL;
                7'h67:        if (f3 == 0) ref_class = C_JALR;
                7'h63:        if (f3 != 2 && f3 != 3) ref_class = C_BRANCH;          // BEQ BNE BLT BGE BLTU BGEU
                7'h03:        if (f3 == 0 || f3 == 1 || f3 == 2 || f3 == 4 || f3 == 5) ref_class = C_LOAD;
                7'h23:        if (f3 <= 2) ref_class = C_STORE;
                7'h13: begin                                                          // OP-IMM
                    if (f3 == 1)      begin if (f7 == 7'h00) ref_class = C_ALU; end  // SLLI
                    else if (f3 == 5) begin if (f7 == 7'h00 || f7 == 7'h20) ref_class = C_ALU; end // SRLI SRAI
                    else ref_class = C_ALU;
                end
                7'h33: begin                                                          // OP (no M extension)
                    if (f7 == 7'h00) ref_class = C_ALU;
                    else if (f7 == 7'h20 && (f3 == 0 || f3 == 5)) ref_class = C_ALU; // SUB SRA
                end
                7'h0F: begin
                    if (f3 == 0) ref_class = C_FENCE;
                    else if (f3 == 1) ref_class = C_FENCEI;
                end
                7'h73: begin                                                          // SYSTEM
                    if (f3 == 0) begin
                        if (rs1 == 0 && rd == 0 &&
                            (f12 == 12'h000 || f12 == 12'h001 || f12 == 12'h302 || f12 == 12'h105))
                            ref_class = C_PRIV;                                       // ECALL EBREAK MRET WFI
                    end else if (f3 != 4) begin
                        // CSRRW/CSRRWI always write; CSRRS/C(I) write unless rs1/uimm = 0
                        csr_writes = (f3[1:0] == 2'b01) || (rs1 != 0);
                        if (!(csr_writes && f12[11:10] == 2'b11)) ref_class = C_CSR;
                    end
                end
                default: ref_class = C_ILLEGAL;
            endcase
        end
    endfunction

    // ------------------------------------------------------------------ checker
    integer n_checked = 0, n_illegal = 0, n_err = 0;
    integer n_class [0:11];

    task automatic check(input [31:0] w);
        integer c; reg side_effect; reg cls_ok;
        begin
            instr = w;
            #1;
            c = ref_class(w);
            n_checked = n_checked + 1;
            n_class[c] = n_class[c] + 1;
            if (c == C_ILLEGAL) begin
                n_illegal = n_illegal + 1;
                side_effect = RegWrite | MemWrite | Branch | Jump | Jalr | CSRRead | CSRWrite |
                              FenceID | mretD | wfiD | ecallD | ebreakD | (ResultSrc != 3'b000);
                if (IllegalInstrD !== 1'b1 || side_effect) begin
                    n_err = n_err + 1;
                    if (n_err <= 20)
                        $display("[FAIL] 0x%08h is illegal: IllegalInstrD=%b side_effect=%b (RegWrite=%b MemWrite=%b Branch=%b Jump=%b Jalr=%b ResultSrc=%b CSRWrite=%b)",
                                 w, IllegalInstrD, side_effect, RegWrite, MemWrite, Branch, Jump, Jalr, ResultSrc, CSRWrite);
                end
            end else begin
                case (c)
                    C_LOAD:   cls_ok = RegWrite && (ResultSrc == 3'b001) && !MemWrite && !Branch && !Jump && !Jalr;
                    C_STORE:  cls_ok = MemWrite && !RegWrite && !Branch && !Jump && !Jalr;
                    C_BRANCH: cls_ok = Branch && !RegWrite && !MemWrite && !Jump && !Jalr;
                    C_JAL:    cls_ok = Jump && RegWrite && (ResultSrc == 3'b010) && !Jalr && !MemWrite;
                    C_JALR:   cls_ok = Jalr && RegWrite && (ResultSrc == 3'b010) && !Jump && !MemWrite;
                    C_ALU:    cls_ok = RegWrite && (ResultSrc == 3'b000) && !MemWrite && !Branch && !Jump && !Jalr;
                    C_UPPER:  cls_ok = RegWrite && (ResultSrc == 3'b011) && !MemWrite && !Branch;
                    C_FENCE:  cls_ok = !RegWrite && !MemWrite && !Branch && !Jump && !FenceID;
                    C_FENCEI: cls_ok = FenceID && !RegWrite && !MemWrite;
                    C_CSR:    cls_ok = CSRRead && RegWrite && (ResultSrc == 3'b100) && !MemWrite;
                    C_PRIV:   cls_ok = (mretD | wfiD | ecallD | ebreakD) && !RegWrite && !MemWrite;
                    default:  cls_ok = 1'b0;
                endcase
                if (IllegalInstrD !== 1'b0 || !cls_ok) begin
                    n_err = n_err + 1;
                    if (n_err <= 20)
                        $display("[FAIL] 0x%08h is legal (class %0d): IllegalInstrD=%b class decode ok=%b",
                                 w, c, IllegalInstrD, cls_ok);
                end
            end
        end
    endtask

    // ------------------------------------------------------------------ stimulus
    integer op, f3, f7, f12, i, k, n_random, seed;
    reg [31:0] w;
    reg [4:0]  regs [0:2];

    initial begin
        for (k = 0; k < 12; k = k + 1) n_class[k] = 0;
        if (!$value$plusargs("RANDOM=%d", n_random)) n_random = 1000000;
        if (!$value$plusargs("SEED=%d", seed)) seed = 1;
        regs[0] = 5'd0; regs[1] = 5'd1; regs[2] = 5'd31;

        // 1. every opcode x funct3 x funct7
        for (op = 0; op < 128; op = op + 1)
            for (f3 = 0; f3 < 8; f3 = f3 + 1)
                for (f7 = 0; f7 < 128; f7 = f7 + 1) begin
                    w = $random(seed);
                    check({f7[6:0], w[24:15], f3[2:0], w[11:7], op[6:0]});
                    check({f7[6:0], 5'd0, 5'd0, f3[2:0], 5'd0, op[6:0]});
                end

        // 2. SYSTEM: every funct12 x funct3, rs1/rd in {x0, x1, x31}
        for (f12 = 0; f12 < 4096; f12 = f12 + 1)
            for (f3 = 0; f3 < 8; f3 = f3 + 1)
                for (i = 0; i < 9; i = i + 1)
                    check({f12[11:0], regs[i % 3], f3[2:0], regs[i / 3], 7'h73});

        // 3. named corner encodings
        check(32'h0000_0000);  check(32'hFFFF_FFFF);   // all zeros / all ones: illegal
        check(32'h0000_0001);  check(32'h0000_4501);   // 16-bit (compressed) encodings
        check(32'h02B5_0533);  check(32'h02B5_4533);   // mul / div (M extension)
        check(32'h0FF0_000F);  check(32'h0000_100F);   // fence, fence.i
        check(32'h8330_000F);                          // fence.tso
        check(32'h0000_200F);                          // MISC-MEM funct3 = 2 (illegal)
        check(32'hC000_1073);  check(32'hC000_2073);   // csrw cycle (illegal), csrr cycle (legal)
        check(32'hF140_2573);  check(32'hF140_9073);   // csrr mhartid (legal), csrw mhartid,x1 (illegal)
        check(32'hF140_E073);  check(32'hF140_6073);   // csrsi mhartid,1 (illegal), csrsi mhartid,0 (legal)
        check(32'h3020_0073);  check(32'h3020_00F3);   // mret, mret with rd != 0 (illegal)
        check(32'h1050_0073);  check(32'h0000_0073);   // wfi, ecall
        check(32'h0010_0073);  check(32'h0020_0073);   // ebreak, uret/reserved funct12 (illegal)
        check(32'h1020_0073);                          // sret (no S mode: illegal)
        check(32'h4000_5013);  check(32'h4200_5013);   // srai x0,x0,0 (legal), bad funct7 (illegal)
        check(32'h4000_1013);  check(32'h0200_1013);   // slli with funct7 != 0 (illegal)
        check(32'h4000_0033);  check(32'h4000_7033);   // sub (legal), funct7 0x20 with and (illegal)
        check(32'h0000_3003);  check(32'h0000_6003);   // ld, lwu (RV64 only: illegal)
        check(32'h0000_3023);                          // sd (illegal)
        check(32'h0000_2063);  check(32'h0000_3063);   // branch funct3 2/3 (illegal)
        check(32'h0000_1067);                          // jalr funct3 = 1 (illegal)
        check(32'h0000_0013);                          // nop (legal)

        // 4. random words
        for (i = 0; i < n_random; i = i + 1)
            check($random(seed));

        $display("");
        $display("=== DECODER LEGALITY (N2) ===");
        $display("words checked %0d, illegal %0d, errors %0d", n_checked, n_illegal, n_err);
        $display("legal by class: load %0d store %0d branch %0d jal %0d jalr %0d alu %0d lui/auipc %0d fence %0d fence.i %0d csr %0d system %0d",
                 n_class[C_LOAD], n_class[C_STORE], n_class[C_BRANCH], n_class[C_JAL], n_class[C_JALR],
                 n_class[C_ALU], n_class[C_UPPER], n_class[C_FENCE], n_class[C_FENCEI], n_class[C_CSR], n_class[C_PRIV]);
        if (n_err == 0) $display("Test Result: PASSED");
        else            $display("Test Result: FAILED (%0d errors)", n_err);
        $finish;
    end
endmodule
