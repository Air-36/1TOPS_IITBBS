// ram_ahb.sv
// Purpose: On-chip RAM, external to core, with AHB interface

module ram_ahb #(
  parameter XLEN        = 32,
  parameter PA_BITS     = 32,
  parameter ADDR_RANGE   = 65535,
  parameter BASE_ADDR   = 32'h8000_0000,
  parameter PRELOAD     = 0,
  parameter        MEMFILE = "test.mem",
  parameter RAM_LATENCY = 0
)(
  input  logic                 HCLK,
  input  logic                 HRESETn,
  input  logic                 HSELRam,
  input  logic [PA_BITS-1:0]   HADDR,
  input  logic                 HWRITE,
  input  logic                 HREADY,
  input  logic [1:0]           HTRANS,
  input  logic [XLEN-1:0]      HWDATA,
  input  logic [XLEN/8-1:0]    HWSTRB,
  input  logic                 scan_en_i,
  input  logic                 test_mode_i,
  output logic [XLEN-1:0]      HREADRam,
  output logic                 HRESPRam,
  output logic                 HREADYRam
);

  localparam WORDS      = (ADDR_RANGE + 1) / (XLEN / 8);
  localparam ADDR_WIDTH = (WORDS > 1) ? $clog2(WORDS) : 1;
  localparam OFFSET     = $clog2(XLEN / 8);

  logic [PA_BITS-1:0]   HADDRD, RamAddr;
  logic                 initTrans;
  logic                 memwrite, memwriteD, memread;
  logic                 nextHREADYRam;

  // spyglass disable_block W528
  // SMD: Variable set but not read
  // SJ: Reads, on purpose, input bits this module does not need, so they are not reported
  //     as unused (W240); this wire itself is never read (W528, waived here). Unused bits:
  //     HTRANS[0]: AHB-Lite NONSEQ and SEQ are handled the same way.
  wire unused_ok = &{1'b0, HTRANS[0], 1'b0};
  // spyglass enable_block W528
  logic                 DelayReady;

  // AHB transaction detection
  assign initTrans = HREADY & HSELRam & HTRANS[1];
  assign memwrite  = initTrans & HWRITE;
  assign memread   = initTrans & ~HWRITE;

  // Pipeline register for address and write control
  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      memwriteD <= 1'b0;
      HADDRD    <= '0;
    end else if (HREADY) begin
      memwriteD <= memwrite;
      HADDRD    <= HADDR;
    end
  end

  // Stall on read immediately following write (single port conflict avoidance)
  assign nextHREADYRam = (~(memwriteD & memread)) & ~DelayReady;

  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) HREADYRam <= 1'b1;
    else          HREADYRam <= nextHREADYRam;
  end

  assign HRESPRam = 1'b0; // OKAY

  // Address selection: use delayed address during write data phase or stall
  assign RamAddr = (memwriteD | ~HREADY) ? HADDRD : HADDR;
  wire [PA_BITS-1:0]    rel_addr  = RamAddr - BASE_ADDR;
  wire [ADDR_WIDTH-1:0] word_addr = rel_addr[ADDR_WIDTH+OFFSET-1:OFFSET];


`ifdef ALTERA_RESERVED_QIS
    `define INFER_BYTE_RAM_M9K
    localparam MEM_DEPTH = WORDS;
`elsif SYNTHESIS
    `define INFER_BYTE_RAM_M9K
  `ifdef SOC_LINT_SMALL_RAM
    // SpyGlass lint only (spyglass/spyglass-1.prj defines SOC_LINT_SMALL_RAM): cap depth to
    // 64 words (512 bits per byte lane) to stay under SpyGlass mthresh (4096 bits), SYNTH_5273.
    localparam MEM_DEPTH = (WORDS > 64) ? 64 : WORDS;
  `else
    // FPGA / ASIC synthesis: full size. (Vivado also defines SYNTHESIS; capping here made the
    // FPGA RAMs 256 bytes, so every address wrapped every 256 bytes.)
    localparam MEM_DEPTH = WORDS;
  `endif
`else
    localparam MEM_DEPTH = WORDS;
