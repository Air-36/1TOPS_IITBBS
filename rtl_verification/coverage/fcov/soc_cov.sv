// =============================================================================
// soc_cov - full-SoC scenarios (checklist 6.5, 6.9-6.11, 6.13-6.15)
// Bound into riscv_soc_ahb (full-SoC UVM tests, suites 02/05-09). Covers who uses the
// bus, interrupt delivery to the core, the reset sources (R12 reset controller) and the
// boot paths. Address-map detail is in uncore_cov, the core itself in core_cov.
// =============================================================================
`ifndef SOC_COV_SV
`define SOC_COV_SV
module soc_cov (
  input logic        HCLK, HRESETn, core_HRESETn, PERIPH_RESETn,
  input logic        core_boot_dbg, remap_en,
  input logic [31:0] reset_vector,
  input logic        dbg_core_reset, dbg_core_halt, dbg_halted, dbg_sel,
  input logic        MTimerInt, MSwInt, MExtInt_uncore, MExtInt_pin,
  // shared bus after the core/debugger mux
  input logic [31:0] HADDR,
  input logic        HWRITE, HREADY,
  input logic [ 1:0] HTRANS,
  input logic [ 2:0] mux_sel,            // u_ahb_mux.sel: 1 M0, 2 M1, 3 H0, 4 H1
  // core master port
  input logic [ 1:0] core_HTRANS,
  input logic        core_HREADY,
  input logic [31:0] core_PCF,
  input logic        core_mie_meie, core_mie_mtie, core_mie_msie, core_mstatus_mie
);
  timeunit 1ns; timeprecision 1ps;
  import cov_pkg::*;

  typedef enum int {RST_POR, RST_SOFT_CORE, RST_DBG_CORE, RST_PERIPH} rst_e;

  // who drives the shared bus, where (6.15 address map per master)
  covergroup cg_master with function sample(bit dbg, region_e r, bit wr);
    option.per_instance = 1;
    option.name = "soc_master_access";
    cp_m: coverpoint dbg { bins cpu = {0}; bins debugger = {1}; }
    cp_r: coverpoint r;
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    x_m_r: cross cp_m, cp_r {
      // the core-debug register block belongs to the debugger; software has no use for it
      ignore_bins cpu_dbgblk = binsof(cp_m.cpu) && binsof(cp_r) intersect {R_COREDBG};
    }
    x_m_wr: cross cp_m, cp_wr;
  endgroup

  // interrupt lines reaching the core, and in which core state (6.5, 6.13)
  typedef enum int {CS_RUN, CS_HALTED, CS_RESET} cstate_e;
  covergroup cg_irq with function sample(int unsigned src, cstate_e st, bit enabled);
    option.per_instance = 1;
    option.name = "soc_interrupt_lines";
    cp_src: coverpoint src { bins mti = {0}; bins msi = {1}; bins mei_plic = {2}; bins mei_pin = {3}; }
    cp_st: coverpoint st;
    cp_en: coverpoint enabled { bins masked = {0}; bins enabled = {1}; }
    x_src_st: cross cp_src, cp_st {
      // the external MExtInt pin is tied 0 in the SoC wrappers: only the PLIC line is a goal
      ignore_bins pin = binsof(cp_src.mei_pin);
    }
    x_src_en: cross cp_src, cp_en { ignore_bins pin = binsof(cp_src.mei_pin); }
  endgroup

  // reset sources, and whether the bus was busy when they hit (6.14)
  covergroup cg_reset with function sample(rst_e k, bit busy);
    option.per_instance = 1;
    option.name = "soc_resets";
    cp_k: coverpoint k;
    cp_busy: coverpoint busy { bins idle = {0}; bins busy = {1}; }
    x_k_busy: cross cp_k, cp_busy { ignore_bins por = binsof(cp_k) intersect {RST_POR}; }
  endgroup

  // boot path: first fetch after each core reset (6.9 / 6.10 / 6.11)
  covergroup cg_boot with function sample(rst_e k, region_e r, bit remap);
    option.per_instance = 1;
    option.name = "soc_boot";
    cp_k: coverpoint k { bins por = {RST_POR}; bins soft_rst = {RST_SOFT_CORE}; bins dbg = {RST_DBG_CORE};
                         ignore_bins p = {RST_PERIPH}; }
    cp_r: coverpoint r { bins rom = {R_BOOTROM}; bins iram = {R_IRAM}; bins low_alias = {R_LOW_ALIAS};
                         ignore_bins other = {R_CLINT, R_COREDBG, R_PLIC, R_UART, R_SPI, R_GPIO,
                                              R_SYSCTRL, R_EXT, R_DRAM, R_UNMAPPED}; }
    cp_remap: coverpoint remap;
    x_k_r: cross cp_k, cp_r {
      // a debugger core reset always starts at DBG_RESET_PC (IRAM)
      ignore_bins dbg = binsof(cp_k.dbg) && !binsof(cp_r.iram);
      // a power-on reset always starts at RESET_VEC's reset value 0x1000 (boot ROM)
      ignore_bins por = binsof(cp_k.por) && !binsof(cp_r.rom);
    }
  endgroup

  // the debugger reaches the bus through both host links (UART and FT1248)
  covergroup cg_dbg_link with function sample(bit sel);
    option.per_instance = 1;
    option.name = "soc_debug_link";
    cp_sel: coverpoint sel { bins uart = {0}; bins ft1248 = {1}; }
  endgroup

  cg_master   u_cg_master;
  cg_irq      u_cg_irq;
  cg_reset    u_cg_reset;
  cg_boot     u_cg_boot;
  cg_dbg_link u_cg_dbg_link;

  initial begin
    u_cg_master   = new();
    u_cg_irq      = new();
    u_cg_reset    = new();
    u_cg_boot     = new();
    u_cg_dbg_link = new();
  end

  logic   hrst_d, crst_d, prst_d, dbgrst_d, first_fetch;
  logic   mti_d, msi_d, mei_d, pin_d;
  rst_e   last_core_rst;

  function automatic cstate_e cstate();
    return !core_HRESETn ? CS_RESET : dbg_halted ? CS_HALTED : CS_RUN;
  endfunction

  always @(posedge HCLK) begin
    if (HRESETn) begin
      if (HTRANS[1] && HREADY) begin
        bit d;
        d = (mux_sel == 3'd2) || (mux_sel == 3'd4);
        u_cg_master.sample(d, region(HADDR, remap_en), HWRITE);
        if (d) u_cg_dbg_link.sample(dbg_sel);
      end
      if (MTimerInt && !mti_d)      u_cg_irq.sample(0, cstate(), core_mie_mtie && core_mstatus_mie);
      if (MSwInt && !msi_d)         u_cg_irq.sample(1, cstate(), core_mie_msie && core_mstatus_mie);
      if (MExtInt_uncore && !mei_d) u_cg_irq.sample(2, cstate(), core_mie_meie && core_mstatus_mie);
      if (MExtInt_pin && !pin_d)    u_cg_irq.sample(3, cstate(), core_mie_meie && core_mstatus_mie);
      // reset assertions (bus busy = the core has a transfer in its address or data phase)
      if (!core_HRESETn && crst_d)
        u_cg_reset.sample(dbg_core_reset ? RST_DBG_CORE : RST_SOFT_CORE, core_HTRANS[1] || !core_HREADY);
      if (!PERIPH_RESETn && prst_d)
        u_cg_reset.sample(RST_PERIPH, HTRANS[1] || !HREADY);
      // first fetch after a core reset release
      // (the boot address itself is checked by core_cov: RESET_VEC or DBG_RESET_PC)
      if (first_fetch && core_HTRANS[1] && core_HREADY)
        u_cg_boot.sample(last_core_rst, region(core_PCF, remap_en), remap_en);
    end
  end

  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      hrst_d <= 1'b0; crst_d <= 1'b0; prst_d <= 1'b0; dbgrst_d <= 1'b0;
      mti_d <= 1'b0; msi_d <= 1'b0; mei_d <= 1'b0; pin_d <= 1'b0;
      first_fetch <= 1'b0; last_core_rst <= RST_POR;
    end else begin
      hrst_d <= 1'b1;
      if (!hrst_d) begin
        u_cg_reset.sample(RST_POR, 1'b0);              // system reset released
        last_core_rst <= RST_POR;
      end
      crst_d   <= core_HRESETn;
      prst_d   <= PERIPH_RESETn;
      dbgrst_d <= dbg_core_reset;
      mti_d <= MTimerInt; msi_d <= MSwInt; mei_d <= MExtInt_uncore; pin_d <= MExtInt_pin;
      if (!core_HRESETn && crst_d)
        last_core_rst <= dbg_core_reset ? RST_DBG_CORE : RST_SOFT_CORE;
      if (core_HRESETn && !crst_d) first_fetch <= 1'b1;
      else if (core_HTRANS[1] && core_HREADY) first_fetch <= 1'b0;
    end
  end
endmodule

module cov_bind_soc;
  timeunit 1ns; timeprecision 1ps;
  bind riscv_soc_ahb soc_cov u_soc_cov (
    .HCLK(HCLK), .HRESETn(HRESETn), .core_HRESETn(core_HRESETn), .PERIPH_RESETn(PERIPH_RESETn),
    .core_boot_dbg(core_boot_dbg), .remap_en(remap_en), .reset_vector(reset_vector),
    .dbg_core_reset(dbg_core_reset), .dbg_core_halt(dbg_core_halt), .dbg_halted(dbg_core_halt_status),
    .dbg_sel(dbg_sel_safe),
    .MTimerInt(MTimerInt), .MSwInt(MSwInt), .MExtInt_uncore(MExtInt_uncore), .MExtInt_pin(MExtInt),
    .HADDR(HADDR), .HWRITE(HWRITE), .HREADY(HREADY), .HTRANS(HTRANS), .mux_sel(u_ahb_mux.sel),
    .core_HTRANS(core_HTRANS), .core_HREADY(core_HREADY), .core_PCF(core_PCF),
    .core_mie_meie(cpu.dp.mie[11]), .core_mie_mtie(cpu.dp.mie[7]), .core_mie_msie(cpu.dp.mie[3]),
    .core_mstatus_mie(cpu.dp.mstatus[3])
  );
endmodule
`endif
