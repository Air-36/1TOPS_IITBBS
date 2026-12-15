// =============================================================================
// rv_asm.svh - RV32I / Zicsr / Zifencei instruction encoders (spec formats)
// =============================================================================
localparam bit [6:0] OP_LUI = 7'h37, OP_AUIPC = 7'h17, OP_JAL = 7'h6F, OP_JALR = 7'h67, OP_BR = 7'h63,
                     OP_LD = 7'h03, OP_ST = 7'h23, OP_IMM = 7'h13, OP_OP = 7'h33, OP_MISC = 7'h0F,
                     OP_SYS = 7'h73;

function automatic bit [31:0] enc_r(bit [6:0] f7, bit [4:0] rs2, bit [4:0] rs1, bit [2:0] f3, bit [4:0] rd, bit [6:0] op);
  return {f7, rs2, rs1, f3, rd, op};
endfunction
function automatic bit [31:0] enc_i(int imm, bit [4:0] rs1, bit [2:0] f3, bit [4:0] rd, bit [6:0] op);
  bit [31:0] v = imm;
  return {v[11:0], rs1, f3, rd, op};
endfunction
function automatic bit [31:0] enc_s(int imm, bit [4:0] rs2, bit [4:0] rs1, bit [2:0] f3);
  bit [31:0] v = imm;
  return {v[11:5], rs2, rs1, f3, v[4:0], OP_ST};
endfunction
function automatic bit [31:0] enc_b(int off, bit [4:0] rs2, bit [4:0] rs1, bit [2:0] f3);
  bit [31:0] v = off;
  return {v[12], v[10:5], rs2, rs1, f3, v[4:1], v[11], OP_BR};
endfunction
function automatic bit [31:0] enc_u(bit [19:0] imm20, bit [4:0] rd, bit [6:0] op);
  return {imm20, rd, op};
endfunction
function automatic bit [31:0] enc_j(int off, bit [4:0] rd);
  bit [31:0] v = off;
  return {v[20], v[10:1], v[11], v[19:12], rd, OP_JAL};
endfunction

// common instructions
function automatic bit [31:0] i_addi(bit [4:0] rd, bit [4:0] rs1, int imm); return enc_i(imm, rs1, 3'b000, rd, OP_IMM); endfunction
function automatic bit [31:0] i_lui(bit [4:0] rd, bit [19:0] imm20);        return enc_u(imm20, rd, OP_LUI); endfunction
function automatic bit [31:0] i_auipc(bit [4:0] rd, bit [19:0] imm20);      return enc_u(imm20, rd, OP_AUIPC); endfunction
function automatic bit [31:0] i_jal(bit [4:0] rd, int off);                 return enc_j(off, rd); endfunction
function automatic bit [31:0] i_jalr(bit [4:0] rd, bit [4:0] rs1, int imm); return enc_i(imm, rs1, 3'b000, rd, OP_JALR); endfunction
function automatic bit [31:0] i_lw(bit [4:0] rd, bit [4:0] rs1, int imm);   return enc_i(imm, rs1, 3'b010, rd, OP_LD); endfunction
function automatic bit [31:0] i_sw(bit [4:0] rs2, bit [4:0] rs1, int imm);  return enc_s(imm, rs2, rs1, 3'b010); endfunction
function automatic bit [31:0] i_csr(bit [2:0] f3, bit [4:0] rd, bit [11:0] csr, bit [4:0] rs1_or_uimm);
  return {csr, rs1_or_uimm, f3, rd, OP_SYS};
endfunction
function automatic bit [31:0] i_csrr(bit [4:0] rd, bit [11:0] csr);        return i_csr(3'b010, rd, csr, 5'd0); endfunction
function automatic bit [31:0] i_csrw(bit [11:0] csr, bit [4:0] rs1);       return i_csr(3'b001, 5'd0, csr, rs1); endfunction
function automatic bit [31:0] i_csrsi(bit [11:0] csr, bit [4:0] u);        return i_csr(3'b110, 5'd0, csr, u); endfunction
function automatic bit [31:0] i_csrci(bit [11:0] csr, bit [4:0] u);        return i_csr(3'b111, 5'd0, csr, u); endfunction
localparam bit [31:0] I_ECALL = 32'h0000_0073, I_EBREAK = 32'h0010_0073, I_MRET = 32'h3020_0073,
                      I_WFI = 32'h1050_0073, I_NOP = 32'h0000_0013, I_FENCE = 32'h0FF0_000F,
                      I_FENCEI = 32'h0000_100F;

// immediate of a full instruction (spec)
function automatic bit [31:0] imm_i(bit [31:0] i); return {{20{i[31]}}, i[31:20]}; endfunction
function automatic bit [31:0] imm_s(bit [31:0] i); return {{20{i[31]}}, i[31:25], i[11:7]}; endfunction
function automatic bit [31:0] imm_b(bit [31:0] i); return {{19{i[31]}}, i[31], i[7], i[30:25], i[11:8], 1'b0}; endfunction
function automatic bit [31:0] imm_j(bit [31:0] i); return {{11{i[31]}}, i[31], i[19:12], i[20], i[30:21], 1'b0}; endfunction

// number of instructions set_reg needs for a value (lui / addi / lui + addi)
function automatic int set_len(bit [31:0] v);
  if ($signed(v) >= -2048 && $signed(v) <= 2047) return 1;
  if (v[11:0] == 12'h000) return 1;
  return 2;
endfunction
