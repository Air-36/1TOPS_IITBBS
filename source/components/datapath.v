// =============================================================================
// Module: datapath
// Purpose: Pipelined Datapath with Integrated AHB IFU/LSU and EBU Arbiter
// =============================================================================

module datapath #(
    parameter RESET_PC     = 32'h0000_0000,  // pcreg's constant reset value (masked by BootCycle)
    parameter DBG_RESET_PC = RESET_PC        // first fetch after a debugger core reset
) (
    input         clk, reset,
    input         DbgBoot,       // 1 = the last core reset came from the debugger (held after release)
    input  [31:0] ResetVector,   // first fetch after a system / soft core reset (SYSCTRL RESET_VEC, R12)
    input  [2:0]  ResultSrc,
    input         ALUSrc, RegWrite, MemWrite,
    input  [1:0]  ImmSrc,
    input  [3:0]  ALUControl,
    input         Branch, Jump, Jalr,
    input         CSRRead, CSRWrite,
    input         mretD, ecallD, ebreakD, IllegalInstrD,
    input         FenceID,

    // Unified AHB-Lite Master Bus Interface
    output [31:0] HADDR,
    output [31:0] HWDATA,
    output [ 3:0] HWSTRB,
    output        HWRITE,
    output [ 2:0] HSIZE,
    output [ 2:0] HBURST,
    output [ 3:0] HPROT,
    output [ 1:0] HTRANS,
    output        HMASTLOCK,
    input  [31:0] HRDATA,
    input         HREADY,
    input         HRESP,

    // Instruction and Writeback Monitor
    output [31:0] PC,
    output [31:0] InstrD,
    output [31:0] ResultW,
    output [31:0] PCW, ALUResultW, WriteDataW,

    // Hardware Interrupt Lines
    input         MTimerInt,
    input         MSwInt,
    input         MExtInt,
    input  [63:0] MTIME_CLINT,

    // External Stall from Debugger / Step Controller
    input         ExternalStall,

    // Instruction Retired 1-cycle pulse
    output        InstrRetired,

    // Trap Monitoring Outputs
    output        TrapM,
    output        mretM_out,

    // Post-Mortem Debug Interface
    input  [4:0]  dbg_rf_raddr,
    output [31:0] dbg_rf_rdata,
    output [31:0] dbg_PCD,
    output [31:0] dbg_PCE,
    output [31:0] dbg_PCM,
    output [31:0] dbg_InstrM,
    output [31:0] dbg_TrapCauseM,
    output [31:0] dbg_TrapValM,
    output [31:0] dbg_mstatus,
    output [31:0] dbg_mcause,
    output [31:0] dbg_mtval,
    output [31:0] dbg_mepc,
    output [31:0] dbg_mtvec,
    output [31:0] dbg_mie,
    output [31:0] dbg_mip,
    output [31:0] dbg_mscratch,
    output [63:0] dbg_cycle_cnt,
    output [63:0] dbg_instret_cnt,
    output [4:0]  dbg_stall_flags,
    output [2:0]  dbg_flush_flags
);

wire [31:0] PCPlus4, PCTargetE, AuiPC, lAuiPC, lAuiPCM, lAuiPCW;
wire [31:0] ImmExtD, ImmExtE;
wire [31:0] PCD, PCPlus4D, PCPlus4E, PCPlus4M, PCPlus4W, PCM, PCE;
wire [31:0] ReadData1, ReadData2, ReadData1E, ReadData2E, ReadDataW, WriteDataE, WriteDataM, ALUResultE, ALUResultM;
wire [31:0] SrcAE, SrcBE;
wire [19:0] InstrE_31_12;
wire [4:0]  Rs1E, Rs2E, RdE, RdM, RdW;
wire [3:0]  ALUControlE;
wire [2:0]  funct3E, funct3M;
wire [2:0]  ResultSrcE, ResultSrcM, ResultSrcW;
wire        Less, LessU, TakeBranch, InstrE_5;
wire        RegWriteE, MemWriteE, JumpE, JalrE, BranchE, ALUSrcE;
wire        FenceIE;
wire        RegWriteM;
wire        MemWriteM_raw;
wire        RegWriteW;
wire        StallF, StallD, StallIFU, StallE, StallM, StallW, FlushE, FlushD, FlushM;
wire [1:0]  ForwardAD, ForwardBD;
reg  [1:0]  ForwardAE, ForwardBE;