`endif

  localparam RAM_ADDR_WIDTH = (MEM_DEPTH > 1) ? $clog2(MEM_DEPTH) : 1;
  wire [RAM_ADDR_WIDTH-1:0] ram_word_addr = word_addr[RAM_ADDR_WIDTH-1:0];

  // Block RAM/SRAM macro write-enable during scan shift and ATPG macro-bypass capture
  wire                      mem_wr_en = memwriteD & ~scan_en_i & ~test_mode_i;
  logic [XLEN-1:0]          mem_rdata;

`ifdef INFER_BYTE_RAM_M9K
  // 4 independent 8-bit RAM arrays: Guarantees 100% native M9K Block RAM inference
  // in Intel Quartus Prime without consuming hundreds of thousands of Logic Elements.
  (* ramstyle = "M9K" *) logic [7:0] mem0 [0:MEM_DEPTH-1];
  (* ramstyle = "M9K" *) logic [7:0] mem1 [0:MEM_DEPTH-1];
  (* ramstyle = "M9K" *) logic [7:0] mem2 [0:MEM_DEPTH-1];
  (* ramstyle = "M9K" *) logic [7:0] mem3 [0:MEM_DEPTH-1];

  // spyglass disable_block STARC-2.3.4.3 STARC05-2.3.4.3 AsyncResetOrSet Ar_resetcross01
  // SMD: Flip-flop has neither asynchronous set nor asynchronous reset / Unsynchronized reset crossing to unreset memory
  // SJ: Covers only the four storage arrays (block RAM / SRAM cannot be reset). Reset crossings
  //     into them are safe: (1) this RAM's own bus-side flops (memwriteD, address, byte strobes)
  //     are reset only by the system reset; a core, debugger or soft core reset never reaches
  //     them, so the RAM contents survive those resets (the debugger and soft-reset flows rely
  //     on that); (2) the system reset is released synchronously by SYSCTRL (R12), and after it
  //     the boot ROM reloads the RAM from SPI, so a word disturbed by the asynchronous assertion
  //     of a system reset is never used; (3) a core reset that hits a store in its data phase can
  //     only affect the word that store was writing (the instruction being reset).
  always_ff @(posedge HCLK) begin
    if (mem_wr_en && HWSTRB[0]) mem0[ram_word_addr] <= HWDATA[ 7: 0];
    if (mem_wr_en && HWSTRB[1]) mem1[ram_word_addr] <= HWDATA[15: 8];
    if (mem_wr_en && HWSTRB[2]) mem2[ram_word_addr] <= HWDATA[23:16];
    if (mem_wr_en && HWSTRB[3]) mem3[ram_word_addr] <= HWDATA[31:24];
  end
  // spyglass enable_block STARC-2.3.4.3 STARC05-2.3.4.3 AsyncResetOrSet Ar_resetcross01

  // Synchronous read WITHOUT reset: a block RAM's output register cannot have an asynchronous
  // reset, so with one Vivado builds the 32 KB from LUTs/flip-flops instead of block RAM.
  // The value after reset is never used (HREADRam is only selected in a read data phase,
  // which always follows a read address phase).
  // spyglass disable_block STARC-2.3.4.3 STARC05-2.3.4.3 AsyncResetOrSet Ar_resetcross01
  // SMD: Flip-flop has neither asynchronous set nor asynchronous reset / Unsynchronized reset crossing to unreset register
  // SJ: Block RAM output register; no reset needed (read data is always preceded by an address phase)
  always_ff @(posedge HCLK) begin
    mem_rdata <= {mem3[ram_word_addr], mem2[ram_word_addr], mem1[ram_word_addr], mem0[ram_word_addr]};
  end
  // spyglass enable_block STARC-2.3.4.3 STARC05-2.3.4.3 AsyncResetOrSet Ar_resetcross01

