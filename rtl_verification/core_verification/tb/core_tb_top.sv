// =============================================================================
// core_tb_top - riscv_cpu alone on an AHB-Lite slave (the core-level UVM environment)
//
// DUT: source/main/riscv_cpu.v with source/components (no change; nothing is copied).
// Around it:
//   ahb_if        the core's AHB-Lite master port + the reactive slave (wait states, ERROR)
//   core_irq_if   MTimerInt / MSwInt / MExtInt / MTIME (interrupt agent)
//   core_ctl_if   core reset, bus reset (separate: a core-only reset leaves the slave
//                 running, as the debugger / SYSCTRL soft reset do in the SoC),
//                 ExternalStall (debugger freeze), DbgBoot, ResetVector
//   core_probe_if read-only view of pipeline signals for the monitor (hierarchical
//                 references into riscv_cpu; no RTL port was added)
// Parameters: RESET_PC 0 (masked by BootCycle), DBG_RESET_PC = 0x8000_0000.
// Interfaces: core_ifs.sv.
// =============================================================================
`timescale 1ns/1ps
module core_tb_top;
  import uvm_pkg::*;
  import core_env_pkg::*;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  ahb_if        ahb   (clk);
  core_ctl_if   ctl   (clk);
  core_irq_if   irq   (clk);
  core_probe_if probe (clk);

  assign ahb.HRESETn = ctl.bus_rst_n;

  wire [31:0] PCW, ALUResultW, WriteDataW, Result, dbg_PCE, dbg_PCM, dbg_InstrM;
  wire [31:0] dbg_mstatus, dbg_mcause, dbg_mtval, dbg_mepc, dbg_mtvec, dbg_mie, dbg_mip, dbg_mscratch;
  wire [31:0] dbg_TrapCauseM, dbg_TrapValM, PC;
  wire [63:0] dbg_cycle_cnt, dbg_instret_cnt;
  wire        InstrRetired, TrapM, mretM;

  riscv_cpu #(.RESET_PC(32'h0000_0000), .DBG_RESET_PC(32'h8000_0000)) dut (
    .HCLK(clk), .HRESETn(ctl.core_rst_n), .DbgBoot(ctl.DbgBoot), .ResetVector(ctl.ResetVector),
    .HADDR(ahb.HADDR), .HWDATA(ahb.HWDATA), .HWSTRB(ahb.HWSTRB), .HWRITE(ahb.HWRITE), .HSIZE(ahb.HSIZE),
    .HBURST(ahb.HBURST), .HPROT(ahb.HPROT), .HTRANS(ahb.HTRANS), .HMASTLOCK(ahb.HMASTLOCK),
    .HRDATA(ahb.HRDATA), .HREADY(ahb.HREADY), .HRESP(ahb.HRESP),
    .PC(PC), .PCW(PCW), .ALUResultW(ALUResultW), .WriteDataW(WriteDataW), .Result(Result),
    .MTimerInt(irq.MTimerInt), .MSwInt(irq.MSwInt), .MExtInt(irq.MExtInt), .MTIME_CLINT(irq.MTIME),
    .ExternalStall(ctl.ExternalStall), .InstrRetired(InstrRetired), .TrapM(TrapM), .mretM(mretM),
    .dbg_rf_raddr(5'd0), .dbg_rf_rdata(),
    .dbg_PCD(), .dbg_PCE(dbg_PCE), .dbg_PCM(dbg_PCM), .dbg_InstrM(dbg_InstrM), .dbg_InstrD(),
    .dbg_TrapCauseM(dbg_TrapCauseM), .dbg_TrapValM(dbg_TrapValM), .dbg_mstatus(dbg_mstatus),
    .dbg_mcause(dbg_mcause), .dbg_mtval(dbg_mtval), .dbg_mepc(dbg_mepc), .dbg_mtvec(dbg_mtvec),
    .dbg_mie(dbg_mie), .dbg_mip(dbg_mip), .dbg_mscratch(dbg_mscratch), .dbg_cycle_cnt(dbg_cycle_cnt),
    .dbg_instret_cnt(dbg_instret_cnt), .dbg_stall_flags(), .dbg_flush_flags());

  // ---------------- probe (ports where they exist, hierarchy otherwise) ----------------
  assign probe.core_rst_n   = ctl.core_rst_n;
  assign probe.bus_rst_n    = ctl.bus_rst_n;
  assign probe.InstrRetired = InstrRetired;
  assign probe.TrapM        = TrapM;
  assign probe.mretM        = mretM;
  assign probe.PC           = PC;
  assign probe.PCE          = dbg_PCE;
  assign probe.PCM          = dbg_PCM;
  assign probe.InstrM       = dbg_InstrM;
  assign probe.ResultW      = Result;
  assign probe.TrapCauseM   = dbg_TrapCauseM;
  assign probe.TrapValM     = dbg_TrapValM;
  assign probe.mstatus      = dbg_mstatus;
  assign probe.mie          = dbg_mie;
  assign probe.mip          = dbg_mip;
  assign probe.mtvec        = dbg_mtvec;
  assign probe.mepc         = dbg_mepc;
  assign probe.mcause       = dbg_mcause;
  assign probe.mtval        = dbg_mtval;
  assign probe.mscratch     = dbg_mscratch;
  assign probe.instret      = dbg_instret_cnt;
  assign probe.cycle        = dbg_cycle_cnt;
  assign probe.ExternalStall = ctl.ExternalStall;
  assign probe.DbgBoot      = ctl.DbgBoot;
  assign probe.ResetVector  = ctl.ResetVector;
  assign probe.HREADY       = ahb.HREADY;
  assign probe.HRESP        = ahb.HRESP;
  assign probe.HTRANS       = ahb.HTRANS;
  assign probe.HWSTRB       = ahb.HWSTRB;
  assign probe.MTimerInt    = irq.MTimerInt;
  assign probe.MSwInt       = irq.MSwInt;
  assign probe.MExtInt      = irq.MExtInt;
  // internal signals (requested as debug ports in the report; read hierarchically here)
  assign probe.ValidM       = dut.dp.ValidM;
  assign probe.ValidE       = dut.dp.ValidE;
  assign probe.StallW       = dut.dp.StallW;
  assign probe.StallF       = dut.dp.StallF;
  assign probe.InterruptM   = dut.dp.tu.InterruptM;
  assign probe.BootCycle    = dut.dp.BootCycle;
  assign probe.InstrE       = dut.dp.InstrE;
  assign probe.TrapVectorM  = dut.dp.TrapVectorM;
  assign probe.RegWriteW    = dut.dp.RegWriteW;
  assign probe.RdW          = dut.dp.RdW;
  assign probe.IFUStallF    = dut.dp.IFUStallF;
  assign probe.LSUStallM    = dut.dp.LSUStallM;
  assign probe.LSUBusyM     = dut.dp.LSUBusyM;
  assign probe.LSUDoneM     = dut.dp.LSUDoneM;
  assign probe.LSUCommitM   = dut.dp.LSUCommitM;
  assign probe.PCSrcE       = dut.dp.PCSrcE;
  assign probe.InstrD       = dut.dp.InstrD;
  assign probe.ValidD       = dut.dp.ValidD;
  assign probe.lwStall      = dut.dp.hazardunit.lwStall;
  for (genvar g = 0; g < 32; g++) begin : g_gpr
    assign probe.gpr[g] = (g == 0) ? 32'd0 : dut.dp.rf.reg_file_arr[g];
  end

  // ---------------- AHB rules on the core's master port ----------------
  ahb_master_checker #(.NAME("core")) chk (
    .clk(clk), .HRESETn(ctl.bus_rst_n), .master_rst_n(ctl.core_rst_n), .HADDR(ahb.HADDR),
    .HTRANS(ahb.HTRANS), .HWRITE(ahb.HWRITE), .HSIZE(ahb.HSIZE), .HBURST(ahb.HBURST),
    .HMASTLOCK(ahb.HMASTLOCK), .HWDATA(ahb.HWDATA), .HWSTRB(ahb.HWSTRB), .HREADY(ahb.HREADY),
    .HRESP(ahb.HRESP));

  initial begin
    ctl.core_rst_n = 1'b0; ctl.bus_rst_n = 1'b0; ctl.ExternalStall = 1'b0; ctl.DbgBoot = 1'b0;
    ctl.ResetVector = 32'h8000_0000;
    irq.MTimerInt = 1'b0; irq.MSwInt = 1'b0; irq.MExtInt = 1'b0; irq.MTIME = 64'd0;
    uvm_config_db #(virtual ahb_if)::set(null, "*", "ahb", ahb);
    uvm_config_db #(virtual core_ctl_if)::set(null, "*", "ctl", ctl);
    uvm_config_db #(virtual core_irq_if)::set(null, "*", "irq", irq);
    uvm_config_db #(virtual core_probe_if)::set(null, "*", "probe", probe);
    run_test("core_ideal_test");
  end
endmodule
