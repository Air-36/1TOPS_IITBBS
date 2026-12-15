// =============================================================================
// controller unit bench (source/components/controller.v = main_decoder + alu_decoder +
// priv_decoder + legality / side-effect gating)
//
// Reference: cov_pkg::decode (coverage/fcov/cov_pkg.sv), a decoder written from the RISC-V
// unprivileged and privileged specifications (RV32I + Zicsr + Zifencei, machine mode only),
// plus the table of control values each instruction needs in this pipeline:
//   ResultSrc 0 ALU, 1 load, 2 PC+4, 3 LUI/AUIPC, 4 CSR      ImmSrc 0 I, 1 S, 2 B, 3 J
//   ALUControl 0 ADD 1 SUB 2 AND 3 OR 4 SLL 5 SLT 6 SLTU 7 XOR 8 SRA 9 SRL
// Fields an instruction does not use are not checked, with one exception: ResultSrc must
// never be 1 (load) or 4 (CSR) unless the instruction is a load / CSR access, because the
// hazard unit stalls on those values (a wrong value costs a stall).
// Team decision kept (finding F-1): unimplemented CSR addresses are legal (read 0).
// Also checked: wfiD (inside priv_decoder) is 1 exactly for WFI.
// =============================================================================
`timescale 1ns/1ps
interface controller_if (input logic clk);
  logic [31:0] InstrD;
  logic [ 2:0] ResultSrc;
  logic        MemWrite, ALUSrc, RegWrite, Branch, Jump, Jalr;
  logic [ 1:0] ImmSrc;
  logic [ 3:0] ALUControl;
  logic        CSRRead, CSRWrite, mretD, ecallD, ebreakD, IllegalInstrD, FenceID, wfiD;
  clocking dcb @(posedge clk);
    default output #1;
    output InstrD;
  endclocking
  clocking mcb @(posedge clk);
    default input #1step;
    input InstrD, ResultSrc, MemWrite, ALUSrc, RegWrite, Branch, Jump, Jalr, ImmSrc, ALUControl,
          CSRRead, CSRWrite, mretD, ecallD, ebreakD, IllegalInstrD, FenceID, wfiD;
  endclocking
endinterface

package controller_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import unit_base_pkg::*;
  import cov_pkg::*;

  // illegal-encoding kinds (what makes the word illegal)
  typedef enum int {
    IK_ZERO, IK_ONES, IK_COMPRESSED, IK_OPCODE, IK_FUNCT3, IK_FUNCT7, IK_MEXT,
    IK_PRIV_F12, IK_PRIV_REGS, IK_SYS_F3_100, IK_CSR_RO_WRITE
  } ikind_e;

  function automatic ikind_e ill_kind(bit [31:0] i);
    bit [6:0] op = i[6:0];
    bit [2:0] f3 = i[14:12];
    if (i == 32'h0)            return IK_ZERO;
    if (i == 32'hFFFF_FFFF)    return IK_ONES;
    if (op[1:0] != 2'b11)      return IK_COMPRESSED;
    case (op)
      7'h33: return (i[31:25] == 7'h01) ? IK_MEXT : IK_FUNCT7;
      7'h13: return IK_FUNCT7;                                  // shift-immediate funct7
      7'h67, 7'h63, 7'h03, 7'h23, 7'h0F: return IK_FUNCT3;
      7'h73: begin
        if (f3 == 3'b100) return IK_SYS_F3_100;
        if (f3 == 3'b000)
          return (i[31:20] inside {12'h000, 12'h001, 12'h302, 12'h105}) ? IK_PRIV_REGS : IK_PRIV_F12;
        return IK_CSR_RO_WRITE;
      end
      default: return IK_OPCODE;
    endcase
  endfunction

  class controller_item extends unit_item #(virtual controller_if);
    rand bit [31:0] instr;
    bit [2:0] ResultSrc;
    bit MemWrite, ALUSrc, RegWrite, Branch, Jump, Jalr;
    bit [1:0] ImmSrc;
    bit [3:0] ALUControl;
    bit CSRRead, CSRWrite, mretD, ecallD, ebreakD, IllegalInstrD, FenceID, wfiD;
    `uvm_object_utils(controller_item)
    function new(string name = "controller_item");
      super.new(name);
    endfunction
    virtual task drive(virtual controller_if vif);
      @(vif.dcb);
      vif.dcb.InstrD <= instr;
    endtask
    virtual task sample(virtual controller_if vif);
      @(vif.mcb);
      instr = vif.mcb.InstrD;
      ResultSrc = vif.mcb.ResultSrc; MemWrite = vif.mcb.MemWrite; ALUSrc = vif.mcb.ALUSrc;
      RegWrite = vif.mcb.RegWrite; Branch = vif.mcb.Branch; Jump = vif.mcb.Jump; Jalr = vif.mcb.Jalr;
      ImmSrc = vif.mcb.ImmSrc; ALUControl = vif.mcb.ALUControl; CSRRead = vif.mcb.CSRRead;
      CSRWrite = vif.mcb.CSRWrite; mretD = vif.mcb.mretD; ecallD = vif.mcb.ecallD;
      ebreakD = vif.mcb.ebreakD; IllegalInstrD = vif.mcb.IllegalInstrD; FenceID = vif.mcb.FenceID;
      wfiD = vif.mcb.wfiD;
      valid = !$isunknown(vif.mcb.InstrD);
    endtask
  endclass

  // ---------------------------------------------------------------------------
  class controller_sb extends unit_scoreboard #(controller_item);
    `uvm_component_utils(controller_sb)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction

    function bit [3:0] alu_op_of(instr_e m);
      case (m)
        I_SUB:                       return 4'd1;
        I_AND, I_ANDI:               return 4'd2;
        I_OR, I_ORI:                 return 4'd3;
        I_SLL, I_SLLI:               return 4'd4;
        I_SLT, I_SLTI:               return 4'd5;
        I_SLTU, I_SLTIU:             return 4'd6;
        I_XOR, I_XORI:               return 4'd7;
        I_SRA, I_SRAI:               return 4'd8;
        I_SRL, I_SRLI:               return 4'd9;
        default:                     return 4'd0;   // ADD, ADDI, loads, stores, JALR
      endcase
    endfunction

    virtual function void check_item(controller_item t);
      instr_e  m;
      iclass_e c;
      string   x;
      bit      ill;
      if (!t.valid) return;
      m = decode(t.instr);
      c = iclass(m);
      ill = (m == I_ILLEGAL);
      x = $sformatf("instr=%08h (%s)", t.instr, m.name());

      void'(expect_eq("IllegalInstrD", t.IllegalInstrD, ill, x));
      void'(expect_eq("mretD",   t.mretD,   m == I_MRET, x));
      void'(expect_eq("ecallD",  t.ecallD,  m == I_ECALL, x));
      void'(expect_eq("ebreakD", t.ebreakD, m == I_EBREAK, x));
      void'(expect_eq("wfiD",    t.wfiD,    m == I_WFI, x));
      void'(expect_eq("FenceID", t.FenceID, m == I_FENCE_I, x));
      void'(expect_eq("MemWrite", t.MemWrite, c == C_STORE, x));
      void'(expect_eq("Branch",  t.Branch,  c == C_BRANCH, x));
      void'(expect_eq("Jump",    t.Jump,    c == C_JAL, x));
      void'(expect_eq("Jalr",    t.Jalr,    c == C_JALR, x));
      void'(expect_eq("CSRRead", t.CSRRead, c == C_CSR, x));
      void'(expect_eq("CSRWrite", t.CSRWrite, (c == C_CSR) && csr_writes(t.instr), x));
      void'(expect_eq("RegWrite", t.RegWrite,
                      c inside {C_ALU_R, C_ALU_I, C_UPPER, C_LOAD, C_JAL, C_JALR, C_CSR}, x));
      // an illegal instruction has no side effect at all
      if (ill) void'(expect_eq("ResultSrc (illegal)", t.ResultSrc, 3'd0, x));

      case (c)
        C_LOAD:   begin void'(expect_eq("ResultSrc", t.ResultSrc, 3'd1, x));
                        void'(expect_eq("ALUSrc", t.ALUSrc, 1'b1, x));
                        void'(expect_eq("ImmSrc", t.ImmSrc, 2'd0, x));
                        void'(expect_eq("ALUControl", t.ALUControl, 4'd0, x)); end
        C_STORE:  begin void'(expect_eq("ALUSrc", t.ALUSrc, 1'b1, x));
                        void'(expect_eq("ImmSrc", t.ImmSrc, 2'd1, x));
                        void'(expect_eq("ALUControl", t.ALUControl, 4'd0, x)); end
        C_BRANCH: begin void'(expect_eq("ALUSrc", t.ALUSrc, 1'b0, x));
                        void'(expect_eq("ImmSrc", t.ImmSrc, 2'd2, x));
                        void'(expect_eq("ALUControl", t.ALUControl, 4'd1, x)); end
        C_JAL:    begin void'(expect_eq("ResultSrc", t.ResultSrc, 3'd2, x));
                        void'(expect_eq("ImmSrc", t.ImmSrc, 2'd3, x)); end
        C_JALR:   begin void'(expect_eq("ResultSrc", t.ResultSrc, 3'd2, x));
                        void'(expect_eq("ALUSrc", t.ALUSrc, 1'b1, x));
                        void'(expect_eq("ImmSrc", t.ImmSrc, 2'd0, x));
                        void'(expect_eq("ALUControl", t.ALUControl, 4'd0, x)); end
        C_UPPER:  void'(expect_eq("ResultSrc", t.ResultSrc, 3'd3, x));
        C_ALU_R:  begin void'(expect_eq("ResultSrc", t.ResultSrc, 3'd0, x));
                        void'(expect_eq("ALUSrc", t.ALUSrc, 1'b0, x));
                        void'(expect_eq("ALUControl", t.ALUControl, alu_op_of(m), x)); end
        C_ALU_I:  begin void'(expect_eq("ResultSrc", t.ResultSrc, 3'd0, x));
                        void'(expect_eq("ALUSrc", t.ALUSrc, 1'b1, x));
                        void'(expect_eq("ImmSrc", t.ImmSrc, 2'd0, x));
                        void'(expect_eq("ALUControl", t.ALUControl, alu_op_of(m), x)); end
        C_CSR:    void'(expect_eq("ResultSrc", t.ResultSrc, 3'd4, x));
        default:  ;
      endcase
      // no spurious load-use / CSR-use stalls from instructions that are neither
      if (!(c inside {C_LOAD, C_CSR}))
        void'(expect_true("ResultSrc is 1/4 for an instruction that is not a load / CSR access",
                          !(t.ResultSrc inside {3'd1, 3'd4}), x));
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class controller_coverage extends uvm_subscriber #(controller_item);
    `uvm_component_utils(controller_coverage)

    covergroup cg_mn with function sample(instr_e m);
      option.per_instance = 1;
      cp_mn: coverpoint m;                                   // all 49 instructions + illegal
    endgroup

    covergroup cg_space with function sample(bit [6:0] op, bit [2:0] f3, bit [6:0] f7);
      option.per_instance = 1;
      cp_op: coverpoint op { bins o[] = {[0:127]}; }          // the whole opcode space
      cp_major: coverpoint op { bins o[] = {7'h03, 7'h0F, 7'h13, 7'h17, 7'h23, 7'h33, 7'h37,
                                            7'h63, 7'h67, 7'h6F, 7'h73}; }
      cp_f3: coverpoint f3;
      x_major_f3: cross cp_major, cp_f3;                      // every funct3 of every major opcode
      cp_f7_op: coverpoint f7 iff (op == 7'h33) { bins zero = {0}; bins alt = {7'h20}; bins mext = {7'h01}; bins other = default; }
      cp_f7_sh: coverpoint f7 iff (op == 7'h13 && (f3 == 3'b001 || f3 == 3'b101)) {
        bins zero = {0}; bins alt = {7'h20}; bins other = default; }
    endgroup

    covergroup cg_ill with function sample(ikind_e k);
      option.per_instance = 1;
      cp_k: coverpoint k;
    endgroup

    // CSR instructions: each CSR address (implemented, unimplemented, read-only) x operation
    // x source zero / non-zero
    covergroup cg_csr with function sample(int sel, bit [2:0] f3, bit src0);
      option.per_instance = 1;
      cp_csr: coverpoint sel { bins c[] = {[0:30]}; }        // index into csr_list (sequence)
      cp_f3:  coverpoint f3 { bins f[] = {1, 2, 3, 5, 6, 7}; }
      cp_src0: coverpoint src0;
      x_csr_f3: cross cp_csr, cp_f3;
      x_f3_src0: cross cp_f3, cp_src0;
    endgroup

    // SYSTEM funct3 = 000 with every exact privileged encoding and rs1 / rd != 0 variants
    covergroup cg_priv with function sample(bit [11:0] f12, bit rs1nz, bit rdnz);
      option.per_instance = 1;
      cp_f12: coverpoint f12 { bins ecall = {12'h000}; bins ebreak = {12'h001}; bins mret = {12'h302};
                               bins wfi = {12'h105}; bins sret = {12'h102}; bins uret = {12'h002};
                               bins other = default; }
      cp_regs: coverpoint {rs1nz, rdnz};
      x_f12_regs: cross cp_f12, cp_regs;
    endgroup

    function new(string name, uvm_component parent);
      super.new(name, parent);
      cg_mn = new(); cg_space = new(); cg_ill = new(); cg_csr = new(); cg_priv = new();
    endfunction

    function int csr_sel(bit [11:0] a);
      bit [11:0] l[31] = '{12'h300, 12'h301, 12'h304, 12'h305, 12'h306, 12'h320, 12'h340, 12'h341,
                           12'h342, 12'h343, 12'h344, 12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hC00,
                           12'hC80, 12'hC01, 12'hC81, 12'hC02, 12'hC82, 12'hB00, 12'hB80, 12'hB02,
                           12'hB82, 12'h7C0, 12'h3A0, 12'hB03, 12'hC03, 12'hF15, 12'h5C0};
      foreach (l[i]) if (l[i] == a) return i;
      return -1;
    endfunction

    function void write(controller_item t);
      instr_e m;
      int     s;
      if (!t.valid) return;
      m = decode(t.instr);
      cg_mn.sample(m);
      cg_space.sample(t.instr[6:0], t.instr[14:12], t.instr[31:25]);
      if (m == I_ILLEGAL) cg_ill.sample(ill_kind(t.instr));
      if (t.instr[6:0] == 7'h73 && t.instr[14:12] != 3'b000 && t.instr[14:12] != 3'b100) begin
        s = csr_sel(t.instr[31:20]);
        if (s >= 0) cg_csr.sample(s, t.instr[14:12], t.instr[19:15] == 5'd0);
      end
      if (t.instr[6:0] == 7'h73 && t.instr[14:12] == 3'b000)
        cg_priv.sample(t.instr[31:20], t.instr[19:15] != 0, t.instr[11:7] != 0);
    endfunction

    function void report_phase(uvm_phase phase);
      `uvm_info("COVERAGE", $sformatf("controller: mnemonics %.1f%%  encoding space %.1f%%  illegal kinds %.1f%%  csr %.1f%%  priv %.1f%%",
                cg_mn.get_inst_coverage(), cg_space.get_inst_coverage(), cg_ill.get_inst_coverage(),
                cg_csr.get_inst_coverage(), cg_priv.get_inst_coverage()), UVM_NONE)
    endfunction
  endclass

  // ---------------------------------------------------------------------------
  class controller_seq extends uvm_sequence #(controller_item);
    `uvm_object_utils(controller_seq)
    int unsigned n_rand = 20000;
    function new(string name = "controller_seq");
      super.new(name);
    endfunction
    task send(bit [31:0] i);
      controller_item t = controller_item::type_id::create("t");
      start_item(t);
      t.instr = i;
      finish_item(t);
    endtask
    task body();
      bit [6:0]  f7s[5] = '{7'h00, 7'h20, 7'h01, 7'h7F, 7'h40};
      bit [11:0] f12s[9] = '{12'h000, 12'h001, 12'h302, 12'h105, 12'h102, 12'h002, 12'h7B2, 12'h120, 12'hFFF};
      bit [4:0]  regs[3] = '{5'd0, 5'd1, 5'd31};
      bit [11:0] csrs[31] = '{12'h300, 12'h301, 12'h304, 12'h305, 12'h306, 12'h320, 12'h340, 12'h341,
                              12'h342, 12'h343, 12'h344, 12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hC00,
                              12'hC80, 12'hC01, 12'hC81, 12'hC02, 12'hC82, 12'hB00, 12'hB80, 12'hB02,
                              12'hB82, 12'h7C0, 12'h3A0, 12'hB03, 12'hC03, 12'hF15, 12'h5C0};
      bit [2:0]  csr_f3[6] = '{3'd1, 3'd2, 3'd3, 3'd5, 3'd6, 3'd7};
      bit [31:0] w;
      // 1. opcode x funct3 x funct7 (other fields random, then all zero)
      for (int op = 0; op < 128; op++)
        for (int f3 = 0; f3 < 8; f3++)
          foreach (f7s[k]) begin
            w = $urandom();
            w[6:0] = op; w[14:12] = f3; w[31:25] = f7s[k];
            send(w);
            send({f7s[k], 10'd0, f3[2:0], 5'd0, op[6:0]});
          end
      // 2. SYSTEM funct3 = 000: every privileged encoding x rs1 / rd
      foreach (f12s[a]) foreach (regs[b]) foreach (regs[c])
        send({f12s[a], regs[b], 3'b000, regs[c], 7'h73});
      // 3. CSR access: every address x every operation x source zero / non-zero x rd
      foreach (csrs[a]) foreach (csr_f3[b]) foreach (regs[c]) begin
        send({csrs[a], regs[c], csr_f3[b], 5'd1, 7'h73});
        send({csrs[a], regs[c], csr_f3[b], 5'd0, 7'h73});
      end
      // SYSTEM funct3 = 100 (reserved)
      foreach (regs[c]) send({12'h300, regs[c], 3'b100, 5'd1, 7'h73});
      // 4. named corners
      send(32'h0000_0000); send(32'hFFFF_FFFF); send(32'h0000_4501); send(32'h02B5_0533);
      send(32'h0000_3003); send(32'h0000_200F); send(32'h8330_000F); send(32'h0000_100F);
      send(32'hFFF0_100F); send(32'h0000_0013); send(32'h4000_5013); send(32'h0200_1013);
      // 5. random words, biased to the major opcodes
      repeat (n_rand) begin
        controller_item t = controller_item::type_id::create("t");
        start_item(t);
        if (!t.randomize() with {
              instr[6:0] dist {7'h03 := 5, 7'h0F := 2, 7'h13 := 8, 7'h17 := 2, 7'h23 := 5, 7'h33 := 8,
                               7'h37 := 2, 7'h63 := 5, 7'h67 := 3, 7'h6F := 2, 7'h73 := 8, [0:127] :/ 10};
              instr[31:25] dist {7'h00 := 4, 7'h20 := 2, 7'h01 := 1, [0:127] :/ 3}; })
          `uvm_error("RAND", "controller_item randomize failed")
        finish_item(t);
      end
    endtask
  endclass

  typedef unit_env #(controller_item, virtual controller_if, controller_sb, controller_coverage) controller_env_t;

  class controller_test extends unit_test_base #(controller_env_t, controller_item);
    `uvm_component_utils(controller_test)
    function new(string name, uvm_component parent);
      super.new(name, parent);
    endfunction
    task body();
      controller_seq s = controller_seq::type_id::create("s");
      s.start(env.agent.sqr);
    endtask
  endclass
endpackage

module controller_tb;
  import uvm_pkg::*;
  import controller_pkg::*;
  logic clk = 1'b0;
  always #5 clk = ~clk;
  controller_if vif (clk);
  controller dut (
    .InstrD(vif.InstrD), .ResultSrc(vif.ResultSrc), .MemWrite(vif.MemWrite), .ALUSrc(vif.ALUSrc),
    .RegWrite(vif.RegWrite), .Branch(vif.Branch), .Jump(vif.Jump), .Jalr(vif.Jalr), .ImmSrc(vif.ImmSrc),
    .ALUControl(vif.ALUControl), .CSRRead(vif.CSRRead), .CSRWrite(vif.CSRWrite), .mretD(vif.mretD),
    .ecallD(vif.ecallD), .ebreakD(vif.ebreakD), .IllegalInstrD(vif.IllegalInstrD), .FenceID(vif.FenceID));
  assign vif.wfiD = dut.pd.wfiD;        // internal to priv_decoder (R12)
  initial begin
    vif.InstrD = 32'h0000_0013;
    uvm_config_db #(virtual controller_if)::set(null, "*", "vif", vif);
    run_test("controller_test");
  end
endmodule
