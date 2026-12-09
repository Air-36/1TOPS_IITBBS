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
    // Machine status & configuration registers from csr_file
    // spyglass disable_block W240
    // SMD: Input declared but not read
    // SJ: Machine status/interrupt registers contain unused upper custom fields and status flags
    input  [WIDTH-1:0] mstatus,          // Bit 3 = MIE
    input  [WIDTH-1:0] mie,              // Bit 11=MEIE, 7=MTIE, 3=MSIE
    input  [WIDTH-1:0] mip,              // Bit 11=MEIP, 7=MTIP, 3=MSIP
    // spyglass enable_block W240
    input  [WIDTH-1:0] mtvec,            // Trap vector base register
    // Outputs to Datapath, CSR File, and Hazard Unit
    output             TrapM,            // 1 when any trap is taken
    output             InterruptM,       // 1 if trap is an interrupt, 0 if exception
    output             IntPendingM,      // 1 if any unmasked interrupt is pending
    output [WIDTH-1:0] TrapCauseM,       // Value written into mcause
    output [WIDTH-1:0] TrapValM,         // Value written into mtval
    output [WIDTH-1:0] TrapVectorM       // Next PC address to jump to
);

    // spyglass disable_block W528
    // SMD: Variable set but not read
    // SJ: Explicitly consume unread port bits to prevent W240 SignalUsageReport warning
    wire unused_ok = &{1'b0, mstatus[31:4], mstatus[2:0], mip[31:12], mie[31:12], 1'b0};
    // spyglass enable_block W528

    // 1. Pending & Enabled Interrupts
    wire [11:0] PendingInts = mip[11:0] & mie[11:0];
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
    wire ExceptionM = (IllegalInstrM | BreakpointFaultM | EcallFaultM | InstrMisalignedM) & TrapAllowedM;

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
            // Exception priorities: Misaligned (0) > Illegal (2) > Breakpoint (3) > Ecall (11)
            if (InstrMisalignedM) begin
                CauseCode   = 5'd0;
                TrapVal_int = MisalignTargetM;   // FIX N9: mtval = the misaligned target address
            end else if (IllegalInstrM) begin
                CauseCode   = 5'd2;
                TrapVal_int = InstrM;
            end else if (BreakpointFaultM) begin
                CauseCode   = 5'd3;
                TrapVal_int = PCM;
            end else if (EcallFaultM) begin
                CauseCode   = 5'd11;
                TrapVal_int = 32'd0;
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
