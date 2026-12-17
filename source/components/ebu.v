// =============================================================================
// Module: ebu
// Purpose: External Bus Unit - Arbitrates IFU and LSU onto single AHB-Lite bus
// 1TOPS SoC Subsystem Component
//
// FIX N3 (2026-12-06): AHB-Lite requires a master that presents a transfer (NONSEQ) while
// HREADY is low to keep the address phase unchanged until HREADY is high. Before this fix
// the arbiter re-decided every cycle, so the bus address changed during wait states when
// the LSU won over a waiting fetch, or when the fetch unit withdrew (stall / redirect).
//   - Hold: an address phase presented with HREADY low is registered and driven again,
//     unchanged, until HREADY is high (the slave samples it then).
//   - Acceptance is reported to a client only for its own current request:
//       IFU: if the held fetch is no longer what the IFU presents (it moved on), the held
//            transfer still completes on the bus but is dropped: IFUHREADY stays low in the
//            accepting cycle, so the IFU does not take the address as accepted.
//       LSU: a held LSU transfer is committed; LSUCommit tells the core not to take a trap
//            on that instruction (a trap would withdraw the request).
//   - IFU replay: when the IFU takes an address phase as accepted (IFUHREADY high while it
//     presents) but the bus carried the LSU's request, the IFU address is saved and replayed
//     later. It is saved in exactly that cycle (before: whenever both requested, even when
//     nothing was accepted, which could replay a stale address after a redirect).
// =============================================================================
module ebu (
    input             HCLK,
    input             HRESETn,
    // Interface from IFU (Instruction Fetch)
    input      [31:0] IFUHADDR,
    input      [ 1:0] IFUHTRANS,
    input      [ 2:0] IFUHSIZE,
    input             IFUWant,        // R15: the IFU's request before its HREADY qualification
                                      //      (Req & ~Stall of the IFU ahbinterface)
    output            IFUHREADY,
    // Interface from LSU (Data Load/Store)
    input      [31:0] LSUHADDR,
    input      [ 1:0] LSUHTRANS,
    input             LSUHWRITE,
    input      [ 2:0] LSUHSIZE,
    input      [31:0] LSUHWDATA,
    input      [ 3:0] LSUHWSTRB,
    output            LSUHREADY,
    output            LSUCommit,      // FIX N3: LSU address phase is held on the bus (registered)
    // Unified AHB-Lite Master Bus Output
    output     [31:0] HADDR,
    output     [31:0] HWDATA,
    output     [ 3:0] HWSTRB,
    output            HWRITE,
    output     [ 2:0] HSIZE,
    output     [ 2:0] HBURST,
    output     [ 3:0] HPROT,
    output     [ 1:0] HTRANS,
    output            HMASTLOCK,
    input             HREADY
);

    localparam [1:0] OWN_NONE = 2'd0,
                     OWN_IFU  = 2'd1,   // the IFU's live request
                     OWN_RPL  = 2'd2,   // replay of a saved IFU request
                     OWN_LSU  = 2'd3;

    wire LSUReq = (LSUHTRANS != 2'b00);
    wire IFUReq = (IFUHTRANS != 2'b00);

    // Saved IFU request (replayed after an LSU transfer took the bus)
    reg [31:0] IFUHADDR_saved;
    reg [ 2:0] IFUHSIZE_saved;
    reg        IFU_saved_valid;

    // Held address phase (presented while HREADY was low)
    reg        hold_valid;
    reg [ 1:0] hold_owner;
    reg [31:0] hold_addr;
    reg [ 2:0] hold_size;
    reg        hold_write;

    // Arbitration of a fresh address phase: LSU > IFU replay > IFU
    wire [1:0] fresh_owner = LSUReq          ? OWN_LSU :
                             IFU_saved_valid ? OWN_RPL :
                             IFUReq          ? OWN_IFU : OWN_NONE;
    wire [1:0] out_owner   = hold_valid ? hold_owner : fresh_owner;

    // Kept for compatibility with existing probes / documentation
    wire LSUSelect = (out_owner == OWN_LSU);

    // A held fetch that the IFU no longer presents identically is dropped
    // R15: uses IFUWant, not IFUReq. IFUHTRANS depends combinationally on IFUHREADY (the IFU's
    // pipelined-fetch term, ahbinterface HTRANS), and IFUHREADY depends on this signal, so using
    // IFUReq here formed a combinational loop (Vivado DRC LUTLP-1 at bitstream). The two are equal
    // whenever this term matters: an IFU address phase is held only if it was presented while
    // HREADY was low, which the IFU does only from STATE_IDLE (its pipelined term needs HREADY),
    // and the IFU stays in STATE_IDLE until IFUHREADY is high, which also ends the hold. In
    // STATE_IDLE the IFU's HTRANS is exactly Req & ~Stall = IFUWant.
    wire ifu_hold_stale = hold_valid && (hold_owner == OWN_IFU) &&
                          !(IFUWant && (IFUHADDR == hold_addr) && (IFUHSIZE == hold_size));

    // R15: bus owner tests used by the HREADY outputs, written without IFUReq (same values as
    // out_owner == OWN_LSU / OWN_RPL: neither choice depends on IFUReq, LSU and replay win over
    // a live IFU request), so IFUHREADY / LSUHREADY have no combinational path from IFUHTRANS.
    wire sel_lsu = hold_valid ? (hold_owner == OWN_LSU) : LSUReq;
    wire sel_rpl = hold_valid ? (hold_owner == OWN_RPL) : (!LSUReq && IFU_saved_valid);

    // Address phase on the bus
    reg [31:0] addr_mux;
    reg [ 2:0] size_mux;
    reg        write_mux;
    always @(*) begin
        case (fresh_owner)
            OWN_LSU: begin addr_mux = LSUHADDR;       size_mux = LSUHSIZE;       write_mux = LSUHWRITE; end
            OWN_RPL: begin addr_mux = IFUHADDR_saved; size_mux = IFUHSIZE_saved; write_mux = 1'b0;      end
            OWN_IFU: begin addr_mux = IFUHADDR;       size_mux = IFUHSIZE;       write_mux = 1'b0;      end
            default: begin addr_mux = 32'd0;          size_mux = 3'd0;           write_mux = 1'b0;      end
        endcase
    end

    assign HADDR  = hold_valid ? hold_addr  : addr_mux;
    assign HSIZE  = hold_valid ? hold_size  : size_mux;
    assign HWRITE = hold_valid ? hold_write : write_mux;
    // R18a (finding C-1, 2026-12-15): IDLE while the core is held in reset. The IFU request is
    // combinational (ahbinterface HTRANS = Req & ~Stall & IDLE), so the core used to present
    // NONSEQ fetches of the boot address during a core-only reset (debugger / SYSCTRL soft reset),
    // which the running bus accepted. AHB-Lite: a master in reset drives IDLE. HRESETn is the core
    // reset, a SYSCTRL flop output (R12), so gating with it is glitch-free.
    assign HTRANS = (HRESETn && (out_owner != OWN_NONE)) ? 2'b10 : 2'b00;   // NONSEQ (single transfers)
    assign HBURST = 3'b000;              // Single transfer (no burst)
    assign HPROT  = {3'b001, LSUSelect}; // User/Privileged Opcode or Data access
    assign HMASTLOCK = 1'b0;

    // Multiplexed Data Phase Signals (only LSU writes data)
    assign HWDATA = LSUHWDATA;
    assign HWSTRB = LSUHWSTRB;

    // Track the LSU's data phase
    reg lsu_data_phase;

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            hold_valid <= 1'b0;
            hold_owner <= OWN_NONE;
            hold_addr  <= 32'd0;
            hold_size  <= 3'd0;
            hold_write <= 1'b0;
        end else if (HREADY) begin
            hold_valid <= 1'b0;                          // the address phase is sampled now
        end else if (!hold_valid && (out_owner != OWN_NONE)) begin
            hold_valid <= 1'b1;                          // presented during a wait: hold it
            hold_owner <= out_owner;
            hold_addr  <= HADDR;
            hold_size  <= HSIZE;
            hold_write <= HWRITE;
        end
    end

    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn)
            lsu_data_phase <= 1'b0;
        else if (HREADY)
            lsu_data_phase <= (out_owner == OWN_LSU);
    end

    // Ready handshake demultiplexing
    //   LSU: its address phase is accepted (it owns the bus address) or its data phase ends.
    //   IFU: not during the LSU's data phase, not while a replay or a stale held fetch is on
    //        the bus (that address is not the IFU's current request).
    assign LSUHREADY = HREADY & (sel_lsu | lsu_data_phase);                 // R15: sel_lsu
    assign IFUHREADY = HREADY & ~lsu_data_phase & ~sel_rpl & ~ifu_hold_stale;  // R15: sel_rpl

    // The IFU takes its presented address as accepted (IFUReq & IFUHREADY) but the bus carried
    // the LSU's request: save the IFU request and replay it.
    always @(posedge HCLK or negedge HRESETn) begin
        if (!HRESETn) begin
            IFUHADDR_saved  <= 32'd0;
            IFUHSIZE_saved  <= 3'd0;
            IFU_saved_valid <= 1'b0;
        end else if (IFUReq && IFUHREADY && (out_owner == OWN_LSU)) begin
            IFUHADDR_saved  <= IFUHADDR;
            IFUHSIZE_saved  <= IFUHSIZE;
            IFU_saved_valid <= 1'b1;
        end else if (HREADY && (out_owner == OWN_RPL)) begin
            IFU_saved_valid <= 1'b0;                     // replay accepted
        end
    end

    assign LSUCommit = hold_valid && (hold_owner == OWN_LSU);

endmodule
