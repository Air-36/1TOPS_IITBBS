// =============================================================================
// cov_pkg - shared definitions of the functional coverage models (coverage/fcov)
//
// Reference decoders written from the specifications, NOT from the RTL decoders, so a
// coverage model can tell a correct behaviour from a wrong one:
//   - decode()  : RV32I + Zicsr + Zifencei + machine-mode SYSTEM, legality per the
//                 unprivileged and privileged specifications (machine mode only).
//   - region()  : the SoC memory map (1TOPS_SoC_Technical_Overview.md, uncore.sv).
// The coverage models use them to sort what they see; illegal_bins in the models flag
// combinations the specification forbids (an illegal_bins hit is reported as an error by
// both simulators, so a bug can never be counted as a covered feature).
// =============================================================================
`ifndef COV_PKG_SV
`define COV_PKG_SV
package cov_pkg;

  // ---------------------------------------------------------------------------
  // Instructions
  // ---------------------------------------------------------------------------
  typedef enum int {
    I_LUI, I_AUIPC, I_JAL, I_JALR,
    I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU,
    I_LB, I_LH, I_LW, I_LBU, I_LHU, I_SB, I_SH, I_SW,
    I_ADDI, I_SLTI, I_SLTIU, I_XORI, I_ORI, I_ANDI, I_SLLI, I_SRLI, I_SRAI,
    I_ADD, I_SUB, I_SLL, I_SLT, I_SLTU, I_XOR, I_SRL, I_SRA, I_OR, I_AND,
    I_FENCE, I_FENCE_I,
    I_ECALL, I_EBREAK, I_MRET, I_WFI,
    I_CSRRW, I_CSRRS, I_CSRRC, I_CSRRWI, I_CSRRSI, I_CSRRCI,
    I_ILLEGAL
  } instr_e;

  // instruction classes (trap / hazard / interrupt crosses)
  typedef enum int {
    C_ALU_R, C_ALU_I, C_UPPER, C_LOAD, C_STORE, C_BRANCH, C_JAL, C_JALR,
    C_CSR, C_ECALL, C_EBREAK, C_MRET, C_WFI, C_FENCE, C_ILLEGAL
  } iclass_e;

  // A CSR instruction writes the CSR: CSRRW/CSRRWI always, CSRRS/CSRRC only when rs1 != x0,
  // CSRRSI/CSRRCI only when uimm != 0 (privileged spec 2.1 / Zicsr).
  function automatic bit csr_writes(logic [31:0] i);
    return (i[13:12] == 2'b01) || (i[19:15] != 5'd0);
  endfunction

  // Read-only CSRs by encoding: csr[11:10] == 2'b11 (mvendorid, marchid, mimpid, mhartid,
  // cycle, time, instret and the high halves). Writing one is an illegal instruction.
  function automatic bit csr_ro(logic [31:0] i);
    return i[31:30] == 2'b11;
  endfunction

  function automatic instr_e decode(logic [31:0] i);
    logic [6:0] op = i[6:0];
    logic [2:0] f3 = i[14:12];
    logic [6:0] f7 = i[31:25];
    case (op)
      7'b0110111: return I_LUI;
      7'b0010111: return I_AUIPC;
      7'b1101111: return I_JAL;
      7'b1100111: return (f3 == 3'b000) ? I_JALR : I_ILLEGAL;
      7'b1100011: case (f3)
                    3'b000: return I_BEQ;  3'b001: return I_BNE;
                    3'b100: return I_BLT;  3'b101: return I_BGE;
                    3'b110: return I_BLTU; 3'b111: return I_BGEU;
                    default: return I_ILLEGAL;
                  endcase
      7'b0000011: case (f3)
                    3'b000: return I_LB;  3'b001: return I_LH;  3'b010: return I_LW;
                    3'b100: return I_LBU; 3'b101: return I_LHU;
                    default: return I_ILLEGAL;
                  endcase
      7'b0100011: case (f3)
                    3'b000: return I_SB; 3'b001: return I_SH; 3'b010: return I_SW;
                    default: return I_ILLEGAL;
                  endcase
      7'b0010011: case (f3)
                    3'b000: return I_ADDI;  3'b010: return I_SLTI; 3'b011: return I_SLTIU;
                    3'b100: return I_XORI;  3'b110: return I_ORI;  3'b111: return I_ANDI;
                    3'b001: return (f7 == 7'b0000000) ? I_SLLI : I_ILLEGAL;
                    default: return (f7 == 7'b0000000) ? I_SRLI :           // 3'b101
                                    (f7 == 7'b0100000) ? I_SRAI : I_ILLEGAL;
                  endcase
      7'b0110011: begin
                    if (f7 == 7'b0000000)
                      case (f3)
                        3'b000: return I_ADD; 3'b001: return I_SLL; 3'b010: return I_SLT;
                        3'b011: return I_SLTU; 3'b100: return I_XOR; 3'b101: return I_SRL;
                        3'b110: return I_OR;  default: return I_AND;
                      endcase
                    if (f7 == 7'b0100000 && f3 == 3'b000) return I_SUB;
                    if (f7 == 7'b0100000 && f3 == 3'b101) return I_SRA;
                    return I_ILLEGAL;                                       // incl. M extension
                  end
      7'b0001111: return (f3 == 3'b000) ? I_FENCE : (f3 == 3'b001) ? I_FENCE_I : I_ILLEGAL;
      7'b1110011: begin
                    if (f3 == 3'b000) begin
                      if (i == 32'h0000_0073) return I_ECALL;
                      if (i == 32'h0010_0073) return I_EBREAK;
                      if (i == 32'h3020_0073) return I_MRET;
                      if (i == 32'h1050_0073) return I_WFI;
                      return I_ILLEGAL;                       // sret, uret, sfence.vma, ...
                    end
                    if (f3 == 3'b100) return I_ILLEGAL;
                    if (csr_ro(i) && csr_writes(i)) return I_ILLEGAL;
                    case (f3)
                      3'b001: return I_CSRRW;  3'b010: return I_CSRRS;  3'b011: return I_CSRRC;
                      3'b101: return I_CSRRWI; 3'b110: return I_CSRRSI; default: return I_CSRRCI;
                    endcase
                  end
      default:    return I_ILLEGAL;                           // incl. 0x0000_0000, compressed
    endcase
  endfunction

  function automatic iclass_e iclass(instr_e m);
    case (m)
      I_ADD, I_SUB, I_SLL, I_SLT, I_SLTU, I_XOR, I_SRL, I_SRA, I_OR, I_AND: return C_ALU_R;
      I_ADDI, I_SLTI, I_SLTIU, I_XORI, I_ORI, I_ANDI, I_SLLI, I_SRLI, I_SRAI: return C_ALU_I;
      I_LUI, I_AUIPC:                                     return C_UPPER;
      I_LB, I_LH, I_LW, I_LBU, I_LHU:                     return C_LOAD;
      I_SB, I_SH, I_SW:                                   return C_STORE;
      I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU:         return C_BRANCH;
      I_JAL:                                              return C_JAL;
      I_JALR:                                             return C_JALR;
      I_CSRRW, I_CSRRS, I_CSRRC, I_CSRRWI, I_CSRRSI, I_CSRRCI: return C_CSR;
      I_ECALL:                                            return C_ECALL;
      I_EBREAK:                                           return C_EBREAK;
      I_MRET:                                             return C_MRET;
      I_WFI:                                              return C_WFI;
      I_FENCE, I_FENCE_I:                                 return C_FENCE;
      default:                                            return C_ILLEGAL;
    endcase
  endfunction

  // 32-bit operand value classes (ALU corner coverage, checklist 4.4 at core level)
  typedef enum int {V_ZERO, V_ONE, V_ALL1, V_MAXPOS, V_MINNEG, V_POS, V_NEG} vclass_e;
  function automatic vclass_e vclass(logic [31:0] v);
    if (v == 32'h0000_0000) return V_ZERO;
    if (v == 32'h0000_0001) return V_ONE;
    if (v == 32'hFFFF_FFFF) return V_ALL1;
    if (v == 32'h7FFF_FFFF) return V_MAXPOS;
    if (v == 32'h8000_0000) return V_MINNEG;
    return v[31] ? V_NEG : V_POS;
  endfunction

  // 12-bit immediate classes
  typedef enum int {M_ZERO, M_ONE, M_ALL1, M_MAXPOS, M_MINNEG, M_POS, M_NEG} iclass12_e;
  function automatic iclass12_e imm_class(logic [11:0] v);
    if (v == 12'h000) return M_ZERO;
    if (v == 12'h001) return M_ONE;
    if (v == 12'hFFF) return M_ALL1;
    if (v == 12'h7FF) return M_MAXPOS;
    if (v == 12'h800) return M_MINNEG;
    return v[11] ? M_NEG : M_POS;
  endfunction

  // ---------------------------------------------------------------------------
  // Memory map (remap off). The 0x0000_0000..0x0000_7FFF IRAM alias exists only with
  // REMAP_CTRL[0] = 1 and hides the boot ROM; region() reports it as R_LOW_ALIAS.
  // ---------------------------------------------------------------------------
  typedef enum int {
    R_BOOTROM, R_LOW_ALIAS, R_CLINT, R_COREDBG, R_PLIC, R_UART, R_SPI, R_GPIO, R_SYSCTRL,
    R_EXT, R_IRAM, R_DRAM, R_UNMAPPED
  } region_e;

  function automatic region_e region(logic [31:0] a, bit remap);
    if (remap && a < 32'h0000_8000)                     return R_LOW_ALIAS;
    if (a >= 32'h0000_1000 && a <= 32'h0000_1FFF)       return R_BOOTROM;
    if (a >= 32'h0200_0000 && a <= 32'h0200_FFFF)       return R_CLINT;
    if (a >= 32'h0B00_0000 && a <= 32'h0B00_0FFF)       return R_COREDBG;
    if (a >= 32'h0C00_0000 && a <= 32'h0FFF_FFFF)       return R_PLIC;
    if (a >= 32'h1000_0000 && a <= 32'h1000_0FFF)       return R_UART;
    if (a >= 32'h1004_0000 && a <= 32'h1004_0FFF)       return R_SPI;
    if (a >= 32'h1006_0000 && a <= 32'h1006_0FFF)       return R_GPIO;
    if (a >= 32'h1008_0000 && a <= 32'h1008_0FFF)       return R_SYSCTRL;
    if (a >= 32'h3000_0000 && a <= 32'h30FF_FFFF)       return R_EXT;
    if (a >= 32'h8000_0000 && a <= 32'h8000_7FFF)       return R_IRAM;
    if (a >= 32'h8001_0000 && a <= 32'h8001_7FFF)       return R_DRAM;
    return R_UNMAPPED;
  endfunction

  // wait-state buckets (checklist 5.8 "protocol delay buckets")
  // The RAM models insert 0..4 wait states (suites 02 and 06, --wait-random), the APB
  // bridge 1, an ERROR response 1, the debugger master can hold the bus longer.
  typedef enum int {W_0, W_1, W_2_3, W_4_UP} wbucket_e;
  function automatic wbucket_e wbucket(int unsigned n);
    if (n == 0) return W_0;
    if (n == 1) return W_1;
    if (n <= 3) return W_2_3;
    return W_4_UP;
  endfunction

endpackage
`endif
