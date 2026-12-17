// =============================================================================
// prog_gen.svh - self-checking random program generator for the core environment
//
// Writes machine code directly (no compiler needed). While it writes, it executes the
// program on its own copy of the reference model (rv_iss), so it knows every register
// value and every branch direction:
//   - a taken forward branch / jump skips space that is then filled with "dead" words
//     (random legal and illegal encodings): they are fetched on the wrong path only
//   - loops are written once and executed by the model until they exit
//   - exceptions run the (pre-written) trap handler in the model; the handler preserves
//     every register, so the generator's knowledge survives traps
//   - a register is "known" when its value does not depend on asynchronous events
//     (interrupt timing, counters, time); branches, jump targets and addresses only use
//     known registers, so the program behaves identically under interrupts, wait states,
//     debugger freezes and resets
// The scoreboard checks the core against an independent run of rv_iss; the generator
// only decides what the program contains.
//
// Program structure (layout in core_cfg.svh): init code at L_ENTRY (trap stack, mtvec,
// mie, all registers set), trap handler + vector table, the main code (snippets drawn by
// weight), the end (store 1 to TOHOST, then loop). Reset trampolines at 0x1000 / 0x2000.
// =============================================================================
class prog_gen;
  core_cfg   cfg;
  rv_iss     iss;
  bit [31:0] image  [bit [29:0]];
  bit        placed [bit [29:0]];
  bit        known  [32];
  bit        mknown [bit [29:0]];
  bit        known_snap [32];
  bit        in_trap;
  bit [31:0] emit_pc;
  int unsigned n_live, n_snippets;
  // interrupt triggers for the interrupt agent: raise <mask> when <pc> enters E
  bit [31:0] trig_pc [$];
  bit [ 2:0] trig_mask [$];
  int        snippet_count [string];

  function new(core_cfg c);
    cfg = c;
    iss = new();
  endfunction

  // ---------------------------------------------------------------------------
  // basic placement / execution
  // ---------------------------------------------------------------------------
  function void place(bit [31:0] a, bit [31:0] w);
    image[a[31:2]] = w;
    placed[a[31:2]] = 1'b1;
    iss.mem[a[31:2]] = w;
  endfunction
  function bit is_placed(bit [31:0] a);
    return placed.exists(a[31:2]);
  endfunction
  function bit in_handler(bit [31:0] a);
    return a >= L_HANDLER && a < L_MAIN_LO;
  endfunction
  function bit in_main(bit [31:0] a);
    return a >= L_MAIN_LO && a <= L_MAIN_HI;
  endfunction
  function bit volatile_csr(bit [11:0] a);
    return a inside {12'h300, 12'h341, 12'h342, 12'h343, 12'h344, 12'hC00, 12'hC80, 12'hB00, 12'hB80,
                     12'hC01, 12'hC81, 12'hC02, 12'hC82, 12'hB02, 12'hB82};
  endfunction
  function bit data_known(bit [31:0] a);
    return a >= L_DATA_LO && a <= L_DATA_HI + 3 && mknown.exists(a[31:2]) && mknown[a[31:2]];
  endfunction

  // execute one instruction in the model and update what is known
  function void step_track();
    iss_step_t r;
    bit [31:0] pc0;
    bit [ 6:0] op;
    bit        k;
    pc0 = iss.pc;
    iss.ext_val = 32'h0;
    iss.step(r);
    if (r.trap && !in_handler(pc0) && !in_trap) begin
      known_snap = known;
      in_trap = 1'b1;
    end
    if (in_trap) begin
      if (r.is_mret && in_handler(pc0)) begin
        known = known_snap;
        in_trap = 1'b0;
      end
      return;                                   // the handler restores every register
    end
    if (r.trap) return;
    op = r.instr[6:0];
    if (r.wr) begin
      case (op)
        OP_LUI, OP_AUIPC, OP_JAL, OP_JALR: k = 1'b1;
        OP_LD:  k = known[r.rs1] && data_known(r.mem_a);
        OP_SYS: k = !r.nondet && !volatile_csr(r.csr_a);
        default: k = (!r.uses_rs1 || known[r.rs1]) && (!r.uses_rs2 || known[r.rs2]);
      endcase
      known[r.rd] = k;
    end
    if (r.mem && r.mem_w && (r.mem_a >= L_DATA_LO && r.mem_a <= L_DATA_HI + 3))
      mknown[r.mem_a[31:2]] = data_known(r.mem_a) && known[r.rs2] &&
                              (r.mem_strb == 4'hF || mknown[r.mem_a[31:2]]);
    known[0] = 1'b1;
  endfunction

  // run the model until it reaches the next address to write; a forward jump over space
  // not written yet fills it with dead words
  function void run_to_emit();
    int unsigned guard = 0;
    while (iss.pc != emit_pc) begin
      if (iss.pc > emit_pc && emit_pc >= L_MAIN_LO && in_main(iss.pc) && !in_trap) begin
        while (emit_pc < iss.pc) begin
          if (!is_placed(emit_pc)) place(emit_pc, dead_word());
          emit_pc += 4;
        end
      end else
        step_track();
      if (++guard > 400000) begin
        $display("[PROG_GEN] model did not come back to 0x%08h (pc 0x%08h)", emit_pc, iss.pc);
        $fatal(1, "prog_gen: runaway program");
      end
    end
    // a pre-written word (self-modified slot, jump island) is executed, not overwritten
    while (is_placed(emit_pc) && iss.pc == emit_pc && in_main(emit_pc)) begin
      emit_pc += 4;
      while (iss.pc != emit_pc) begin
        step_track();
        if (++guard > 400000) $fatal(1, "prog_gen: runaway program (placed word)");
      end
    end
  endfunction

  function void emit(bit [31:0] w);
    place(emit_pc, w);
    emit_pc += 4;
    n_live++;
    run_to_emit();
  endfunction

  // ---------------------------------------------------------------------------
  // registers and values
  // ---------------------------------------------------------------------------
  function bit [4:0] rnd_reg(bit [31:0] avoid = 32'h1);
    bit [4:0] r;
    do r = $urandom_range(31, 1); while (avoid[r]);
    return r;
  endfunction
  function bit [4:0] rnd_dest(bit [31:0] avoid = 32'h1, int x0_pct = 8);
    if ($urandom_range(99, 0) < x0_pct) return 5'd0;
    return rnd_reg(avoid);
  endfunction
  function void set_reg(bit [4:0] r, bit [31:0] v);
    bit [19:0] hi;
    if (r == 5'd0) return;
    if ($signed(v) >= -2048 && $signed(v) <= 2047) emit(i_addi(r, 5'd0, v));
    else if (v[11:0] == 12'h000) emit(i_lui(r, v[31:12]));
    else begin
      hi = v[31:12] + v[11];
      emit(i_lui(r, hi));
      emit(i_addi(r, r, {{20{v[11]}}, v[11:0]}));
    end
  endfunction
  // a register that holds v (reused if one does), else r set to v
  function bit [4:0] reg_with(bit [31:0] v, bit [31:0] avoid = 32'h1);
    for (int i = 1; i < 32; i++)
      if (!avoid[i] && known[i] && iss.x[i] == v && $urandom_range(3, 0) != 0) return i;
    begin
      bit [4:0] r = rnd_reg(avoid);
      set_reg(r, v);
      return r;
    end
  endfunction

  typedef enum int {VC_ZERO, VC_ONE, VC_ALL1, VC_MAXPOS, VC_MINNEG, VC_POS, VC_NEG} vcls_e;
  function bit [31:0] vcls_value(int c);
    bit [31:0] r = $urandom();
    case (c)
      VC_ZERO:   return 32'h0;
      VC_ONE:    return 32'h1;
      VC_ALL1:   return 32'hFFFF_FFFF;
      VC_MAXPOS: return 32'h7FFF_FFFF;
      VC_MINNEG: return 32'h8000_0000;
      VC_POS:    begin r[31] = 0; if (r < 2 || r == 32'h7FFF_FFFF) r = 32'h0123_4567; return r; end
      default:   begin r[31] = 1; if (r == 32'hFFFF_FFFF || r == 32'h8000_0000) r = 32'hFEDC_BA98; return r; end
    endcase
  endfunction
  // 12-bit immediate classes: 0, 1, -1, 2047, -2048, positive, negative
  function int imm_value(int c);
    case (c)
      0: return 0;
      1: return 1;
      2: return -1;
      3: return 2047;
      4: return -2048;
      5: return $urandom_range(2046, 2);
      default: return -$urandom_range(2047, 2);
    endcase
  endfunction
  function bit [31:0] rnd_value();
    return vcls_value($urandom_range(6, 0));
  endfunction

  // two operands in a given signed / unsigned relation
  function void rel_values(int rel, output bit [31:0] a, output bit [31:0] b);
    bit [31:0] x = $urandom(), y = $urandom();
    case (rel)
      0: begin a = x; b = x; end                                         // equal
      1: begin x[31] = y[31]; if (x == y) y ^= 1; a = (x < y) ? x : y; b = (x < y) ? y : x; end  // < both
      2: begin x[31] = 1; y[31] = 0; a = x; b = y; end                    // < signed only
      3: begin x[31] = 0; y[31] = 1; a = x; b = y; end                    // < unsigned only
      default: begin x[31] = y[31]; if (x == y) y ^= 1; a = (x > y) ? x : y; b = (x > y) ? y : x; end
    endcase
  endfunction

  // ---------------------------------------------------------------------------
  // dead words (never executed on the right path; fetched / decoded on the wrong path):
  // every instruction class, illegal encodings and random words
  // ---------------------------------------------------------------------------
  function bit [31:0] dead_word();
    bit [31:0] w = $urandom();
    case ($urandom_range(19, 0))
      0: return I_ECALL;
      1: return I_EBREAK;
      2: return I_MRET;
      3: return I_WFI;
      4: return I_FENCE;
      5: return I_FENCEI;
      6: return 32'h0000_0000;
      7: return 32'hFFFF_FFFF;
      8: return i_sw($urandom_range(31, 1), $urandom_range(31, 0), $urandom_range(2047, 0));
      9: return i_lw($urandom_range(31, 1), $urandom_range(31, 0), $urandom_range(2047, 0));
      10: return i_csr(3'b001, $urandom_range(31, 0), 12'h305, $urandom_range(31, 0));
      11: return i_csr(3'b010, $urandom_range(31, 0), 12'h340, $urandom_range(31, 0));
      12: return i_jal($urandom_range(31, 0), 4 * $urandom_range(64, 1));
      13: return i_jalr($urandom_range(31, 0), $urandom_range(31, 0), $urandom_range(2047, 0));
      14: return enc_b(4 * $urandom_range(64, 1), $urandom_range(31, 0), $urandom_range(31, 0), 3'b000);
      15: return i_lui($urandom_range(31, 1), $urandom());
      16: return i_addi($urandom_range(31, 1), $urandom_range(31, 0), $urandom_range(2047, 0));
      17: return {w[31:7], OP_OP};
      default: return w;
    endcase
  endfunction

  // ---------------------------------------------------------------------------
  // fixed code: handler, vector table, trampolines, init, end
  // ---------------------------------------------------------------------------
  function void write_handler();
    bit [31:0] h [$];
    int i_irq, i_exc, i_chk, i_ret, i_jexc, i_jchk1, i_jchk2, i_bnest, i_bmret;
    bit [31:0] a;
    // entry: x31 <-> mscratch (trap stack), save x1..x4, user x31, mstatus
    h.push_back(i_csr(3'b001, 5'd31, 12'h340, 5'd31));     // csrrw x31, mscratch, x31
    h.push_back(i_addi(5'd31, 5'd31, -64));
    h.push_back(i_sw(5'd1, 5'd31, 0));
    h.push_back(i_sw(5'd2, 5'd31, 4));
    h.push_back(i_sw(5'd3, 5'd31, 8));
    h.push_back(i_sw(5'd4, 5'd31, 12));
    h.push_back(i_csrr(5'd1, 12'h340));                    // user x31
    h.push_back(i_sw(5'd1, 5'd31, 16));
    h.push_back(i_csrw(12'h340, 5'd31));                   // nested traps use the next frame
    h.push_back(i_csrr(5'd1, 12'h300));
    h.push_back(i_sw(5'd1, 5'd31, 28));
    h.push_back(i_csrr(5'd2, 12'h342));                    // mcause
    h.push_back(i_csrr(5'd3, 12'h341));                    // mepc
    i_irq = h.size(); h.push_back(0);                      // blt x2, x0, IRQ
    h.push_back(i_addi(5'd4, 5'd0, 1));
    i_jexc = h.size(); h.push_back(0);                     // bne x2, x4, EXC
    // cause 1 (fetch fault): resume where the program asked
    h.push_back(i_lui(5'd4, L_RESUME[31:12] + L_RESUME[11]));
    h.push_back(i_lw(5'd3, 5'd4, {{20{L_RESUME[11]}}, L_RESUME[11:0]}));
    i_jchk1 = h.size(); h.push_back(0);                    // jal x0, CHK
    // other exceptions: continue after the instruction
    i_exc = h.size();
    h.push_back(i_addi(5'd3, 5'd3, 4));
    i_jchk2 = h.size(); h.push_back(0);                    // jal x0, CHK
    // interrupt: acknowledge (1 << cause to IRQ_ACK), optional nesting window
    begin
      int i_irq_start = h.size();
      h.push_back(enc_i(31, 5'd2, 3'b111, 5'd2, OP_IMM));   // andi x2, x2, 31
      h.push_back(i_addi(5'd4, 5'd0, 1));
      h.push_back(enc_r(7'h00, 5'd2, 5'd4, 3'b001, 5'd4, OP_OP));   // sll x4, x4, x2
      h.push_back(i_lui(5'd1, L_IRQ_ACK[31:12] + L_IRQ_ACK[11]));
      h.push_back(i_sw(5'd4, 5'd1, {{20{L_IRQ_ACK[11]}}, L_IRQ_ACK[11:0]}));
      h.push_back(i_lui(5'd4, L_NEST_FLAG[31:12] + L_NEST_FLAG[11]));
      h.push_back(i_lw(5'd4, 5'd4, {{20{L_NEST_FLAG[11]}}, L_NEST_FLAG[11:0]}));
      i_bnest = h.size(); h.push_back(0);                  // beq x4, x0, CHK
      h.push_back(i_csrsi(12'h300, 5'd8));                 // nested interrupts may come here
      h.push_back(I_EBREAK);                               // an exception inside the handler
      h.push_back(I_NOP); h.push_back(I_NOP); h.push_back(I_NOP);
      h.push_back(i_csrci(12'h300, 5'd8));
      h[i_irq] = enc_b(4 * (i_irq_start - i_irq), 5'd0, 5'd2, 3'b100);   // blt x2, x0
    end
    // CHK: the return address holds an mret (an interrupt on that mret, or an exception
    // right before it): continue where the mret would have gone (L_MRET_SLOT). Returning
    // to that mret would loop: the trap has overwritten the mepc it was going to use.
    i_chk = h.size();
    h.push_back(i_lw(5'd4, 5'd3, 0));
    h.push_back(i_lui(5'd1, I_MRET[31:12] + I_MRET[11]));
    h.push_back(i_addi(5'd1, 5'd1, {{20{I_MRET[11]}}, I_MRET[11:0]}));
    i_bmret = h.size(); h.push_back(0);                    // bne x4, x1, RET
    h.push_back(i_lui(5'd4, L_MRET_SLOT[31:12] + L_MRET_SLOT[11]));
    h.push_back(i_lw(5'd3, 5'd4, {{20{L_MRET_SLOT[11]}}, L_MRET_SLOT[11:0]}));
    // RET
    i_ret = h.size();
    h.push_back(i_csrw(12'h341, 5'd3));
    h.push_back(i_lw(5'd1, 5'd31, 28));
    h.push_back(i_csrw(12'h300, 5'd1));
    h.push_back(i_addi(5'd2, 5'd31, 64));
    h.push_back(i_csrw(12'h340, 5'd2));
    h.push_back(i_lw(5'd1, 5'd31, 0));
    h.push_back(i_lw(5'd2, 5'd31, 4));
    h.push_back(i_lw(5'd3, 5'd31, 8));
    h.push_back(i_lw(5'd4, 5'd31, 12));
    h.push_back(i_lw(5'd31, 5'd31, 16));
    h.push_back(I_MRET);
    // branch / jump offsets
    h[i_jexc]  = enc_b(4 * (i_exc - i_jexc), 5'd4, 5'd2, 3'b001);        // bne x2, x4
    h[i_jchk1] = i_jal(5'd0, 4 * (i_chk - i_jchk1));
    h[i_jchk2] = i_jal(5'd0, 4 * (i_chk - i_jchk2));
    h[i_bnest] = enc_b(4 * (i_chk - i_bnest), 5'd0, 5'd4, 3'b000);       // beq x4, x0
    h[i_bmret] = enc_b(4 * (i_ret - i_bmret), 5'd1, 5'd4, 3'b001);       // bne x4, x1
    a = L_HANDLER;
    foreach (h[k]) begin place(a, h[k]); a += 4; end
    if (a > L_HANDLER_E) $fatal(1, "prog_gen: handler too long");
    // vector table: every entry jumps to the handler
    for (int c = 0; c < 16; c++) place(L_VTABLE + 4 * c, i_jal(5'd0, L_HANDLER - (L_VTABLE + 4 * c)));
  endfunction

  function void write_fixed();
    // reset trampolines (boot ROM vector, "other" vector) and the x0-based JALR landing pad
    place(L_TRAMP_ROM,     i_lui(5'd1, L_ENTRY[31:12]));
    place(L_TRAMP_ROM + 4, i_jalr(5'd0, 5'd1, 0));
    place(L_TRAMP_OTH,     i_lui(5'd1, L_ENTRY[31:12]));
    place(L_TRAMP_OTH + 4, i_jalr(5'd0, 5'd1, 0));
    place(L_LOWPAD,        i_jalr(5'd0, 5'd5, 0));
    // wrong-path pad: return through x5; the fetch after it hits the fetch ERROR window
    place(L_PAD,           i_jalr(5'd0, 5'd5, 0));
    // data region and instruction-RAM scratch
    for (bit [31:0] a = L_DATA_LO; a <= L_DATA_HI; a += 4) begin
      place(a, rnd_value());
      mknown[a[31:2]] = 1'b1;
    end
    for (bit [31:0] a = L_ISCR_LO; a <= L_ISCR_HI; a += 4) place(a, $urandom());
    place(L_NEST_FLAG, {31'd0, cfg.nesting});
    place(L_RESUME, 32'h0);
    place(L_MRET_SLOT, 32'h0);
    place(L_IRQ_ACK, 32'h0);
    place(L_TOHOST, 32'h0);
  endfunction

  function void write_init();
    bit [31:0] mtv;
    emit_pc = L_ENTRY;
    iss.reset(L_ENTRY);
    for (int i = 0; i < 32; i++) known[i] = (i == 0);
    set_reg(5'd1, L_STACK_TOP);
    emit(i_csrw(12'h340, 5'd1));
    mtv = ($urandom_range(99, 0) < cfg.vectored_pct) ? (L_VTABLE | 32'h1) : L_HANDLER;
    set_reg(5'd1, mtv);
    emit(i_csrw(12'h305, 5'd1));
    if (cfg.irq_en) begin
      set_reg(5'd1, 32'h888);
      emit(i_csrw(12'h304, 5'd1));
    end
    for (int r = 1; r < 32; r++) set_reg(r, rnd_value());
    // to the main code (not executed here: the main code starts at L_MAIN_LO)
    emit_jump_to(L_MAIN_LO);
  endfunction

  function void emit_jump_to(bit [31:0] t);
    place(emit_pc, i_jal(5'd0, t - emit_pc));
    emit_pc = t;
    run_to_emit_jump();
  endfunction
  function void run_to_emit_jump();
    int unsigned guard = 0;
    while (iss.pc != emit_pc) begin
      step_track();
      if (++guard > 1000) $fatal(1, "prog_gen: init jump");
    end
  endfunction

  function void write_end();
    set_reg(5'd1, L_TOHOST);
    set_reg(5'd2, 32'h1);
    emit(i_sw(5'd2, 5'd1, 0));
    place(emit_pc, i_jal(5'd0, 0));                 // stay here
  endfunction

  // ---------------------------------------------------------------------------
  // snippets
  // ---------------------------------------------------------------------------
  // an interrupt trigger for the next "main" instruction of a snippet (sn_irq_on)
  bit        trig_next;
  bit [ 2:0] trig_next_mask;

  function void count(string s);
    if (!snippet_count.exists(s)) snippet_count[s] = 0;
    snippet_count[s]++;
  endfunction

  // the instruction a snippet is about (an interrupt trigger, if armed, is placed on it)
  function void emit_main(bit [31:0] w);
    if (trig_next) begin
      trig_pc.push_back(emit_pc);
      trig_mask.push_back(trig_next_mask);
      trig_next = 1'b0;
    end
    emit(w);
  endfunction

  // always exactly two instructions (for addresses of later points in the code)
  function void set_reg2(bit [4:0] r, bit [31:0] v);
    bit [19:0] hi;
    hi = v[31:12] + v[11];
    emit(i_lui(r, hi));
    emit(i_addi(r, r, {{20{v[11]}}, v[11:0]}));
  endfunction

  // R-type with chosen operand classes
  function void sn_alu_r();
    bit [2:0] f3s [10] = '{0, 0, 1, 2, 3, 4, 5, 5, 6, 7};
    bit [6:0] f7s [10] = '{7'h00, 7'h20, 7'h00, 7'h00, 7'h00, 7'h00, 7'h00, 7'h20, 7'h00, 7'h00};
    int k = $urandom_range(9, 0);
    bit [4:0] a, b, d;
    a = ($urandom_range(9, 0) == 0) ? 5'd0 : reg_with(vcls_value($urandom_range(6, 0)));
    b = reg_with(vcls_value($urandom_range(6, 0)), 32'h1 | (32'h1 << a));
    if ($urandom_range(3, 0) == 0) b = a;                 // the same register twice
    d = rnd_dest();
    emit_main(enc_r(f7s[k], b, a, f3s[k], d, OP_OP));
    count("alu_r");
  endfunction

  function void sn_alu_i();
    bit [2:0] f3s [6] = '{0, 2, 3, 4, 6, 7};
    bit [4:0] a, d;
    a = ($urandom_range(9, 0) == 0) ? 5'd0 : reg_with(vcls_value($urandom_range(6, 0)));
    d = rnd_dest();
    emit_main(enc_i(imm_value($urandom_range(6, 0)), a, f3s[$urandom_range(5, 0)], d, OP_IMM));
    count("alu_i");
  endfunction

  function void sn_shift();
    bit [4:0]  amts [3] = '{0, 1, 31};
    bit [4:0]  a, b, d, sh;
    bit [31:0] v, amt;
    int        k = $urandom_range(5, 0);
    sh = ($urandom_range(3, 0) == 3) ? $urandom_range(30, 2) : amts[$urandom_range(2, 0)];
    v = $urandom();
    v[31] = $urandom_range(1, 0);
    a = reg_with(v);
    d = rnd_dest();
    case (k)
      0: emit_main(enc_i({7'h00, sh}, a, 3'b001, d, OP_IMM));             // slli
      1: emit_main(enc_i({7'h00, sh}, a, 3'b101, d, OP_IMM));             // srli
      2: emit_main(enc_i({7'h20, sh}, a, 3'b101, d, OP_IMM));             // srai
      default: begin
        amt = (($urandom_range(1, 0) == 1) ? ($urandom() & 32'hFFFF_FFE0) : 32'h0) | sh;   // >= 32 too
        b = reg_with(amt, 32'h1 | (32'h1 << a));
        case (k)
          3: emit_main(enc_r(7'h00, b, a, 3'b001, d, OP_OP));             // sll
          4: emit_main(enc_r(7'h00, b, a, 3'b101, d, OP_OP));             // srl
          default: emit_main(enc_r(7'h20, b, a, 3'b101, d, OP_OP));       // sra
        endcase
      end
    endcase
    count("shift");
  endfunction

  function void sn_upper();
    bit [19:0] imms [4] = '{20'h00000, 20'hFFFFF, 20'h80000, 20'h12345};
    bit [19:0] im;
    im = ($urandom_range(3, 0) == 0) ? 20'($urandom()) : imms[$urandom_range(3, 0)];
    if ($urandom_range(1, 0) == 1) emit_main(i_lui(rnd_dest(), im));
    else                           emit_main(i_auipc(rnd_dest(), im));
    count("upper");
  endfunction

  // load / store: size, sign, alignment, offset class; data region, instruction-RAM
  // scratch, or the data ERROR window (fault)
  function void ldst(bit store, int sz, bit uns, bit misalign, bit fault);
    int        imm;
    bit [31:0] ea, base;
    bit [ 4:0] rb, rs, rd;
    imm = imm_value($urandom_range(6, 0));
    if (fault)                          ea = $urandom_range(L_DERR_HI, L_DERR_LO);
    else if ($urandom_range(5, 0) == 0) ea = $urandom_range(L_ISCR_HI, L_ISCR_LO);
    else                                ea = $urandom_range(L_DATA_HI, L_DATA_LO);
    case (sz)
      1:       ea[0] = misalign;
      2:       ea[1:0] = misalign ? 2'($urandom_range(3, 1)) : 2'b00;
      default: ;
    endcase
    base = ea - imm;
    rb = reg_with(base);
    if (store) begin
      rs = ($urandom_range(9, 0) == 0) ? 5'd0 : reg_with(rnd_value(), 32'h1 | (32'h1 << rb));
      if ($urandom_range(5, 0) == 0) rs = rb;
      emit_main(enc_s(imm, rs, rb, 3'(sz)));
    end else begin
      rd = rnd_dest();
      emit_main(enc_i(imm, rb, {uns, 2'(sz)}, rd, OP_LD));
    end
  endfunction

  function void sn_load();
    int sz = $urandom_range(2, 0);
    ldst(1'b0, sz, (sz < 2) ? 1'($urandom_range(1, 0)) : 1'b0, 1'b0, 1'b0);
    count("load");
  endfunction
  function void sn_store();
    ldst(1'b1, $urandom_range(2, 0), 1'b0, 1'b0, 1'b0);
    count("store");
  endfunction

  // forward conditional branch, operands in a chosen signed / unsigned relation
  function void sn_branch(bit far = 0);
    bit [2:0]  f3s [6] = '{3'b000, 3'b001, 3'b100, 3'b101, 3'b110, 3'b111};
    bit [31:0] va, vb;
    bit [ 4:0] a, b;
    int        off;
    rel_values($urandom_range(4, 0), va, vb);
    a = reg_with(va);
    b = reg_with(vb, 32'h1 | (32'h1 << a));
    if ($urandom_range(7, 0) == 0) a = 5'd0;               // rs1 = x0
    if (far) off = ($urandom_range(1, 0) == 1) ? 4092 : 4 * $urandom_range(1000, 520);
    else     off = ($urandom_range(3, 0) == 0) ? 4 * $urandom_range(120, 17) : 4 * $urandom_range(6, 2);
    emit_main(enc_b(off, b, a, f3s[$urandom_range(5, 0)]));
    count(far ? "branch_far" : "branch");
  endfunction

  // backward branch: a loop (n passes for bne / blt / bltu, two passes for beq / bge / bgeu)
  function void sn_loop(int body_len = -1);
    bit [31:0] L, avoid;
    bit [ 4:0] rc;
    int        kind, n;
    kind = $urandom_range(5, 0);
    rc = rnd_reg();
    avoid = 32'h1 | (32'h1 << rc);
    n = $urandom_range(3, 2);
    if (body_len < 0) body_len = ($urandom_range(3, 0) == 0) ? $urandom_range(60, 20) : $urandom_range(6, 1);
    set_reg(rc, (kind < 3) ? n : 1);
    L = emit_pc;
    for (int i = 0; i < body_len; i++)
      emit(enc_r(7'h00, rnd_reg(avoid), rnd_reg(avoid), 3'($urandom_range(7, 0)), rnd_reg(avoid), OP_OP));
    emit(i_addi(rc, rc, -1));
    case (kind)
      0: emit(enc_b(L - emit_pc, 5'd0, rc, 3'b001));       // bne  rc, x0
      1: emit(enc_b(L - emit_pc, rc, 5'd0, 3'b100));       // blt  x0, rc
      2: emit(enc_b(L - emit_pc, rc, 5'd0, 3'b110));       // bltu x0, rc
      3: emit(enc_b(L - emit_pc, 5'd0, rc, 3'b000));       // beq  rc, x0
      4: emit(enc_b(L - emit_pc, 5'd0, rc, 3'b101));       // bge  rc, x0
      default: emit(enc_b(L - emit_pc, rc, 5'd0, 3'b111)); // bgeu x0, rc
    endcase
    count(body_len > 500 ? "loop_far" : "loop");
  endfunction

  // forward JAL (near / mid / far) or backward JAL to a pre-written island
  function void sn_jal(int far_kind = 0);       // 0 any, 1 forward far, 2 backward far
    bit [31:0] isl, cont, last;
    int        k, fill, off;
    bit [ 4:0] d;
    d = rnd_dest(32'h1, 25);
    if (far_kind == 1 || (far_kind == 0 && $urandom_range(1, 0) == 1)) begin
      if (far_kind == 1) off = 4 * $urandom_range(800, 520);
      else off = ($urandom_range(2, 0) == 0) ? 4 * $urandom_range(100, 17) : 4 * $urandom_range(5, 2);
      emit_main(i_jal(d, off));
      count(far_kind == 1 ? "jal_far" : "jal_fwd");
      return;
    end
    // island: k instructions and a jump to the continuation (patched before the JAL back)
    k = $urandom_range(3, 1);
    isl = emit_pc + 4;
    for (int i = 0; i < k; i++) place(isl + 4 * i, i_addi(rnd_reg(), 5'd0, $urandom_range(2047, 0)));
    last = isl + 4 * k;
    place(last, I_NOP);
    emit(i_jal(5'd0, last + 4 - emit_pc));                  // over the island
    if (far_kind == 2)                    fill = $urandom_range(560, 520);
    else if ($urandom_range(1, 0) == 1)  fill = $urandom_range(80, 20);
    else                                 fill = 0;
    for (int i = 0; i < fill; i++) emit(i_addi(rnd_reg(), rnd_reg(), $urandom_range(2047, 0)));
    cont = emit_pc + 4;
    place(last, i_jal(5'd0, cont - last));
    emit_main(i_jal(d, isl - emit_pc));                     // backward
    count(far_kind == 2 ? "jal_back_far" : "jal_back");
  endfunction

  // JALR: immediate class, odd sum (bit 0 cleared), forward target, link / no link; x0 base
  function void sn_jalr();
    bit [31:0] tgt, base, jpc;
    bit [ 4:0] rb, d;
    int        imm, skip;
    bit        odd;
    d = rnd_dest(32'h1, 25);
    if ($urandom_range(9, 0) == 0) begin
      // rs1 = x0: lands on L_LOWPAD, which returns through x5
      set_reg2(5'd5, emit_pc + 12);
      emit_main(i_jalr(d, 5'd0, L_LOWPAD));
      count("jalr_x0");
      return;
    end
    imm  = imm_value($urandom_range(6, 0));
    skip = $urandom_range(4, 0);
    odd  = ($urandom_range(3, 0) == 0);
    rb   = rnd_reg();
    jpc  = emit_pc + 8;                                     // after set_reg2
    tgt  = jpc + 4 + 4 * skip;
    base = tgt - imm + odd;
    set_reg2(rb, base);
    emit_main(i_jalr(d, rb, imm));
    count("jalr");
  endfunction

  // CSR access: any CSR (implemented, unimplemented, read-only by reading) x operation x source
  function void sn_csr();
    bit [11:0] safe [22] = '{12'h300, 12'h301, 12'h304, 12'h306, 12'h320, 12'h341, 12'h342, 12'h343,
                             12'h344, 12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hC00, 12'hC80, 12'hC01,
                             12'hC81, 12'hC02, 12'hC82, 12'hB00, 12'hB02, 12'h7C0};
    bit [11:0] c;
    bit [ 2:0] f3;
    bit [ 4:0] s, d;
    bit [31:0] v;
    c = safe[$urandom_range(21, 0)];
    f3[2]   = $urandom_range(1, 0);
    f3[1:0] = $urandom_range(3, 1);
    d = rnd_dest(32'h1, 15);
    case ($urandom_range(2, 0))
      0: v = 32'h0;
      1: v = 32'hFFFF_FFFF;
      default: v = rnd_value();
    endcase
    if (c[11:10] == 2'b11) begin              // read-only CSR: read forms only (writes: sn_exc)
      f3[1:0] = ($urandom_range(1, 0) == 1) ? 2'b10 : 2'b11;
      s = 5'd0;
    end else if (f3[2]) s = ($urandom_range(5, 0) == 0) ? 5'd0 : v[4:0];
    else                s = ($urandom_range(5, 0) == 0) ? 5'd0 : reg_with(v);
    emit_main(i_csr(f3, d, c, s));
    // read the CSR right after the write (CSR read-after-write in M)
    if (c[11:10] != 2'b11 && $urandom_range(2, 0) == 0) emit(i_csrr(rnd_reg(), c));
    count("csr");
  endfunction

  // mscratch / mtvec written with corner values, then restored, with MIE held off
  function void sn_csr_prot();
    bit [11:0] c;
    bit [ 4:0] rt, rs, rv;
    bit [31:0] v, alt;
    c  = ($urandom_range(1, 0) == 1) ? 12'h340 : 12'h305;
    rt = rnd_reg();
    rs = rnd_reg(32'h1 | (32'h1 << rt));
    emit(i_csr(3'b111, rt, 12'h300, 5'd8));                 // csrrci rt, mstatus, MIE (save)
    alt = (iss.mtvec[1:0] == 2'b01) ? L_HANDLER : (L_VTABLE | 32'h1);
    case ($urandom_range(3, 0))
      0: v = 32'h0;
      1: v = 32'hFFFF_FFFF;
      2: v = (c == 12'h305) ? alt : rnd_value();
      default: v = rnd_value();
    endcase
    rv = reg_with(v, 32'h1 | (32'h1 << rt) | (32'h1 << rs));
    emit(i_csr(3'b001, rs, c, rv));                         // csrrw rs, csr, rv
    if ($urandom_range(1, 0) == 1) emit(i_csrr(rnd_reg(32'h1 | (32'h1 << rt) | (32'h1 << rs)), c));
    if (c == 12'h305 && v == alt) begin
      emit(I_ECALL);                                        // the new mtvec is used at once
      count("mtvec_then_ecall");
    end
    emit(i_csr(3'b001, 5'd0, c, rs));                       // restore
    emit(i_csr(3'b010, 5'd0, 12'h300, rt));                 // csrs mstatus, rt (MIE back)
    count("csr_prot");
  endfunction

  // synchronous exceptions (the handler continues at mepc + 4)
  function void sn_exc();
    bit [31:0] ill [10] = '{32'h0000_0000, 32'hFFFF_FFFF, 32'h0000_4501, 32'h02B5_0533, 32'h0000_3003,
                            32'h0000_200F, 32'h1020_0073, 32'h0000_4073, 32'h0000_000B, 32'h4000_1013};
    bit [11:0] ro [11] = '{12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hC00, 12'hC80, 12'hC01, 12'hC81,
                           12'hC02, 12'hC82, 12'hC03};
    bit [2:0]  f3;
    bit [4:0]  rb;
    int        sz;
    case ($urandom_range(8, 0))
      0: begin emit_main(I_ECALL); count("ecall"); end
      1: begin emit_main(I_EBREAK); count("ebreak"); end
      4: begin                                              // write to a read-only CSR
        f3[2]   = $urandom_range(1, 0);
        f3[1:0] = $urandom_range(3, 1);
        emit_main(i_csr(f3, rnd_dest(), ro[$urandom_range(10, 0)],
                        (f3[1:0] == 2'b01) ? 5'($urandom_range(31, 0)) : 5'($urandom_range(31, 1))));
        count("csr_ro_write");
      end
      5: begin                                              // misaligned load
        sz = $urandom_range(2, 1);
        ldst(1'b0, sz, (sz == 1) ? 1'($urandom_range(1, 0)) : 1'b0, 1'b1, 1'b0);
        count("load_misaligned");
      end
      6: begin ldst(1'b1, $urandom_range(2, 1), 1'b0, 1'b1, 1'b0); count("store_misaligned"); end
      7: begin                                              // misaligned target (cause 0)
        case ($urandom_range(2, 0))
          0: emit_main(i_jal(rnd_dest(), 4 * $urandom_range(4, 1) + 2));
          1: begin
            rb = rnd_reg();
            set_reg2(rb, emit_pc + 32'h22);
            emit_main(i_jalr(rnd_dest(), rb, 0));
          end
          default: emit_main(enc_b(4 * $urandom_range(4, 1) + 2, 5'd0, 5'd0, 3'b000));  // beq x0, x0
        endcase
        count("target_misaligned");
      end
      default: begin emit_main(ill[$urandom_range(9, 0)]); count("illegal"); end
    endcase
  endfunction

  // access faults (AHB ERROR): data ERROR window; fetch ERROR window (resume via L_RESUME);
  // wrong-path fetch into the fetch ERROR window (no trap)
  function void sn_fault();
    bit [4:0]  ra, rv, rj;
    bit [31:0] start;
    case ($urandom_range(3, 0))
      0: begin
        int sz = $urandom_range(2, 0);
        ldst(1'b0, sz, (sz < 2) ? 1'($urandom_range(1, 0)) : 1'b0, 1'b0, 1'b1);
        count("load_fault");
      end
      1: begin ldst(1'b1, $urandom_range(2, 0), 1'b0, 1'b0, 1'b1); count("store_fault"); end
      2: begin
        ra = rnd_reg();
        rj = rnd_reg(32'h1 | (32'h1 << ra));
        rv = rnd_reg(32'h1 | (32'h1 << ra) | (32'h1 << rj));
        start = emit_pc;
        set_reg2(ra, L_RESUME);
        set_reg2(rj, $urandom_range(L_FERR_HI, L_FERR_LO) & ~32'h3);
        set_reg2(rv, start + 4 * 8);                        // continuation after the jalr
        emit(i_sw(rv, ra, 0));
        emit_main(i_jalr(5'd0, rj, 0));
        count("fetch_fault");
      end
      default: begin
        start = emit_pc;
        set_reg2(5'd5, start + 12);
        emit_main(i_jal(5'd0, L_PAD - emit_pc));
        count("wrong_path_fetch_fault");
      end
    endcase
  endfunction

  function void sn_fence();
    if ($urandom_range(1, 0) == 1) begin emit_main(I_FENCE); count("fence"); end
    else begin emit_main(I_FENCEI); count("fence_i"); end
  endfunction

  // self-modifying code: store a new instruction just after a FENCE.I and run it there
  function void sn_smc();
    bit [4:0]  ra, rw, rx;
    bit [31:0] slot, neww, oldw, start;
    ra = rnd_reg();
    rw = rnd_reg(32'h1 | (32'h1 << ra));
    rx = rnd_reg(32'h1 | (32'h1 << ra) | (32'h1 << rw));
    neww = i_addi(rx, 5'd0, $urandom_range(2047, 1));
    oldw = i_addi(rx, 5'd0, 0);
    start = emit_pc;
    slot = start + 4 * (1 + 2 + 2);                         // auipc, set_reg2, sw, fence.i
    place(slot, oldw);
    emit(i_auipc(ra, 20'h0));
    set_reg2(rw, neww);
    emit(i_sw(rw, ra, slot - start));
    emit_main(I_FENCEI);
    count("smc");
  endfunction

  function void sn_wfi();
    emit_main(I_WFI);
    count("wfi");
  endfunction

  // mret outside the handler (mepc = the instruction after the mret), with MIE held off
  // until just before the mret (an interrupt in between would overwrite mepc). Variants:
  //   - an instruction X of any non-trapping class right before the mret (pair X -> mret)
  //   - X = ECALL: the exception squashes the mret in E; the handler continues at
  //     L_MRET_SLOT (see write_handler)
  //   - with interrupts on: MIE set right before the mret and a request raised when the
  //     mret enters E: the interrupt is taken on the mret (handler: L_MRET_SLOT)
  //   - a load-use pair right after the mret (in E / D when the mret redirects)
  function void sn_mret_x(int xk, bit trig, bit lu);
    bit [4:0]  r, rs, rb, rx;
    bit [31:0] start, cont, ea;
    int        nx;
    r  = rnd_reg();
    rs = rnd_reg(32'h1 | (32'h1 << r));
    rb = rnd_reg(32'h1 | (32'h1 << r) | (32'h1 << rs));
    rx = rnd_reg(32'h1 | (32'h1 << r) | (32'h1 << rs) | (32'h1 << rb));
    trig = trig && cfg.irq_triggers && cfg.irq_en;
    if (xk == 10) trig = 1'b0;                              // the ecall must be right before the mret
    ea = $urandom_range(L_DATA_HI - 32'h10, L_DATA_LO) & ~32'h3;
    // layout: csrci (1), set rb (2), set r (2), csrw mepc (1), set rs (2), sw slot (1), X (1),
    //         [csrsi (1)], mret
    start = emit_pc;
    nx = 1 + 2 + 2 + 1 + 2 + 1 + 1 + (trig ? 1 : 0);
    cont = start + 4 * (nx + 1);
    emit(i_csrci(12'h300, 5'd8));
    set_reg2(rb, (xk == 9) ? (start + 4 * 9) : ea);         // X = jalr: its own address; else data
    set_reg2(r, cont);
    emit(i_csrw(12'h341, r));
    set_reg2(rs, L_MRET_SLOT);
    emit(i_sw(r, rs, 0));
    // X = ECALL: the mret is written first, so that the model running the handler sees it
    // (the handler then continues at L_MRET_SLOT = cont, as the core will)
    if (xk == 10) place(start + 4 * 10, I_MRET);
    case (xk)                                               // X (at start + 4 * 9)
      0: emit(enc_r(7'h00, rnd_reg(), rnd_reg(), 3'b000, rx, OP_OP));
      1: emit(i_addi(rx, rnd_reg(), 5));
      2: emit(i_lui(rx, 20'h12345));
      3: emit(i_lw(rx, rb, 0));
      4: emit(i_sw(rx, rb, 0));
      5: emit(enc_b(8, 5'd0, 5'd0, 3'b001));                // bne x0, x0: not taken
      6: emit(i_jal(5'd0, 4));
      7: emit(I_FENCE);
      8: emit(I_WFI);
      9: emit(i_jalr(5'd0, rb, 4));                         // to the next instruction
      10: emit(I_ECALL);                                    // squashes the mret (handler: slot)
      default: emit(i_csrr(rx, 12'h306));
    endcase
    if (trig) emit(i_csrsi(12'h300, 5'd8));
    if (trig) begin trig_pc.push_back(emit_pc); trig_mask.push_back(3'(1 << $urandom_range(2, 0))); end
    if (xk != 10) emit(I_MRET);
    if (lu) begin                                           // load-use pair right behind the mret
      emit(i_lw(rx, rb, 0));
      emit(enc_r(7'h00, rx, rx, 3'b000, rnd_reg(32'h1 | (32'h1 << rb)), OP_OP));
    end
    count(trig ? "mret_irq" : (xk == 10) ? "mret_after_ecall" : "mret");
  endfunction

  function void sn_mret();
    sn_mret_x($urandom_range(11, 0), $urandom_range(1, 0), $urandom_range(2, 0) == 0);
  endfunction

  // interrupt window: MIE on for a few instructions
  function void sn_irq_win();
    emit(i_csrsi(12'h300, 5'd8));
    repeat ($urandom_range(12, 3)) begin
      case ($urandom_range(3, 0))
        0: sn_load();
        1: sn_store();
        2: sn_branch();
        default: sn_alu_r();
      endcase
    end
    emit(i_csrci(12'h300, 5'd8));
    count("irq_window");
  endfunction

  // interrupt raised when a chosen instruction enters E (taken on that instruction)
  function void sn_irq_on();
    emit(i_csrsi(12'h300, 5'd8));
    trig_next = 1'b1;
    trig_next_mask = $urandom_range(7, 1);
    case ($urandom_range(11, 0))
      0: sn_load();
      1: sn_store();
      2: sn_branch();
      3: sn_alu_i();
      4: sn_upper();
      5: emit_main(i_jal(5'd0, 8));
      6: sn_jalr();
      7: sn_csr();
      8: emit_main(I_WFI);
      9: emit_main(I_FENCE);
      10: sn_exc();
      default: sn_alu_r();
    endcase
    trig_next = 1'b0;
    emit(I_NOP);
    emit(I_NOP);
    emit(i_csrci(12'h300, 5'd8));
    count("irq_on_instr");
  endfunction

  // data hazards: producer -> consumer at distance 1 / 2 / 3.
  //   producers: ALU, ALU-imm, load, CSR read, JAL link, LUI / AUIPC, the same register
  //              written twice (M over W), x0 producers + false dependencies
  //   consumers: ALU rs1 / rs2 / both, ALU-imm, store data, store base, store data = base,
  //              load base, branch (one / both operands), JALR base, CSR source
  // A consumer that needs an address gets it from the producer: an ALU copy, ALU-imm,
  // a pointer stored and loaded back, mcounteren (a free CSR used as a scratch register),
  // JAL / AUIPC (code addresses, for JALR).
  function void sn_hazard_x(int prod, int cons, int gap);
    bit [4:0]  p, q, t, d;
    bit [31:0] ea, avoid, v, start, cont;
    int        pre;
    bit        need_data, need_code;
    p = rnd_reg();
    avoid = 32'h1 | (32'h1 << p);
    q = rnd_reg(avoid);
    t = rnd_reg(avoid | (32'h1 << q));
    avoid = avoid | (32'h1 << q) | (32'h1 << t);
    need_data = (cons inside {5, 6, 10});                   // store base / load base / sw p,0(p)
    need_code = (cons == 8);                                // jalr base
    ea = $urandom_range(L_DATA_HI - 32'h40, L_DATA_LO) & ~32'h3;
    if (prod == 7) begin                                    // x0 producer, false dependency
      t = reg_with(ea, 32'h1 | (32'h1 << p));
      emit(i_lw(5'd0, t, 0));
      emit(enc_r(7'h00, 5'd0, 5'd0, 3'b000, rnd_reg(), OP_OP));
      emit(i_lw(p, t, 4));
      v = $urandom();
      v[7:3] = p;                                           // instr[19:15] of LUI / AUIPC = p
      if ($urandom_range(1, 0) == 1) emit(i_lui(rnd_reg(32'h1 | (32'h1 << p)), v[19:0]));
      else                           emit(i_auipc(rnd_reg(32'h1 | (32'h1 << p)), v[19:0]));
      count("hazard_x0_falsedep");
      return;
    end
    if (need_code) begin
      // fixed layout, so the jump target (the instruction after the jalr) is known
      start = emit_pc;
      case (prod)
        0, 1, 6: pre = 3;
        2:       pre = 6;
        3:       pre = 4;
        default: pre = 1;
      endcase
      cont = start + 4 * (pre + gap + 1);
      case (prod)
        0: begin set_reg2(q, cont); emit(enc_r(7'h00, 5'd0, q, 3'b000, p, OP_OP)); end
        1, 6: begin set_reg2(q, cont - 8); emit(i_addi(p, q, 8)); end
        2: begin set_reg2(q, cont); set_reg2(t, ea); emit(i_sw(q, t, 0)); emit(i_lw(p, t, 0)); end
        3: begin set_reg2(q, cont); emit(i_csrw(12'h306, q)); emit(i_csrr(p, 12'h306)); end
        4: emit(i_jal(p, 4));                               // p = start + 4
        default: emit(i_auipc(p, 20'h0));                   // p = start
      endcase
      for (int i = 0; i < gap; i++) emit(i_addi(rnd_reg(avoid), 5'd0, i + 1));
      emit(i_jalr(rnd_dest(avoid, 30), p, cont - iss.x[p]));
      count("hazard_jalr");
      return;
    end
    case (prod)
      0: begin                                              // ALU (a copy of an address if needed)
        if (need_data) set_reg(q, ea); else set_reg(q, rnd_value());
        emit(enc_r(7'h00, need_data ? 5'd0 : t, q, need_data ? 3'b000 : 3'($urandom_range(7, 0)), p, OP_OP));
      end
      1: begin                                              // ALU-imm
        set_reg(q, ea - 32'd8);
        emit(i_addi(p, q, 8));
      end
      2: begin                                              // load (a pointer, if needed)
        set_reg(t, ea);
        if (need_data) begin set_reg(q, ea + 32'h20); emit(i_sw(q, t, 0)); end
        emit(i_lw(p, t, 0));
      end
      3: begin                                              // CSR read
        if (need_data || $urandom_range(1, 0) == 1) begin
          set_reg(q, ea);
          emit(i_csrw(12'h306, q));                          // mcounteren: scratch CSR
          emit(i_csrr(p, 12'h306));
        end else emit(i_csrr(p, 12'h340));                   // mscratch: trap stack top
      end
      4: begin                                              // JAL link (not an address of data)
        emit(i_jal(p, 4));
        if (need_data) set_reg(p, ea);
      end
      5: begin                                              // LUI / AUIPC
        if (need_data) emit(i_lui(p, 20'h80010));
        else if ($urandom_range(1, 0) == 1) emit(i_lui(p, 20'($urandom())));
        else emit(i_auipc(p, 20'($urandom())));
      end
      default: begin                                        // the same register written twice
        emit(i_addi(p, 5'd0, $urandom_range(1023, 0)));
        emit(i_addi(p, p, $urandom_range(1023, 0)));
        if (need_data) set_reg(p, ea);
      end
    endcase
    if (need_data && !(known[p] && iss.x[p] >= L_DATA_LO && iss.x[p] <= L_DATA_HI - 32'h8)) begin
      count("hazard"); return;
    end
    for (int i = 0; i < gap; i++) emit(i_addi(rnd_reg(avoid), 5'd0, i + 1));
    d = rnd_dest(avoid, 10);
    case (cons)
      0: emit(enc_r(7'h00, rnd_reg(), p, 3'($urandom_range(7, 0)), d, OP_OP));    // rs1
      1: emit(enc_r(7'h00, p, rnd_reg(), 3'($urandom_range(7, 0)), d, OP_OP));    // rs2
      2: emit(enc_r(7'h20, p, p, 3'b000, d, OP_OP));                              // both
      3: emit(enc_i($urandom_range(2047, 0), p, 3'b100, d, OP_IMM));              // ALU-imm
      4: begin set_reg(t, ea); emit(i_sw(p, t, 0)); end                            // store data
      5: emit(i_sw(rnd_reg(avoid), p, 4));                                         // store base
      6: emit(i_lw(d, p, 4));                                                      // load base
      7: begin                                                                     // branch, one operand
        if (known[p]) emit(enc_b(8, 5'd0, p, ($urandom_range(1, 0) == 1) ? 3'b000 : 3'b001));
        else          emit(I_NOP);
      end
      9: begin                                                                     // branch, both operands
        if (known[p]) emit(enc_b(8, p, p, ($urandom_range(1, 0) == 1) ? 3'b000 : 3'b001));
        else          emit(I_NOP);
      end
      10: emit(i_sw(p, p, 0));                                                     // store data = base
      12: begin                                                                    // branch, rs2
        if (known[p]) emit(enc_b(8, p, 5'd0, ($urandom_range(1, 0) == 1) ? 3'b000 : 3'b001));
        else          emit(I_NOP);
      end
      default: emit(i_csr(3'b001, d, 12'h343, p));                                 // CSR source (mtval)
    endcase
    count("hazard");
  endfunction

  function void sn_hazard();
    sn_hazard_x($urandom_range(7, 0), $urandom_range(12, 0), $urandom_range(2, 0));
  endfunction

  // store then load of the same word at distance 1 / 2, same or another size
  function void sn_stld();
    bit [4:0]  rb, rs, rd;
    bit [31:0] ea;
    int        ssz, lsz;
    ea = $urandom_range(L_DATA_HI - 32'h10, L_DATA_LO) & ~32'h3;
    rb = reg_with(ea);
    rs = reg_with(rnd_value(), 32'h1 | (32'h1 << rb));
    rd = rnd_reg(32'h1 | (32'h1 << rb));
    ssz = $urandom_range(2, 0);
    lsz = ($urandom_range(1, 0) == 1) ? ssz : $urandom_range(2, 0);
    emit(enc_s(0, rs, rb, 3'(ssz)));
    if ($urandom_range(1, 0) == 1) emit(i_addi(rnd_reg(32'h1 | (32'h1 << rb) | (32'h1 << rd)), 5'd0, 7));
    emit(enc_i(0, rb, {($urandom_range(1, 0) == 1 && lsz < 2) ? 1'b1 : 1'b0, 2'(lsz)}, rd, OP_LD));
    count("store_load");
  endfunction

  // two redirects close together: a jump over one word, then another redirect
  // (taken branch, JAL, JALR, FENCE.I, ECALL); and an exception with a load-use pair behind
  function void sn_chain();
    bit [4:0]  rb, rt, rp;
    bit [31:0] start, ea;
    int        k = $urandom_range(5, 0);
    rb = rnd_reg();
    if (k == 2) set_reg2(rb, emit_pc + 4 * (2 + 2 + 1));    // jalr target: after the jalr
    if (k == 5) begin
      ea = $urandom_range(L_DATA_HI - 32'h10, L_DATA_LO) & ~32'h3;
      rt = reg_with(ea);
      rp = rnd_reg(32'h1 | (32'h1 << rt));
      emit(I_ECALL);                                        // trap in M, load-use behind it
      emit(i_lw(rp, rt, 0));
      emit(enc_r(7'h00, rp, rp, 3'b000, rnd_reg(32'h1 | (32'h1 << rt)), OP_OP));
      count("chain_trap_use");
      return;
    end
    emit(i_jal(5'd0, 8));
    place(emit_pc, dead_word());
    case (k)
      0: emit_main(enc_b(8, 5'd0, 5'd0, 3'b000));           // beq x0, x0 (taken)
      1: emit_main(i_jal(rnd_dest(32'h1, 30), 8));
      2: emit_main(i_jalr(rnd_dest(32'h1 | (32'h1 << rb), 30), rb, 0));
      3: emit_main(I_FENCEI);
      default: emit_main(I_ECALL);
    endcase
    count("chain");
  endfunction

  // ---------------------------------------------------------------------------
  // deterministic sweeps (closes the big crosses in one run instead of by chance)
  // ---------------------------------------------------------------------------
  // classes as in coverage/fcov/cov_pkg iclass_e: 0 ALU_R 1 ALU_I 2 UPPER 3 LOAD 4 STORE
  // 5 BRANCH 6 JAL 7 JALR 8 CSR 11 MRET 12 WFI 13 FENCE (9 ECALL, 10 EBREAK, 14 ILLEGAL trap)
  function bit [31:0] class_word(int c, bit [4:0] rd, bit [4:0] rbase, bit [4:0] rj, int joff);
    case (c)
      0:  return enc_r(7'h00, rbase, rbase, 3'b000, rd, OP_OP);
      1:  return i_addi(rd, rbase, 3);
      2:  return i_lui(rd, 20'h12345);
      3:  return i_lw(rd, rbase, 0);
      4:  return i_sw(rd, rbase, 4);
      5:  return enc_b(8, 5'd0, 5'd0, 3'b001);              // bne x0, x0: not taken
      6:  return i_jal(5'd0, 4);
      7:  return i_jalr(5'd0, rj, joff);                    // to the next instruction
      8:  return i_csrr(rd, 12'h306);
      11: return I_MRET;                                    // mepc = the next instruction
      12: return I_WFI;
      default: return I_FENCE;
    endcase
  endfunction

  function void sweep_pairs();
    int        cls [12] = '{0, 1, 2, 3, 4, 5, 6, 7, 8, 11, 12, 13};
    bit [4:0]  rbase, rj, rm, rd;
    bit [31:0] start, ea;
    rbase = 5'd6; rj = 5'd7; rm = 5'd8; rd = 5'd9;
    foreach (cls[i]) foreach (cls[j]) begin
      if (cls[i] == 11 && cls[j] == 11) continue;          // mret -> mret: endless loop
      // layout: csrci (1), rbase (2), rj (2), rm (2), csrw mepc (1), A (+32), B (+36)
      start = emit_pc;
      ea = L_DATA_LO + 32'h100 + 8 * $urandom_range(31, 0);
      emit(i_csrci(12'h300, 5'd8));
      set_reg2(rbase, ea);
      set_reg2(rj, start + 32);                             // address of A
      set_reg2(rm, (cls[i] == 11) ? start + 36 : start + 40);
      emit(i_csrw(12'h341, rm));
      emit(class_word(cls[i], rd, rbase, rj, 4));           // A: to B
      emit(class_word(cls[j], rd, rbase, rj, 8));           // B: to the next pair
    end
    count("sweep_pairs");
  endfunction

  // every compare / branch x every signed / unsigned relation of its operands
  function void sweep_compares();
    bit [2:0]  bf3 [6] = '{3'b000, 3'b001, 3'b100, 3'b101, 3'b110, 3'b111};
    bit [31:0] va, vb;
    int        imm;
    bit [4:0]  ra, rb;
    ra = 5'd10; rb = 5'd11;
    for (int r = 0; r < 5; r++) begin
      foreach (bf3[k]) begin
        rel_values(r, va, vb);
        set_reg(ra, va); set_reg(rb, vb);
        emit(enc_b(8, rb, ra, bf3[k]));
      end
      rel_values(r, va, vb);
      set_reg(ra, va); set_reg(rb, vb);
      emit(enc_r(7'h00, rb, ra, 3'b010, 5'd12, OP_OP));    // slt
      emit(enc_r(7'h00, rb, ra, 3'b011, 5'd12, OP_OP));    // sltu
      // immediate forms: b = sext(imm)
      case (r)
        0: begin imm = $urandom_range(2047, 0) - 1024; va = imm; end                         // equal
        1: begin imm = $urandom_range(2047, 1024); va = imm - $urandom_range(1000, 1); end   // < both
        2: begin imm = $urandom_range(2047, 0); va = 32'h8000_0000 | $urandom(); end         // < signed only
        3: begin imm = -$urandom_range(2048, 1); va = $urandom() & 32'h7FFF_FFFF; end        // < unsigned only
        default: begin imm = $urandom_range(1000, 0); va = imm + $urandom_range(5000, 1); end
      endcase
      set_reg(ra, va);
      emit(enc_i(imm, ra, 3'b010, 5'd12, OP_IMM));          // slti
      emit(enc_i(imm, ra, 3'b011, 5'd12, OP_IMM));          // sltiu
    end
    count("sweep_compares");
  endfunction

  // ---- ALU: every operation x every operand-class pair (R) / class x immediate class (I) ----
  function void sweep_alu();
    bit [2:0] rf3 [10] = '{0, 0, 1, 2, 3, 4, 5, 5, 6, 7};
    bit [6:0] rf7 [10] = '{7'h00, 7'h20, 7'h00, 7'h00, 7'h00, 7'h00, 7'h00, 7'h20, 7'h00, 7'h00};
    bit [2:0] if3 [6]  = '{0, 2, 3, 4, 6, 7};
    for (int c = 0; c < 7; c++) set_reg(5'd20 + c, vcls_value(c));     // x20..x26 = classes
    foreach (rf3[k])
      for (int a = 0; a < 7; a++)
        for (int b = 0; b < 7; b++)
          emit(enc_r(rf7[k], 5'd20 + b, 5'd20 + a, rf3[k], 5'd27, OP_OP));
    foreach (if3[k])
      for (int a = 0; a < 7; a++)
        for (int m = 0; m < 7; m++)
          emit(enc_i(imm_value(m), 5'd20 + a, if3[k], 5'd27, OP_IMM));
    count("sweep_alu");
  endfunction

  // ---- every instruction that writes rd, with rd = x0; every instruction that reads rs1,
  //      with rs1 = x0 (loads / stores then address 0x400..0x7F0, unused low memory) ----
  function void sweep_x0();
    bit [2:0] if3 [6] = '{0, 2, 3, 4, 6, 7};
    bit [2:0] lf3 [5] = '{0, 1, 2, 4, 5};
    bit [4:0] rb;
    rb = reg_with(L_DATA_LO + 32'h200);
    foreach (if3[k]) begin
      emit(enc_i($urandom_range(2047, 0), rnd_reg(), if3[k], 5'd0, OP_IMM));      // rd = x0
      emit(enc_i($urandom_range(2047, 0), 5'd0, if3[k], rnd_reg(), OP_IMM));      // rs1 = x0
    end
    for (int sh = 0; sh < 3; sh++) begin
      bit [2:0] f3 = (sh == 0) ? 3'b001 : 3'b101;
      bit [6:0] f7 = (sh == 2) ? 7'h20 : 7'h00;
      emit(enc_i({f7, 5'd3}, rnd_reg(), f3, 5'd0, OP_IMM));
      emit(enc_i({f7, 5'd3}, 5'd0, f3, rnd_reg(), OP_IMM));
    end
    for (int k = 0; k < 10; k++)
      emit(enc_r((k == 1 || k == 7) ? 7'h20 : 7'h00, rnd_reg(), 5'd0, (k < 2) ? 3'b000 : (k < 7) ? 3'(k - 1) :
                 (k == 7) ? 3'b101 : 3'(k - 2), (k % 2) ? 5'd0 : rnd_reg(), OP_OP));
    foreach (lf3[k]) begin
      emit(enc_i(0, rb, lf3[k], 5'd0, OP_LD));                                    // load, rd = x0
      emit(enc_i(32'h400 + 4 * $urandom_range(250, 0), 5'd0, lf3[k], rnd_reg(), OP_LD));   // rs1 = x0
    end
    for (int k = 0; k < 3; k++)
      emit(enc_s(32'h400 + 4 * $urandom_range(250, 0), rnd_reg(), 5'd0, 3'(k)));  // store, rs1 = x0
    emit(i_lui(5'd0, 20'h12345));
    emit(i_auipc(5'd0, 20'h12345));
    emit(i_csr(3'b010, 5'd0, 12'h340, 5'd0));
    count("sweep_x0");
  endfunction

  // ---- every CSR x read / write / set / clear, register and immediate forms. Writes of the
  //      protected CSRs (mscratch, mtvec) keep their value (write back the value read, set /
  //      clear with a register holding 0). Then values 0 / all ones / other for every
  //      writable CSR that may change (restored after), and MPIE cleared / set by software ----
  function void sweep_csr();
    bit [11:0] all [26] = '{12'h300, 12'h301, 12'h304, 12'h305, 12'h306, 12'h320, 12'h340, 12'h341,
                           12'h342, 12'h343, 12'h344, 12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hC00,
                           12'hC80, 12'hC01, 12'hC81, 12'hC02, 12'hC82, 12'hB00, 12'hB80, 12'hB02,
                           12'hB82, 12'h7C0};
    bit [11:0] vals [11] = '{12'h300, 12'h304, 12'h306, 12'h320, 12'h341, 12'h342, 12'h343,
                            12'hB00, 12'hB80, 12'hB02, 12'hB82};
    bit [4:0]  rt, rz, rv, rs;
    bit [31:0] v, av;
    rt = 5'd28; rz = 5'd29; rv = 5'd30; rs = 5'd18;
    av = 32'h1 | (32'h1 << rt) | (32'h1 << rz) | (32'h1 << rv) | (32'h1 << rs);   // never a destination
    set_reg(rz, 32'h0);
    emit(i_csrci(12'h300, 5'd8));                          // no interrupts in between
    foreach (all[k]) begin
      bit prot = (all[k] == 12'h340 || all[k] == 12'h305);
      emit(i_csr(3'b010, rt, all[k], 5'd0));               // read (csrrs x0)
      emit(i_csr(3'b011, rnd_reg(av), all[k], 5'd0));        // read (csrrc x0)
      emit(i_csr(3'b110, rnd_reg(av), all[k], 5'd0));        // read (csrrsi 0)
      emit(i_csr(3'b111, rnd_reg(av), all[k], 5'd0));        // read (csrrci 0)
      if (all[k][11:10] != 2'b11) begin
        emit(i_csr(3'b001, rnd_reg(av), all[k], rt));         // write: the value read
        emit(i_csr(3'b010, rnd_reg(av), all[k], rz));         // set: nothing
        emit(i_csr(3'b011, rnd_reg(av), all[k], rz));         // clear: nothing
        if (!prot) begin
          emit(i_csr(3'b101, rnd_reg(av), all[k], 5'($urandom_range(31, 0))));   // csrrwi
          emit(i_csr(3'b110, rnd_reg(av), all[k], 5'($urandom_range(31, 1))));   // csrrsi
          emit(i_csr(3'b111, rnd_reg(av), all[k], 5'($urandom_range(31, 1))));   // csrrci
          emit(i_csr(3'b001, 5'd0, all[k], rt));            // the value read back
        end
      end
    end
    foreach (vals[k]) begin
      emit(i_csr(3'b010, rs, vals[k], 5'd0));              // save
      for (int c = 0; c < 3; c++) begin
        v = (c == 0) ? 32'h0 : (c == 1) ? 32'hFFFF_FFFF : rnd_value();
        set_reg(rv, v);
        emit(i_csrw(vals[k], rv));
        emit(i_csrr(rnd_reg(av), vals[k]));
      end
      emit(i_csrw(vals[k], rs));                           // restore
    end
    set_reg(rv, 32'h80);
    emit(i_csr(3'b011, 5'd0, 12'h300, rv));                // MPIE cleared by software
    emit(i_csr(3'b010, 5'd0, 12'h300, rv));                // MPIE set by software
    emit(i_csrci(12'h300, 5'd8));
    count("sweep_csr");
  endfunction

  // ---- a write / set / clear of every read-only CSR (illegal instruction) ----
  function void sweep_ro();
    bit [11:0] ro [11] = '{12'hF11, 12'hF12, 12'hF13, 12'hF14, 12'hC00, 12'hC80, 12'hC01, 12'hC81,
                           12'hC02, 12'hC82, 12'hC03};
    foreach (ro[k]) begin
      emit(i_csr(3'b001, rnd_dest(), ro[k], rnd_reg()));
      emit(i_csr(3'b010, rnd_dest(), ro[k], rnd_reg()));
      emit(i_csr(3'b011, rnd_dest(), ro[k], rnd_reg()));
      emit(i_csr(3'b101, rnd_dest(), ro[k], 5'd1));
    end
    count("sweep_ro");
  endfunction

  // ---- every producer x consumer x distance (forwarding from M / W, use stalls) ----
  function void sweep_hazards();
    for (int p = 0; p < 7; p++)
      for (int c = 0; c < 13; c++)
        for (int g = 0; g < 3; g++)
          sn_hazard_x(p, c, g);
    sn_hazard_x(7, 0, 0);
    count("sweep_hazards");
  endfunction

  // ---- a consumer whose rs1 / rs2 equals the rd field of a store in M (no forwarding) ----
  function void sweep_nowr();
    bit [4:0]  r, rb, rs;
    bit [31:0] ea;
    for (int k = 0; k < 8; k++) begin
      r  = 5'd8 + k;
      rb = 5'd20; rs = 5'd21;
      ea = (L_DATA_LO + 32'h300 + 32 * k) & ~32'h3;
      set_reg(rb, ea - r);
      emit(enc_s(r, rs, rb, 3'b000));                      // sb: bits 11:7 = r (a byte: any address)
      emit(i_addi(rnd_reg(32'h1 | (32'h1 << r)), r, 1));   // rs1 = r
      emit(enc_s(r, rs, rb, 3'b000));
      emit(enc_r(7'h00, r, 5'd0, 3'b000, rnd_reg(32'h1 | (32'h1 << r)), OP_OP));   // rs2 = r
    end
    count("sweep_nowr");
  endfunction

  // ---- what a trap in M squashes in E: ecall followed by every class (exception), and,
  //      with interrupts, an interrupt on a nop followed by every class ----
  function bit [31:0] safe_class_word(int c, bit [4:0] rb, bit [4:0] rj);
    case (c)
      0: return enc_r(7'h00, rnd_reg(), rnd_reg(), 3'b000, rnd_reg(32'h1 | (32'h1 << rb) | (32'h1 << rj)), OP_OP);
      1: return i_addi(rnd_reg(32'h1 | (32'h1 << rb) | (32'h1 << rj)), rnd_reg(), 7);
      2: return i_lui(rnd_reg(32'h1 | (32'h1 << rb) | (32'h1 << rj)), 20'h12345);
      3: return i_lw(rnd_reg(32'h1 | (32'h1 << rb) | (32'h1 << rj)), rb, 0);
      4: return i_sw(rnd_reg(), rb, 4);
      5: return enc_b(8, 5'd0, 5'd0, 3'b000);              // taken (skips one word)
      6: return i_jal(5'd0, 4);
      7: return i_jalr(5'd0, rj, 0);
      8: return i_csrr(rnd_reg(32'h1 | (32'h1 << rb) | (32'h1 << rj)), 12'h306);
      9: return I_ECALL;
      10: return I_FENCE;
      11: return 32'h0000_0000;                            // illegal
      default: return I_WFI;
    endcase
  endfunction
  function void sweep_shadow(bit irq);
    bit [4:0] rb, rj;
    rb = 5'd20; rj = 5'd21;
    for (int c = 0; c < 13; c++) begin
      set_reg2(rb, L_DATA_LO + 32'h400);
      set_reg2(rj, emit_pc + 4 * (2 + (irq ? 1 : 0) + 1 + 1)); // jalr target: its own address + 4
      if (irq) emit(i_csrsi(12'h300, 5'd8));
      if (irq) begin trig_pc.push_back(emit_pc); trig_mask.push_back(3'($urandom_range(7, 1))); emit(I_NOP); end
      else emit(I_ECALL);
      if (c == 7) emit(i_jalr(5'd0, rj, 0));              // jalr x0, 0(rj): rj = address after it
      else if (c == 5) begin emit(safe_class_word(c, rb, rj)); end
      else emit(safe_class_word(c, rb, rj));
      if (irq) emit(i_csrci(12'h300, 5'd8));
    end
    // an mret in E: the interrupt is taken on the csrw mepc before it, which runs again after
    // the handler and sets mepc again
    if (irq) begin
      bit [31:0] start = emit_pc;
      set_reg2(rb, start + 4 * 8);                         // continuation (after the mret)
      set_reg2(rj, L_MRET_SLOT);
      emit(i_sw(rb, rj, 0));                               // an interrupt on the mret continues there
      emit(i_csrsi(12'h300, 5'd8));
      trig_pc.push_back(emit_pc); trig_mask.push_back(3'($urandom_range(7, 1)));
      emit(i_csrw(12'h341, rb));
      emit(I_MRET);
    end
    count(irq ? "sweep_shadow_irq" : "sweep_shadow");
  endfunction

  // ---- every mret variant (instruction before it) with and without a load-use behind it ----
  function void sweep_mret();
    for (int x = 0; x < 12; x++) begin
      sn_mret_x(x, 1'b0, 1'b0);
      sn_mret_x(x, 1'b0, 1'b1);
    end
    count("sweep_mret");
  endfunction

  // ---- access faults early in the program: every load / store size and sign into the data
  //      ERROR window, a fetch fault, a wrong-path fetch fault (needs cfg.err_windows) ----
  function void sweep_faults();
    for (int sz = 0; sz < 3; sz++) begin
      ldst(1'b0, sz, 1'b0, 1'b0, 1'b1);
      if (sz < 2) ldst(1'b0, sz, 1'b1, 1'b0, 1'b1);
      ldst(1'b1, sz, 1'b0, 1'b0, 1'b1);
    end
    repeat (2) begin
      bit [4:0]  ra, rv, rj;
      bit [31:0] start;
      ra = 5'd20; rj = 5'd21; rv = 5'd22;
      start = emit_pc;
      set_reg2(ra, L_RESUME);
      set_reg2(rj, L_FERR_LO + 32'h40);
      set_reg2(rv, start + 4 * 8);
      emit(i_sw(rv, ra, 0));
      emit(i_jalr(5'd0, rj, 0));                           // fetch fault, resumes after this
      set_reg2(5'd5, emit_pc + 12);
      emit(i_jal(5'd0, L_PAD - emit_pc));                   // wrong-path fetch fault
    end
    count("sweep_faults");
  endfunction

  // ---- interrupts on every exception kind, after a write of mie / mtvec / mstatus ----
  function void sweep_irq();
    bit [4:0]  rv, rs, rb;
    bit [31:0] alt;
    rv = 5'd20; rs = 5'd21; rb = 5'd22;
    for (int k = 0; k < 8; k++) begin
      emit(i_csrsi(12'h300, 5'd8));
      trig_next = 1'b1;
      trig_next_mask = $urandom_range(7, 1);
      case (k)
        0: emit_main(I_ECALL);
        1: emit_main(I_EBREAK);
        2: emit_main(32'hFFFF_FFFF);                       // illegal
        3: ldst(1'b0, 2, 1'b0, 1'b1, 1'b0);                // misaligned load
        4: ldst(1'b1, 1, 1'b0, 1'b1, 1'b0);                // misaligned store
        5: emit_main(i_jal(5'd0, 6));                      // misaligned target
        6: begin set_reg(rv, $urandom()); emit_main(i_csrw(12'h343, rv)); end   // CSR write
        default: emit_main(I_FENCEI);
      endcase
      trig_next = 1'b0;
      emit(I_NOP);
      emit(i_csrci(12'h300, 5'd8));
    end
    // a CSR write right before the instruction the interrupt is taken on
    set_reg(rv, 32'h888);
    emit(i_csrsi(12'h300, 5'd8));
    emit(i_csrw(12'h304, rv));                             // mie, then the interrupt
    trig_pc.push_back(emit_pc); trig_mask.push_back(3'($urandom_range(7, 1)));
    emit(I_NOP);
    emit(i_csrci(12'h300, 5'd8));
    // a request raised while a faulting load is on the bus: the interrupt waits for the
    // transfer (busy), then for the access fault taken on its completion (LSU done)
    if (cfg.err_windows) begin
      set_reg(rb, L_DERR_LO + 32'h80);
      emit(i_csrsi(12'h300, 5'd8));
      emit(i_lw(rv, rb, 0));
      trig_pc.push_back(emit_pc); trig_mask.push_back(3'($urandom_range(7, 1)));
      emit(I_NOP);
      emit(I_NOP);
      emit(i_csrci(12'h300, 5'd8));
    end
    alt = (iss.mtvec[1:0] == 2'b01) ? L_HANDLER : (L_VTABLE | 32'h1);
    set_reg(rv, alt);
    emit(i_csrsi(12'h300, 5'd8));
    emit(i_csr(3'b001, rs, 12'h305, rv));                  // mtvec (another valid table), then the interrupt
    trig_pc.push_back(emit_pc); trig_mask.push_back(3'($urandom_range(7, 1)));
    emit(I_NOP);
    emit(i_csrci(12'h300, 5'd8));
    emit(i_csrw(12'h305, rs));
    count("sweep_irq");
  endfunction

  // counters: inhibit, writes near a carry, reads of cycle / time / instret and high halves
  function void sn_cntr();
    bit [11:0] rd_csrs [8] = '{12'hC00, 12'hC80, 12'hC01, 12'hC81, 12'hC02, 12'hC82, 12'hB00, 12'hB82};
    bit [4:0]  r = rnd_reg();
    case ($urandom_range(3, 0))
      0: emit(i_csr(($urandom_range(1, 0) == 1) ? 3'b110 : 3'b111, 5'd0, 12'h320, 5'(5'b00101 & $urandom())));
      1: begin set_reg(r, 32'hFFFF_FFF0 | $urandom_range(15, 0)); emit(i_csrw(($urandom_range(1, 0) == 1) ? 12'hB00 : 12'hB02, r)); end
      2: begin set_reg(r, $urandom()); emit(i_csrw(($urandom_range(1, 0) == 1) ? 12'hB80 : 12'hB82, r)); end
      default: ;
    endcase
    emit(i_csrr(rnd_dest(), rd_csrs[$urandom_range(7, 0)]));
    if ($urandom_range(1, 0) == 1) begin                    // minstreth / mcounteren read after write
      set_reg(r, $urandom());
      if ($urandom_range(1, 0) == 1) begin emit(i_csrw(12'hB82, r)); emit(i_csrr(rnd_reg(), 12'hB82)); end
      else begin emit(i_csrw(12'h306, r)); emit(i_csrr(rnd_reg(), 12'h306)); end
    end
    count("counters");
  endfunction

  // ---------------------------------------------------------------------------
  // the program
  // ---------------------------------------------------------------------------
  function void generate_program();
    int unsigned w [$];
    int unsigned tot, pick, acc;
    if (cfg.err_windows) begin
      iss.err_lo.push_back(L_FERR_LO); iss.err_hi.push_back(L_FERR_HI);
      iss.err_lo.push_back(L_DERR_LO); iss.err_hi.push_back(L_DERR_HI);
    end
    write_handler();
    write_fixed();
    write_init();
    w = {cfg.w_alu, cfg.w_shift, cfg.w_upper, cfg.w_load, cfg.w_store, cfg.w_branch, cfg.w_loop, cfg.w_jal,
         cfg.w_jalr, cfg.w_csr, cfg.w_csr_prot, cfg.w_exc, cfg.w_fence, cfg.w_smc, cfg.w_wfi, cfg.w_mret,
         cfg.w_hazard, cfg.w_cntr, (cfg.irq_en ? cfg.w_irq_win : 0),
         ((cfg.irq_en && cfg.irq_triggers) ? cfg.w_irq_on : 0), (cfg.err_windows ? cfg.w_fault : 0), cfg.w_far};
    tot = 0;
    foreach (w[i]) tot += w[i];
    if ((cfg.sweeps & SW_FAULTS) && cfg.err_windows) sweep_faults();
    if (cfg.sweeps & SW_CMP)    sweep_compares();
    if (cfg.sweeps & SW_PAIRS)  sweep_pairs();
    if (cfg.sweeps & SW_ALU)    sweep_alu();
    if (cfg.sweeps & SW_X0)     sweep_x0();
    if (cfg.sweeps & SW_CSR)    sweep_csr();
    if (cfg.sweeps & SW_RO)     sweep_ro();
    if (cfg.sweeps & SW_NOWR)   sweep_nowr();
    if (cfg.sweeps & SW_HAZ)    sweep_hazards();
    if (cfg.sweeps & SW_SHADOW) begin
      sweep_shadow(1'b0);
      if (cfg.irq_en && cfg.irq_triggers) sweep_shadow(1'b1);
    end
    if (cfg.sweeps & SW_MRET)   sweep_mret();
    if ((cfg.sweeps & SW_IRQ) && cfg.irq_en && cfg.irq_triggers) sweep_irq();
    while (n_live < cfg.n_instr && emit_pc < L_MAIN_HI - 32'h1800) begin
      pick = $urandom_range(tot - 1, 0);
      acc = 0;
      foreach (w[i]) begin
        acc += w[i];
        if (pick < acc) begin
          case (i)
            0:  sn_alu_r();
            1:  sn_shift();
            2:  sn_upper();
            3:  sn_load();
            4:  sn_store();
            5:  sn_branch();
            6:  sn_loop();
            7:  sn_jal();
            8:  sn_jalr();
            9:  sn_csr();
            10: sn_csr_prot();
            11: sn_exc();
            12: sn_fence();
            13: sn_smc();
            14: sn_wfi();
            15: sn_mret();
            16: case ($urandom_range(7, 0))
                  0: sn_stld();
                  1: sn_chain();
                  default: sn_hazard();
                endcase
            17: sn_cntr();
            18: sn_irq_win();
            19: sn_irq_on();
            20: sn_fault();
            default: begin                                  // far transfers, space permitting
              if (emit_pc < L_MAIN_HI - 32'h2800)
                case ($urandom_range(4, 0))
                  0: sn_branch(1);
                  1: sn_loop(1023);                         // branch back exactly -4096
                  2: sn_loop($urandom_range(700, 520));
                  3: sn_jal(1);
                  default: sn_jal(2);
                endcase
            end
          endcase
          break;
        end
      end
      n_snippets++;
    end
    write_end();
  endfunction

  function string summary();
    string s;
    s = $sformatf("program: %0d live instructions, %0d snippets, main code 0x%08h..0x%08h, %0d interrupt triggers;",
                  n_live, n_snippets, L_MAIN_LO, emit_pc, trig_pc.size());
    foreach (snippet_count[k]) s = {s, $sformatf(" %s=%0d", k, snippet_count[k])};
    return s;
  endfunction
endclass
