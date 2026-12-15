// =============================================================================
// rv_iss.svh - instruction-set reference model of the 1TOPS core (RV32I + Zicsr + Zifencei,
// machine mode only), written from the RISC-V unprivileged / privileged specifications.
//
// Used twice: by the program generator (to know register values while it writes the
// program) and by the scoreboard (to check every retired instruction and every trap of the
// core). It executes one instruction per step(); interrupts are asynchronous and are taken
// when the core takes them (take_interrupt), after a legality check.
//
// Implementation choices of this core that the model follows (documented decisions):
//   - unimplemented CSR addresses read 0 and ignore writes (team decision, finding F-1);
//     only a write to a read-only CSR (csr[11:10] = 11) is illegal
//   - mtvec keeps MODE 2/3 (F-2), mstatus.MPP is writable (F-3), mcountinhibit keeps all
//     bits (F-9): modelled as built, reported once as findings
//   - misaligned loads / stores trap (cause 4 / 6); a misaligned branch / jump target
//     traps on the branch / jump (cause 0, mtval = target); JALR clears bit 0 first
//   - exceptions always go to mtvec BASE; interrupts to BASE + 4 * cause in vectored mode
//   - WFI is a no-op; FENCE / FENCE.I are no-ops for the model (memory is coherent)
//   - priority of interrupts MEI > MSI > MTI
// Values the model cannot know (mcycle, time, mip reads) are taken from the core
// (ext_val), so the model follows the core there and checks everything else.
// =============================================================================
typedef struct {
  bit [31:0] pc, instr;
  bit        fetched;
  bit        trap;
  bit [31:0] cause, tval;
  bit        wr;
  bit [ 4:0] rd;
  bit [31:0] val;
  bit        nondet;          // rd value supplied from outside (counter / time / mip)
  bit        mem, mem_w;
  bit [31:0] mem_a;
  bit [ 2:0] mem_sz;
  bit [31:0] mem_wd;          // store data as on the bus (replicated on every lane)
  bit [ 3:0] mem_strb;
  bit [31:0] mem_rd;          // load: aligned word read
  bit [31:0] next_pc;
  bit        is_mret, is_csr, csr_wr;
  bit [11:0] csr_a;
  bit        uses_rs1, uses_rs2;
  bit [ 4:0] rs1, rs2;
} iss_step_t;

