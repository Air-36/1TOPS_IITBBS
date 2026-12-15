// =============================================================================
// ahb_if - AMBA 3 AHB-Lite bus between one master (the core, or the core's bus units)
// and the reactive slave model of ahb_vip_pkg.
//   scb : slave driver (samples master outputs, drives HREADY / HRESP / HRDATA 1 ns after
//         the rising edge, so the master's combinational logic settles within the cycle)
//   mcb : passive monitor
// HRESETn is the bus (slave) reset. The master may have its own reset (core-only reset):
// the slave then keeps running and completes a data phase it already accepted.
// =============================================================================
`timescale 1ns/1ps
interface ahb_if (input logic clk);
  logic        HRESETn;
  // master -> slave
  logic [31:0] HADDR;
  logic [ 1:0] HTRANS;
  logic        HWRITE;
  logic [ 2:0] HSIZE;
  logic [ 2:0] HBURST;
  logic [ 3:0] HPROT;
  logic        HMASTLOCK;
  logic [31:0] HWDATA;
  logic [ 3:0] HWSTRB;
  // slave -> master
  logic [31:0] HRDATA;
  logic        HREADY;
  logic        HRESP;

  clocking scb @(posedge clk);
    default input #1step output #1;
    input  HRESETn, HADDR, HTRANS, HWRITE, HSIZE, HBURST, HPROT, HMASTLOCK, HWDATA, HWSTRB;
    output HRDATA, HREADY, HRESP;
  endclocking

  clocking mcb @(posedge clk);
    default input #1step;
    input HRESETn, HADDR, HTRANS, HWRITE, HSIZE, HBURST, HPROT, HMASTLOCK, HWDATA, HWSTRB,
          HRDATA, HREADY, HRESP;
  endclocking
endinterface
