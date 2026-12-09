// =============================================================================
// Module: controller
// Purpose: Pipelined Instruction Controller integrating Main Decoder,
//          ALU Decoder, Privileged Decoder, and 1TOPS SoC Write Suppression.
// =============================================================================

module controller (
    input  [31:0] InstrD,
    output [2:0]  ResultSrc,
    output        MemWrite,
    output        ALUSrc,
    output        RegWrite, Branch, Jump, Jalr,
    output [1:0]  ImmSrc,
    output [3:0]  ALUControl,
    output        CSRRead,
    output        CSRWrite,
    output        mretD,
    output        wfiD,
    output        ecallD,
    output        ebreakD,
    output        IllegalInstrD,
    output        FenceID
);

    wire [6:0] op       = InstrD[6:0];
    wire [2:0] funct3   = InstrD[14:12];
    wire       funct7b5 = InstrD[30];
    wire [6:0] funct7   = InstrD[31:25];
    wire [4:0] rs1      = InstrD[19:15];

    wire [1:0] ALUOp;
    wire       CSRRead_int;
    wire       IllegalPrivD, IllegalCSRD;

    // Raw decoder outputs; gated below so that an illegal instruction has no side effect
    wire [2:0] ResultSrc_md;
    wire       MemWrite_md, RegWrite_md, Branch_md, Jump_md, Jalr_md;

    // FIX N2: legality of the whole encoding (RV32I + Zicsr + Zifencei, machine mode only).
    // Anything that is not one of these encodings is illegal: unknown opcodes (including
    // 0x00000000, 0xFFFFFFFF and every 16-bit/compressed encoding, op[1:0] != 2'b11),
    // reserved funct3/funct7 values and M-extension encodings. SYSTEM encodings are checked
    // by priv_decoder (IllegalPrivD, IllegalCSRD).
    reg LegalOpD;
    always @(*) begin
        case (op)
            7'b0110111, 7'b0010111, 7'b1101111:                                      // LUI, AUIPC, JAL
                LegalOpD = 1'b1;
            7'b1100111: LegalOpD = (funct3 == 3'b000);                                // JALR
            7'b1100011: LegalOpD = (funct3 != 3'b010) && (funct3 != 3'b011);          // BRANCH
            7'b0000011: LegalOpD = (funct3 != 3'b011) && (funct3 != 3'b110) &&        // LOAD
                                   (funct3 != 3'b111);
            7'b0100011: LegalOpD = (funct3 == 3'b000) || (funct3 == 3'b001) ||        // STORE
                                   (funct3 == 3'b010);
            7'b0010011: LegalOpD = (funct3 == 3'b001) ? (funct7 == 7'b0000000) :     // SLLI
                                   (funct3 == 3'b101) ? ((funct7 == 7'b0000000) ||    // SRLI
                                                         (funct7 == 7'b0100000)) :    // SRAI
                                   1'b1;                                              // other OP-IMM
            7'b0110011: LegalOpD = (funct7 == 7'b0000000) ||                          // OP
                                   ((funct7 == 7'b0100000) &&                         // SUB, SRA
                                    ((funct3 == 3'b000) || (funct3 == 3'b101)));
            7'b0001111: LegalOpD = (funct3 == 3'b000) || (funct3 == 3'b001);          // FENCE, FENCE.I
            7'b1110011: LegalOpD = 1'b1;                                              // SYSTEM (priv_decoder)
            default:    LegalOpD = 1'b0;
        endcase
    end
    wire IllegalOpD = ~LegalOpD;

    assign FenceID      = LegalOpD && (op == 7'b0001111) && (funct3 == 3'b001);

    main_decoder md (
        .op(op),
        .funct3(funct3),
        .ResultSrc(ResultSrc_md),
        .MemWrite(MemWrite_md),
        .Branch(Branch_md),
        .ALUSrc(ALUSrc),
        .RegWrite(RegWrite_md),
        .Jump(Jump_md),
        .Jalr(Jalr_md),
        .ImmSrc(ImmSrc),
        .ALUOp(ALUOp),
        .CSRRead(CSRRead_int)
    );

    alu_decoder ad (
        .opb5(op[5]),
        .funct3(funct3),
        .funct7b5(funct7b5),
        .ALUOp(ALUOp),
        .ALUControl(ALUControl)
    );

    priv_decoder pd (
        .InstrD(InstrD),
        // spyglass disable_block W287b
        // SMD: Instance output port is not connected
        // SJ: Decoded sub-instruction signals used directly; summary flags unused
        .PrivilegedD(),
        .CSRInstrD(),
        // spyglass enable_block W287b
        .mretD(mretD),
        .wfiD(wfiD),
        .ecallD(ecallD),
        .ebreakD(ebreakD),
        .IllegalPrivD(IllegalPrivD),
        .IllegalCSRD(IllegalCSRD)
    );

    // 1TOPS SoC CSR Write Suppression:
    // If funct3[1] == 1 (CSRRS/CSRRC/CSRRSI/CSRRCI) and source operand is zero, suppress CSR write
    wire CSRZeroSrcD  = (rs1 == 5'b00000);
    wire CSRWrite_int = CSRRead_int & !(CSRZeroSrcD & funct3[1]);

    // FIX N2: a CSR instruction that writes a read-only CSR (csr[11:10] == 2'b11: mvendorid,
    // marchid, mimpid, mhartid, cycle, time, instret and their high halves) is illegal.
    // CSRRS/CSRRC with rs1 = x0, and CSRRSI/CSRRCI with uimm = 0, do not write and stay legal.
    wire IllegalCSRWriteD = CSRWrite_int & (InstrD[31:30] == 2'b11);

    // IllegalInstrD: any illegal encoding (FIX N2), a bad SYSTEM encoding (priv_decoder), or a
    // write to a read-only CSR. The trap is taken when the instruction reaches M
    // (mcause = 2, mtval = the instruction word).
    assign IllegalInstrD = IllegalOpD | IllegalPrivD | IllegalCSRD | IllegalCSRWriteD;

    // FIX N2: an illegal instruction must change nothing, not even before its trap reaches M
    // (a jump or a taken branch acts in E, a load would read the bus in M).
    assign RegWrite  = RegWrite_md  & ~IllegalInstrD;
    assign MemWrite  = MemWrite_md  & ~IllegalInstrD;
    assign Branch    = Branch_md    & ~IllegalInstrD;
    assign Jump      = Jump_md      & ~IllegalInstrD;
    assign Jalr      = Jalr_md      & ~IllegalInstrD;
    assign ResultSrc = IllegalInstrD ? 3'b000 : ResultSrc_md;
    assign CSRRead   = CSRRead_int  & ~IllegalInstrD;
    assign CSRWrite  = CSRWrite_int & ~IllegalInstrD;
endmodule