`else
  // 32-bit memory array with byte enables (directly accessible by testbench preloads)
  logic [XLEN-1:0] mem [0:MEM_DEPTH-1];

// synthesis translate_off
  initial begin
    if (PRELOAD && MEMFILE != "") begin
      $readmemh(MEMFILE, mem);
    end
  end
// synthesis translate_on

  // spyglass disable_block STARC-2.3.4.3 STARC05-2.3.4.3 AsyncResetOrSet
  // SMD: Flip-flop has neither asynchronous set nor asynchronous reset
  // SJ: RAM storage arrays are unreset to enable Block RAM / SRAM macro inference and avoid routing congestion
  // Byte-lane masked synchronous write (blocked during scan shift / ATPG bypass)
  always @(posedge HCLK) begin
    if (mem_wr_en) begin
      if (HWSTRB[0]) mem[ram_word_addr][ 7: 0] <= HWDATA[ 7: 0];
      if (HWSTRB[1]) mem[ram_word_addr][15: 8] <= HWDATA[15: 8];
      if (HWSTRB[2]) mem[ram_word_addr][23:16] <= HWDATA[23:16];
      if (HWSTRB[3]) mem[ram_word_addr][31:24] <= HWDATA[31:24];
    end
  end
  // spyglass enable_block STARC-2.3.4.3 STARC05-2.3.4.3 AsyncResetOrSet

  // Synchronous read
  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      mem_rdata <= '0;
    end else begin
      mem_rdata <= mem[ram_word_addr];
    end
  end
`endif

  // ATPG / Scan bypass & observability shadow register for hard ASIC SRAM macro:
  //   - In test_mode_i == 1, captures macro input pins (data, address, control, strobes)
  //     and drives HREADRam from scan-loaded dft_bypass_q so logic around the black-box
  //     SRAM macro retains full controllability and observability.
  logic [XLEN-1:0] dft_bypass_q;
  wire  [XLEN-1:0] dft_obs_word = HWDATA ^
                                  {{(XLEN - RAM_ADDR_WIDTH){1'b0}}, ram_word_addr} ^
                                  {{(XLEN - 8){1'b0}}, memread, memwriteD, HSELRam, HREADY, HWSTRB};

  always_ff @(posedge HCLK or negedge HRESETn) begin
    if (!HRESETn) begin
      dft_bypass_q <= '0;
    end else if (test_mode_i) begin
      dft_bypass_q <= dft_obs_word;
    end
  end

  assign HREADRam = test_mode_i ? dft_bypass_q : mem_rdata;

  // Optional wait-state / latency testing
  generate
    if (RAM_LATENCY > 0) begin : gen_latency
      logic [7:0] Cycle;
      logic       CntEn, CntRst;
      logic       CycleFlag;

      typedef enum logic {READY_ST, DELAY_ST} statetype;
      statetype CurrState, NextState;

      always_ff @(posedge HCLK or negedge HRESETn) begin
        if (~HRESETn) CurrState <= READY_ST;
        else          CurrState <= NextState;
      end

      always_comb begin
        case (CurrState)
          READY_ST: if (initTrans & ~CycleFlag) NextState = DELAY_ST;
                    else                        NextState = READY_ST;
          DELAY_ST: if (CycleFlag)              NextState = READY_ST;
                    else                        NextState = DELAY_ST;
          default:                              NextState = READY_ST;
        endcase
      end

      always_ff @(posedge HCLK or negedge HRESETn) begin
        if (~HRESETn || CntRst) Cycle <= 8'd0;
        else if (CntEn)         Cycle <= Cycle + 8'd1;
      end

      assign CycleFlag  = (Cycle == RAM_LATENCY[7:0]);
      assign CntEn      = (NextState == DELAY_ST);
      assign DelayReady = (NextState == DELAY_ST);
      assign CntRst     = (NextState == READY_ST);
    end else begin : gen_no_latency
      assign DelayReady = 1'b0;
    end
  endgenerate

endmodule
