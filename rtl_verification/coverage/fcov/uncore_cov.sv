// =============================================================================
// uncore_cov - address map, default slave, remap and interconnect (checklist 6.7, 6.14,
// 6.15). Bound into every uncore instance: coreless UVM tests, full-SoC UVM tests and
// the full-SoC suites (02, 05-09).
// =============================================================================
`ifndef UNCORE_COV_SV
`define UNCORE_COV_SV
module uncore_cov (
  input logic        HCLK, HRESETn,
  input logic [31:0] HADDR,
  input logic        HWRITE,
  input logic [ 1:0] HTRANS,
  input logic        HREADY, HREADYOUT, HRESP,
  input logic [ 3:0] HWSTRB,
  input logic        remap_en, PERIPH_RESETn,
  input logic        sel_ram_i, sel_ram_d, sel_ext, sel_rom, sel_clint, sel_plic, sel_uart,
  input logic        sel_spi, sel_gpio, sel_sysctrl, sel_coredbg, sel_none,
  input logic        DefErrD, DefErr2
);
  timeunit 1ns; timeprecision 1ps;
  import cov_pkg::*;

  typedef enum int {T_IRAM, T_DRAM, T_ROM, T_EXT, T_CLINT, T_PLIC, T_UART, T_SPI, T_GPIO,
                    T_SYSCTRL, T_COREDBG, T_NONE} tgt_e;
  typedef enum int {K_RAM, K_ROM, K_APB, K_ERR, K_DBG, K_EXT} tkind_e;

  function automatic tkind_e kind(tgt_e t);
    case (t)
      T_IRAM, T_DRAM: return K_RAM;
      T_ROM:          return K_ROM;
      T_NONE:         return K_ERR;
      T_COREDBG:      return K_DBG;
      T_EXT:          return K_EXT;
      default:        return K_APB;
    endcase
  endfunction

  tgt_e tgt;
  int   nsel;
  always_comb begin
    nsel = sel_ram_i + sel_ram_d + sel_ext + sel_rom + sel_clint + sel_plic + sel_uart +
           sel_spi + sel_gpio + sel_sysctrl + sel_coredbg;
    tgt  = sel_ram_i ? T_IRAM : sel_ram_d ? T_DRAM : sel_rom ? T_ROM : sel_ext ? T_EXT :
           sel_clint ? T_CLINT : sel_plic ? T_PLIC : sel_uart ? T_UART : sel_spi ? T_SPI :
           sel_gpio ? T_GPIO : sel_sysctrl ? T_SYSCTRL : sel_coredbg ? T_COREDBG : T_NONE;
  end

  // every target read and written, the holes answered with ERROR (6.7)
  covergroup cg_map with function sample(tgt_e t, bit wr, bit alias_, bit rom_win_remapped);
    option.per_instance = 1;
    option.name = "soc_address_map";
    cp_tgt: coverpoint t;
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    x_tgt_wr: cross cp_tgt, cp_wr {
      // the boot ROM is read-only; a write is dropped with OKAY (finding F-6): not a goal
      ignore_bins rom_wr = binsof(cp_tgt) intersect {T_ROM} && binsof(cp_wr.write);
    }
    // REMAP_CTRL[0]: 0x0000_0000.. is IRAM, the boot ROM window is hidden
    cp_alias: coverpoint alias_ { bins low_alias = {1}; }
    x_alias_wr: cross cp_alias, cp_wr;
    cp_rom_hidden: coverpoint rom_win_remapped { bins hit = {1}; }
  endgroup

  // data phase: wait states per kind of slave, the ERROR response
  covergroup cg_dphase with function sample(tkind_e k, wbucket_e w, bit wr);
    option.per_instance = 1;
    option.name = "soc_data_phase";
    cp_k: coverpoint k;
    cp_w: coverpoint w;
    x_k_w: cross cp_k, cp_w {
      // the APB bridge always inserts exactly one wait state (PREADY is constant 1);
      // ERROR is a fixed two-cycle response; ROM and debug block are zero-wait. The socket
      // (rconvcotm, 2026-12-12) stalls a DATA write up to STALL_LIMIT = 8 cycles while the
      // accelerator is not ready, so every bucket is a goal for K_EXT.
      ignore_bins apb  = binsof(cp_k) intersect {K_APB} && !binsof(cp_w) intersect {W_1};
      ignore_bins err  = binsof(cp_k) intersect {K_ERR} && !binsof(cp_w) intersect {W_1};
      ignore_bins fixd = binsof(cp_k) intersect {K_ROM, K_DBG} && !binsof(cp_w) intersect {W_0};
    }
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    x_err_wr: cross cp_k, cp_wr { ignore_bins not_err = !binsof(cp_k) intersect {K_ERR}; }
  endgroup

  // write byte strobes per kind of slave
  covergroup cg_strb with function sample(tkind_e k, logic [3:0] s);
    option.per_instance = 1;
    option.name = "soc_write_strobes";
    cp_k: coverpoint k { bins ram = {K_RAM}; bins apb = {K_APB}; ignore_bins other = {K_ROM, K_ERR, K_DBG, K_EXT}; }
    cp_s: coverpoint s {
      bins b0 = {4'b0001}; bins b1 = {4'b0010}; bins b2 = {4'b0100}; bins b3 = {4'b1000};
      bins h0 = {4'b0011}; bins h1 = {4'b1100}; bins w  = {4'b1111};
      // not produced by the core; the UVM AHB VIP may drive any value: not a goal
      ignore_bins other = {4'b0000, 4'b0101, 4'b0110, 4'b0111, 4'b1001, 4'b1010, 4'b1011,
                           4'b1101, 4'b1110};
    }
    x_k_s: cross cp_k, cp_s;
  endgroup

  // back-to-back accepted transfers (pipelined address / data phases) between kinds
  covergroup cg_b2b with function sample(tkind_e prev, tkind_e cur);
    option.per_instance = 1;
    option.name = "soc_back_to_back";
    cp_p: coverpoint prev { bins k[] = {K_RAM, K_APB, K_ROM, K_ERR}; ignore_bins o = {K_DBG, K_EXT}; }
    cp_c: coverpoint cur  { bins k[] = {K_RAM, K_APB, K_ROM, K_ERR}; ignore_bins o = {K_DBG, K_EXT}; }
    x_pc: cross cp_p, cp_c;
  endgroup

  // a peripheral access while the peripherals are held in reset (RESET_CTRL[1])
  covergroup cg_periph_rst with function sample(bit wr);
    option.per_instance = 1;
    option.name = "soc_access_in_periph_reset";
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
  endgroup

  cg_map        u_cg_map        = new();
  cg_dphase     u_cg_dphase     = new();
  cg_strb       u_cg_strb       = new();
  cg_b2b        u_cg_b2b        = new();
  cg_periph_rst u_cg_periph_rst = new();

  logic        dp_v, dp_wr, prev_v;
  tkind_e      dp_k, prev_k;
  int unsigned dp_wait;

  always @(posedge HCLK) begin
    if (HRESETn) begin
      if (HTRANS[1] && HREADY) begin
        if (nsel > 1)
          $error("[FCOV CHECK] uncore: address 0x%08h selects %0d slaves", HADDR, nsel);
        if (sel_none != (nsel == 0))
          $error("[FCOV CHECK] uncore: default-slave select wrong for 0x%08h", HADDR);
        if (remap_en && HADDR >= 32'h0000_1000 && HADDR <= 32'h0000_1FFF && sel_rom)
          $error("[FCOV CHECK] uncore: boot ROM selected at 0x%08h while remapped", HADDR);
        u_cg_map.sample(tgt, HWRITE, remap_en && HADDR < 32'h0000_8000,
                        remap_en && HADDR >= 32'h0000_1000 && HADDR <= 32'h0000_1FFF);
        if (prev_v) u_cg_b2b.sample(prev_k, kind(tgt));
        if (!PERIPH_RESETn && kind(tgt) == K_APB && !sel_sysctrl)
          u_cg_periph_rst.sample(HWRITE);
      end
      if (dp_v && HREADY) begin
        u_cg_dphase.sample(dp_k, wbucket(dp_wait), dp_wr);
        if ((dp_k == K_ERR) != HRESP)
          $error("[FCOV CHECK] uncore: HRESP %0b at the end of a %s data phase", HRESP,
                 dp_k == K_ERR ? "default-slave" : "mapped");
      end
      if (dp_v && dp_wr && dp_k inside {K_RAM, K_APB} && dp_wait == 0)
        u_cg_strb.sample(dp_k, HWSTRB);
    end
  end

  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      dp_v <= 1'b0; dp_wr <= 1'b0; dp_k <= K_RAM; dp_wait <= 0; prev_v <= 1'b0; prev_k <= K_RAM;
    end else begin
      if (dp_v && !HREADY) dp_wait <= dp_wait + 1;
      if (HREADY) begin
        dp_v    <= HTRANS[1];
        dp_wr   <= HWRITE;
        dp_k    <= kind(tgt);
        dp_wait <= 0;
        // previous accepted transfer, only if this cycle accepted one too (back-to-back)
        prev_v  <= HTRANS[1];
        prev_k  <= kind(tgt);
      end
    end
  end
endmodule

module cov_bind_uncore;
  timeunit 1ns; timeprecision 1ps;
  bind uncore uncore_cov u_uncore_cov (
    .HCLK(HCLK), .HRESETn(HRESETn), .HADDR(HADDR), .HWRITE(HWRITE), .HTRANS(HTRANS),
    .HREADY(HREADY), .HREADYOUT(HREADYOUT), .HRESP(HRESP), .HWSTRB(HWSTRB),
    .remap_en(remap_en), .PERIPH_RESETn(PERIPH_RESETn),
    .sel_ram_i(HSELRam_I), .sel_ram_d(HSELRam_D), .sel_ext(HSELEXT_int), .sel_rom(HSELBootRom),
    .sel_clint(HSELCLINT), .sel_plic(HSELPLIC), .sel_uart(HSELUART), .sel_spi(HSELSPI),
    .sel_gpio(HSELGPIO), .sel_sysctrl(HSELSYSCTRL), .sel_coredbg(HSELCOREDBG_int),
    .sel_none(HSELNone), .DefErrD(DefErrD), .DefErr2(DefErr2)
  );
endmodule
`endif