// CSR & Trap Signals
wire        CSRReadE, CSRWriteE;
wire [31:0] SrcAM;
wire [4:0]  uimmM;
wire [11:0] CSRAdrM;
wire        CSRReadM, CSRWriteM;
wire [31:0] CSRReadValM, CSRReadValW;
wire        mretE, ecallE, ebreakE, IllegalInstrE;
wire        mretM, ecallM, ebreakM, IllegalInstrM;
wire [31:0] InstrE, InstrM;

wire [31:0] mstatus, mie, mip, mtvec, mepc;
wire [31:0] TrapCauseM, TrapValM, TrapVectorM;

assign mretM_out = mretM;

// FIX N9: a taken branch or a jump whose target is not 4-byte aligned (no C extension) raises
// "instruction address misaligned" (mcause 0, mtval = target) on the branch/jump itself; the
// redirect to the bad target is suppressed. JALR clears bit 0 of its target (RISC-V spec).
wire [31:0] JalrTargetE      = {ALUResultE[31:1], 1'b0};
wire        InstrMisalignedE = (((BranchE & TakeBranch) | JumpE) & PCTargetE[1]) |
                               (JalrE & JalrTargetE[1]);
wire [31:0] MisalignTargetE  = JalrE ? JalrTargetE : PCTargetE;
wire PCSrcE = ((((BranchE & TakeBranch) || JumpE || JalrE) && !InstrMisalignedE) || FenceIE) ? 1'b1 : 1'b0;

// =========================================================================
// FETCH STAGE (F)
// =========================================================================
reg [31:0] PCNextF;
always @(*) begin
    if (TrapM)
        PCNextF = TrapVectorM;
    else if (mretM)
        PCNextF = mepc;
    else if (FenceIE)
        PCNextF = PCPlus4E;
    else if (JalrE && !InstrMisalignedE)
        PCNextF = JalrTargetE;
    else if (PCSrcE)
        PCNextF = PCTargetE;
    else
        PCNextF = PCPlus4;
end

// Boot address: the first fetch after a core reset depends on who reset the core.
//   system reset / SYSCTRL soft core reset -> ResetVector  (SYSCTRL RESET_VEC; 0x1000 boot ROM
//                                                             after power-on, R12)
//   debugger core reset                    -> DBG_RESET_PC (instruction RAM, debugger flow)
// pcreg keeps a constant asynchronous reset value. BootCycle (also a constant async reset)
// substitutes the boot address for pcreg's output until the first fetch advances, so no flop
// needs a signal-dependent reset value. ResetVector is a SYSCTRL register that is not reset by
// the core reset, so it is stable while the core is held in reset.
// R12: the core reset now comes straight from a SYSCTRL flop (core_rst_n), so the Reset_check07
// waiver that used to be here (combinational reset logic) is no longer needed.
wire [31:0] PCReg;
wire [31:0] BootPC = DbgBoot ? DBG_RESET_PC : ResetVector;
reg         BootCycle;

always @(posedge clk or posedge reset) begin
    if (reset)        BootCycle <= 1'b1;
    else if (!StallF) BootCycle <= 1'b0;
end

reset_ff #(32, RESET_PC) pcreg(clk, reset, StallF, PCNextF, PCReg);
assign PC = BootCycle ? BootPC : PCReg;
adder #(32) pcadd4(PC, 32'd4, PCPlus4);

// AHB Instruction Fetch Interface (IFU)
wire [31:0] IFU_Instr;
wire [31:0] IFUHADDR;
wire [ 1:0] IFUHTRANS;
wire [ 2:0] IFUHSIZE;
wire        IFUHREADY;
wire        IFUStallF;
wire [31:0] PC_IFU;
wire        IFU_DataPhase;
wire        IFU_FetchErr;     // R10: the word on IFU_Instr was fetched with an AHB ERROR response

ahbinterface #(1'b0) ifu_bus (
    .HCLK(clk),
    .HRESETn(~reset),
    .Flush(FlushD),
    .Stall(StallIFU),
    .Req(1'b1),
    .Write(1'b0),
    .Addr(PC),
    .Size(3'b010), // Word (32-bit)
    .ByteMask(4'b1111),
    .WriteData(32'd0),
    .FetchBuffer(IFU_Instr),
    .BusStall(IFUStallF),
    .Addr_DataPhase(PC_IFU),
    .DataPhase(IFU_DataPhase),
    // spyglass disable_block W287b
    // SMD: Instance output port is not connected
    // SJ: ahbinterface is shared with LSU; IFU uses BusStall/DataPhase and never writes, so Busy/HWRITE/HWDATA/HWSTRB stay open
    .Busy(),
    // spyglass enable_block W287b
    .BusErr(IFU_FetchErr),          // R10
    .HTRANS(IFUHTRANS),
    // spyglass disable_block W287b
    // SMD: Instance output port is not connected
    // SJ: ahbinterface is used twice (IFU and LSU). Instruction fetches never write, so the IFU
    //     instance leaves the write-side outputs open; the LSU instance uses them. Shared module.
    .HWRITE(),
    .HADDR(IFUHADDR),
    .HSIZE(IFUHSIZE),
    .HWDATA(),
    .HWSTRB(),
    // spyglass enable_block W287b
    .HRDATA(HRDATA),
    .HREADY(IFUHREADY),
    .HRESP(HRESP)                   // R10: qualified inside by the IFU's own data phase
);

wire ValidD, ValidE, ValidM;
wire [31:0] PCPlus4F = PC_IFU + 32'd4;

// Pipeline Register: F -> D
wire InstrAccessFaultD;   // R10: instruction access fault, carried with its slot to M
pl_reg_fd plfd(
    .clk(clk), .reset(reset), .StallD(StallD), .FlushD(FlushD),
    .IFU_DataPhase(IFU_DataPhase), .FetchErrF(IFU_FetchErr),
    .InstrF(IFU_Instr), .PCF(PC_IFU), .PCPlus4F(PCPlus4F),
    .InstrD(InstrD), .PCD(PCD), .PCPlus4D(PCPlus4D), .ValidD(ValidD),
    .InstrAccessFaultD(InstrAccessFaultD)
);

adder #(32) pcaddbranch(PCE, ImmExtE, PCTargetE);

// =========================================================================
// DECODE STAGE (D)
// =========================================================================
reg_file   rf(clk, RegWriteW, InstrD[19:15], InstrD[24:20], RdW, ResultW, ReadData1, ReadData2, dbg_rf_raddr, dbg_rf_rdata);
imm_extend ext(InstrD[31:7], ImmSrc, ImmExtD);

wire uses_rs1D = (InstrD[6:0] != 7'b0110111) && (InstrD[6:0] != 7'b0010111) && (InstrD[6:0] != 7'b1101111);
wire uses_rs2D = (InstrD[6:0] == 7'b0110011) || (InstrD[6:0] == 7'b0100011) || (InstrD[6:0] == 7'b1100011);
wire [4:0] Rs1D_eff = uses_rs1D ? InstrD[19:15] : 5'd0;
wire [4:0] Rs2D_eff = uses_rs2D ? InstrD[24:20] : 5'd0;

// Pre-compute forwarding selects in Decode (D) and register into Execute (E)
// so RdM/RdW comparator delay is removed from the Execute critical path.
assign ForwardAD = ((Rs1D_eff == RdE) && RegWriteE && (Rs1D_eff != 5'd0)) ? 2'b10 :
                   ((Rs1D_eff == RdM) && RegWriteM && (Rs1D_eff != 5'd0)) ? 2'b01 : 2'b00;
assign ForwardBD = ((Rs2D_eff == RdE) && RegWriteE && (Rs2D_eff != 5'd0)) ? 2'b10 :
                   ((Rs2D_eff == RdM) && RegWriteM && (Rs2D_eff != 5'd0)) ? 2'b01 : 2'b00;

always @(posedge clk or posedge reset) begin
    if (reset) begin
        ForwardAE <= 2'b00;
        ForwardBE <= 2'b00;
    end else if (!StallE) begin
        if (FlushE) begin
            ForwardAE <= 2'b00;
            ForwardBE <= 2'b00;
        end else begin
            ForwardAE <= ForwardAD;
            ForwardBE <= ForwardBD;
        end
    end
end

// Pipeline Register: D -> E
pl_reg_de plde(
    .clk(clk), .reset(reset), .clr(FlushE), .StallE(StallE),
    .RegWriteD(RegWrite), .MemWriteD(MemWrite), .JumpD(Jump), .JalrD(Jalr), .BranchD(Branch), .ALUSrcD(ALUSrc),
    .ResultSrcD(ResultSrc), .ALUControlD(ALUControl),
    .ReadData1D(ReadData1), .ReadData2D(ReadData2),
    .PCD(PCD), .PCPlus4D(PCPlus4D),
    .Rs1D(Rs1D_eff), .Rs2D(Rs2D_eff), .RdD(InstrD[11:7]),
    .ImmExtD(ImmExtD), .funct3D(InstrD[14:12]),
    .InstrD_31_12(InstrD[31:12]), .InstrD_5(InstrD[5]),
    .CSRReadD(CSRRead), .CSRWriteD(CSRWrite),
    .mretD(mretD), .ecallD(ecallD), .ebreakD(ebreakD), .IllegalInstrD(IllegalInstrD),
    .FenceID(FenceID),
    .ValidD(ValidD),
    .InstrD(InstrD),
    .RegWriteE(RegWriteE), .MemWriteE(MemWriteE), .JumpE(JumpE), .JalrE(JalrE), .BranchE(BranchE), .ALUSrcE(ALUSrcE),
    .ResultSrcE(ResultSrcE), .ALUControlE(ALUControlE),
    .ReadData1E(ReadData1E), .ReadData2E(ReadData2E),
    .PCE(PCE), .PCPlus4E(PCPlus4E),
    .Rs1E(Rs1E), .Rs2E(Rs2E), .RdE(RdE),
    .ImmExtE(ImmExtE), .funct3E(funct3E),
    .InstrE_31_12(InstrE_31_12), .InstrE_5(InstrE_5),
    .CSRReadE(CSRReadE), .CSRWriteE(CSRWriteE),
    .mretE(mretE), .ecallE(ecallE), .ebreakE(ebreakE), .IllegalInstrE(IllegalInstrE),
    .FenceIE(FenceIE),
    .ValidE(ValidE),
    .InstrE(InstrE)
);

// =========================================================================
// EXECUTE STAGE (E)
// =========================================================================
wire [31:0] ResultM;
mux5 #(32)  resmuxM(ALUResultM, 32'b0, PCPlus4M, lAuiPCM, 32'b0, ResultSrcM, ResultM);

mux3 #(32) FAE(ReadData1E, ResultW, ResultM, ForwardAE, SrcAE);
mux3 #(32) FBE(ReadData2E, ResultW, ResultM, ForwardBE, WriteDataE);

mux2 #(32) srcbmux(WriteDataE, ImmExtE, ALUSrcE, SrcBE);
// spyglass disable_block W287b
alu        alu_inst(SrcAE, SrcBE, ALUControlE, ALUResultE, , Less, LessU);
// spyglass enable_block W287b

adder #(32) auipcadder({InstrE_31_12, 12'b0}, PCE, AuiPC);
mux2  #(32) lauipcmux(AuiPC, {InstrE_31_12, 12'b0}, InstrE_5, lAuiPC);

// Dedicated equality comparator for BEQ/BNE so branch resolution bypasses
// the 32-bit ALU subtractor carry chain and alu_ctrl output mux.
wire        BranchEqE = (SrcAE == WriteDataE);
branching_unit bu(funct3E, BranchEqE, Less, LessU, TakeBranch);

// Pipeline Register: E -> M
pl_reg_em plem(
    .clk(clk), .reset(reset), .clr(FlushM), .StallM(StallM),
    .RegWriteE(RegWriteE), .MemWriteE(MemWriteE),
    .ResultSrcE(ResultSrcE),
    .ALUResultE(ALUResultE), .WriteDataE(WriteDataE), .PCPlus4E(PCPlus4E),
    .RdE(RdE), .PCE(PCE), .lAuiPCE(lAuiPC), .funct3E(funct3E),
    .SrcAE(SrcAE), .uimmE(Rs1E), .CSRAdrE(InstrE_31_12[19:8]),
    .CSRReadE(CSRReadE), .CSRWriteE(CSRWriteE),
    .mretE(mretE), .ecallE(ecallE), .ebreakE(ebreakE), .IllegalInstrE(IllegalInstrE),
    .ValidE(ValidE),
    .InstrE(InstrE),
    .RegWriteM(RegWriteM), .MemWriteM(MemWriteM_raw),
    .ResultSrcM(ResultSrcM),
    .ALUResultM(ALUResultM), .WriteDataM(WriteDataM), .PCPlus4M(PCPlus4M),
    .RdM(RdM), .PCM(PCM), .lAuiPCM(lAuiPCM), .funct3M(funct3M),
    .SrcAM(SrcAM), .uimmM(uimmM), .CSRAdrM(CSRAdrM),
    .CSRReadM(CSRReadM), .CSRWriteM(CSRWriteM),
    .mretM(mretM),
    .ecallM(ecallM), .ebreakM(ebreakM), .IllegalInstrM(IllegalInstrM),
    .ValidM(ValidM),
    .InstrM(InstrM)
);

// R10: instruction access fault flag, carried D -> E -> M with the same reset / flush / stall
// behaviour as pl_reg_de and pl_reg_em. A flushed (wrong-path) faulted fetch never traps.
reg InstrAccessFaultE, InstrAccessFaultM;
always @(posedge clk or posedge reset) begin
    if (reset)          InstrAccessFaultE <= 1'b0;
    else if (FlushE)    InstrAccessFaultE <= 1'b0;
    else if (!StallE)   InstrAccessFaultE <= InstrAccessFaultD;
end
always @(posedge clk or posedge reset) begin
    if (reset)          InstrAccessFaultM <= 1'b0;
    else if (FlushM)    InstrAccessFaultM <= 1'b0;
    else if (!StallM)   InstrAccessFaultM <= InstrAccessFaultE;
end

// FIX N9: misaligned-target flag and target, carried to M next to pl_reg_em (same reset,
// flush and stall behaviour as pl_reg_em)
reg        InstrMisalignedM;
reg [31:0] MisalignTargetM;
always @(posedge clk or posedge reset) begin
    if (reset) begin
        InstrMisalignedM <= 1'b0;
        MisalignTargetM  <= 32'd0;
    end else if (FlushM) begin
        InstrMisalignedM <= 1'b0;
        MisalignTargetM  <= 32'd0;
    end else if (!StallM) begin
        InstrMisalignedM <= InstrMisalignedE;
        MisalignTargetM  <= MisalignTargetE;
    end
end

// =========================================================================
// MEMORY STAGE (M) — AHB Load/Store Unit & CSR / Trap
// =========================================================================
wire MemWriteM_gated = MemWriteM_raw & ~TrapM;
wire MemReadM = (ResultSrcM == 3'b001); // ResultSrc = Load
// FIX N8: a trapped load is not issued either, so the LSU does not stall the trap cycle
// (an LSU stall blocks FlushM and the trap redirect, and the interrupt was lost)
// FIX N10: once the load/store of the instruction in M has completed on the bus, it must not
// be requested again while M is held (debugger halt / step: ExternalStall). LSUDoneM is set
// when the transfer completes in a cycle where M does not advance, and cleared when the
// instruction leaves M (or is flushed). Before this fix the LSU re-issued the same transfer
// after a completed one: a store to UART THR / SPI TXDATA was sent twice, a load from SPI
// RXDATA popped two bytes.
wire LSUBusyM;              // LSU transfer in its data phase (registered)
wire LSUCommitM;            // FIX N3: LSU address phase held on the bus during a wait (registered)
wire LSUHREADY;
reg  LSUDoneM;
// R14: misaligned load/store (cause 4 / 6). Without hardware support for misaligned accesses a
// halfword access needs addr[0] = 0 and a word access addr[1:0] = 0. Decoded from M-stage
// registers only, so TrapM gets no new combinational input from the bus. A misaligned access is
// never requested on the bus (it would also be an illegal AHB transfer: HADDR not aligned to
// HSIZE), also while the trap itself is held off (debugger halt): it simply waits in M and traps.
wire MisalignedAddrM  = (funct3M[1:0] == 2'b01) ? ALUResultM[0]     :   // LH, LHU, SH
                        (funct3M[1:0] == 2'b10) ? |ALUResultM[1:0]  :   // LW, SW
                                                  1'b0;                 // LB, LBU, SB
wire LoadMisalignedM  = MemReadM      & MisalignedAddrM;
wire StoreMisalignedM = MemWriteM_raw & MisalignedAddrM;
wire LSUReqM  = (MemWriteM_raw | MemReadM) & ~TrapM & ~LSUDoneM &
                ~(LoadMisalignedM | StoreMisalignedM);                  // R14
always @(posedge clk or posedge reset) begin
    if (reset)
        LSUDoneM <= 1'b0;
    else if (!StallM || FlushM)
        LSUDoneM <= 1'b0;                       // the instruction leaves M (or is squashed)
    else if (LSUBusyM && LSUHREADY)
        LSUDoneM <= 1'b1;                       // its transfer completed, M is held
end

// R10: load/store access fault. The LSU holds M in the cycle its transfer completes with an
// AHB ERROR (lsu_bus BusStall), so the instruction stays in M with LSUDoneM set; LSUFaultM
// records the error in the same cycle and has the same lifetime as LSUDoneM. The trap is taken
// in the next cycle (TrapM is not combinationally dependent on HRESP).
wire LSUBusErrM;                // LSU transfer completing now with ERROR (lsu_bus)
reg  LSUFaultM;                 // the completed transfer of the instruction in M got ERROR
reg  LSUFaultStoreM;            // ... and it was a store (cause 7), else a load (cause 5)
always @(posedge clk or posedge reset) begin
    if (reset) begin
        LSUFaultM      <= 1'b0;
        LSUFaultStoreM <= 1'b0;
    end else if (!StallM || FlushM) begin
        LSUFaultM      <= 1'b0;
        LSUFaultStoreM <= 1'b0;
    end else if (LSUBusErrM) begin
        LSUFaultM      <= 1'b1;
        LSUFaultStoreM <= MemWriteM_raw;
    end
end

// AHB Load/Store Interface (LSU)
wire [31:0] LSU_RawReadData;
wire [31:0] LSUHADDR;
wire [ 1:0] LSUHTRANS;
wire        LSUHWRITE;
wire [ 2:0] LSUHSIZE;
wire [31:0] LSUHWDATA;
wire [ 3:0] LSUHWSTRB;
wire        LSUStallM;

// Subword Processing Unit: Handles Byte Mask Generation, Store Data Replication,
// and Load Data Alignment & Sign/Zero Extension
wire [ 3:0] LSUHWSTRB_gen;
wire [31:0] LSUWriteDataM;
wire [31:0] ReadDataM;

subword_unit subword_inst (
    .funct3(funct3M),
    .byte_offset(ALUResultM[1:0]),
    .write_data_in(WriteDataM),
    .raw_read_data(LSU_RawReadData),
    .byte_mask(LSUHWSTRB_gen),
    .write_data_out(LSUWriteDataM),
    .read_data_out(ReadDataM)
);

wire [2:0] LSU_Size = {1'b0, funct3M[1:0]};

ahbinterface #(1'b1) lsu_bus (
    .HCLK(clk),
    .HRESETn(~reset),
    .Flush(TrapM),
    .Stall(1'b0),
    .Req(LSUReqM),
    .Write(MemWriteM_gated),
    .Addr(ALUResultM),
    .Size(LSU_Size),
    .ByteMask(LSUHWSTRB_gen),
    .WriteData(LSUWriteDataM),
    .FetchBuffer(LSU_RawReadData),
    .BusStall(LSUStallM),
    // spyglass disable_block W287b
    // SMD: Instance output port is not connected
    // SJ: ahbinterface is used twice; the IFU instance uses Addr_DataPhase / DataPhase (PC of the
    //     fetched word), the LSU instance does not need them. Shared module.
    .Addr_DataPhase(),
    .DataPhase(),
    // spyglass enable_block W287b
    .Busy(LSUBusyM),
    .BusErr(LSUBusErrM),            // R10
    .HTRANS(LSUHTRANS),
    .HWRITE(LSUHWRITE),
    .HADDR(LSUHADDR),
    .HSIZE(LSUHSIZE),
    .HWDATA(LSUHWDATA),
    .HWSTRB(LSUHWSTRB),
    .HRDATA(HRDATA),
    .HREADY(LSUHREADY),
    .HRESP(HRESP)                   // R10: qualified inside by the LSU's own data phase
);

// External Bus Unit: Arbitrates IFU and LSU onto Unified AHB Master Bus
ebu ebu_inst (
    .HCLK(clk),
    .HRESETn(~reset),
    .IFUHADDR(IFUHADDR),
    .IFUHTRANS(IFUHTRANS),
    .IFUHSIZE(IFUHSIZE),
    .IFUWant(~StallIFU),            // R15: ifu_bus Req (1) & ~Stall, before its HREADY term
    .IFUHREADY(IFUHREADY),
    .LSUHADDR(LSUHADDR),
    .LSUHTRANS(LSUHTRANS),
    .LSUHWRITE(LSUHWRITE),
    .LSUHSIZE(LSUHSIZE),
    .LSUHWDATA(LSUHWDATA),
    .LSUHWSTRB(LSUHWSTRB),
    .LSUHREADY(LSUHREADY),
    .LSUCommit(LSUCommitM),         // FIX N3: LSU address phase held on the bus
    .HADDR(HADDR),
    .HWDATA(HWDATA),
    .HWSTRB(HWSTRB),
    .HWRITE(HWRITE),
    .HSIZE(HSIZE),
    .HBURST(HBURST),
    .HPROT(HPROT),
    .HTRANS(HTRANS),
    .HMASTLOCK(HMASTLOCK),
    .HREADY(HREADY)
);

// CSR File
csr_file csr_inst (
    .clk(clk),
    .reset(reset),
    .CSRAdrM(CSRAdrM),
    .CSRWriteM(CSRWriteM & ~TrapM & ~StallM),   // FIX N11: commit once, in the cycle the instruction leaves M
    .CSRReadM(CSRReadM),
    .Funct3M(funct3M),
    .uimmM(uimmM),
    .SrcAM(SrcAM),
    .TrapM(TrapM),
    .mretM(mretM & ~StallM),              // FIX N11: mret updates mstatus once, not while M is held
    .TrapCauseM(TrapCauseM),
    .TrapValM(TrapValM),
    .PCM(PCM),
    .MTimerInt(MTimerInt),
    .MSwInt(MSwInt),
    .MExtInt(MExtInt),
    .MTIME_CLINT(MTIME_CLINT),
    .CSRReadValM(CSRReadValM),
    .mstatus(mstatus),
    .mie(mie),
    .mip(mip),
    .mtvec(mtvec),
    .mepc(mepc),
    .mcause_out(dbg_mcause),
    .mtval_out(dbg_mtval),
    .mscratch_out(dbg_mscratch),
    .cycle_cnt_out(dbg_cycle_cnt),
    .instret_cnt_out(dbg_instret_cnt),
    .ValidM(ValidM & ~StallW)   // FIX N1: minstret counts an instruction only in the cycle it really retires
);

// Trap Unit
trap_unit tu (
    .IllegalInstrM(IllegalInstrM),
    .BreakpointFaultM(ebreakM),
    .EcallFaultM(ecallM),
    .InstrMisalignedM(InstrMisalignedM),        // FIX N9 (was tied to 0)
    .MisalignTargetM(MisalignTargetM),
    .PCM(PCM),
    .InstrM(InstrM),
    // FIX N8: trap only on a valid M-stage instruction that is not frozen by the debugger and
    // has no bus transfer in flight or already done (N10: it would run twice after mret).
    // Registered terms only: using StallM here made a combinational loop
    // (TrapM -> LSUReqM -> LSUStallM -> StallM -> TrapM).
    // N3: nor while its address phase is held on the bus (withdrawing it would break AHB).
    .TrapAllowedM(ValidM & ~ExternalStall & ~LSUBusyM & ~LSUDoneM & ~LSUCommitM),
    // R10: access faults. Cause 1 travels with its slot; 5/7 come from the registered LSUFaultM,
    // which is only set while LSUDoneM holds the finished access in M.
    .InstrAccessFaultM(InstrAccessFaultM),
    .LoadAccessFaultM(LSUFaultM & ~LSUFaultStoreM),
    .StoreAccessFaultM(LSUFaultM &  LSUFaultStoreM),
    .LSUFaultAllowedM(ValidM & ~ExternalStall),
    .DataAddrM(ALUResultM),
    .LoadMisalignedM(LoadMisalignedM),          // R14: cause 4, mtval = address
    .StoreMisalignedM(StoreMisalignedM),        // R14: cause 6, mtval = address
    .mstatus(mstatus),
    .mie(mie),
    .mip(mip),
    .mtvec(mtvec),
    .TrapM(TrapM),
    .TrapCauseM(TrapCauseM),
    .TrapValM(TrapValM),
    .TrapVectorM(TrapVectorM)
);

// Pipeline Register: M -> W
pl_reg_mw plmw(
    .clk(clk), .reset(reset), .StallW(StallW),
    .RegWriteM(RegWriteM & ~TrapM),
    .ResultSrcM(ResultSrcM),
    .ALUResultM(ALUResultM),
    .ReadDataM(ReadDataM),
    .PCPlus4M(PCPlus4M),
    .RdM(RdM),
    .PCM(PCM),
    .WriteDataM(WriteDataM),
    .lAuiPCM(lAuiPCM),
    .CSRReadValM(CSRReadValM),
    .RegWriteW(RegWriteW),
    .ResultSrcW(ResultSrcW),
    .ALUResultW(ALUResultW),
    .ReadDataW(ReadDataW),
    .PCPlus4W(PCPlus4W),
    .RdW(RdW),
    .PCW(PCW),
    .WriteDataW(WriteDataW),
    .lAuiPCW(lAuiPCW),
    .CSRReadValW(CSRReadValW)
);

// Instruction Retired: 1-cycle active-high pulse asserted when an instruction cleanly commits to Writeback
// Exactly matches OpenHW 1TOPS SoC: InstrValidM & ~StallW & ~FlushW (where FlushWCause = TrapM)
// R10: depends only on the instruction in M and the M -> W move. The former ~HRESP term
// suppressed the retire of whatever instruction left M in a cycle with HRESP = 1 on the shared
// bus port, also when the error belonged to a fetch. A faulting instruction now never leaves M
// (it traps, TrapM = 1), so it is not counted; all older instructions retire normally.
assign InstrRetired = ValidM & ~StallW & ~TrapM;

// =========================================================================
// WRITEBACK STAGE (W)
// =========================================================================
mux5 #(32) resultmux(ALUResultW, ReadDataW, PCPlus4W, lAuiPCW, CSRReadValW, ResultSrcW, ResultW);

// Hazard Unit
hazard hazardunit(
    .Rs1D(Rs1D_eff), .Rs2D(Rs2D_eff),
    .Rs1E(Rs1E), .Rs2E(Rs2E), .RdE(RdE),
    .RdM(RdM), .RdW(RdW),
    .RegWriteM(RegWriteM), .RegWriteW(RegWriteW),
    .ResultSrcE(ResultSrcE),
    .PCSrcE(PCSrcE),
    .TrapM(TrapM),
    .mretM(mretM),
    .LSUStallM(LSUStallM),
    .IFUStallF(IFUStallF),
    .ExternalStall(ExternalStall),
    // spyglass disable_block W287b
    .ForwardAE(), .ForwardBE(),
    // spyglass enable_block W287b
    .StallF(StallF), .StallD(StallD), .StallIFU(StallIFU), .StallE(StallE), .StallM(StallM), .StallW(StallW),
    .FlushD(FlushD), .FlushE(FlushE), .FlushM(FlushM)
);

// Post-Mortem Debug Interface Assignments
assign dbg_PCD         = PCD;
assign dbg_PCE         = PCE;
assign dbg_PCM         = PCM;
assign dbg_InstrM      = InstrM;
assign dbg_TrapCauseM  = TrapCauseM;
assign dbg_TrapValM    = TrapValM;
assign dbg_mstatus     = mstatus;
assign dbg_mepc        = mepc;
assign dbg_mtvec       = mtvec;
assign dbg_mie         = mie;
assign dbg_mip         = mip;
assign dbg_stall_flags = {StallW, StallM, StallE, StallD, StallF};
assign dbg_flush_flags = {FlushM, FlushE, FlushD};

endmodule
