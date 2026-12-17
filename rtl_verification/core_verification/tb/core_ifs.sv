// =============================================================================
// core_ifs.sv - interfaces of the core-level environment (compiled before core_env_pkg)
// =============================================================================
`timescale 1ns/1ps
interface core_ctl_if (input logic clk);
  logic        core_rst_n, bus_rst_n, ExternalStall, DbgBoot;
  logic [31:0] ResetVector;
  clocking cb @(posedge clk);
    default input #1step output #1;
    output core_rst_n, bus_rst_n, ExternalStall, DbgBoot, ResetVector;
  endclocking
endinterface

interface core_irq_if (input logic clk);
  logic        MTimerInt, MSwInt, MExtInt;
  logic [63:0] MTIME;
  clocking cb @(posedge clk);
    default input #1step output #1;
    output MTimerInt, MSwInt, MExtInt, MTIME;
  endclocking
endinterface

interface core_probe_if (input logic clk);
  logic        core_rst_n, bus_rst_n;
  logic        InstrRetired, ValidM, ValidE, StallW, StallF, TrapM, InterruptM, mretM, BootCycle;
  logic [31:0] PC, PCE, PCM, InstrM, InstrE, ResultW, TrapCauseM, TrapValM, TrapVectorM;
  logic        RegWriteW;
  logic [ 4:0] RdW;
  logic [31:0] mstatus, mie, mip, mtvec, mepc, mcause, mtval, mscratch;
  logic [63:0] instret, cycle;
  logic        IFUStallF, LSUStallM, LSUBusyM, LSUDoneM, LSUCommitM, PCSrcE, ExternalStall;
  logic        DbgBoot;
  logic [31:0] ResetVector;
  logic        HREADY, HRESP;
  logic [ 1:0] HTRANS;
  logic [ 3:0] HWSTRB;
  logic        MTimerInt, MSwInt, MExtInt;
  logic [31:0] gpr [32];
  logic [31:0] InstrD;
  logic        ValidD, lwStall;
  clocking pcb @(posedge clk);
    default input #1step;
    input core_rst_n, bus_rst_n, InstrRetired, ValidM, ValidE, StallW, StallF, TrapM, InterruptM, mretM,
          BootCycle, PC, PCE, PCM, InstrM, InstrE, ResultW, TrapCauseM, TrapValM, TrapVectorM, RegWriteW,
          RdW, mstatus, mie, mip, mtvec, mepc, mcause, mtval, mscratch, instret, cycle, IFUStallF,
          LSUStallM, LSUBusyM, LSUDoneM, LSUCommitM, PCSrcE, ExternalStall, DbgBoot, ResetVector,
          HREADY, HRESP, HTRANS, HWSTRB, MTimerInt, MSwInt, MExtInt, InstrD, ValidD, lwStall;
  endclocking
endinterface

