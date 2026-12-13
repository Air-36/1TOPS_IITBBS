// =============================================================================
// Module: sysctrl_apb
// Project: 1TOPS RISC-V System-on-Chip
// Purpose: System Control = the SoC reset controller, with an APB register interface.
//          Instantiated at the SoC top (riscv_soc_ahb), not inside the uncore, because it
//          generates the resets of every block, including the uncore and the APB bridge.
//
//   Reset network (all outputs come straight from flops, no logic on any reset net):
//     ext_rst_n (pad, asynchronous)
//       -> sys_rst_n_o    system reset: asserted asynchronously with the pad, released
//                         synchronously 2 + 16 clocks after the pad releases
//                         (2-flop synchroniser + 16-cycle hold). Resets the debugger, the
//                         AHB mux, the uncore fabric/memories, the core debug window, and
//                         the registers of this block.
//       -> core_rst_n_o   core reset = system reset OR debugger core reset (C 0201 / 0101)
//                         OR a soft core reset pulse (RESET_CTRL[0]). Registered.
//       -> periph_rst_n_o peripheral reset = system reset OR RESET_CTRL[1]. Registered.
//                         Resets CLINT, PLIC, UART, SPI, GPIO (not SYSCTRL, not the core,
//                         memories or debugger).
//
//   Registers (base 0x1008_0000):
//     0x00 RESET_CTRL  [0] CORE_RST   W1: write 1 -> 16-cycle core reset pulse, then the core
//                                     restarts at RESET_VEC. Reads 1 while the pulse runs.
//                      [1] PERIPH_RST RW: 1 holds the peripherals in reset, 0 releases them.
//                      [4] POR        W1C: set by every system (pad) reset.
//                      [5] DBG        W1C: set by every debugger core reset.
//                      reset value 0x0000_0010
//     0x04 RESET_VEC   RW: first fetch after a system reset or a soft core reset
//                      (a debugger core reset starts at DBG_RESET_PC instead). Reset value
//                      RESET_VECTOR_DEFAULT (0x0000_1000, the boot ROM). Reset only by the
//                      system reset, so a soft core reset uses the programmed value.
//     0x0C REMAP_CTRL  [0] RW: 1 = IRAM aliased at 0x0000_0000-0x0000_7FFF, boot ROM hidden.
//     0x18 SYS_ID      RO: 0x1709_50C1.
//     other offsets    read 0xDEAD_BEEF, writes ignored.
//   Removed 2026-12-10 (R12): BOOT_STATUS (0x08, boot strap), CLK_CTRL (0x10, clock gating
//   mask), SCRATCHPAD (0x14). There are no boot pins in the SoC any more.
// =============================================================================

