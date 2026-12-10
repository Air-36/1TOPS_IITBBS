// =============================================================================
// Module: trap_unit
// Purpose: Handles Exception & Interrupt Arbitration, Cause Encoding,
//          and Vectored PC Address Calculation.
// 1TOPS SoC Trap & Exception Controller
// =============================================================================

module trap_unit #(parameter WIDTH = 32) (
    // Exception inputs from Memory stage
    input              IllegalInstrM,    // Illegal instruction detected
    input              BreakpointFaultM, // ebreak in M stage
    input              EcallFaultM,      // ecall in M stage
    input              InstrMisalignedM, // Taken branch / jump to a target that is not 4-byte aligned
    input  [WIDTH-1:0] MisalignTargetM,  // FIX N9: that target (goes to mtval)
    input  [WIDTH-1:0] PCM,              // PC of instruction in M stage
    input  [WIDTH-1:0] InstrM,           // Instruction word in M stage
    input              TrapAllowedM,     // FIX N8: M holds a real instruction that may trap now (ValidM & ~ExternalStall & ~LSU busy)
    // R10: access faults (AHB ERROR response)
    input              InstrAccessFaultM, // the fetch of the instruction in M got ERROR (cause 1, mtval = PCM)
    input              LoadAccessFaultM,  // its load completed with ERROR (cause 5, mtval = DataAddrM)
    input              StoreAccessFaultM, // its store completed with ERROR (cause 7, mtval = DataAddrM)
    input              LSUFaultAllowedM,  // M holds that instruction and may trap now (ValidM & ~ExternalStall)
    input  [WIDTH-1:0] DataAddrM,         // effective address of the load/store in M
    // R14: misaligned data address (halfword at an odd address, word not 4-byte aligned)
    input              LoadMisalignedM,   // cause 4, mtval = DataAddrM
    input              StoreMisalignedM,  // cause 6, mtval = DataAddrM
    // Machine status & configuration registers from csr_file
    input  [WIDTH-1:0] mstatus,          // Bit 3 = MIE
    input  [WIDTH-1:0] mie,              // Bit 11=MEIE, 7=MTIE, 3=MSIE
    input  [WIDTH-1:0] mip,              // Bit 11=MEIP, 7=MTIP, 3=MSIP
    input  [WIDTH-1:0] mtvec,            // Trap vector base register
    // Outputs to Datapath, CSR File, and Hazard Unit
    output             TrapM,            // 1 when any trap is taken
    output [WIDTH-1:0] TrapCauseM,       // Value written into mcause
    output [WIDTH-1:0] TrapValM,         // Value written into mtval
    output [WIDTH-1:0] TrapVectorM       // Next PC address to jump to
);

    // spyglass disable_block W528
    // SMD: Variable set but not read
    // SJ: Reads, on purpose, input bits this module does not need, so they are not reported
    //     as unused (W240); this wire itself is never read (W528, waived here). Unused bits:
    //     the mstatus/mie/mip bits other than MIE, MPIE, MEIE/MTIE/MSIE and MEIP/MTIP/MSIP: this machine-mode-only core implements no other fields.
    wire unused_ok = &{1'b0, mstatus[31:4], mstatus[2:0], mip[31:12], mie[31:12], 1'b0};
    // spyglass enable_block W528

    // 1. Pending & Enabled Interrupts
    wire [11:0] PendingInts = mip[11:0] & mie[11:0];
    // R12: InterruptM / IntPendingM are internal (were unconnected outputs); the testbenches
    // read them hierarchically (tu.InterruptM).
    wire InterruptM, IntPendingM;
    assign IntPendingM      = |PendingInts;
    wire MIntGlobalEn       = mstatus[3]; // mstatus.MIE

    // Valid interrupt occurs if global MIE is set and an unmasked interrupt is pending.
    // FIX N8: a trap is taken only at a clean instruction boundary: M must hold a real (valid)
    // instruction and must not be stalled. On a bubble PCM is 0, so mepc would be saved as 0.
    // While M is stalled (bus wait / debugger) the flushes are gated off, so a trap taken then
    // updated the CSRs (MIE <= 0) without redirecting the pipeline, and the trap was lost.
    // The trap is simply taken one or more cycles later, on the next real instruction.
    assign InterruptM       = MIntGlobalEn & IntPendingM & TrapAllowedM;

    // 2. Exception detection (exception flags are already 0 in a bubble; the stall gate is the fix)
    // R10: a load/store access fault is known only after its bus transfer has completed, when
    // TrapAllowedM is 0 by design (LSUDoneM: an interrupt must not re-run a finished access). It
    // has its own allow term. The flags are registered (datapath), so TrapM gets no path from
    // HRESP. Each source is gated before the cause is chosen, so a blocked source never picks it.
    wire IAFault  = InstrAccessFaultM & TrapAllowedM;
    wire MisalF   = InstrMisalignedM  & TrapAllowedM;
    wire IllegalF = IllegalInstrM     & TrapAllowedM;
    wire BreakF   = BreakpointFaultM  & TrapAllowedM;
    wire EcallF   = EcallFaultM       & TrapAllowedM;
    // R14: a misaligned load/store is never issued on the bus (datapath), so it is taken like the
    // other decode-time exceptions, at a clean boundary (TrapAllowedM).
    wire SMisF    = StoreMisalignedM  & TrapAllowedM;
    wire LMisF    = LoadMisalignedM   & TrapAllowedM;
    wire SAFault  = StoreAccessFaultM & LSUFaultAllowedM;
    wire LAFault  = LoadAccessFaultM  & LSUFaultAllowedM;
    wire ExceptionM = IAFault | MisalF | IllegalF | BreakF | EcallF | SMisF | LMisF | SAFault | LAFault;

    // Trap is the union of interrupts and exceptions
    assign TrapM = InterruptM | ExceptionM;

    // 3. Priority Arbitration & Cause Encoding (RISC-V Privileged Spec 3.1.15)
    reg [4:0]       CauseCode;
    reg [WIDTH-1:0] TrapVal_int;

    always @(*) begin
        if (InterruptM) begin
            // Interrupt priorities: MEI (11) > MSI (3) > MTI (7)
            if      (PendingInts[11]) CauseCode = 5'd11; // Machine External Interrupt
            else if (PendingInts[3])  CauseCode = 5'd3;  // Machine Software Interrupt
            else if (PendingInts[7])  CauseCode = 5'd7;  // Machine Timer Interrupt
            else                      CauseCode = 5'd0;
            TrapVal_int = 32'd0;
        end else begin
            // Exception priorities (privileged spec table 3.7, the subset this core raises):
            // instruction access fault (1) > misaligned target (0) > illegal (2) > breakpoint (3)
            // > ecall (11) > store address misaligned (6) > load address misaligned (4)
            // > store access fault (7) > load access fault (5).
            // A faulted fetch enters the pipeline as a NOP, so cause 1 never meets 0/2/3/11 on
            // the same instruction; 4/5/6/7 come only from a load/store, which raises none of the
            // others, and a misaligned access is never issued, so 4/6 never meet 5/7 (R14: the
            // spec allows "address misaligned" above "access fault").
            if (IAFault) begin
                CauseCode   = 5'd1;
                TrapVal_int = PCM;               // R10: mtval = the address whose fetch failed
            end else if (MisalF) begin
                CauseCode   = 5'd0;
                TrapVal_int = MisalignTargetM;   // FIX N9: mtval = the misaligned target address
            end else if (IllegalF) begin
                CauseCode   = 5'd2;
                TrapVal_int = InstrM;
            end else if (BreakF) begin
                CauseCode   = 5'd3;
                TrapVal_int = PCM;
            end else if (EcallF) begin
                CauseCode   = 5'd11;
                TrapVal_int = 32'd0;
            end else if (SMisF) begin
                CauseCode   = 5'd6;
                TrapVal_int = DataAddrM;         // R14: mtval = the misaligned store address
            end else if (LMisF) begin
                CauseCode   = 5'd4;
                TrapVal_int = DataAddrM;         // R14: mtval = the misaligned load address
            end else if (SAFault) begin
                CauseCode   = 5'd7;
                TrapVal_int = DataAddrM;         // R10: mtval = the faulting store address
            end else if (LAFault) begin
                CauseCode   = 5'd5;
                TrapVal_int = DataAddrM;         // R10: mtval = the faulting load address
            end else begin
                CauseCode   = 5'd0;
                TrapVal_int = 32'd0;
            end
        end
    end

    // mcause: bit 31 = Interrupt flag, bits [4:0] = Exception/Interrupt cause code
    assign TrapCauseM = {InterruptM, 26'b0, CauseCode};
    assign TrapValM   = TrapVal_int;

    // 4. Trap Vectoring (Direct vs Vectored Mode)
    // mtvec[1:0] == 2'b00 : Direct mode   (all traps jump to mtvec[31:2] << 2)
    // mtvec[1:0] == 2'b01 : Vectored mode (exceptions to base, interrupts to base + 4 * Cause)
    wire [WIDTH-1:0] BaseVec = {mtvec[WIDTH-1:2], 2'b00};
    wire Vectored = InterruptM & (mtvec[1:0] == 2'b01);
    wire [WIDTH:0]   VectoredVec_full = BaseVec + {25'b0, CauseCode, 2'b00};
    wire [WIDTH-1:0] VectoredVec      = VectoredVec_full[WIDTH-1:0];

    assign TrapVectorM = Vectored ? VectoredVec : BaseVec;

endmodule
