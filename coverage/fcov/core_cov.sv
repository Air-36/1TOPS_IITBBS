// =============================================================================
// core_cov - functional coverage of the RV32I core (checklist 4.12, 4.13, 4.14, 5.8)
//
// Bound into every datapath instance (cov_bind_core), so it collects in every bench that
// runs the core: suites 02/03/05-09, the standard core tests (arch, Berkeley, CoreMark,
// Dhrystone, Embench, torture) and the full-SoC UVM tests.
//
// Sampling points (all at posedge clk, values of the current cycle):
//   retire  : ValidM & ~StallW & ~TrapM            (the instruction in M commits)
//   exc     : TrapM & ~InterruptM                  (synchronous exception on the instruction in M)
//   intr    : TrapM &  InterruptM                  (interrupt taken on the instruction in M)
//   E-adv   : ValidE & ~StallM & ~TrapM & ~mretM   (the instruction in E moves to M)
//   D-adv   : ValidD & ~StallD & ~FlushD
//
// Self-checks: a sampled event that breaks the specification is reported with $error
// ("[FCOV CHECK]") and NOT sampled, so a bug can never show up as a covered bin.
// Spec deviations that are open findings (coverage_impl.md section 5, F-2 / F-3 / F-9) are
// reported once with $warning("[FCOV FINDING]"); +define+FCOV_FINDINGS_FATAL turns them
// into errors. Each check is listed in coverage_impl.md (section 4).
//
// Sections 9-13 (added 2026-12-14, coverage_impl.md section 3.1) cover the features beyond
// the workbook: register use, offsets, Zicntr behaviour (mcycle / minstret checked every
// cycle against a reference), CSR fields / values / read-only writes / ordering, interrupt
// versus exception on one instruction, and FENCE.I with self-modifying code.
// Section 14 (added 2026-12-15, core_verification/README.md "coverage review") closes the
// gaps found by reviewing this model against everything the core can do: operand relations
// of compares / branches, ALU result corners, forwarding priority and x0 producers, use
// stalls by consumer and operand, false dependencies, redirects meeting stalls and squashed
// wrong-path instructions, what a trap squashes in E, CSR read-after-write, instruction
// pairs, store-to-load through the bus, interrupt latency, reset while busy, WFI, fetch
// errors on the wrong path. Two bins of earlier sections were corrected as unreachable in
// the core (waivers W-C1 / W-C2, coverage_impl.md section 6).
// =============================================================================
`ifndef CORE_COV_SV
`define CORE_COV_SV
module core_cov (
  input logic        clk,
  input logic        reset,
  input logic [31:0] DBG_RESET_PC_i,
  // fetch / boot
  input logic [31:0] PC,
  input logic        BootCycle,
  input logic        DbgBoot,
  input logic [31:0] ResetVector,
  input logic        StallF,
  input logic        IFUStallF,
  // decode
  input logic        ValidD, StallD, FlushD,
  input logic [31:0] InstrD,
  input logic [ 4:0] Rs1D, Rs2D,
  // execute
  input logic        ValidE, StallE, FlushE,
  input logic [31:0] InstrE,
  input logic        BranchE, TakeBranch, JumpE, JalrE, FenceIE, PCSrcE, InstrMisalignedE,
  input logic [31:0] ALUResultE,
  input logic [ 1:0] ForwardAE, ForwardBE,
  input logic [ 4:0] Rs1E, Rs2E, RdE,
  input logic [ 2:0] ResultSrcE,
  input logic        lwStall,
  // memory
  input logic        ValidM, StallM, StallW, FlushM,
  input logic [31:0] InstrM, PCM, ALUResultM, SrcAM, WriteDataM, ReadDataM,
  input logic [ 2:0] ResultSrcM,
  input logic        RegWriteM,
  input logic [ 4:0] RdM,
  input logic        LSUStallM, LSUBusyM, LSUDoneM, LSUCommitM, LSUFaultM,
  input logic        LoadMisalignedM, StoreMisalignedM,
  input logic        InstrAccessFaultM,
  // writeback
  input logic        RegWriteW,
  input logic [ 4:0] RdW,
  // trap / CSR
  input logic        TrapM, mretM, InterruptM,
  input logic [31:0] TrapCauseM, TrapValM, TrapVectorM,
  input logic [31:0] mstatus, mie, mip, mtvec, mepc,
  input logic        ExternalStall,
  // core AHB master port
  input logic [ 1:0] HTRANS,
  input logic        HREADY, HRESP, HWRITE,
  input logic [ 2:0] HSIZE,
  input logic [ 3:0] HPROT,
  input logic [31:0] HADDR,
  // EBU (ebu_inst)
  input logic        ebu_hold_valid,
  input logic [ 1:0] ebu_hold_owner,
  input logic        ebu_ifu_hold_stale,
  input logic [ 1:0] ebu_fresh_owner,
  input logic        ebu_IFUReq, ebu_LSUReq,
  // Zicntr / CSR internals (csr_inst), added 2026-12-14 (sections 9-13)
  input logic [63:0] cycle_cnt, instret_cnt, MTIME_CLINT,
  input logic [31:0] mcountinhibit, mscratch, CSRWriteValM, CSRReadValM,
  input logic        cnt_wr_cyl, cnt_wr_cyh, cnt_wr_irl, cnt_wr_irh,
  input logic        InstrMisalignedM,
  // section 14 (2026-12-15)
  input logic [ 2:0] ResultSrcW
);
  timeunit 1ns; timeprecision 1ps;
  import cov_pkg::*;

  // ---------------------------------------------------------------------------
  // event qualifiers and decoded views
  // ---------------------------------------------------------------------------
  wire retire = ValidM & ~StallW & ~TrapM;
  wire exc    = TrapM & ~InterruptM;
  wire intr   = TrapM &  InterruptM;
  wire e_adv  = ValidE & ~StallM & ~TrapM & ~mretM;
  wire d_adv  = ValidD & ~StallD & ~FlushD;

  instr_e  mnM, mnE, mnD;
  iclass_e clM, clE, clD;
  always_comb begin
    mnM = decode(InstrM); clM = iclass(mnM);
    mnE = decode(InstrE); clE = iclass(mnE);
    mnD = decode(InstrD); clD = iclass(mnD);
  end

  // shadow of the E -> M move (same reset / flush / stall as pl_reg_em): branch outcome
  logic takenM;
  always_ff @(posedge clk or posedge reset)
    if (reset)        takenM <= 1'b0;
    else if (FlushM)  takenM <= 1'b0;
    else if (!StallM) takenM <= BranchE & TakeBranch;

  // trap handler nesting: set by a trap, cleared by a retiring mret
  logic in_handler;
  always_ff @(posedge clk or posedge reset)
    if (reset)                      in_handler <= 1'b0;
    else if (TrapM)                 in_handler <= 1'b1;
    else if (retire && mnM == I_MRET) in_handler <= 1'b0;

  // ===========================================================================
  // 1. Instructions (4.14: 100 % of the base ISA; 5.8 instruction coverage)
  // ===========================================================================
  // every legal RV32I / Zicsr / Zifencei / M-mode SYSTEM instruction retires (ecall and
  // ebreak complete by trapping: section 3)
  covergroup cg_retire with function sample(instr_e m, bit rd0, bit rs1_0);
    option.per_instance = 1;
    option.name = "core_retire";
    cp_mnemonic: coverpoint m {
      ignore_bins by_trap = {I_ECALL, I_EBREAK, I_ILLEGAL};   // never retire (checked below)
    }
    // destination x0 (write discarded) for every instruction that writes rd
    cp_rd_x0: coverpoint m iff (rd0) {
      ignore_bins no_rd = {I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU, I_SB, I_SH, I_SW,
                           I_FENCE, I_FENCE_I, I_ECALL, I_EBREAK, I_MRET, I_WFI, I_ILLEGAL};
    }
    // source rs1 = x0 for every instruction that reads rs1
    cp_rs1_x0: coverpoint m iff (rs1_0) {
      ignore_bins no_rs1 = {I_LUI, I_AUIPC, I_JAL, I_CSRRWI, I_CSRRSI, I_CSRRCI,
                            I_FENCE, I_FENCE_I, I_ECALL, I_EBREAK, I_MRET, I_WFI, I_ILLEGAL};
    }
  endgroup

  // ALU operand corners at core level (checklist 4.4 corners, seen through the pipeline
  // with forwarding): rs1 class x rs2 class per R-type operation
  covergroup cg_alu_r with function sample(instr_e m, vclass_e a, vclass_e b);
    option.per_instance = 1;
    option.name = "core_alu_r";
    cp_op: coverpoint m {
      bins op[] = {I_ADD, I_SUB, I_SLL, I_SLT, I_SLTU, I_XOR, I_SRL, I_SRA, I_OR, I_AND};
    }
    cp_a: coverpoint a;
    cp_b: coverpoint b;
    x_op_a_b: cross cp_op, cp_a, cp_b;
  endgroup

  covergroup cg_alu_i with function sample(instr_e m, vclass_e a, iclass12_e imm);
    option.per_instance = 1;
    option.name = "core_alu_i";
    cp_op: coverpoint m { bins op[] = {I_ADDI, I_SLTI, I_SLTIU, I_XORI, I_ORI, I_ANDI}; }
    cp_a: coverpoint a;
    cp_imm: coverpoint imm;
    x_op_a_imm: cross cp_op, cp_a, cp_imm;
  endgroup

  // shifts: amount 0 / 1 / 31 / other x rs1 sign, and register shifts with rs2 >= 32
  // (only rs2[4:0] counts, checklist 4.4 "shifts 0/1/31/>31")
  covergroup cg_shift with function sample(instr_e m, logic [4:0] shamt, bit neg, bit big);
    option.per_instance = 1;
    option.name = "core_shift";
    cp_op: coverpoint m { bins op[] = {I_SLL, I_SRL, I_SRA, I_SLLI, I_SRLI, I_SRAI}; }
    cp_amt: coverpoint shamt { bins zero = {0}; bins one = {1}; bins max = {31}; bins mid = {[2:30]}; }
    cp_neg: coverpoint neg;
    x_op_amt_neg: cross cp_op, cp_amt, cp_neg;
    cp_reg_big: coverpoint m iff (big) { bins op[] = {I_SLL, I_SRL, I_SRA}; }
  endgroup

  // LUI / AUIPC immediates
  covergroup cg_upper with function sample(instr_e m, logic [19:0] imm);
    option.per_instance = 1;
    option.name = "core_upper";
    cp_op: coverpoint m { bins op[] = {I_LUI, I_AUIPC}; }
    cp_imm: coverpoint imm { bins zero = {20'h0}; bins all1 = {20'hFFFFF};
                             bins msb = {[20'h80000:20'hFFFFE]}; bins other = {[20'h1:20'h7FFFF]}; }
    x_op_imm: cross cp_op, cp_imm;
  endgroup

  // ===========================================================================
  // 2. Loads and stores (4.14 "all load/store sizes", MIU size x offset at core level)
  // ===========================================================================
  typedef enum int {LS_RETIRED, LS_MISALIGNED, LS_FAULT} ls_out_e;
  covergroup cg_ldst with function sample(instr_e m, logic [1:0] off, ls_out_e how,
                                          region_e reg_, bit msb);
    option.per_instance = 1;
    option.name = "core_ldst";
    cp_op:  coverpoint m { bins op[] = {I_LB, I_LH, I_LW, I_LBU, I_LHU, I_SB, I_SH, I_SW}; }
    cp_off: coverpoint off;
    cp_how: coverpoint how;
    // aligned accesses must retire at every legal offset; misaligned ones must trap (R14)
    x_op_off_how: cross cp_op, cp_off, cp_how {
      // legal offsets never take the misaligned trap, misaligned ones never retire (checked)
      ignore_bins aligned_mis = (binsof(cp_op) intersect {I_LB, I_LBU, I_SB} ||
                                 (binsof(cp_op) intersect {I_LH, I_LHU, I_SH} && binsof(cp_off) intersect {0, 2}) ||
                                 (binsof(cp_op) intersect {I_LW, I_SW} && binsof(cp_off) intersect {0}))
                                && binsof(cp_how) intersect {LS_MISALIGNED};
      ignore_bins misal_ret   = ((binsof(cp_op) intersect {I_LH, I_LHU, I_SH} && binsof(cp_off) intersect {1, 3}) ||
                                 (binsof(cp_op) intersect {I_LW, I_SW} && binsof(cp_off) intersect {1, 2, 3}))
                                && binsof(cp_how) intersect {LS_RETIRED, LS_FAULT};
      // access faults: one offset of each op is enough here (op x fault below)
      ignore_bins fault_off   = binsof(cp_how) intersect {LS_FAULT};
    }
    x_op_fault: cross cp_op, cp_how { ignore_bins not_fault = binsof(cp_how) intersect {LS_RETIRED, LS_MISALIGNED}; }
    // targets of completed accesses: loads and stores reach every slave
    cp_dir: coverpoint (m inside {I_SB, I_SH, I_SW}) { bins load = {0}; bins store = {1}; }
    cp_region: coverpoint reg_ iff (how == LS_RETIRED) {
      bins r[] = {R_BOOTROM, R_IRAM, R_DRAM, R_CLINT, R_PLIC, R_UART, R_SPI, R_GPIO, R_SYSCTRL};
      ignore_bins rest = {R_LOW_ALIAS, R_COREDBG, R_EXT, R_UNMAPPED};
    }
    x_dir_region: cross cp_dir, cp_region {
      // a store to the boot ROM is not a goal: it is dropped with OKAY (finding F-6)
      ignore_bins rom_store = binsof(cp_dir.store) && binsof(cp_region) intersect {R_BOOTROM};
    }
    // every size / sign at every legal offset in both RAMs
    cp_ram: coverpoint reg_ iff (how == LS_RETIRED) {
      bins iram = {R_IRAM}; bins dram = {R_DRAM};
      ignore_bins rest = {R_BOOTROM, R_LOW_ALIAS, R_CLINT, R_COREDBG, R_PLIC, R_UART, R_SPI,
                          R_GPIO, R_SYSCTRL, R_EXT, R_UNMAPPED};
    }
    x_op_ram: cross cp_op, cp_ram;
    // sign / zero extension both ways
    cp_ext: coverpoint m iff (how == LS_RETIRED && msb) { bins op[] = {I_LB, I_LH, I_LBU, I_LHU}; }
    cp_ext0: coverpoint m iff (how == LS_RETIRED && !msb) { bins op[] = {I_LB, I_LH, I_LBU, I_LHU}; }
  endgroup

  // ===========================================================================
  // 3. Control transfer
  // ===========================================================================
  covergroup cg_branch with function sample(instr_e m, bit taken, bit backward, bit rd0, bit jalr_odd);
    option.per_instance = 1;
    option.name = "core_branch";
    cp_br: coverpoint m { bins op[] = {I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU}; }
    cp_taken: coverpoint taken;
    cp_back: coverpoint backward;
    x_br_taken_dir: cross cp_br, cp_taken, cp_back;
    cp_jump: coverpoint m { bins jal = {I_JAL}; bins jalr = {I_JALR}; }
    cp_rd0: coverpoint rd0 { bins link = {0}; bins no_link = {1}; }
    x_jump_link: cross cp_jump, cp_rd0;
    x_jump_dir: cross cp_jump, cp_back { ignore_bins jalr = binsof(cp_jump.jalr); }
    // JALR whose rs1 + imm is odd: bit 0 is cleared, no trap (N9)
    cp_jalr_odd: coverpoint jalr_odd iff (m == I_JALR) { bins odd = {1}; bins even = {0}; }
  endgroup

  // ===========================================================================
  // 4. Hazards (4.8 / 4.13 / 5.8)
  // ===========================================================================
  typedef enum int {F_NONE, F_W, F_M} fwd_e;
  function automatic fwd_e fwd(logic [1:0] f);
    return (f == 2'b10) ? F_M : (f == 2'b01) ? F_W : F_NONE;
  endfunction
  typedef enum int {P_ALU, P_LOAD, P_LINK, P_UPPER, P_CSR} prod_e;
  function automatic prod_e prod(logic [2:0] rs);
    case (rs)
      3'b001: return P_LOAD;
      3'b010: return P_LINK;
      3'b011: return P_UPPER;
      3'b100: return P_CSR;
      default: return P_ALU;
    endcase
  endfunction

  covergroup cg_fwd with function sample(iclass_e c, fwd_e a, fwd_e b, bit use_a, bit use_b, prod_e pm);
    option.per_instance = 1;
    option.name = "core_forwarding";
    cp_cons_a: coverpoint c iff (use_a) {
      bins cls[] = {C_ALU_R, C_ALU_I, C_LOAD, C_STORE, C_BRANCH, C_JALR, C_CSR};
      ignore_bins rest = {C_UPPER, C_JAL, C_ECALL, C_EBREAK, C_MRET, C_WFI, C_FENCE, C_ILLEGAL};
    }
    cp_cons_b: coverpoint c iff (use_b) {
      bins cls[] = {C_ALU_R, C_STORE, C_BRANCH};
      ignore_bins rest = {C_ALU_I, C_UPPER, C_LOAD, C_JAL, C_JALR, C_CSR, C_ECALL, C_EBREAK,
                          C_MRET, C_WFI, C_FENCE, C_ILLEGAL};
    }
    cp_fa: coverpoint a iff (use_a);
    cp_fb: coverpoint b iff (use_b);
    x_rs1: cross cp_cons_a, cp_fa;                     // rs1 hazards per consumer
    x_rs2: cross cp_cons_b, cp_fb;                     // rs2 hazards per consumer
    x_both: cross cp_fa, cp_fb;                        // both operands (any distance)
    // which producer is forwarded from M (ALU, LUI/AUIPC; loads and CSR reads stall)
    // W-C1 (2026-12-15): a JAL / JALR link value is never forwarded. The jump redirects in E,
    // so the next instruction that executes is its target, which reaches E two cycles after
    // the jump left E: the jump is then past W. Its rd reaches the target through the register
    // file (cg_rf_bypass) at the earliest. Wait states and freezes only delay the target.
    cp_prod_m: coverpoint pm iff (use_a && a == F_M || use_b && b == F_M) {
      bins p[] = {P_ALU, P_UPPER};
      ignore_bins stall = {P_LOAD, P_CSR};             // never forwarded from M (checked)
      ignore_bins link  = {P_LINK};                    // unreachable (W-C1, checked in section 14)
    }
  endgroup

  // distance-3 RAW: written in W while read in D (register file write-through)
  covergroup cg_rf_bypass with function sample(bit r1, bit r2);
    option.per_instance = 1;
    option.name = "core_rf_bypass";
    cp_rs1: coverpoint r1 { bins hit = {1}; }
    cp_rs2: coverpoint r2 { bins hit = {1}; }
  endgroup

  // load-use / CSR-use stall cycles: producer x operand x consumer
  typedef enum int {O_RS1, O_RS2, O_BOTH} opnd_e;
  covergroup cg_lwstall with function sample(prod_e p, opnd_e o, iclass_e c);
    option.per_instance = 1;
    option.name = "core_load_use";
    cp_p: coverpoint p { bins load = {P_LOAD}; bins csr = {P_CSR}; ignore_bins rest = {P_ALU, P_LINK, P_UPPER}; }
    cp_o: coverpoint o;
    cp_c: coverpoint c {
      bins cls[] = {C_ALU_R, C_ALU_I, C_LOAD, C_STORE, C_BRANCH, C_JALR, C_CSR};
      ignore_bins rest = {C_UPPER, C_JAL, C_ECALL, C_EBREAK, C_MRET, C_WFI, C_FENCE, C_ILLEGAL};
    }
    x_p_o: cross cp_p, cp_o;
    x_p_c: cross cp_p, cp_c;
  endgroup

  // per-cycle stall sources and pipeline redirects
  typedef enum int {RD_BRANCH, RD_JAL, RD_JALR, RD_FENCEI, RD_TRAP, RD_MRET} redir_e;
  covergroup cg_pipe with function sample(bit is_redirect, redir_e r, bit ifu_wait,
                                          logic [3:0] stalls);
    option.per_instance = 1;
    option.name = "core_pipeline";
    // {ExternalStall, LSUStallM, IFUStallF, lwStall}
    cp_stalls: coverpoint stalls iff (stalls != 4'b0000) {
      bins lw         = {4'b0001};
      bins ifu        = {4'b0010};
      bins ifu_lw     = {4'b0011};
      bins lsu        = {4'b0100};
      bins lsu_ifu    = {4'b0110};
      bins ext        = {4'b1000};
      bins ext_ifu    = {4'b1010};
      bins ext_lsu    = {4'b1100};
      bins ext_lw     = {4'b1001};
    }
    cp_redir: coverpoint r iff (is_redirect);
    cp_ifu_wait: coverpoint ifu_wait iff (is_redirect);
    x_redir_ifu: cross cp_redir, cp_ifu_wait;          // redirect while a fetch waits
  endgroup

  // ===========================================================================
  // 5. Traps (4.12, 5.3, 5.8)
  // ===========================================================================
  typedef enum int {
    X_MIS_BRANCH, X_MIS_JAL, X_MIS_JALR,                 // cause 0
    X_IFAULT,                                           // cause 1
    X_ILL_ZERO, X_ILL_ONES, X_ILL_COMPRESSED, X_ILL_OPCODE, X_ILL_FUNCT, X_ILL_SYSTEM,
    X_ILL_CSR_RO, X_ILL_CSR_F3,                          // cause 2
    X_EBREAK, X_ECALL,                                  // 3, 11
    X_LMIS, X_SMIS, X_LFAULT, X_SFAULT                  // 4, 6, 5, 7
  } xkind_e;

  function automatic xkind_e ill_kind(logic [31:0] i);
    if (i == 32'h0)                 return X_ILL_ZERO;
    if (i == 32'hFFFF_FFFF)         return X_ILL_ONES;
    if (i[1:0] != 2'b11)            return X_ILL_COMPRESSED;
    case (i[6:0])
      7'b0110111, 7'b0010111, 7'b1101111, 7'b1100111, 7'b1100011, 7'b0000011,
      7'b0100011, 7'b0010011, 7'b0110011, 7'b0001111: return X_ILL_FUNCT;
      7'b1110011: return (i[14:12] == 3'b000) ? X_ILL_SYSTEM :
                         (i[14:12] == 3'b100) ? X_ILL_CSR_F3 : X_ILL_CSR_RO;
      default:    return X_ILL_OPCODE;
    endcase
  endfunction

  covergroup cg_exc with function sample(xkind_e k, logic [4:0] cause, bit vec_mode, bit nested);
    option.per_instance = 1;
    option.name = "core_exceptions";
    cp_kind: coverpoint k;
    cp_cause: coverpoint cause { bins cs[] = {0, 1, 2, 3, 4, 5, 6, 7, 11}; }
    cp_vec: coverpoint vec_mode;
    x_cause_mode: cross cp_cause, cp_vec;              // exceptions go to BASE also when vectored
    cp_nested: coverpoint nested { bins in_handler = {1}; }
  endgroup

  covergroup cg_int with function sample(logic [4:0] cause, bit vec_mode, iclass_e c,
                                         logic [2:0] pend, bit nested);
    option.per_instance = 1;
    option.name = "core_interrupts";
    cp_cause: coverpoint cause { bins msi = {3}; bins mti = {7}; bins mei = {11}; }
    cp_vec: coverpoint vec_mode;
    x_cause_mode: cross cp_cause, cp_vec;
    // instruction in M when the interrupt is taken (it is re-executed after mret)
    cp_cls: coverpoint c {
      bins cls[] = {C_ALU_R, C_ALU_I, C_UPPER, C_LOAD, C_STORE, C_BRANCH, C_JAL, C_JALR, C_CSR,
                  C_MRET, C_WFI, C_FENCE};
      ignore_bins rest = {C_ECALL, C_EBREAK, C_ILLEGAL};
    }
    cp_cls_x: coverpoint c {
      bins alu = {C_ALU_R, C_ALU_I, C_UPPER}; bins load = {C_LOAD}; bins store = {C_STORE};
      bins branch = {C_BRANCH}; bins jump = {C_JAL, C_JALR}; bins csr = {C_CSR};
      ignore_bins rest = {C_MRET, C_WFI, C_FENCE, C_ECALL, C_EBREAK, C_ILLEGAL};
    }
    x_cause_cls: cross cp_cause, cp_cls_x;
    // several sources pending at once: {MEI, MTI, MSI} (priority MEI > MSI > MTI, checked)
    cp_pend: coverpoint pend {
      bins one[] = {3'b001, 3'b010, 3'b100};
      bins mei_msi = {3'b101}; bins mei_mti = {3'b110}; bins msi_mti = {3'b011}; bins all = {3'b111};
      ignore_bins none = {3'b000};
    }
    cp_nested: coverpoint nested { bins nested_irq = {1}; }
    // each cause taken while a WFI is in M (WFI executes as a NOP and is re-executed)
    cp_wfi_cause: coverpoint cause iff (c == C_WFI) { bins msi = {3}; bins mti = {7}; bins mei = {11}; }
  endgroup

  // an enabled, pending interrupt that waits: why (N8 / N10 / N3 gates)
  covergroup cg_int_defer with function sample(bit bubble, bit ext, bit busy, bit done, bit commit);
    option.per_instance = 1;
    option.name = "core_interrupt_deferred";
    cp_bubble: coverpoint bubble { bins hit = {1}; }
    cp_ext:    coverpoint ext    { bins hit = {1}; }
    cp_busy:   coverpoint busy   { bins hit = {1}; }
    cp_done:   coverpoint done   { bins hit = {1}; }
    cp_commit: coverpoint commit { bins hit = {1}; }
  endgroup

  covergroup cg_mret with function sample(bit mpie, bit int_ready);
    option.per_instance = 1;
    option.name = "core_mret";
    cp_mpie: coverpoint mpie;                           // MIE restored to 0 and to 1
    cp_int_after: coverpoint int_ready { bins pending = {1}; }   // interrupt taken right after mret
  endgroup

  // redirect priority: a trap in M wins over a taken branch / jump in E
  covergroup cg_trap_prio with function sample(bit br_in_e);
    option.per_instance = 1;
    option.name = "core_trap_priority";
    cp_over_branch: coverpoint br_in_e { bins hit = {1}; }
  endgroup

  // ===========================================================================
  // 6. CSRs (5.3 / 5.8)
  // ===========================================================================
  typedef enum int {
    S_MSTATUS, S_MISA, S_MIE, S_MTVEC, S_MCOUNTEREN, S_MCOUNTINHIBIT, S_MSCRATCH, S_MEPC,
    S_MCAUSE, S_MTVAL, S_MIP, S_MVENDORID, S_MARCHID, S_MIMPID, S_MHARTID,
    S_CYCLE, S_CYCLEH, S_TIME, S_TIMEH, S_INSTRET, S_INSTRETH,
    S_MCYCLE, S_MCYCLEH, S_MINSTRET, S_MINSTRETH, S_UNIMPL
  } csr_e;
  function automatic csr_e csr_id(logic [11:0] a);
    case (a)
      12'h300: return S_MSTATUS;   12'h301: return S_MISA;     12'h304: return S_MIE;
      12'h305: return S_MTVEC;     12'h306: return S_MCOUNTEREN; 12'h320: return S_MCOUNTINHIBIT;
      12'h340: return S_MSCRATCH;  12'h341: return S_MEPC;     12'h342: return S_MCAUSE;
      12'h343: return S_MTVAL;     12'h344: return S_MIP;
      12'hF11: return S_MVENDORID; 12'hF12: return S_MARCHID;  12'hF13: return S_MIMPID;
      12'hF14: return S_MHARTID;
      12'hC00: return S_CYCLE;     12'hC80: return S_CYCLEH;   12'hC01: return S_TIME;
      12'hC81: return S_TIMEH;     12'hC02: return S_INSTRET;  12'hC82: return S_INSTRETH;
      12'hB00: return S_MCYCLE;    12'hB80: return S_MCYCLEH;  12'hB02: return S_MINSTRET;
      12'hB82: return S_MINSTRETH;
      default: return S_UNIMPL;
    endcase
  endfunction
  typedef enum int {K_READ, K_WRITE, K_SET, K_CLEAR} csrop_e;

  covergroup cg_csr with function sample(csr_e c, csrop_e k, bit imm);
    option.per_instance = 1;
    option.name = "core_csr";
    // an unimplemented address reads 0 without a trap (team decision; finding F-1):
    // not a goal of this plan
    cp_csr: coverpoint c { ignore_bins unimpl = {S_UNIMPL}; }
    cp_op: coverpoint k;
    cp_imm: coverpoint imm;
    x_csr_op: cross cp_csr, cp_op {
      // read-only by encoding: a write is an illegal instruction (cg_exc X_ILL_CSR_RO)
      ignore_bins ro = binsof(cp_csr) intersect {S_MVENDORID, S_MARCHID, S_MIMPID, S_MHARTID,
                         S_CYCLE, S_CYCLEH, S_TIME, S_TIMEH, S_INSTRET, S_INSTRETH} &&
                       binsof(cp_op) intersect {K_WRITE, K_SET, K_CLEAR};
    }
    x_op_imm: cross cp_op, cp_imm;
  endgroup

  // WARL fields written with values the core must not keep (findings F-2, F-3): the
  // write attempt is a goal; keeping the value is a check failure
  covergroup cg_csr_warl with function sample(bit mtvec_rsvd, bit mpp_not_m);
    option.per_instance = 1;
    option.name = "core_csr_warl";
    cp_mtvec_rsvd: coverpoint mtvec_rsvd { bins attempted = {1}; }
    cp_mpp_not_m:  coverpoint mpp_not_m  { bins attempted = {1}; }
  endgroup

  // ===========================================================================
  // 7. Bus protocol at the core master port (5.8 "protocol delay buckets", 5.6)
  // ===========================================================================
  covergroup cg_bus with function sample(bit lsu, bit wr, logic [1:0] size, wbucket_e w, bit err);
    option.per_instance = 1;
    option.name = "core_bus";
    cp_req: coverpoint lsu { bins ifu = {0}; bins lsu = {1}; }
    cp_wr: coverpoint wr;
    cp_size: coverpoint size { bins b = {0}; bins h = {1}; bins w = {2}; ignore_bins r = {3}; }
    cp_wait: coverpoint w;
    cp_err: coverpoint err;
    x_req_wait: cross cp_req, cp_wait;
    x_lsu_dir_size_wait: cross cp_wr, cp_size, cp_wait iff (lsu);
    x_req_err: cross cp_req, cp_wr, cp_err {
      ignore_bins ifu_write = binsof(cp_req.ifu) && binsof(cp_wr) intersect {1};
    }
  endgroup

  // EBU arbitration (N3): held address phases, dropped stale fetches, IFU replay, LSU priority
  covergroup cg_ebu with function sample(bit hold_ifu, bit hold_lsu, bit stale, bit replay, bit lsu_win);
    option.per_instance = 1;
    option.name = "core_ebu";
    cp_hold_ifu: coverpoint hold_ifu { bins hit = {1}; }
    cp_hold_lsu: coverpoint hold_lsu { bins hit = {1}; }
    cp_stale:    coverpoint stale    { bins hit = {1}; }
    // W-C2 (2026-12-15): unreachable in the core. The LSU's request cycle is an LSU stall
    // (ahbinterface BusStall = Req & IDLE), and hazard.v stalls the fetch unit on it
    // (StallIFU = LSUStallM | ...), so the IFU never presents a request together with a fresh
    // LSU request: no contention, no IFU address saved, no replay. Checked in section 14 (an
    // occurrence is an error); the replay path itself is verified in the unit bench
    // unit_verification/memcluster (decoupled clients), which also confirms the claim.
    cp_replay:   coverpoint replay   { ignore_bins unreachable = {1}; }
    cp_lsu_win:  coverpoint lsu_win  { ignore_bins unreachable = {1}; }
  endgroup

  // debugger freeze (ExternalStall): what the core was doing when it started, how long
  covergroup cg_extstall with function sample(bit start, bit ifu_wait, bit lsu_busy, bit lsu_commit,
                                              bit lsu_done, bit trap_ready, bit redirect, int unsigned len);
    option.per_instance = 1;
    option.name = "core_debug_freeze";
    cp_ifu:      coverpoint ifu_wait   iff (start) { bins hit = {1}; }
    cp_busy:     coverpoint lsu_busy   iff (start) { bins hit = {1}; }
    cp_commit:   coverpoint lsu_commit iff (start) { bins hit = {1}; }
    cp_done:     coverpoint lsu_done   iff (start) { bins hit = {1}; }
    cp_trap:     coverpoint trap_ready iff (start) { bins hit = {1}; }
    cp_redirect: coverpoint redirect   iff (start) { bins hit = {1}; }
    cp_len: coverpoint len iff (!start) { bins one = {1}; bins short_ = {[2:15]}; bins long_ = {[16:$]}; }
  endgroup

  // ===========================================================================
  // 8. Boot (4.12 "fetch starts at RESET_PC", R12 RESET_VEC / DbgBoot)
  // ===========================================================================
  covergroup cg_boot with function sample(bit dbg, logic [31:0] vec);
    option.per_instance = 1;
    option.name = "core_boot";
    cp_src: coverpoint dbg { bins system_or_soft = {0}; bins debugger = {1}; }
    cp_vec: coverpoint vec iff (!dbg) {
      bins boot_rom = {32'h0000_1000};
      bins iram     = {32'h8000_0000};
      bins other    = {[32'h0000_0000:32'h0000_0FFF], [32'h0000_1001:32'h7FFF_FFFF],
                       [32'h8000_0001:32'hFFFF_FFFF]};
    }
  endgroup

  // ===========================================================================
  // 9. Register file use (every architectural register as rd, rs1 and rs2)
  // ===========================================================================
  covergroup cg_regs with function sample(logic [4:0] rd, logic [4:0] rs1, logic [4:0] rs2,
                                          bit wr_rd, bit rd_rs1, bit rd_rs2);
    option.per_instance = 1;
    option.name = "core_registers";
    cp_rd:  coverpoint rd  iff (wr_rd)  { bins r[] = {[1:31]}; }
    cp_rs1: coverpoint rs1 iff (rd_rs1) { bins r[] = {[1:31]}; }
    cp_rs2: coverpoint rs2 iff (rd_rs2) { bins r[] = {[1:31]}; }
  endgroup

  // ===========================================================================
  // 10. Immediates and offsets (sign and size of every offset field)
  // ===========================================================================
  // load / store address offset (I / S immediate) x direction
  covergroup cg_ldst_imm with function sample(bit store, iclass12_e imm);
    option.per_instance = 1;
    option.name = "core_ldst_offset";
    cp_dir: coverpoint store { bins load = {0}; bins store = {1}; }
    cp_imm: coverpoint imm;
    x_dir_imm: cross cp_dir, cp_imm;
  endgroup

  // control-transfer offsets. Code is 4-byte aligned, so the largest branch offsets are
  // +4092 / -4096. JAL "far" is >= 2 KiB (its +-1 MiB limit is beyond the 32 KiB IRAM).
  typedef enum int {O_NEAR, O_MID, O_FAR, O_MAX} odist_e;
  covergroup cg_xfer_off with function sample(bit is_jal, bit back, odist_e d, bit jalr, iclass12_e jimm);
    option.per_instance = 1;
    option.name = "core_transfer_offset";
    cp_kind: coverpoint is_jal iff (!jalr) { bins branch = {0}; bins jal = {1}; }
    cp_back: coverpoint back iff (!jalr) { bins forward = {0}; bins backward = {1}; }
    cp_dist: coverpoint d iff (!jalr);
    x_kind_back_dist: cross cp_kind, cp_back, cp_dist iff (!jalr) {
      ignore_bins jal_max = binsof(cp_kind.jal) && binsof(cp_dist) intersect {O_MAX};
    }
    // JALR immediate classes (odd results have bit 0 cleared, N9)
    cp_jalr_imm: coverpoint jimm iff (jalr);
  endgroup

  // ===========================================================================
  // 11. Zicntr behaviour (cycle / time / instret and the machine aliases)
  //     Values are checked every cycle against a reference (section "counters" below).
  // ===========================================================================
  typedef enum int {
    CE_CY_READ_RUN, CE_CY_READ_INH, CE_IR_READ_RUN, CE_IR_READ_INH,   // read while counting / inhibited
    CE_CY_CARRY, CE_IR_CARRY,                                         // low word carried into the high word
    CE_CY_RUN_AFTER_WR, CE_IR_RUN_AFTER_WR,                           // counting resumed from a written value
    CE_TIME_READ, CE_TIMEH_READ,                                      // time / timeh = CLINT mtime
    CE_HI_CHANGED,                                                    // a high half read changed between two reads
    CE_IR_TRAP_NOCOUNT,                                               // a trapped instruction is not counted
    CE_IR_STALL_NOCOUNT                                               // a held instruction is counted once
  } cev_e;
  covergroup cg_cntr with function sample(cev_e e);
    option.per_instance = 1;
    option.name = "core_counters";
    cp_e: coverpoint e;
  endgroup

  // ===========================================================================
  // 12. CSR fields, written values, illegal writes, ordering
  // ===========================================================================
  typedef enum int {
    FE_MIE_SET, FE_MIE_CLR, FE_MPIE_SET, FE_MPIE_CLR,                 // mstatus by software
    FE_MSIE_SET, FE_MSIE_CLR, FE_MTIE_SET, FE_MTIE_CLR, FE_MEIE_SET, FE_MEIE_CLR,   // mie bits
    FE_MIE_RSVD_WR, FE_MSTATUS_RSVD_WR,                               // reserved bits written (dropped, checked)
    FE_MEPC_MISALIGNED_WR,                                            // mepc[1:0] written != 0 (forced 0, checked)
    FE_MTVEC_DIRECT_WR, FE_MTVEC_VECTORED_WR,
    FE_MISA_WR, FE_MIP_WR                                             // writes ignored
  } fev_e;
  covergroup cg_csr_field with function sample(fev_e e);
    option.per_instance = 1;
    option.name = "core_csr_fields";
    cp_e: coverpoint e;
  endgroup

  // value written by csrw / csrwi to every writable CSR: zero, all ones, other
  typedef enum int {WV_ZERO, WV_ALL1, WV_OTHER} wval_e;
  covergroup cg_csr_val with function sample(csr_e c, wval_e v);
    option.per_instance = 1;
    option.name = "core_csr_write_values";
    cp_c: coverpoint c {
      bins rw[] = {S_MSTATUS, S_MIE, S_MTVEC, S_MCOUNTEREN, S_MCOUNTINHIBIT, S_MSCRATCH, S_MEPC,
                   S_MCAUSE, S_MTVAL, S_MCYCLE, S_MCYCLEH, S_MINSTRET, S_MINSTRETH};
      ignore_bins rest = {S_MISA, S_MIP, S_MVENDORID, S_MARCHID, S_MIMPID, S_MHARTID, S_CYCLE,
                          S_CYCLEH, S_TIME, S_TIMEH, S_INSTRET, S_INSTRETH, S_UNIMPL};
    }
    cp_v: coverpoint v;
    x_c_v: cross cp_c, cp_v;
  endgroup

  // a write to a read-only CSR (csr[11:10] == 11): which CSR and which operation trapped
  covergroup cg_csr_ro_ill with function sample(csr_e c, csrop_e k);
    option.per_instance = 1;
    option.name = "core_csr_ro_write_trap";
    cp_c: coverpoint c {
      bins ro[] = {S_MVENDORID, S_MARCHID, S_MIMPID, S_MHARTID, S_CYCLE, S_CYCLEH, S_TIME,
                   S_TIMEH, S_INSTRET, S_INSTRETH, S_UNIMPL};
      ignore_bins rw = {S_MSTATUS, S_MISA, S_MIE, S_MTVEC, S_MCOUNTEREN, S_MCOUNTINHIBIT,
                        S_MSCRATCH, S_MEPC, S_MCAUSE, S_MTVAL, S_MIP, S_MCYCLE, S_MCYCLEH,
                        S_MINSTRET, S_MINSTRETH};
    }
    cp_k: coverpoint k { bins wr = {K_WRITE}; bins set = {K_SET}; bins clr = {K_CLEAR}; ignore_bins rd = {K_READ}; }
  endgroup

  // CSR write followed at once by the event it configures
  typedef enum int {OE_MTVEC_THEN_EXC, OE_MTVEC_THEN_INT, OE_MIE_THEN_INT, OE_MSTATUS_THEN_INT,
                    OE_MEPC_THEN_MRET, OE_MSTATUS_THEN_MRET} oev_e;
  covergroup cg_csr_order with function sample(oev_e e);
    option.per_instance = 1;
    option.name = "core_csr_ordering";
    cp_e: coverpoint e;
  endgroup

  // an interrupt taken on an instruction that raises an exception itself (the interrupt wins,
  // the instruction is re-executed after mret and traps then); an interrupt taken on a CSR write
  // (the write must not happen: checked)
  typedef enum int {IX_ECALL, IX_EBREAK, IX_ILLEGAL, IX_LMIS, IX_SMIS, IX_JMIS, IX_CSR_WRITE} ixev_e;
  covergroup cg_int_exc with function sample(ixev_e e);
    option.per_instance = 1;
    option.name = "core_interrupt_vs_exception";
    cp_e: coverpoint e;
  endgroup

  // ===========================================================================
  // 13. FENCE.I with self-modifying code (store to IRAM, fence.i, execute the new word)
  // ===========================================================================
  typedef enum int {SE_FENCEI_AFTER_STORE, SE_NEW_CODE_RUN} sev_e;
  covergroup cg_smc with function sample(sev_e e);
    option.per_instance = 1;
    option.name = "core_fencei_smc";
    cp_e: coverpoint e;
  endgroup

  cg_regs         u_cg_regs;
  cg_ldst_imm     u_cg_ldst_imm;
  cg_xfer_off     u_cg_xfer_off;
  cg_cntr         u_cg_cntr;
  cg_csr_field    u_cg_csr_field;
  cg_csr_val      u_cg_csr_val;
  cg_csr_ro_ill   u_cg_csr_ro_ill;
  cg_csr_order    u_cg_csr_order;
  cg_int_exc      u_cg_int_exc;
  cg_smc          u_cg_smc;

  cg_retire       u_cg_retire;
  cg_alu_r        u_cg_alu_r;
  cg_alu_i        u_cg_alu_i;
  cg_shift        u_cg_shift;
  cg_upper        u_cg_upper;
  cg_ldst         u_cg_ldst;
  cg_branch       u_cg_branch;
  cg_fwd          u_cg_fwd;
  cg_rf_bypass    u_cg_rf_bypass;
  cg_lwstall      u_cg_lwstall;
  cg_pipe         u_cg_pipe;
  cg_exc          u_cg_exc;
  cg_int          u_cg_int;
  cg_int_defer    u_cg_int_defer;
  cg_mret         u_cg_mret;
  cg_trap_prio    u_cg_trap_prio;
  cg_csr          u_cg_csr;
  cg_csr_warl     u_cg_csr_warl;
  cg_bus          u_cg_bus;
  cg_ebu          u_cg_ebu;
  cg_extstall     u_cg_extstall;
  cg_boot         u_cg_boot;

  initial begin
    u_cg_retire    = new();
    u_cg_alu_r     = new();
    u_cg_alu_i     = new();
    u_cg_shift     = new();
    u_cg_upper     = new();
    u_cg_ldst      = new();
    u_cg_branch    = new();
    u_cg_fwd       = new();
    u_cg_rf_bypass = new();
    u_cg_lwstall   = new();
    u_cg_pipe      = new();
    u_cg_exc       = new();
    u_cg_int       = new();
    u_cg_int_defer = new();
    u_cg_mret      = new();
    u_cg_trap_prio = new();
    u_cg_csr       = new();
    u_cg_csr_warl  = new();
    u_cg_bus       = new();
    u_cg_ebu       = new();
    u_cg_extstall  = new();
    u_cg_boot      = new();
    u_cg_regs      = new();
    u_cg_ldst_imm  = new();
    u_cg_xfer_off  = new();
    u_cg_cntr      = new();
    u_cg_csr_field = new();
    u_cg_csr_val   = new();
    u_cg_csr_ro_ill = new();
    u_cg_csr_order = new();
    u_cg_int_exc   = new();
    u_cg_smc       = new();
  end

  // ---------------------------------------------------------------------------
  // bus data-phase tracker (core side)
  // ---------------------------------------------------------------------------
  logic        dp_v, dp_lsu, dp_wr;
  logic [ 1:0] dp_size;
  int unsigned dp_wait;
  // ExternalStall episode tracker
  logic        ext_d;
  int unsigned ext_len;

  // open findings: warn once (or fail with +define+FCOV_FINDINGS_FATAL)
  bit f2_seen, f3_seen;
  function automatic void finding(string id, string what);
`ifdef FCOV_FINDINGS_FATAL
    $error("[FCOV FINDING %s] core: %s", id, what);
`else
    $warning("[FCOV FINDING %s] core: %s (reported once; see coverage_impl.md)", id, what);
`endif
  endfunction

  always @(posedge clk) begin
    if (!reset) begin
      // ---------------- retire --------------------------------------------------
      if (retire) begin
        if (mnM == I_ILLEGAL || mnM == I_ECALL || mnM == I_EBREAK)
          $error("[FCOV CHECK] core: instruction 0x%08h at 0x%08h retired, it must trap", InstrM, PCM);
        else begin
          u_cg_retire.sample(mnM, InstrM[11:7] == 5'd0, InstrM[19:15] == 5'd0);
          if (clM == C_ALU_R)
            u_cg_alu_r.sample(mnM, vclass(SrcAM), vclass(WriteDataM));
          if (mnM inside {I_SLL, I_SRL, I_SRA})
            u_cg_shift.sample(mnM, WriteDataM[4:0], SrcAM[31], WriteDataM[31:5] != 27'd0);
          if (mnM inside {I_SLLI, I_SRLI, I_SRAI})
            u_cg_shift.sample(mnM, InstrM[24:20], SrcAM[31], 1'b0);
          if (mnM inside {I_ADDI, I_SLTI, I_SLTIU, I_XORI, I_ORI, I_ANDI})
            u_cg_alu_i.sample(mnM, vclass(SrcAM), imm_class(InstrM[31:20]));
          if (clM == C_UPPER)
            u_cg_upper.sample(mnM, InstrM[31:12]);
          if (clM == C_LOAD || clM == C_STORE)
            u_cg_ldst.sample(mnM, ALUResultM[1:0], LS_RETIRED, region(ALUResultM, 1'b0),
                             (mnM inside {I_LB, I_LBU}) ? ReadDataM[7] : ReadDataM[15]);
          if (clM == C_BRANCH || clM == C_JAL || clM == C_JALR)
            u_cg_branch.sample(mnM, takenM, (clM == C_JALR) ? 1'b0 : InstrM[31],
                               InstrM[11:7] == 5'd0,
                               (clM == C_JALR) ? (SrcAM[0] ^ InstrM[20]) : 1'b0);
          if (clM == C_CSR) begin
            csrop_e      k;
            logic [31:0] wv;
            wv = InstrM[14] ? {27'd0, InstrM[19:15]} : SrcAM;      // source operand
            if (!csr_writes(InstrM))         k = K_READ;
            else if (InstrM[13:12] == 2'b01) k = K_WRITE;
            else if (InstrM[13:12] == 2'b10) k = K_SET;
            else                             k = K_CLEAR;
            u_cg_csr.sample(csr_id(InstrM[31:20]), k, InstrM[14]);
            // WARL write attempts (F-2: mtvec MODE 2/3; F-3: mstatus.MPP != M)
            if (InstrM[31:20] == 12'h305 && (k == K_WRITE || k == K_SET) && wv[1])
              u_cg_csr_warl.sample(1'b1, 1'b0);
            if (InstrM[31:20] == 12'h300 &&
                ((k == K_WRITE && wv[12:11] != 2'b11) || (k == K_CLEAR && wv[12:11] != 2'b00)))
              u_cg_csr_warl.sample(1'b0, 1'b1);
          end
          if (mnM == I_MRET)
            u_cg_mret.sample(mstatus[7], mstatus[7] && |(mip[11:0] & mie[11:0]));
        end
      end

      // ---------------- exceptions ----------------------------------------------
      if (exc) begin
        xkind_e     k;
        logic [4:0] c;
        bit         ok;
        c  = TrapCauseM[4:0];
        ok = 1'b1;
        case (c)
          5'd0: begin
                  k  = (clM == C_JALR) ? X_MIS_JALR : (clM == C_JAL) ? X_MIS_JAL : X_MIS_BRANCH;
                  ok = (clM inside {C_BRANCH, C_JAL, C_JALR}) && TrapValM[1:0] != 2'b00;
                end
          5'd1:  begin k = X_IFAULT; ok = InstrAccessFaultM && TrapValM == PCM; end
          5'd2:  begin k = ill_kind(InstrM); ok = (mnM == I_ILLEGAL) && TrapValM == InstrM; end
          5'd3:  begin k = X_EBREAK; ok = (mnM == I_EBREAK) && TrapValM == PCM; end
          5'd11: begin k = X_ECALL; ok = (mnM == I_ECALL) && TrapValM == 32'd0; end
          5'd4:  begin k = X_LMIS; ok = (clM == C_LOAD) && TrapValM == ALUResultM &&
                          ((mnM inside {I_LH, I_LHU}) ? ALUResultM[0] : (mnM == I_LW) ? |ALUResultM[1:0] : 1'b0); end
          5'd6:  begin k = X_SMIS; ok = (clM == C_STORE) && TrapValM == ALUResultM &&
                          ((mnM == I_SH) ? ALUResultM[0] : (mnM == I_SW) ? |ALUResultM[1:0] : 1'b0); end
          5'd5:  begin k = X_LFAULT; ok = (clM == C_LOAD) && TrapValM == ALUResultM; end
          5'd7:  begin k = X_SFAULT; ok = (clM == C_STORE) && TrapValM == ALUResultM; end
          default: begin k = X_ILL_OPCODE; ok = 1'b0; end
        endcase
        // exceptions always vector to BASE (also in vectored mode); mcause bit 31 = 0
        ok = ok && TrapCauseM[31] == 1'b0 && TrapVectorM == {mtvec[31:2], 2'b00};
        if (!ok)
          $error("[FCOV CHECK] core: exception cause %0d, mtval 0x%08h, vector 0x%08h for instruction 0x%08h at 0x%08h",
                 c, TrapValM, TrapVectorM, InstrM, PCM);
        else begin
          u_cg_exc.sample(k, c, mtvec[1:0] == 2'b01, in_handler);
          if (c == 5'd4 || c == 5'd6)
            u_cg_ldst.sample(mnM, ALUResultM[1:0], LS_MISALIGNED, R_UNMAPPED, 1'b0);
          if (c == 5'd5 || c == 5'd7)
            u_cg_ldst.sample(mnM, ALUResultM[1:0], LS_FAULT, R_UNMAPPED, 1'b0);
        end
      end

      // ---------------- interrupts ----------------------------------------------
      if (intr) begin
        logic [11:0] p;
        logic [4:0]  want;
        p    = mip[11:0] & mie[11:0];
        want = p[11] ? 5'd11 : p[3] ? 5'd3 : 5'd7;
        if (!(TrapCauseM[31] && TrapCauseM[4:0] == want && mstatus[3] && TrapValM == 32'd0 &&
              TrapVectorM == ((mtvec[1:0] == 2'b01) ? ({mtvec[31:2], 2'b00} + {25'd0, want, 2'b00})
                                                    : {mtvec[31:2], 2'b00})))
          $error("[FCOV CHECK] core: interrupt cause %0d (expected %0d), vector 0x%08h, mtvec 0x%08h, MIE %0b",
                 TrapCauseM[4:0], want, TrapVectorM, mtvec, mstatus[3]);
        else
          u_cg_int.sample(want, mtvec[1:0] == 2'b01, clM, {p[11], p[7], p[3]}, in_handler);
      end
      if (mstatus[3] && |(mip[11:0] & mie[11:0]) && !InterruptM)
        u_cg_int_defer.sample(!ValidM, ExternalStall, LSUBusyM, LSUDoneM, LSUCommitM);
      // a trap is never taken while M is frozen, empty or has a transfer in flight (N8/N10/N3);
      // an access fault (5/7) is taken after its transfer completed (LSUFaultM)
      if (TrapM && !(!ExternalStall && ValidM && (!LSUBusyM && !LSUDoneM && !LSUCommitM || LSUFaultM)))
        $error("[FCOV CHECK] core: trap at 0x%08h taken while M is frozen, empty or has a bus transfer in flight", PCM);
      if (TrapM && PCSrcE && ValidE)
        u_cg_trap_prio.sample(1'b1);

      // WARL results (open findings F-2 / F-3)
      if (!f2_seen && mtvec[1]) begin
        f2_seen = 1'b1;
        finding("F-2", $sformatf("mtvec = 0x%08h keeps the reserved MODE %0d (WARL)", mtvec, mtvec[1:0]));
      end
      if (!f3_seen && mstatus[12:11] != 2'b11) begin
        f3_seen = 1'b1;
        finding("F-3", $sformatf("mstatus.MPP = %0d; only machine mode exists, MPP must read 3 (WARL)", mstatus[12:11]));
      end

      // ---------------- hazards -------------------------------------------------
      if (e_adv) begin
        bit ua, ub;
        ua = (Rs1E != 5'd0) && !(clE == C_CSR && InstrE[14]);   // CSRRxI: rs1 field is uimm
        ub = (Rs2E != 5'd0);
        if ((ForwardAE == 2'b10 && ua || ForwardBE == 2'b10 && ub) && ResultSrcM inside {3'b001, 3'b100})
          $error("[FCOV CHECK] core: load / CSR result forwarded from M to 0x%08h (load-use stall missed)", InstrE);
        else
          u_cg_fwd.sample(clE, fwd(ForwardAE), fwd(ForwardBE), ua, ub, prod(ResultSrcM));
      end
      if (d_adv && RegWriteW && RdW != 5'd0 && (RdW == Rs1D || RdW == Rs2D))
        u_cg_rf_bypass.sample(RdW == Rs1D, RdW == Rs2D);
      if (lwStall && !LSUStallM && !ExternalStall && !PCSrcE && !TrapM && !mretM)
        u_cg_lwstall.sample(prod(ResultSrcE),
                            (Rs1D == RdE && Rs2D == RdE) ? O_BOTH : (Rs1D == RdE) ? O_RS1 : O_RS2, clD);
      if (FlushD || ExternalStall || LSUStallM || IFUStallF || lwStall)
        u_cg_pipe.sample(FlushD,
                         TrapM ? RD_TRAP : mretM ? RD_MRET : FenceIE ? RD_FENCEI : JalrE ? RD_JALR :
                         JumpE ? RD_JAL : RD_BRANCH,
                         IFUStallF, {ExternalStall, LSUStallM, IFUStallF, lwStall});

      // ---------------- bus ----------------------------------------------------
      if (dp_v && HREADY)
        u_cg_bus.sample(dp_lsu, dp_wr, dp_size, wbucket(dp_wait), HRESP);
      begin
        bit h_ifu, h_lsu, stale, rpl, lwin;
        h_ifu = !ebu_hold_valid && !HREADY && HTRANS[1] && ebu_fresh_owner == 2'd1;
        h_lsu = !ebu_hold_valid && !HREADY && HTRANS[1] && ebu_fresh_owner == 2'd3;
        stale = ebu_ifu_hold_stale && HREADY;
        rpl   = !ebu_hold_valid && HREADY && ebu_fresh_owner == 2'd2;
        lwin  = !ebu_hold_valid && ebu_LSUReq && ebu_IFUReq;
        if (h_ifu || h_lsu || stale || rpl || lwin)
          u_cg_ebu.sample(h_ifu, h_lsu, stale, rpl, lwin);
      end

      // ---------------- debugger freeze -----------------------------------------
      if (ExternalStall && !ext_d)
        u_cg_extstall.sample(1'b1, IFUStallF, LSUBusyM, LSUCommitM, LSUDoneM,
                             (|(mip[11:0] & mie[11:0]) && mstatus[3]) || LoadMisalignedM || StoreMisalignedM,
                             PCSrcE, 0);
      if (!ExternalStall && ext_d)
        u_cg_extstall.sample(1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, ext_len);

      // ---------------- boot -----------------------------------------------------
      if (BootCycle && !StallF) begin
        if (PC != (DbgBoot ? DBG_RESET_PC_i : ResetVector))
          $error("[FCOV CHECK] core: first fetch at 0x%08h, expected 0x%08h", PC,
                 DbgBoot ? DBG_RESET_PC_i : ResetVector);
        else
          u_cg_boot.sample(DbgBoot, ResetVector);
      end
    end
  end

  // ===========================================================================
  // sections 9-13: sampling and reference checks
  // ===========================================================================
  function automatic bit writes_rd(instr_e m);
    return !(m inside {I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU, I_SB, I_SH, I_SW, I_FENCE,
                       I_FENCE_I, I_ECALL, I_EBREAK, I_MRET, I_WFI, I_ILLEGAL});
  endfunction
  function automatic bit reads_rs1(instr_e m);
    return !(m inside {I_LUI, I_AUIPC, I_JAL, I_CSRRWI, I_CSRRSI, I_CSRRCI, I_FENCE, I_FENCE_I,
                       I_ECALL, I_EBREAK, I_MRET, I_WFI, I_ILLEGAL});
  endfunction
  function automatic odist_e odist(int off, bit is_jal);
    int a;
    a = (off < 0) ? -off : off;
    if (!is_jal && (off == 4092 || off == -4096)) return O_MAX;
    if (a < 64)   return O_NEAR;
    if (a < 2048) return O_MID;
    return O_FAR;
  endfunction
  function automatic wval_e wval(logic [31:0] v);
    return (v == 32'h0) ? WV_ZERO : (v == 32'hFFFF_FFFF) ? WV_ALL1 : WV_OTHER;
  endfunction
  function automatic bit is_cy(csr_e c);  return c inside {S_CYCLE, S_CYCLEH, S_MCYCLE, S_MCYCLEH}; endfunction
  function automatic bit is_ir(csr_e c);  return c inside {S_INSTRET, S_INSTRETH, S_MINSTRET, S_MINSTRETH}; endfunction

  // counter reference: values of the previous cycle
  logic        cq_v;
  logic [63:0] cy_q, ir_q;
  logic [31:0] inh_q, cwv_q;
  logic        cyl_q, cyh_q, irl_q, irh_q, ret_q, cy_wrd, ir_wrd, held_d;
  // ordering / side-effect / self-modifying-code trackers (blocking, in the sampling block)
  csr_e        last_wr;
  int unsigned n_since = 3;
  bit          se_pend;
  logic [31:0] se_mscratch, se_mtvec, se_mie;
  bit          smc_have, smc_armed;
  logic [31:0] smc_addr, smc_data;
  bit          hi_v [3];
  logic [31:0] hi_last [3];
  bit          f9_seen;

  always @(posedge clk) begin
    if (!reset) begin
      // ---------------- counters: reference checks (value one cycle later) ------
      if (cq_v) begin
        logic [63:0] ecy, eir;
        ecy = cyl_q ? {cy_q[63:32], cwv_q} : cyh_q ? {cwv_q, cy_q[31:0]} : inh_q[0] ? cy_q : cy_q + 64'd1;
        eir = irl_q ? {ir_q[63:32], cwv_q} : irh_q ? {cwv_q, ir_q[31:0]} :
              (!inh_q[2] && ret_q) ? ir_q + 64'd1 : ir_q;
        if (cycle_cnt !== ecy)
          $error("[FCOV CHECK] core: mcycle 0x%016h, expected 0x%016h (was 0x%016h, inhibit %0b)",
                 cycle_cnt, ecy, cy_q, inh_q[0]);
        if (instret_cnt !== eir)
          $error("[FCOV CHECK] core: minstret 0x%016h, expected 0x%016h (was 0x%016h, retired %0b, inhibit %0b)",
                 instret_cnt, eir, ir_q, ret_q, inh_q[2]);
        if (!cyl_q && !cyh_q && !inh_q[0] && cy_q[31:0] == 32'hFFFF_FFFF) u_cg_cntr.sample(CE_CY_CARRY);
        if (!irl_q && !irh_q && !inh_q[2] && ret_q && ir_q[31:0] == 32'hFFFF_FFFF) u_cg_cntr.sample(CE_IR_CARRY);
        if (cy_wrd && !cyl_q && !cyh_q && !inh_q[0]) u_cg_cntr.sample(CE_CY_RUN_AFTER_WR);
        if (ir_wrd && !irl_q && !irh_q && !inh_q[2] && ret_q) u_cg_cntr.sample(CE_IR_RUN_AFTER_WR);
      end
      if (TrapM && !mcountinhibit[2] && ValidM) u_cg_cntr.sample(CE_IR_TRAP_NOCOUNT);
      if (ValidM && StallW && !TrapM && !mcountinhibit[2] && !held_d) u_cg_cntr.sample(CE_IR_STALL_NOCOUNT);
      if (!f9_seen && mcountinhibit[1]) begin
        f9_seen = 1'b1;
        finding("F-9", $sformatf("mcountinhibit = 0x%08h: bit 1 (TM) must be read-only zero", mcountinhibit));
      end

      // ---------------- CSR invariants (WARL / read-only-zero fields) -----------
      if ((mie & ~32'h0000_0888) != 32'd0)
        $error("[FCOV CHECK] core: mie = 0x%08h holds bits other than MSIE/MTIE/MEIE", mie);
      if ((mstatus & ~32'h0000_1888) != 32'd0)
        $error("[FCOV CHECK] core: mstatus = 0x%08h holds bits other than MIE/MPIE/MPP", mstatus);
      if (mepc[1:0] != 2'b00)
        $error("[FCOV CHECK] core: mepc = 0x%08h is not 4-byte aligned (IALIGN = 32)", mepc);

      // ---------------- side effect of a CSR write cancelled by an interrupt ------
      if (se_pend) begin
        se_pend = 1'b0;
        if (mscratch !== se_mscratch || mtvec !== se_mtvec || mie !== se_mie)
          $error("[FCOV CHECK] core: CSR changed by the instruction an interrupt cancelled (mscratch 0x%08h->0x%08h, mtvec 0x%08h->0x%08h, mie 0x%08h->0x%08h)",
                 se_mscratch, mscratch, se_mtvec, mtvec, se_mie, mie);
      end

      // ---------------- retire ----------------------------------------------------
      if (retire && !(mnM inside {I_ILLEGAL, I_ECALL, I_EBREAK})) begin
        int boff, joff;
        boff = $signed({{19{InstrM[31]}}, InstrM[31], InstrM[7], InstrM[30:25], InstrM[11:8], 1'b0});
        joff = $signed({{11{InstrM[31]}}, InstrM[31], InstrM[19:12], InstrM[20], InstrM[30:21], 1'b0});
        u_cg_regs.sample(InstrM[11:7], InstrM[19:15], InstrM[24:20],
                         writes_rd(mnM) && InstrM[11:7] != 5'd0,
                         reads_rs1(mnM) && InstrM[19:15] != 5'd0,
                         (clM inside {C_ALU_R, C_STORE, C_BRANCH}) && InstrM[24:20] != 5'd0);
        if (clM == C_LOAD)   u_cg_ldst_imm.sample(1'b0, imm_class(InstrM[31:20]));
        if (clM == C_STORE)  u_cg_ldst_imm.sample(1'b1, imm_class({InstrM[31:25], InstrM[11:7]}));
        if (clM == C_BRANCH) u_cg_xfer_off.sample(1'b0, boff < 0, odist(boff, 1'b0), 1'b0, M_ZERO);
        if (clM == C_JAL)    u_cg_xfer_off.sample(1'b1, joff < 0, odist(joff, 1'b1), 1'b0, M_ZERO);
        if (clM == C_JALR)   u_cg_xfer_off.sample(1'b0, 1'b0, O_NEAR, 1'b1, imm_class(InstrM[31:20]));

        // ordering events closed by mret
        if (mnM == I_MRET && n_since == 0) begin
          if (last_wr == S_MEPC)    u_cg_csr_order.sample(OE_MEPC_THEN_MRET);
          if (last_wr == S_MSTATUS) u_cg_csr_order.sample(OE_MSTATUS_THEN_MRET);
        end

        if (clM == C_CSR) begin
          csr_e        c;
          csrop_e      k;
          logic [31:0] wv, ov, nv;
          c  = csr_id(InstrM[31:20]);
          wv = InstrM[14] ? {27'd0, InstrM[19:15]} : SrcAM;
          ov = CSRReadValM;                                  // CSRRead is set for every CSR op
          if (!csr_writes(InstrM))         begin k = K_READ;  nv = ov;       end
          else if (InstrM[13:12] == 2'b01) begin k = K_WRITE; nv = wv;       end
          else if (InstrM[13:12] == 2'b10) begin k = K_SET;   nv = ov | wv;  end
          else                             begin k = K_CLEAR; nv = ov & ~wv; end
          // counters: reads and their values
          if (is_cy(c)) u_cg_cntr.sample(mcountinhibit[0] ? CE_CY_READ_INH : CE_CY_READ_RUN);
          if (is_ir(c)) u_cg_cntr.sample(mcountinhibit[2] ? CE_IR_READ_INH : CE_IR_READ_RUN);
          if (InstrM[11:7] != 5'd0) begin
            logic [31:0] exp_rd;
            bit          known;
            known = 1'b1;
            case (c)
              S_CYCLE, S_MCYCLE:       exp_rd = cycle_cnt[31:0];
              S_CYCLEH, S_MCYCLEH:     exp_rd = cycle_cnt[63:32];
              S_INSTRET, S_MINSTRET:   exp_rd = instret_cnt[31:0];
              S_INSTRETH, S_MINSTRETH: exp_rd = instret_cnt[63:32];
              S_TIME:                  exp_rd = MTIME_CLINT[31:0];
              S_TIMEH:                 exp_rd = MTIME_CLINT[63:32];
              S_MISA:                  exp_rd = 32'h4000_0100;    // RV32I, read-only (WARL)
              S_MIP:                   exp_rd = mip;
              S_MVENDORID, S_MARCHID, S_MIMPID, S_MHARTID: exp_rd = 32'd0;
              default:                 known = 1'b0;
            endcase
            if (known && CSRReadValM !== exp_rd)
              $error("[FCOV CHECK] core: CSR 0x%03h read 0x%08h, expected 0x%08h", InstrM[31:20], CSRReadValM, exp_rd);
            if (c == S_TIME)  u_cg_cntr.sample(CE_TIME_READ);
            if (c == S_TIMEH) u_cg_cntr.sample(CE_TIMEH_READ);
            // high halves: did the value change since the previous read of the same counter?
            if (c inside {S_CYCLEH, S_MCYCLEH, S_INSTRETH, S_MINSTRETH, S_TIMEH}) begin
              int h;
              h = (c inside {S_CYCLEH, S_MCYCLEH}) ? 0 : (c == S_TIMEH) ? 2 : 1;
              if (hi_v[h] && hi_last[h] != CSRReadValM) u_cg_cntr.sample(CE_HI_CHANGED);
              hi_v[h] = 1'b1;
              hi_last[h] = CSRReadValM;
            end
          end
          // fields and written values
          if (k != K_READ) begin
            if (k == K_WRITE) u_cg_csr_val.sample(c, wval(wv));
            case (c)
              S_MSTATUS: begin
                if (!ov[3] &&  nv[3]) u_cg_csr_field.sample(FE_MIE_SET);
                if ( ov[3] && !nv[3]) u_cg_csr_field.sample(FE_MIE_CLR);
                if (!ov[7] &&  nv[7]) u_cg_csr_field.sample(FE_MPIE_SET);
                if ( ov[7] && !nv[7]) u_cg_csr_field.sample(FE_MPIE_CLR);
                if ((nv & ~32'h0000_1888) != 32'd0) u_cg_csr_field.sample(FE_MSTATUS_RSVD_WR);
              end
              S_MIE: begin
                if (!ov[3]  &&  nv[3])  u_cg_csr_field.sample(FE_MSIE_SET);
                if ( ov[3]  && !nv[3])  u_cg_csr_field.sample(FE_MSIE_CLR);
                if (!ov[7]  &&  nv[7])  u_cg_csr_field.sample(FE_MTIE_SET);
                if ( ov[7]  && !nv[7])  u_cg_csr_field.sample(FE_MTIE_CLR);
                if (!ov[11] &&  nv[11]) u_cg_csr_field.sample(FE_MEIE_SET);
                if ( ov[11] && !nv[11]) u_cg_csr_field.sample(FE_MEIE_CLR);
                if ((nv & ~32'h0000_0888) != 32'd0) u_cg_csr_field.sample(FE_MIE_RSVD_WR);
              end
              S_MEPC:  if (nv[1:0] != 2'b00) u_cg_csr_field.sample(FE_MEPC_MISALIGNED_WR);
              S_MTVEC: begin
                if (nv[1:0] == 2'b00) u_cg_csr_field.sample(FE_MTVEC_DIRECT_WR);
                if (nv[1:0] == 2'b01) u_cg_csr_field.sample(FE_MTVEC_VECTORED_WR);
              end
              S_MISA:  u_cg_csr_field.sample(FE_MISA_WR);
              S_MIP:   u_cg_csr_field.sample(FE_MIP_WR);
              default: ;
            endcase
            last_wr = c;
            n_since = 0;
          end else if (n_since < 3) n_since++;
        end else if (n_since < 3) n_since++;

        // self-modifying code
        if (mnM == I_SW && region(ALUResultM, 1'b0) == R_IRAM) begin
          smc_have = 1'b1; smc_armed = 1'b0; smc_addr = ALUResultM; smc_data = WriteDataM;
        end
        if (mnM == I_FENCE_I && smc_have) begin
          u_cg_smc.sample(SE_FENCEI_AFTER_STORE);
          smc_armed = 1'b1;
        end
        if (smc_armed && PCM == smc_addr) begin
          if (InstrM !== smc_data)
            $error("[FCOV CHECK] core: 0x%08h executed 0x%08h after fence.i, 0x%08h was stored there",
                   PCM, InstrM, smc_data);
          else
            u_cg_smc.sample(SE_NEW_CODE_RUN);
        end
      end

      // ---------------- exceptions: read-only CSR writes, ordering -----------------
      if (exc) begin
        if (TrapCauseM[4:0] == 5'd2 && mnM == I_ILLEGAL && ill_kind(InstrM) == X_ILL_CSR_RO)
          u_cg_csr_ro_ill.sample(csr_id(InstrM[31:20]),
                                 (InstrM[13:12] == 2'b01) ? K_WRITE : (InstrM[13:12] == 2'b10) ? K_SET : K_CLEAR);
        if (n_since == 0 && last_wr == S_MTVEC) u_cg_csr_order.sample(OE_MTVEC_THEN_EXC);
        n_since = 3;
      end

      // ---------------- interrupts: ordering, collision with exceptions ---------
      if (intr) begin
        if (n_since == 0 && last_wr == S_MTVEC)   u_cg_csr_order.sample(OE_MTVEC_THEN_INT);
        if (n_since == 0 && last_wr == S_MIE)     u_cg_csr_order.sample(OE_MIE_THEN_INT);
        if (n_since == 0 && last_wr == S_MSTATUS) u_cg_csr_order.sample(OE_MSTATUS_THEN_INT);
        n_since = 3;
        if (mnM == I_ECALL)        u_cg_int_exc.sample(IX_ECALL);
        if (mnM == I_EBREAK)       u_cg_int_exc.sample(IX_EBREAK);
        if (mnM == I_ILLEGAL)      u_cg_int_exc.sample(IX_ILLEGAL);
        if (LoadMisalignedM)       u_cg_int_exc.sample(IX_LMIS);
        if (StoreMisalignedM)      u_cg_int_exc.sample(IX_SMIS);
        if (InstrMisalignedM)      u_cg_int_exc.sample(IX_JMIS);
        if (clM == C_CSR && csr_writes(InstrM)) u_cg_int_exc.sample(IX_CSR_WRITE);
        // trap entry never writes mscratch / mtvec / mie: any change next cycle came from the
        // cancelled instruction
        se_pend = 1'b1; se_mscratch = mscratch; se_mtvec = mtvec; se_mie = mie;
      end
    end else begin
      // reset: the CSRs take their reset values; nothing armed before it is checked after it
      se_pend = 1'b0;
      smc_have = 1'b0;
      smc_armed = 1'b0;
      n_since = 3;
      hi_v[0] = 1'b0; hi_v[1] = 1'b0; hi_v[2] = 1'b0;
    end
  end

  always_ff @(posedge clk or posedge reset) begin
    if (reset) begin
      cq_v <= 1'b0; cy_q <= '0; ir_q <= '0; inh_q <= '0; cwv_q <= '0;
      cyl_q <= 1'b0; cyh_q <= 1'b0; irl_q <= 1'b0; irh_q <= 1'b0; ret_q <= 1'b0;
      cy_wrd <= 1'b0; ir_wrd <= 1'b0; held_d <= 1'b0;
    end else begin
      held_d <= ValidM && StallW;
      cq_v  <= 1'b1;
      cy_q  <= cycle_cnt;     ir_q  <= instret_cnt;
      inh_q <= mcountinhibit; cwv_q <= CSRWriteValM;
      cyl_q <= cnt_wr_cyl;    cyh_q <= cnt_wr_cyh;
      irl_q <= cnt_wr_irl;    irh_q <= cnt_wr_irh;
      ret_q <= retire;
      // "a counter was written": cleared once it counted again from the written value
      cy_wrd <= (cnt_wr_cyl || cnt_wr_cyh) ? 1'b1 : (cq_v && !cyl_q && !cyh_q && !inh_q[0]) ? 1'b0 : cy_wrd;
      ir_wrd <= (cnt_wr_irl || cnt_wr_irh) ? 1'b1 : (cq_v && !irl_q && !irh_q && !inh_q[2] && ret_q) ? 1'b0 : ir_wrd;
    end
  end

  // trackers
  always_ff @(posedge clk or posedge reset) begin
    if (reset) begin
      dp_v <= 1'b0; dp_lsu <= 1'b0; dp_wr <= 1'b0; dp_size <= 2'd0; dp_wait <= 0;
      ext_d <= 1'b0; ext_len <= 0;
    end else begin
      if (dp_v && !HREADY) dp_wait <= dp_wait + 1;
      if (HREADY) begin
        dp_v    <= HTRANS[1];
        dp_lsu  <= HPROT[0];
        dp_wr   <= HWRITE;
        dp_size <= HSIZE[1:0];
        dp_wait <= 0;
      end
      ext_d   <= ExternalStall;
      ext_len <= ExternalStall ? ext_len + 1 : 0;
    end
  end

  // ===========================================================================
  // 14. Gaps closed on 2026-12-15 (review against everything the core can do)
  // ===========================================================================
  typedef enum int {RL_EQ, RL_LT_BOTH, RL_LT_S_ONLY, RL_LT_U_ONLY, RL_GT_BOTH} rel14_e;
  function automatic rel14_e rel14(logic [31:0] a, logic [31:0] b);
    if (a == b) return RL_EQ;
    if ($signed(a) < $signed(b) && a < b) return RL_LT_BOTH;
    if ($signed(a) < $signed(b))          return RL_LT_S_ONLY;
    if (a < b)                            return RL_LT_U_ONLY;
    return RL_GT_BOTH;
  endfunction

  // 14.1 compares and branches: every signed / unsigned relation of the two operands as
  // the instruction saw them (after forwarding); the outcome is checked
  covergroup cg_cmp_rel with function sample(instr_e m, rel14_e r);
    option.per_instance = 1;
    option.name = "core_compare_relation";
    cp_op: coverpoint m { bins op[] = {I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU, I_SLT, I_SLTU, I_SLTI, I_SLTIU}; }
    cp_rel: coverpoint r;
    x_op_rel: cross cp_op, cp_rel;
  endgroup

  // 14.2 ALU results: zero result per operation, ADD / SUB / ADDI overflow and carry
  covergroup cg_alu_res with function sample(instr_e m, bit zero, bit ovf, bit cy, bit ar);
    option.per_instance = 1;
    option.name = "core_alu_result";
    cp_zero: coverpoint m iff (zero) {
      bins op[] = {I_ADD, I_SUB, I_SLL, I_SLT, I_SLTU, I_XOR, I_SRL, I_SRA, I_OR, I_AND,
                   I_ADDI, I_SLTI, I_SLTIU, I_XORI, I_ORI, I_ANDI, I_SLLI, I_SRLI, I_SRAI};
    }
    cp_arith: coverpoint m iff (ar) { bins add = {I_ADD}; bins sub = {I_SUB}; bins addi = {I_ADDI}; }
    cp_ovf: coverpoint ovf iff (ar);
    cp_cy:  coverpoint cy iff (ar);
    x_arith: cross cp_arith, cp_ovf, cp_cy;
  endgroup

  // 14.3 forwarding details: M over W on the same register, x0 never forwarded, the
  // producer class forwarded from W (loads and CSR reads arrive through W after their stall)
  typedef enum int {FX_M_OVER_W_A, FX_M_OVER_W_B, FX_X0_A, FX_X0_B, FX_NOWR_A, FX_NOWR_B} fx_e;
  covergroup cg_fwd_x with function sample(fx_e e);
    option.per_instance = 1;
    option.name = "core_forwarding_detail";
    cp_e: coverpoint e;
  endgroup
  covergroup cg_fwd_w with function sample(prod_e p, iclass_e c);
    option.per_instance = 1;
    option.name = "core_forward_from_w";
    cp_p: coverpoint p { bins p[] = {P_ALU, P_LOAD, P_UPPER, P_CSR}; ignore_bins link = {P_LINK}; }   // W-C1
    cp_c: coverpoint c {
      bins cls[] = {C_ALU_R, C_ALU_I, C_LOAD, C_STORE, C_BRANCH, C_JALR, C_CSR};
      ignore_bins rest = {C_UPPER, C_JAL, C_ECALL, C_EBREAK, C_MRET, C_WFI, C_FENCE, C_ILLEGAL};
    }
    x_p_c: cross cp_p, cp_c;
  endgroup

  // 14.4 use stalls: producer x operand x consumer; and the cases that must not stall
  covergroup cg_use with function sample(prod_e p, opnd_e o, iclass_e c);
    option.per_instance = 1;
    option.name = "core_use_stall_detail";
    cp_p: coverpoint p { bins load = {P_LOAD}; bins csr = {P_CSR}; ignore_bins rest = {P_ALU, P_LINK, P_UPPER}; }
    cp_o: coverpoint o;
    cp_c: coverpoint c {
      bins cls[] = {C_ALU_R, C_ALU_I, C_LOAD, C_STORE, C_BRANCH, C_JALR, C_CSR};
      ignore_bins rest = {C_UPPER, C_JAL, C_ECALL, C_EBREAK, C_MRET, C_WFI, C_FENCE, C_ILLEGAL};
    }
    x_p_o_c: cross cp_p, cp_o, cp_c {
      // rs2 is read only by R-type, stores and branches
      ignore_bins rs1_only = binsof(cp_o) intersect {O_RS2, O_BOTH} &&
                             binsof(cp_c) intersect {C_ALU_I, C_LOAD, C_JALR, C_CSR};
    }
  endgroup
  typedef enum int {NS_FALSE_DEP, NS_RD_X0, NS_CSRI_UIMM} nostall_e;
  covergroup cg_nostall with function sample(nostall_e e);
    option.per_instance = 1;
    option.name = "core_no_stall_cases";
    cp_e: coverpoint e {
      bins false_dep = {NS_FALSE_DEP};      // LUI / AUIPC / JAL whose rs fields match a load's rd
      bins rd_x0     = {NS_RD_X0};          // load into x0, next instruction reads x0
      ignore_bins csri = {NS_CSRI_UIMM};    // observation O-1: CSRRxI uimm stalls (performance)
    }
  endgroup

  // 14.5 redirects: kind x what else happens in that cycle; wrong-path instruction squashed
  typedef enum int {RX_NONE, RX_USE_STALL, RX_IFU_WAIT, RX_BACK_TO_BACK} rx_e;
  covergroup cg_redirect with function sample(redir_e r, rx_e x, iclass_e wp, bit wp_valid);
    option.per_instance = 1;
    option.name = "core_redirect_detail";
    cp_r: coverpoint r;
    cp_x: coverpoint x;
    x_r_x: cross cp_r, cp_x {
      // a use stall needs a load / CSR read in E, which is not the redirecting instruction
      // when the redirect comes from E (branch / jumps / fence.i)
      ignore_bins use_e = binsof(cp_r) intersect {RD_BRANCH, RD_JAL, RD_JALR, RD_FENCEI} &&
                          binsof(cp_x) intersect {RX_USE_STALL};
    }
    // the instruction in D when the redirect flushes it (it must have no effect)
    cp_wp: coverpoint wp iff (wp_valid) {
      bins cls[] = {C_ALU_R, C_ALU_I, C_UPPER, C_LOAD, C_STORE, C_BRANCH, C_JAL, C_JALR, C_CSR,
                    C_ECALL, C_EBREAK, C_MRET, C_WFI, C_FENCE, C_ILLEGAL};
    }
  endgroup
  covergroup cg_redirect_lsu with function sample(bit held);
    option.per_instance = 1;
    option.name = "core_redirect_held_by_lsu";
    cp: coverpoint held { bins held = {1}; }         // taken branch in E waits for an LSU stall
  endgroup

  // 14.6 what a trap in M squashes in E
  covergroup cg_trap_shadow with function sample(iclass_e c, bit intr);
    option.per_instance = 1;
    option.name = "core_trap_squash";
    cp_c: coverpoint c {
      bins cls[] = {C_ALU_R, C_ALU_I, C_UPPER, C_LOAD, C_STORE, C_BRANCH, C_JAL, C_JALR, C_CSR,
                    C_ECALL, C_MRET, C_FENCE, C_ILLEGAL};
      ignore_bins rest = {C_EBREAK, C_WFI};
    }
    cp_i: coverpoint intr;
    x: cross cp_c, cp_i;
  endgroup

  // 14.7 CSR read right after a write of the same CSR (next instruction)
  covergroup cg_csr_raw with function sample(csr_e c);
    option.per_instance = 1;
    option.name = "core_csr_read_after_write";
    cp_c: coverpoint c {
      bins rw[] = {S_MSTATUS, S_MIE, S_MTVEC, S_MCOUNTEREN, S_MCOUNTINHIBIT, S_MSCRATCH, S_MEPC,
                   S_MCAUSE, S_MTVAL, S_MCYCLE, S_MINSTRET, S_MINSTRETH};
      ignore_bins rest = {S_MISA, S_MIP, S_MVENDORID, S_MARCHID, S_MIMPID, S_MHARTID, S_CYCLE, S_CYCLEH,
                          S_TIME, S_TIMEH, S_INSTRET, S_INSTRETH, S_MCYCLEH, S_UNIMPL};
    }
  endgroup

  // 14.8 instruction pairs (consecutive retirements)
  covergroup cg_pair with function sample(iclass_e a, iclass_e b);
    option.per_instance = 1;
    option.name = "core_instruction_pairs";
    cp_a: coverpoint a { ignore_bins t = {C_ECALL, C_EBREAK, C_ILLEGAL}; }
    cp_b: coverpoint b { ignore_bins t = {C_ECALL, C_EBREAK, C_ILLEGAL}; }
    x_ab: cross cp_a, cp_b {
      // mret -> mret only exists as an endless loop: mret does not change mepc, so the second
      // mret jumps to itself (a terminating program never retires this pair)
      ignore_bins mret_mret = binsof(cp_a) intersect {C_MRET} && binsof(cp_b) intersect {C_MRET};
    }
  endgroup

  // 14.9 store then load of the same word at distance 1 / 2 (through the bus)
  covergroup cg_st_ld with function sample(int d, bit same_size);
    option.per_instance = 1;
    option.name = "core_store_to_load";
    cp_d: coverpoint d { bins d1 = {1}; bins d2 = {2}; }
    cp_s: coverpoint same_size;
    x: cross cp_d, cp_s;
  endgroup

  // 14.10 interrupt latency (cycles from pending + enabled + MIE to taken) per cause
  covergroup cg_int_lat with function sample(logic [4:0] cause, int unsigned lat);
    option.per_instance = 1;
    option.name = "core_interrupt_latency";
    cp_cause: coverpoint cause { bins msi = {3}; bins mti = {7}; bins mei = {11}; }
    cp_lat: coverpoint lat { bins l0_1 = {[0:1]}; bins l2_4 = {[2:4]}; bins l5_15 = {[5:15]}; bins l16 = {[16:$]}; }
    x: cross cp_cause, cp_lat;
  endgroup

  // 14.11 reset while the core is busy (asserted in that state)
  typedef enum int {RS_IDLE, RS_IFU_WAIT, RS_LSU_RD, RS_LSU_WR, RS_LSU_HELD, RS_TRAP, RS_EXT, RS_BOOT} rs14_e;
  covergroup cg_reset_busy with function sample(rs14_e s);
    option.per_instance = 1;
    option.name = "core_reset_while_busy";
    cp_s: coverpoint s;
  endgroup

  // 14.12 WFI with an interrupt pending but disabled (no-op), and fetch ERRORs on the
  // wrong path (fetched, flushed, no trap)
  covergroup cg_misc14 with function sample(bit wfi_masked, bit ferr_wp);
    option.per_instance = 1;
    option.name = "core_misc_detail";
    cp_wfi: coverpoint wfi_masked { bins hit = {1}; }
    cp_ferr: coverpoint ferr_wp { bins hit = {1}; }
  endgroup

  cg_cmp_rel      u_cg_cmp_rel      = new();
  cg_alu_res      u_cg_alu_res      = new();
  cg_fwd_x        u_cg_fwd_x        = new();
  cg_fwd_w        u_cg_fwd_w        = new();
  cg_use          u_cg_use          = new();
  cg_nostall      u_cg_nostall      = new();
  cg_redirect     u_cg_redirect     = new();
  cg_redirect_lsu u_cg_redirect_lsu = new();
  cg_trap_shadow  u_cg_trap_shadow  = new();
  cg_csr_raw      u_cg_csr_raw      = new();
  cg_pair         u_cg_pair         = new();
  cg_st_ld        u_cg_st_ld        = new();
  cg_int_lat      u_cg_int_lat      = new();
  cg_reset_busy   u_cg_reset_busy   = new();
  cg_misc14       u_cg_misc14       = new();

  function automatic bit reads_rs1_14(instr_e m);
    return !(m inside {I_LUI, I_AUIPC, I_JAL, I_CSRRWI, I_CSRRSI, I_CSRRCI, I_FENCE, I_FENCE_I,
                       I_ECALL, I_EBREAK, I_MRET, I_WFI, I_ILLEGAL});
  endfunction

  // trackers
  bit          s14_prev_v;            // a previous retirement for the pair
  iclass_e     s14_prev_c;
  bit          s14_csrw_v;            // previous retirement wrote this CSR
  csr_e        s14_csrw;
  bit          s14_st_v [2];          // the last two retirements: store word / size
  logic [31:0] s14_st_a [2];
  logic [ 1:0] s14_st_s [2];
  int unsigned s14_lat;
  int unsigned s14_since_redir = 99;
  int unsigned s14_since_ferr = 99;
  // reset snapshot (previous cycle, not reset)
  rs14_e       s14_rs_state;
  bit          s14_ran;               // the core has run (no sample for the power-on reset)
  // write data phase of the LSU (registered here from the address phase)
  logic        HWRITE_dp14;
  always @(posedge clk or posedge reset)
    if (reset) HWRITE_dp14 <= 1'b0;
    else if (HREADY) HWRITE_dp14 <= HTRANS[1] && HWRITE;

  always @(posedge clk) begin
    if (!reset) s14_ran <= 1'b1;
    // snapshot for a reset that may come in the next cycle (works with the async reset)
    s14_rs_state <= BootCycle ? RS_BOOT : TrapM ? RS_TRAP : ExternalStall ? RS_EXT :
                    (LSUCommitM) ? RS_LSU_HELD : (LSUBusyM && !HREADY && HWRITE_dp14) ? RS_LSU_WR :
                    (LSUBusyM && !HREADY) ? RS_LSU_RD : IFUStallF ? RS_IFU_WAIT : RS_IDLE;
  end
  always @(posedge reset) if (s14_ran) u_cg_reset_busy.sample(s14_rs_state);

  always @(posedge clk) begin
    if (reset) begin
      s14_prev_v = 1'b0; s14_csrw_v = 1'b0; s14_st_v[0] = 1'b0; s14_st_v[1] = 1'b0; s14_lat = 0;
    end else begin
      // ---- retire ----
      if (retire && !(mnM inside {I_ILLEGAL, I_ECALL, I_EBREAK})) begin
        logic [31:0] bop;
        logic [32:0] s;
        bit          ar, ovf, cy;
        // 14.1 compares / branches (checked)
        bop = (mnM inside {I_SLTI, I_SLTIU}) ? {{20{InstrM[31]}}, InstrM[31:20]} : WriteDataM;
        if (mnM inside {I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU, I_SLT, I_SLTU, I_SLTI, I_SLTIU}) begin
          bit want;
          case (mnM)
            I_BEQ:  want = (SrcAM == bop);
            I_BNE:  want = (SrcAM != bop);
            I_BLT, I_SLT, I_SLTI:   want = ($signed(SrcAM) < $signed(bop));
            I_BGE:  want = ($signed(SrcAM) >= $signed(bop));
            I_BLTU, I_SLTU, I_SLTIU: want = (SrcAM < bop);
            default: want = (SrcAM >= bop);           // BGEU
          endcase
          if ((clM == C_BRANCH && takenM !== want) ||
              (clM != C_BRANCH && InstrM[11:7] != 5'd0 && ALUResultM !== {31'd0, want}))
            $error("[FCOV CHECK] core: %s at 0x%08h with 0x%08h / 0x%08h: outcome wrong", mnM.name(), PCM, SrcAM, bop);
          else
            u_cg_cmp_rel.sample(mnM, rel14(SrcAM, bop));
        end
        // 14.2 ALU result corners
        if (clM inside {C_ALU_R, C_ALU_I}) begin
          bop = (clM == C_ALU_I) ? {{20{InstrM[31]}}, InstrM[31:20]} : WriteDataM;
          ar  = mnM inside {I_ADD, I_SUB, I_ADDI};
          s   = (mnM == I_SUB) ? ({1'b0, SrcAM} - {1'b0, bop}) : ({1'b0, SrcAM} + {1'b0, bop});
          ovf = (mnM == I_SUB) ? ((SrcAM[31] != bop[31]) && (s[31] != SrcAM[31]))
                               : ((SrcAM[31] == bop[31]) && (s[31] != SrcAM[31]));
          cy  = s[32];
          u_cg_alu_res.sample(mnM, ALUResultM == 32'd0, ovf, cy, ar);
        end
        // 14.8 pairs
        if (s14_prev_v) u_cg_pair.sample(s14_prev_c, clM);
        s14_prev_v = 1'b1;
        s14_prev_c = clM;
        // 14.7 CSR read after write
        if (clM == C_CSR && s14_csrw_v && csr_id(InstrM[31:20]) == s14_csrw && InstrM[11:7] != 5'd0)
          u_cg_csr_raw.sample(s14_csrw);
        s14_csrw_v = (clM == C_CSR) && csr_writes(InstrM);
        if (s14_csrw_v) s14_csrw = csr_id(InstrM[31:20]);
        // 14.9 store -> load of the same word
        if (clM == C_LOAD)
          for (int k = 0; k < 2; k++)
            if (s14_st_v[k] && s14_st_a[k] == {ALUResultM[31:2], 2'b00})
              u_cg_st_ld.sample(k + 1, s14_st_s[k] == funct3_size(InstrM));
        s14_st_v[1] = s14_st_v[0]; s14_st_a[1] = s14_st_a[0]; s14_st_s[1] = s14_st_s[0];
        s14_st_v[0] = (clM == C_STORE);
        s14_st_a[0] = {ALUResultM[31:2], 2'b00};
        s14_st_s[0] = funct3_size(InstrM);
        // 14.12 WFI with an interrupt pending but disabled
        if (mnM == I_WFI && |(mip[11:0] & mie[11:0]) && !mstatus[3]) u_cg_misc14.sample(1'b1, 1'b0);
      end
      if (TrapM) begin
        s14_prev_v = 1'b0;
        s14_csrw_v = 1'b0;
      end

      // ---- forwarding details (at the E -> M move) ----
      if (e_adv) begin
        bit ua, ub;
        ua = (Rs1E != 5'd0) && !(clE == C_CSR && InstrE[14]);
        ub = (Rs2E != 5'd0);
        if (ua && RegWriteM && RdM == Rs1E && RegWriteW && RdW == Rs1E) begin
          if (ForwardAE != 2'b10) $error("[FCOV CHECK] core: rs1 x%0d of 0x%08h not forwarded from M over W", Rs1E, InstrE);
          else u_cg_fwd_x.sample(FX_M_OVER_W_A);
        end
        if (ub && RegWriteM && RdM == Rs2E && RegWriteW && RdW == Rs2E) begin
          if (ForwardBE != 2'b10) $error("[FCOV CHECK] core: rs2 x%0d of 0x%08h not forwarded from M over W", Rs2E, InstrE);
          else u_cg_fwd_x.sample(FX_M_OVER_W_B);
        end
        if (Rs1E == 5'd0 && ((RegWriteM && RdM == 5'd0) || (RegWriteW && RdW == 5'd0))) begin
          if (ForwardAE != 2'b00) $error("[FCOV CHECK] core: x0 forwarded to rs1 of 0x%08h", InstrE);
          else u_cg_fwd_x.sample(FX_X0_A);
        end
        if (Rs2E == 5'd0 && ((RegWriteM && RdM == 5'd0) || (RegWriteW && RdW == 5'd0))) begin
          if (ForwardBE != 2'b00) $error("[FCOV CHECK] core: x0 forwarded to rs2 of 0x%08h", InstrE);
          else u_cg_fwd_x.sample(FX_X0_B);
        end
        if (ua && !RegWriteM && RdM == Rs1E && !(RegWriteW && RdW == Rs1E)) u_cg_fwd_x.sample(FX_NOWR_A);
        if (ub && !RegWriteM && RdM == Rs2E && !(RegWriteW && RdW == Rs2E)) u_cg_fwd_x.sample(FX_NOWR_B);
        if (ua && ForwardAE == 2'b01) u_cg_fwd_w.sample(prod(ResultSrcW), clE);
        if (ub && ForwardBE == 2'b01) u_cg_fwd_w.sample(prod(ResultSrcW), clE);
        // W-C1: a link value is never forwarded
        if ((ForwardAE == 2'b10 && ResultSrcM == 3'b010) || (ForwardBE == 2'b10 && ResultSrcM == 3'b010) ||
            (ForwardAE == 2'b01 && ResultSrcW == 3'b010) || (ForwardBE == 2'b01 && ResultSrcW == 3'b010))
          $error("[FCOV CHECK] core: a JAL/JALR link value was forwarded to 0x%08h (waiver W-C1 is wrong)", InstrE);
      end

      // ---- use stalls by operand / consumer; cases that must not stall ----
      if (lwStall && !LSUStallM && !ExternalStall && !PCSrcE && !TrapM && !mretM)
        u_cg_use.sample(prod(ResultSrcE), (Rs1D == RdE && Rs2D == RdE) ? O_BOTH : (Rs1D == RdE) ? O_RS1 : O_RS2, clD);
      if (ValidD && (ResultSrcE inside {3'b001, 3'b100}) && RdE != 5'd0 && !reads_rs1_14(mnD) &&
          InstrD[19:15] == RdE && !(Rs2D == RdE)) begin
        if (mnD inside {I_CSRRWI, I_CSRRSI, I_CSRRCI})
          u_cg_nostall.sample(NS_CSRI_UIMM);            // observation O-1: uimm taken as rs1 (stall, no error)
        else if (lwStall) $error("[FCOV CHECK] core: stall for 0x%08h, which does not read x%0d", InstrD, RdE);
        else u_cg_nostall.sample(NS_FALSE_DEP);
      end
      if (ValidD && ResultSrcE == 3'b001 && RdE == 5'd0 && (Rs1D == 5'd0 || Rs2D == 5'd0) && reads_rs1_14(mnD)) begin
        if (lwStall) $error("[FCOV CHECK] core: use stall on x0 for 0x%08h", InstrD);
        else u_cg_nostall.sample(NS_RD_X0);
      end

      // ---- redirects ----
      if (FlushD) begin
        redir_e r;
        rx_e    x;
        r = TrapM ? RD_TRAP : mretM ? RD_MRET : FenceIE ? RD_FENCEI : JalrE ? RD_JALR : JumpE ? RD_JAL : RD_BRANCH;
        // back to back: this redirect comes from the instruction right after the one that
        // redirected before (3 cycles later from E; 4 when this one redirects from M: trap / mret)
        x = (s14_since_redir <= ((TrapM || mretM) ? 4 : 3)) ? RX_BACK_TO_BACK : lwStall ? RX_USE_STALL :
            IFUStallF ? RX_IFU_WAIT : RX_NONE;
        u_cg_redirect.sample(r, x, clD, ValidD);
        s14_since_redir = 0;
      end else if (s14_since_redir < 99) s14_since_redir++;
      if (PCSrcE && ValidE && LSUStallM) u_cg_redirect_lsu.sample(1'b1);

      // ---- what a trap squashes in E ----
      if (TrapM && ValidE) u_cg_trap_shadow.sample(clE, InterruptM);

      // ---- interrupt latency ----
      if (intr) begin
        u_cg_int_lat.sample(TrapCauseM[4:0], s14_lat);
        s14_lat = 0;
      end else if (mstatus[3] && |(mip[11:0] & mie[11:0])) s14_lat++;
      else s14_lat = 0;

      // ---- W-C2: the EBU contention / replay path is unreachable in the core ----
      if ((!ebu_hold_valid && ebu_LSUReq && ebu_IFUReq) || (ebu_fresh_owner == 2'd2))
        $error("[FCOV CHECK] core: EBU contention / IFU replay reached inside the core (waiver W-C2 is wrong)");

      // ---- fetch ERROR flushed on the wrong path ----
      if (dp_v && HREADY && HRESP && !dp_lsu) s14_since_ferr = 0;
      else if (s14_since_ferr < 99) s14_since_ferr++;
      if (s14_since_ferr <= 3 && FlushD) begin
        u_cg_misc14.sample(1'b0, 1'b1);
        s14_since_ferr = 99;
      end
    end
  end

  function automatic logic [1:0] funct3_size(logic [31:0] i);
    return i[13:12];
  endfunction

endmodule

// bind into every datapath (the core); added as an extra top by scripts/simshim
module cov_bind_core;
  timeunit 1ns; timeprecision 1ps;
  bind datapath core_cov u_core_cov (
    .clk(clk), .reset(reset), .DBG_RESET_PC_i(DBG_RESET_PC),
    .PC(PC), .BootCycle(BootCycle), .DbgBoot(DbgBoot), .ResetVector(ResetVector),
    .StallF(StallF), .IFUStallF(IFUStallF),
    .ValidD(ValidD), .StallD(StallD), .FlushD(FlushD), .InstrD(InstrD), .Rs1D(Rs1D_eff), .Rs2D(Rs2D_eff),
    .ValidE(ValidE), .StallE(StallE), .FlushE(FlushE), .InstrE(InstrE),
    .BranchE(BranchE), .TakeBranch(TakeBranch), .JumpE(JumpE), .JalrE(JalrE), .FenceIE(FenceIE),
    .PCSrcE(PCSrcE), .InstrMisalignedE(InstrMisalignedE), .ALUResultE(ALUResultE),
    .ForwardAE(ForwardAE), .ForwardBE(ForwardBE), .Rs1E(Rs1E), .Rs2E(Rs2E), .RdE(RdE),
    .ResultSrcE(ResultSrcE), .lwStall(hazardunit.lwStall),
    .ValidM(ValidM), .StallM(StallM), .StallW(StallW), .FlushM(FlushM),
    .InstrM(InstrM), .PCM(PCM), .ALUResultM(ALUResultM), .SrcAM(SrcAM), .WriteDataM(WriteDataM),
    .ReadDataM(ReadDataM), .ResultSrcM(ResultSrcM), .RegWriteM(RegWriteM), .RdM(RdM),
    .LSUStallM(LSUStallM), .LSUBusyM(LSUBusyM), .LSUDoneM(LSUDoneM), .LSUCommitM(LSUCommitM),
    .LSUFaultM(LSUFaultM), .LoadMisalignedM(LoadMisalignedM), .StoreMisalignedM(StoreMisalignedM),
    .InstrAccessFaultM(InstrAccessFaultM),
    .RegWriteW(RegWriteW), .RdW(RdW),
    .TrapM(TrapM), .mretM(mretM), .InterruptM(tu.InterruptM),
    .TrapCauseM(TrapCauseM), .TrapValM(TrapValM), .TrapVectorM(TrapVectorM),
    .mstatus(mstatus), .mie(mie), .mip(mip), .mtvec(mtvec), .mepc(mepc),
    .ExternalStall(ExternalStall),
    .HTRANS(HTRANS), .HREADY(HREADY), .HRESP(HRESP), .HWRITE(HWRITE), .HSIZE(HSIZE),
    .HPROT(HPROT), .HADDR(HADDR),
    .ebu_hold_valid(ebu_inst.hold_valid), .ebu_hold_owner(ebu_inst.hold_owner),
    .ebu_ifu_hold_stale(ebu_inst.ifu_hold_stale), .ebu_fresh_owner(ebu_inst.fresh_owner),
    .ebu_IFUReq(ebu_inst.IFUReq), .ebu_LSUReq(ebu_inst.LSUReq),
    .cycle_cnt(csr_inst.cycle_cnt), .instret_cnt(csr_inst.instret_cnt), .MTIME_CLINT(MTIME_CLINT),
    .mcountinhibit(csr_inst.mcountinhibit), .mscratch(csr_inst.mscratch),
    .CSRWriteValM(csr_inst.CSRWriteValM), .CSRReadValM(CSRReadValM),
    .cnt_wr_cyl(csr_inst.csr_write_cycle_l), .cnt_wr_cyh(csr_inst.csr_write_cycle_h),
    .cnt_wr_irl(csr_inst.csr_write_instret_l), .cnt_wr_irh(csr_inst.csr_write_instret_h),
    .InstrMisalignedM(InstrMisalignedM),
    .ResultSrcW(ResultSrcW)
  );
endmodule
`endif