module sysctrl_apb #(
    parameter XLEN                 = 32,
    parameter [31:0] RESET_VECTOR_DEFAULT = 32'h0000_1000
)(
    input  logic                 PCLK,
    input  logic                 ext_rst_n,         // pad reset, active low, asynchronous

    // APB Bus Interface (from the uncore AHB-to-APB bridge, slot 5)
    input  logic                 PSEL,
    input  logic [7:0]           PADDR,
    input  logic [XLEN-1:0]      PWDATA,
    input  logic [XLEN/8-1:0]    PSTRB,
    input  logic                 PWRITE,
    input  logic                 PENABLE,
    output logic                 PREADY,
    output logic [XLEN-1:0]      PRDATA,

    // Debugger core reset request (level, from a debugger register: synchronous to PCLK)
    input  logic                 dbg_core_reset_i,

    // DFT control: bypasses registered internal resets to ext_rst_n during scan/ATPG
    input  logic                 test_mode_i,

    // Reset network
    output logic                 sys_rst_n_o,
    output logic                 core_rst_n_o,
    output logic                 periph_rst_n_o,
    output logic                 core_boot_dbg_o,   // 1 = the last core reset came from the debugger

    // Configuration
    output logic                 remap_en_o,
    output logic [31:0]          reset_vector_o
);

    // =========================================================================
    // Register Map Offsets
    // =========================================================================
    localparam [7:0] REG_RESET_CTRL  = 8'h00;
    localparam [7:0] REG_RESET_VEC   = 8'h04;
    localparam [7:0] REG_REMAP_CTRL  = 8'h0C;
    localparam [7:0] REG_SYS_ID      = 8'h18;

    localparam [31:0] SYS_ID_VAL     = 32'h1709_50C1; // "1TOPS SOC 1"

    // =========================================================================
    // 1. System reset synchroniser: asynchronous assert, synchronous release
    // =========================================================================
    logic [1:0] rst_sync;
    logic [3:0] rst_hold_cnt;
    logic       sys_rst_n_q;

    always_ff @(posedge PCLK or negedge ext_rst_n) begin
        if (!ext_rst_n) begin
            rst_sync     <= 2'b00;
            rst_hold_cnt <= 4'd0;
            sys_rst_n_q  <= 1'b0;
        end else begin
            rst_sync <= {rst_sync[0], 1'b1};
            if (rst_sync[1]) begin
                if (rst_hold_cnt != 4'hF) rst_hold_cnt <= rst_hold_cnt + 4'd1;
                else                      sys_rst_n_q  <= 1'b1;
            end
        end
    end

    wire internal_sys_rst_n = test_mode_i ? ext_rst_n : sys_rst_n_q;
    assign sys_rst_n_o      = internal_sys_rst_n;

    // APB write strobe
    wire apb_wr = PSEL && PENABLE && PWRITE;

    // =========================================================================
    // 2. Control registers (reset by the system reset)
    // =========================================================================
    logic        reg_periph_rst;
    logic [31:0] reg_reset_vector;
    logic        reg_remap_en;
    logic [3:0]  soft_core_cnt;      // soft core reset pulse: 16 cycles
    logic        por_occurred;
    logic        dbg_reset_occurred;
    logic        core_boot_dbg_q;

    wire soft_core_trigger = apb_wr && (PADDR == REG_RESET_CTRL) && PSTRB[0] && PWDATA[0];
    wire soft_core_active  = (soft_core_cnt != 4'd0);

    always_ff @(posedge PCLK or negedge internal_sys_rst_n) begin
        if (!internal_sys_rst_n) begin
            reg_periph_rst     <= 1'b0;
            reg_reset_vector   <= RESET_VECTOR_DEFAULT;
            reg_remap_en       <= 1'b0;
            soft_core_cnt      <= 4'd0;
            por_occurred       <= 1'b1;
            dbg_reset_occurred <= 1'b0;
            core_boot_dbg_q    <= 1'b0;
        end else begin
            // soft core reset pulse
            if (soft_core_trigger)     soft_core_cnt <= 4'hF;
            else if (soft_core_active) soft_core_cnt <= soft_core_cnt - 4'd1;

            // which source reset the core last (picks the first-fetch address)
            if (dbg_core_reset_i)       core_boot_dbg_q <= 1'b1;
            else if (soft_core_trigger) core_boot_dbg_q <= 1'b0;

            // reset-cause flags (W1C)
            if (dbg_core_reset_i)
                dbg_reset_occurred <= 1'b1;
            else if (apb_wr && (PADDR == REG_RESET_CTRL) && PSTRB[0] && PWDATA[5])
                dbg_reset_occurred <= 1'b0;
            if (apb_wr && (PADDR == REG_RESET_CTRL) && PSTRB[0] && PWDATA[4])
                por_occurred <= 1'b0;

            // RW registers
            if (apb_wr) begin
                case (PADDR)
                    REG_RESET_CTRL: if (PSTRB[0]) reg_periph_rst <= PWDATA[1];
                    REG_RESET_VEC: begin
                        if (PSTRB[0]) reg_reset_vector[ 7: 0] <= PWDATA[ 7: 0];
                        if (PSTRB[1]) reg_reset_vector[15: 8] <= PWDATA[15: 8];
                        if (PSTRB[2]) reg_reset_vector[23:16] <= PWDATA[23:16];
                        if (PSTRB[3]) reg_reset_vector[31:24] <= PWDATA[31:24];
                    end
                    REG_REMAP_CTRL: if (PSTRB[0]) reg_remap_en <= PWDATA[0];
                    default: ;
                endcase
            end
        end
    end

    // =========================================================================
    // 3. Core and peripheral resets: registered, cleared asynchronously by the
    //    system reset, set/released on the clock (no combinational reset logic)
    // =========================================================================
    logic core_rst_n_q;
    logic periph_rst_n_q;

    always_ff @(posedge PCLK or negedge internal_sys_rst_n) begin
        if (!internal_sys_rst_n) begin
            core_rst_n_q   <= 1'b0;
            periph_rst_n_q <= 1'b0;
        end else begin
            core_rst_n_q   <= ~(dbg_core_reset_i | soft_core_active);
            periph_rst_n_q <= ~reg_periph_rst;
        end
    end

    assign core_rst_n_o    = test_mode_i ? ext_rst_n : core_rst_n_q;
    assign periph_rst_n_o  = test_mode_i ? ext_rst_n : periph_rst_n_q;
    assign core_boot_dbg_o = core_boot_dbg_q;
    assign remap_en_o      = reg_remap_en;
    assign reset_vector_o  = reg_reset_vector;

    // =========================================================================
    // 4. APB read multiplexer
    // =========================================================================
    assign PREADY = 1'b1; // zero-wait-state peripheral

    always_comb begin
        PRDATA = '0;
        if (PSEL) begin
            case (PADDR)
                REG_RESET_CTRL: PRDATA = {26'd0, dbg_reset_occurred, por_occurred, 2'b00,
                                          reg_periph_rst, soft_core_active};
                REG_RESET_VEC:  PRDATA = reg_reset_vector;
                REG_REMAP_CTRL: PRDATA = {31'd0, reg_remap_en};
                REG_SYS_ID:     PRDATA = SYS_ID_VAL;
                default:        PRDATA = 32'hDEAD_BEEF;
            endcase
        end
    end

endmodule