class rv_iss;
  bit [31:0] x [32];
  bit [31:0] pc;
  bit [31:0] mstatus, mie, mtvec, mscratch, mepc, mcause, mtval, mcounteren, mcountinhibit;
  bit [63:0] minstret;
  bit [31:0] mip;                       // interrupt lines as the core sees them (set by the user)
  bit [31:0] mem [bit [29:0]];
  bit [31:0] fill = 32'h0;
  bit [31:0] err_lo[$], err_hi[$];      // AHB ERROR windows (access faults)
  bit [31:0] ext_val;                   // value of a non-deterministic CSR read in the next step
  bit        f2, f3, f9;                // findings noted
  string     notes[$];

  function new();
    reset(32'h0);
  endfunction

  function void reset(bit [31:0] boot_pc);
    pc = boot_pc;
    mstatus = 32'h0000_1800; mie = 0; mtvec = 0; mscratch = 0; mepc = 0; mcause = 0; mtval = 0;
    mcounteren = 0; mcountinhibit = 0; minstret = 0;
  endfunction

  function bit is_err(bit [31:0] a);
    foreach (err_lo[i]) if (a >= err_lo[i] && a <= err_hi[i]) return 1'b1;
    return 1'b0;
  endfunction
  function bit [31:0] rd32(bit [31:0] a);
    return mem.exists(a[31:2]) ? mem[a[31:2]] : fill;
  endfunction
  function void wr_bytes(bit [31:0] a, bit [31:0] d, bit [3:0] strb);
    bit [31:0] w = rd32(a);
    for (int i = 0; i < 4; i++) if (strb[i]) w[8*i +: 8] = d[8*i +: 8];
    mem[a[31:2]] = w;
  endfunction

  // ---------------------------------------------------------------------------
  // CSRs
  // ---------------------------------------------------------------------------
  // nondet = 1: the value is not known to the model (counter / time / mip)
  function bit [31:0] csr_read(bit [11:0] a, output bit nondet);
    nondet = 1'b0;
    case (a)
      12'h300: return mstatus;
      12'h301: return 32'h4000_0100;
      12'h304: return mie;
      12'h305: return mtvec;
      12'h306: return mcounteren;
      12'h320: return mcountinhibit;
      12'h340: return mscratch;
      12'h341: return mepc;
      12'h342: return mcause;
      12'h343: return mtval;
      12'h344, 12'hC00, 12'hC80, 12'hB00, 12'hB80, 12'hC01, 12'hC81: begin nondet = 1'b1; return 32'h0; end
      12'hC02, 12'hB02: return minstret[31:0];
      12'hC82, 12'hB82: return minstret[63:32];
      default: return 32'h0;              // F11-F14 = 0; unimplemented addresses read 0 (F-1)
    endcase
  endfunction

  function void csr_write(bit [11:0] a, bit [31:0] v);
    case (a)
      12'h300: begin
        mstatus = (mstatus & ~32'h1888) | (v & 32'h1888);
        if (v[12:11] != 2'b11 && !f3) begin f3 = 1; notes.push_back($sformatf("F-3: mstatus.MPP written %0d and kept", v[12:11])); end
      end
      12'h304: mie = v & 32'h888;
      12'h305: begin
        mtvec = v;
        if (v[1] && !f2) begin f2 = 1; notes.push_back($sformatf("F-2: mtvec MODE %0d kept", v[1:0])); end
      end
      12'h306: mcounteren = v;
      12'h320: begin
        mcountinhibit = v;
        if (v[1] && !f9) begin f9 = 1; notes.push_back("F-9: mcountinhibit bit 1 (TM) kept"); end
      end
      12'h340: mscratch = v;
      12'h341: mepc = {v[31:2], 2'b00};
      12'h342: mcause = v;
      12'h343: mtval = v;
      12'hB02: minstret[31:0] = v;
      12'hB82: minstret[63:32] = v;
      default: ;                           // misa, mip, mcycle (not modelled), unimplemented
    endcase
  endfunction

  // ---------------------------------------------------------------------------
  // traps
  // ---------------------------------------------------------------------------
  function void enter_trap(bit [31:0] cause, bit [31:0] tval);
    mepc = {pc[31:2], 2'b00};
    mcause = cause;
    mtval = tval;
    mstatus[7] = mstatus[3];
    mstatus[3] = 1'b0;
    mstatus[12:11] = 2'b11;
  endfunction

  // highest-priority pending and enabled interrupt (-1: none); MIE not considered
  function int pending_cause();
    bit [31:0] p = mip & mie;
    if (p[11]) return 11;
    if (p[3])  return 3;
    if (p[7])  return 7;
    return -1;
  endfunction

  function void take_interrupt(int cause);
    bit [31:0] base = {mtvec[31:2], 2'b00};
    enter_trap(32'h8000_0000 | cause, 32'h0);
    pc = (mtvec[1:0] == 2'b01) ? base + 4 * cause : base;
  endfunction

  // ---------------------------------------------------------------------------
  // one instruction
  // ---------------------------------------------------------------------------
  function void exc(ref iss_step_t r, input bit [31:0] cause, input bit [31:0] tval);
    r.trap = 1'b1; r.cause = cause; r.tval = tval;
    r.wr = 1'b0;
    enter_trap(cause, tval);
    r.next_pc = {mtvec[31:2], 2'b00};
  endfunction

  function void setrd(ref iss_step_t r, input bit [4:0] rd, input bit [31:0] v);
    if (rd != 5'd0) begin r.wr = 1'b1; r.rd = rd; r.val = v; end
  endfunction

  function void exec(ref iss_step_t r);
    bit [31:0] i, a, b, addr, tgt, old, nv, src, w, imm;
    bit [ 6:0] op, f7;
    bit [ 2:0] f3;
    bit [ 4:0] rd, rs1, rs2;
    bit        taken, nd, writes;
    r.pc = pc;
    r.next_pc = pc + 4;
    if (is_err(pc)) begin exc(r, 32'd1, pc); return; end
    i = rd32(pc);
    r.instr = i; r.fetched = 1'b1;
    op = i[6:0]; f3 = i[14:12]; f7 = i[31:25]; rd = i[11:7]; rs1 = i[19:15]; rs2 = i[24:20];
    a = x[rs1]; b = x[rs2];
    r.rs1 = rs1; r.rs2 = rs2;
    case (op)
      OP_LUI:   setrd(r, rd, {i[31:12], 12'd0});
      OP_AUIPC: setrd(r, rd, pc + {i[31:12], 12'd0});
      OP_JAL: begin
        tgt = pc + imm_j(i);
        if (tgt[1]) begin exc(r, 32'd0, tgt); return; end
        setrd(r, rd, pc + 4);
        r.next_pc = tgt;
      end
      OP_JALR: begin
        if (f3 != 3'b000) begin exc(r, 32'd2, i); return; end
        r.uses_rs1 = 1;
        tgt = (a + imm_i(i)) & ~32'h1;
        if (tgt[1]) begin exc(r, 32'd0, tgt); return; end
        setrd(r, rd, pc + 4);
        r.next_pc = tgt;
      end
      OP_BR: begin
        r.uses_rs1 = 1; r.uses_rs2 = 1;
        case (f3)
          3'b000: taken = (a == b);
          3'b001: taken = (a != b);
          3'b100: taken = ($signed(a) <  $signed(b));
          3'b101: taken = ($signed(a) >= $signed(b));
          3'b110: taken = (a <  b);
          3'b111: taken = (a >= b);
          default: begin exc(r, 32'd2, i); return; end
        endcase
        if (taken) begin
          tgt = pc + imm_b(i);
          if (tgt[1]) begin exc(r, 32'd0, tgt); return; end
          r.next_pc = tgt;
        end
      end
      OP_LD: begin
        if (f3 == 3'b011 || f3 == 3'b110 || f3 == 3'b111) begin exc(r, 32'd2, i); return; end
        r.uses_rs1 = 1;
        addr = a + imm_i(i);
        if ((f3[1:0] == 2'b01 && addr[0]) || (f3[1:0] == 2'b10 && addr[1:0] != 2'b00)) begin
          exc(r, 32'd4, addr); return;
        end
        r.mem = 1'b1; r.mem_w = 1'b0; r.mem_a = addr; r.mem_sz = {1'b0, f3[1:0]};
        if (is_err(addr)) begin exc(r, 32'd5, addr); return; end
        w = rd32(addr);
        r.mem_rd = w;
        case (f3)
          3'b000: setrd(r, rd, {{24{w[8*addr[1:0] + 7]}}, w[8*addr[1:0] +: 8]});
          3'b001: setrd(r, rd, {{16{w[16*addr[1] + 15]}}, w[16*addr[1] +: 16]});
          3'b010: setrd(r, rd, w);
          3'b100: setrd(r, rd, {24'd0, w[8*addr[1:0] +: 8]});
          default: setrd(r, rd, {16'd0, w[16*addr[1] +: 16]});
        endcase
      end
      OP_ST: begin
        if (f3 > 3'b010) begin exc(r, 32'd2, i); return; end
        r.uses_rs1 = 1; r.uses_rs2 = 1;
        addr = a + imm_s(i);
        if ((f3[1:0] == 2'b01 && addr[0]) || (f3[1:0] == 2'b10 && addr[1:0] != 2'b00)) begin
          exc(r, 32'd6, addr); return;
        end
        r.mem = 1'b1; r.mem_w = 1'b1; r.mem_a = addr; r.mem_sz = {1'b0, f3[1:0]};
        case (f3[1:0])
          2'b00:   begin r.mem_wd = {4{b[7:0]}};  r.mem_strb = 4'b0001 << addr[1:0]; end
          2'b01:   begin r.mem_wd = {2{b[15:0]}}; r.mem_strb = addr[1] ? 4'b1100 : 4'b0011; end
          default: begin r.mem_wd = b;            r.mem_strb = 4'b1111; end
        endcase
        if (is_err(addr)) begin exc(r, 32'd7, addr); return; end
        wr_bytes(addr, r.mem_wd, r.mem_strb);
      end
      OP_IMM: begin
        r.uses_rs1 = 1;
        imm = imm_i(i);
        case (f3)
          3'b000: setrd(r, rd, a + imm);
          3'b010: setrd(r, rd, {31'd0, $signed(a) < $signed(imm)});
          3'b011: setrd(r, rd, {31'd0, a < imm});
          3'b100: setrd(r, rd, a ^ imm);
          3'b110: setrd(r, rd, a | imm);
          3'b111: setrd(r, rd, a & imm);
          3'b001: if (f7 == 7'h00) setrd(r, rd, a << i[24:20]); else begin exc(r, 32'd2, i); return; end
          default: begin
            if (f7 == 7'h00)      setrd(r, rd, a >> i[24:20]);
            else if (f7 == 7'h20) setrd(r, rd, $unsigned($signed(a) >>> i[24:20]));
            else begin exc(r, 32'd2, i); return; end
          end
        endcase
      end
      OP_OP: begin
        r.uses_rs1 = 1; r.uses_rs2 = 1;
        if (f7 == 7'h00) begin
          case (f3)
            3'b000: setrd(r, rd, a + b);
            3'b001: setrd(r, rd, a << b[4:0]);
            3'b010: setrd(r, rd, {31'd0, $signed(a) < $signed(b)});
            3'b011: setrd(r, rd, {31'd0, a < b});
            3'b100: setrd(r, rd, a ^ b);
            3'b101: setrd(r, rd, a >> b[4:0]);
            3'b110: setrd(r, rd, a | b);
            default: setrd(r, rd, a & b);
          endcase
        end else if (f7 == 7'h20 && f3 == 3'b000) setrd(r, rd, a - b);
        else if (f7 == 7'h20 && f3 == 3'b101) setrd(r, rd, $unsigned($signed(a) >>> b[4:0]));
        else begin exc(r, 32'd2, i); return; end
      end
      OP_MISC: begin
        if (f3 != 3'b000 && f3 != 3'b001) begin exc(r, 32'd2, i); return; end
      end
      OP_SYS: begin
        if (f3 == 3'b000) begin
          if (i == I_ECALL)       begin exc(r, 32'd11, 32'd0); return; end
          else if (i == I_EBREAK) begin exc(r, 32'd3, pc); return; end
          else if (i == I_MRET) begin
            r.is_mret = 1'b1;
            r.next_pc = mepc;
            mstatus[3] = mstatus[7];
            mstatus[7] = 1'b1;
            mstatus[12:11] = 2'b11;
          end else if (i == I_WFI) ;
          else begin exc(r, 32'd2, i); return; end
        end else if (f3 == 3'b100) begin
          exc(r, 32'd2, i); return;
        end else begin
          r.csr_a = i[31:20];
          writes = (f3[1:0] == 2'b01) || (rs1 != 5'd0);
          if (r.csr_a[11:10] == 2'b11 && writes) begin exc(r, 32'd2, i); return; end
          r.uses_rs1 = !f3[2];
          old = csr_read(r.csr_a, nd);
          if (nd) old = ext_val;
          src = f3[2] ? {27'd0, rs1} : a;
          case (f3[1:0])
            2'b01:   nv = src;
            2'b10:   nv = old | src;
            default: nv = old & ~src;
          endcase
          r.is_csr = 1'b1;
          r.csr_wr = writes;
          if (writes) csr_write(r.csr_a, nv);
          setrd(r, rd, old);
          r.nondet = nd;
        end
      end
      default: begin exc(r, 32'd2, i); return; end
    endcase
  endfunction

  function void step(output iss_step_t r);
    iss_step_t t;
    bit        inh2;
    t = '{default: '0};
    inh2 = mcountinhibit[2];              // the count of this cycle uses the old inhibit bit
    exec(t);
    if (t.wr) x[t.rd] = t.val;
    x[0] = 32'd0;
    if (!t.trap && !inh2 && !(t.csr_wr && (t.csr_a == 12'hB02 || t.csr_a == 12'hB82)))
      minstret = minstret + 1;
    pc = t.next_pc;
    r = t;
  endfunction
endclass
