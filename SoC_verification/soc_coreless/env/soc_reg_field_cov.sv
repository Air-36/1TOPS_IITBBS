// =============================================================================
// Component: soc_reg_field_cov
// Purpose: Register access and register FIELD coverage for every SoC peripheral
//          (checklist item 6.3). Passive: subscribes to the AHB master monitor and decodes
//          completed, OKAY transfers to the peripheral windows.
//
//            reg_read_cg / reg_write_cg : every register read / written at least once
//            sysctrl_cg, gpio_cg, clint_cg, plic_cg, uart_cg, spi_cg : field values written
//            spi_mode_cg                : SCKMODE x CSMODE cross (shadow state)
//
//          Register maps follow the RTL in source/uncore (*_apb.sv). UART registers are at
//          byte offsets 0..7 (PADDR[2:0]); LCR.DLAB selects RBR/THR/IER vs DLL/DLM.
//          The accelerator socket at 0x3000_0000 is empty and has no registers.
// =============================================================================

`ifndef SOC_REG_FIELD_COV_SV
`define SOC_REG_FIELD_COV_SV

class soc_reg_field_cov extends uvm_subscriber #(ahb_transfer#(32, 32));
    `uvm_component_utils(soc_reg_field_cov)

    typedef enum {
        R_NONE,
        // SYSCTRL 0x1008_0000
        R_SYS_RESET_CTRL, R_SYS_RESET_VEC, R_SYS_BOOT_STATUS, R_SYS_REMAP, R_SYS_CLK_CTRL,
        R_SYS_SCRATCH, R_SYS_ID,
        // GPIO 0x1006_0000
        R_GPIO_IN_VAL, R_GPIO_IN_EN, R_GPIO_OUT_EN, R_GPIO_OUT_VAL,
        R_GPIO_RISE_IE, R_GPIO_RISE_IP, R_GPIO_FALL_IE, R_GPIO_FALL_IP,
        R_GPIO_HIGH_IE, R_GPIO_HIGH_IP, R_GPIO_LOW_IE, R_GPIO_LOW_IP,
        // CLINT 0x0200_0000
        R_CLINT_MSIP, R_CLINT_MTIMECMP, R_CLINT_MTIMECMPH, R_CLINT_MTIME, R_CLINT_MTIMEH,
        // PLIC 0x0C00_0000
        R_PLIC_PRIO1, R_PLIC_PRIO2, R_PLIC_PRIO3, R_PLIC_PRIO4, R_PLIC_PENDING, R_PLIC_ENABLE,
        R_PLIC_THRESHOLD, R_PLIC_CLAIM,
        // UART 0x1000_0000 (byte offsets)
        R_UART_RBR_THR, R_UART_DLL, R_UART_IER, R_UART_DLM, R_UART_IIR_FCR, R_UART_LCR,
        R_UART_MCR, R_UART_LSR, R_UART_MSR, R_UART_SCR,
        // SPI 0x1004_0000
        R_SPI_SCKDIV, R_SPI_SCKMODE, R_SPI_CSID, R_SPI_CSDEF, R_SPI_CSMODE, R_SPI_DELAY0,
        R_SPI_DELAY1, R_SPI_FMT, R_SPI_TXDATA, R_SPI_RXDATA, R_SPI_TXMARK, R_SPI_RXMARK,
        R_SPI_IE, R_SPI_IP
    } reg_id_e;

    // Shadow state needed to decode / cross
    bit       uart_dlab;
    bit [1:0] spi_sckmode, spi_csmode;

    virtual soc_rst_if rst_vif;
    int unsigned n_sampled;

    // -------------------------------------------------------------------------
    // Register access coverage
    // -------------------------------------------------------------------------
    covergroup reg_read_cg with function sample(reg_id_e id);
        option.per_instance = 1;
        cp_read: coverpoint id { ignore_bins none = {R_NONE}; }
    endgroup

    covergroup reg_write_cg with function sample(reg_id_e id);
        option.per_instance = 1;
        cp_write: coverpoint id {
            // read-only registers (writes are legal but ignored; checked by soc_reg_all_test)
            ignore_bins ro = {R_NONE, R_SYS_BOOT_STATUS, R_SYS_ID, R_GPIO_IN_VAL, R_PLIC_PENDING,
                              R_PLIC_CLAIM, R_UART_LSR, R_UART_MSR, R_SPI_RXDATA, R_SPI_IP};
        }
    endgroup

    // -------------------------------------------------------------------------
    // SYSCTRL fields
    // -------------------------------------------------------------------------
    covergroup sysctrl_cg with function sample(reg_id_e id, bit [31:0] d);
        option.per_instance = 1;
        cp_soft_core_rst_n  : coverpoint d[0] iff (id == R_SYS_RESET_CTRL);
        cp_soft_periph_rst_n: coverpoint d[1] iff (id == R_SYS_RESET_CTRL);
        cp_por_w1c          : coverpoint d[4] iff (id == R_SYS_RESET_CTRL);
        cp_dbg_w1c          : coverpoint d[5] iff (id == R_SYS_RESET_CTRL);
        cp_reset_vec        : coverpoint d iff (id == R_SYS_RESET_VEC) {
            bins boot_rom = {32'h0000_1000};
            bins iram     = {32'h8000_0000};
            bins other    = {[32'h0000_0000 : 32'h0000_0FFF], [32'h0000_1001 : 32'h7FFF_FFFF],
                             [32'h8000_0001 : 32'hFFFF_FFFF]};
        }
        cp_remap_en         : coverpoint d[0] iff (id == R_SYS_REMAP);
        cp_clk_gate_mask    : coverpoint d[7:0] iff (id == R_SYS_CLK_CTRL) {
            bins none = {8'h00}; bins all = {8'hFF}; bins some = {[8'h01 : 8'hFE]};
        }
        cp_scratchpad       : coverpoint d iff (id == R_SYS_SCRATCH) {
            bins zero = {32'h0}; bins ones = {32'hFFFF_FFFF}; bins other = {[32'h1 : 32'hFFFF_FFFE]};
        }
    endgroup

    // -------------------------------------------------------------------------
    // GPIO fields (all registers are 32 one-bit fields; value classes per register)
    // -------------------------------------------------------------------------
    covergroup gpio_cg with function sample(reg_id_e id, bit [31:0] d);
        option.per_instance = 1;
        cp_input_en  : coverpoint d iff (id == R_GPIO_IN_EN)   { bins zero = {0}; bins ones = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_output_en : coverpoint d iff (id == R_GPIO_OUT_EN)  { bins zero = {0}; bins ones = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_output_val: coverpoint d iff (id == R_GPIO_OUT_VAL) { bins zero = {0}; bins ones = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_rise_ie   : coverpoint d iff (id == R_GPIO_RISE_IE) { bins zero = {0}; bins ones = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_fall_ie   : coverpoint d iff (id == R_GPIO_FALL_IE) { bins zero = {0}; bins ones = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_high_ie   : coverpoint d iff (id == R_GPIO_HIGH_IE) { bins zero = {0}; bins ones = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_low_ie    : coverpoint d iff (id == R_GPIO_LOW_IE)  { bins zero = {0}; bins ones = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_rise_ip_w1c: coverpoint d iff (id == R_GPIO_RISE_IP) { bins none = {0}; bins all = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_fall_ip_w1c: coverpoint d iff (id == R_GPIO_FALL_IP) { bins none = {0}; bins all = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_high_ip_w1c: coverpoint d iff (id == R_GPIO_HIGH_IP) { bins none = {0}; bins all = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
        cp_low_ip_w1c : coverpoint d iff (id == R_GPIO_LOW_IP)  { bins none = {0}; bins all = {32'hFFFF_FFFF}; bins some = {[1 : 32'hFFFF_FFFE]}; }
    endgroup

    // -------------------------------------------------------------------------
    // CLINT fields
    // -------------------------------------------------------------------------
    covergroup clint_cg with function sample(reg_id_e id, bit [31:0] d);
        option.per_instance = 1;
        cp_msip       : coverpoint d[0] iff (id == R_CLINT_MSIP);
        cp_mtimecmp_lo: coverpoint d iff (id == R_CLINT_MTIMECMP)  { bins zero = {0}; bins max = {32'hFFFF_FFFF}; bins other = {[1 : 32'hFFFF_FFFE]}; }
        cp_mtimecmp_hi: coverpoint d iff (id == R_CLINT_MTIMECMPH) { bins zero = {0}; bins max = {32'hFFFF_FFFF}; bins other = {[1 : 32'hFFFF_FFFE]}; }
        cp_mtime_lo   : coverpoint d iff (id == R_CLINT_MTIME)     { bins zero = {0}; bins other = {[1 : 32'hFFFF_FFFF]}; }
        cp_mtime_hi   : coverpoint d iff (id == R_CLINT_MTIMEH)    { bins zero = {0}; bins other = {[1 : 32'hFFFF_FFFF]}; }
    endgroup

    // -------------------------------------------------------------------------
    // PLIC fields: priority (0..7) per source, enable per source, threshold (0..7)
    // -------------------------------------------------------------------------
    covergroup plic_cg with function sample(reg_id_e id, bit [31:0] d);
        option.per_instance = 1;
        cp_prio_uart: coverpoint d[2:0] iff (id == R_PLIC_PRIO1);
        cp_prio_gpio: coverpoint d[2:0] iff (id == R_PLIC_PRIO2);
        cp_prio_spi : coverpoint d[2:0] iff (id == R_PLIC_PRIO3);
        cp_prio_sdc : coverpoint d[2:0] iff (id == R_PLIC_PRIO4);
        cp_en_uart  : coverpoint d[1] iff (id == R_PLIC_ENABLE);
        cp_en_gpio  : coverpoint d[2] iff (id == R_PLIC_ENABLE);
        cp_en_spi   : coverpoint d[3] iff (id == R_PLIC_ENABLE);
        cp_en_sdc   : coverpoint d[4] iff (id == R_PLIC_ENABLE);
        cp_threshold: coverpoint d[2:0] iff (id == R_PLIC_THRESHOLD);
    endgroup

    // -------------------------------------------------------------------------
    // UART (16550 register set) fields
    // -------------------------------------------------------------------------
    covergroup uart_cg with function sample(reg_id_e id, bit [7:0] d);
        option.per_instance = 1;
        cp_lcr_wls   : coverpoint d[1:0] iff (id == R_UART_LCR);     // 5/6/7/8 data bits
        cp_lcr_stb   : coverpoint d[2]   iff (id == R_UART_LCR);     // 1 / 2 stop bits
        cp_lcr_pen   : coverpoint d[3]   iff (id == R_UART_LCR);     // parity enable
        cp_lcr_eps   : coverpoint d[4]   iff (id == R_UART_LCR);     // even parity
        cp_lcr_stick : coverpoint d[5]   iff (id == R_UART_LCR);
        cp_lcr_break : coverpoint d[6]   iff (id == R_UART_LCR);
        cp_lcr_dlab  : coverpoint d[7]   iff (id == R_UART_LCR);
        x_lcr_frame  : cross cp_lcr_wls, cp_lcr_stb, cp_lcr_pen;
        cp_ier_erbfi : coverpoint d[0]   iff (id == R_UART_IER);
        cp_ier_etbei : coverpoint d[1]   iff (id == R_UART_IER);
        cp_ier_elsi  : coverpoint d[2]   iff (id == R_UART_IER);
        cp_ier_edssi : coverpoint d[3]   iff (id == R_UART_IER);
        cp_fcr_en    : coverpoint d[0]   iff (id == R_UART_IIR_FCR);
        cp_fcr_rxrst : coverpoint d[1]   iff (id == R_UART_IIR_FCR);
        cp_fcr_txrst : coverpoint d[2]   iff (id == R_UART_IIR_FCR);
        cp_fcr_trig  : coverpoint d[7:6] iff (id == R_UART_IIR_FCR);
        cp_mcr_dtr   : coverpoint d[0]   iff (id == R_UART_MCR);
        cp_mcr_rts   : coverpoint d[1]   iff (id == R_UART_MCR);
        cp_mcr_out1  : coverpoint d[2]   iff (id == R_UART_MCR);
        cp_mcr_out2  : coverpoint d[3]   iff (id == R_UART_MCR);
        cp_mcr_loop  : coverpoint d[4]   iff (id == R_UART_MCR);
        cp_dll       : coverpoint d iff (id == R_UART_DLL) { bins zero = {0}; bins div_lo = {[1:15]}; bins div_hi = {[16:255]}; }
        cp_dlm       : coverpoint d iff (id == R_UART_DLM) { bins zero = {0}; bins nonzero = {[1:255]}; }
        cp_scr       : coverpoint d iff (id == R_UART_SCR) { bins zero = {0}; bins ones = {8'hFF}; bins other = {[1:254]}; }
        cp_thr       : coverpoint d iff (id == R_UART_RBR_THR) { bins control = {[0:31]}; bins printable = {[32:126]}; bins high = {[127:255]}; }
    endgroup

    // -------------------------------------------------------------------------
    // SPI fields
    // -------------------------------------------------------------------------
    covergroup spi_cg with function sample(reg_id_e id, bit [31:0] d);
        option.per_instance = 1;
        cp_sckdiv : coverpoint d[11:0] iff (id == R_SPI_SCKDIV) {
            bins zero = {0}; bins fast = {[1:3]}; bins mid = {[4:99]}; bins slow = {[100:4095]};
        }
        cp_sckmode: coverpoint d[1:0] iff (id == R_SPI_SCKMODE);           // CPOL/CPHA: 4 modes
        cp_csid   : coverpoint d[1:0] iff (id == R_SPI_CSID);
        cp_csdef  : coverpoint d[3:0] iff (id == R_SPI_CSDEF) { bins all_high = {4'hF}; bins some_low = {[0:14]}; }
        cp_csmode : coverpoint d[1:0] iff (id == R_SPI_CSMODE) {
            bins auto_ = {0}; bins reserved = {1}; bins hold = {2}; bins off = {3};
        }
        cp_cssck  : coverpoint d[7:0]   iff (id == R_SPI_DELAY0) { bins zero = {0}; bins one = {1}; bins more = {[2:255]}; }
        cp_sckcs  : coverpoint d[23:16] iff (id == R_SPI_DELAY0) { bins zero = {0}; bins one = {1}; bins more = {[2:255]}; }
        cp_intercs: coverpoint d[7:0]   iff (id == R_SPI_DELAY1) { bins zero = {0}; bins one = {1}; bins more = {[2:255]}; }
        cp_interxfr: coverpoint d[23:16] iff (id == R_SPI_DELAY1) { bins zero = {0}; bins one = {1}; bins more = {[2:255]}; }
        cp_fmt_len: coverpoint d[19:16] iff (id == R_SPI_FMT) { bins len[] = {[1:8]}; bins unsupported = {0, [9:15]}; }
        cp_fmt_endian: coverpoint d[2] iff (id == R_SPI_FMT);              // 0 MSB first, 1 LSB first
        cp_txmark : coverpoint d[2:0] iff (id == R_SPI_TXMARK);
        cp_rxmark : coverpoint d[2:0] iff (id == R_SPI_RXMARK);
        cp_ie_txwm: coverpoint d[0] iff (id == R_SPI_IE);
        cp_ie_rxwm: coverpoint d[1] iff (id == R_SPI_IE);
        cp_txdata : coverpoint d[7:0] iff (id == R_SPI_TXDATA) { bins zero = {0}; bins ones = {8'hFF}; bins other = {[1:254]}; }
    endgroup

    covergroup spi_mode_cg with function sample(bit [1:0] sckmode, bit [1:0] csmode);
        option.per_instance = 1;
        cp_sckmode: coverpoint sckmode;
        cp_csmode : coverpoint csmode { bins auto_ = {0}; bins hold = {2}; bins off = {3}; ignore_bins reserved = {1}; }
        x_mode    : cross cp_sckmode, cp_csmode;
    endgroup

    function new(string name, uvm_component parent);
        super.new(name, parent);
        reg_read_cg  = new();
        reg_write_cg = new();
        sysctrl_cg   = new();
        gpio_cg      = new();
        clint_cg     = new();
        plic_cg      = new();
        uart_cg      = new();
        spi_cg       = new();
        spi_mode_cg  = new();
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        void'(uvm_config_db#(virtual soc_rst_if)::get(this, "", "rst_ctl_vif", rst_vif));
    endfunction

    // Address -> register (exact register addresses only; aliases are not counted)
    function reg_id_e decode(bit [31:0] a);
        case (a)
            32'h1008_0000: return R_SYS_RESET_CTRL;
            32'h1008_0004: return R_SYS_RESET_VEC;
            32'h1008_0008: return R_SYS_BOOT_STATUS;
            32'h1008_000C: return R_SYS_REMAP;
            32'h1008_0010: return R_SYS_CLK_CTRL;
            32'h1008_0014: return R_SYS_SCRATCH;
            32'h1008_0018: return R_SYS_ID;
            32'h1006_0000: return R_GPIO_IN_VAL;
            32'h1006_0004: return R_GPIO_IN_EN;
            32'h1006_0008: return R_GPIO_OUT_EN;
            32'h1006_000C: return R_GPIO_OUT_VAL;
            32'h1006_0018: return R_GPIO_RISE_IE;
            32'h1006_001C: return R_GPIO_RISE_IP;
            32'h1006_0020: return R_GPIO_FALL_IE;
            32'h1006_0024: return R_GPIO_FALL_IP;
            32'h1006_0028: return R_GPIO_HIGH_IE;
            32'h1006_002C: return R_GPIO_HIGH_IP;
            32'h1006_0030: return R_GPIO_LOW_IE;
            32'h1006_0034: return R_GPIO_LOW_IP;
            32'h0200_0000: return R_CLINT_MSIP;
            32'h0200_4000: return R_CLINT_MTIMECMP;
            32'h0200_4004: return R_CLINT_MTIMECMPH;
            32'h0200_BFF8: return R_CLINT_MTIME;
            32'h0200_BFFC: return R_CLINT_MTIMEH;
            32'h0C00_0004: return R_PLIC_PRIO1;
            32'h0C00_0008: return R_PLIC_PRIO2;
            32'h0C00_000C: return R_PLIC_PRIO3;
            32'h0C00_0010: return R_PLIC_PRIO4;
            32'h0C00_1000: return R_PLIC_PENDING;
            32'h0C00_2000: return R_PLIC_ENABLE;
            32'h0C20_0000: return R_PLIC_THRESHOLD;
            32'h0C20_0004: return R_PLIC_CLAIM;
            32'h1000_0000: return uart_dlab ? R_UART_DLL : R_UART_RBR_THR;
            32'h1000_0001: return uart_dlab ? R_UART_DLM : R_UART_IER;
            32'h1000_0002: return R_UART_IIR_FCR;
            32'h1000_0003: return R_UART_LCR;
            32'h1000_0004: return R_UART_MCR;
            32'h1000_0005: return R_UART_LSR;
            32'h1000_0006: return R_UART_MSR;
            32'h1000_0007: return R_UART_SCR;
            32'h1004_0000: return R_SPI_SCKDIV;
            32'h1004_0004: return R_SPI_SCKMODE;
            32'h1004_0010: return R_SPI_CSID;
            32'h1004_0014: return R_SPI_CSDEF;
            32'h1004_0018: return R_SPI_CSMODE;
            32'h1004_0028: return R_SPI_DELAY0;
            32'h1004_002C: return R_SPI_DELAY1;
            32'h1004_0040: return R_SPI_FMT;
            32'h1004_0048: return R_SPI_TXDATA;
            32'h1004_004C: return R_SPI_RXDATA;
            32'h1004_0050: return R_SPI_TXMARK;
            32'h1004_0054: return R_SPI_RXMARK;
            32'h1004_0070: return R_SPI_IE;
            32'h1004_0074: return R_SPI_IP;
            default:       return R_NONE;
        endcase
    endfunction

    virtual function void write(ahb_transfer#(32, 32) t);
        reg_id_e id;
        if (t.resp != 1'b0) return;
        if (rst_vif != null && rst_vif.unsettled()) begin
            uart_dlab = 1'b0;                  // LCR resets to 0x03
            return;
        end
        id = decode(t.addr);
        if (id == R_NONE) return;
        n_sampled++;
        if (!t.write) begin
            reg_read_cg.sample(id);
            return;
        end
        reg_write_cg.sample(id);
        sysctrl_cg.sample(id, t.data);
        gpio_cg.sample(id, t.data);
        clint_cg.sample(id, t.data);
        plic_cg.sample(id, t.data);
        uart_cg.sample(id, t.data[7:0]);
        spi_cg.sample(id, t.data);
        if (id == R_UART_LCR) uart_dlab = t.data[7];
        if (id == R_SPI_SCKMODE || id == R_SPI_CSMODE) begin
            if (id == R_SPI_SCKMODE) spi_sckmode = t.data[1:0];
            else                     spi_csmode  = t.data[1:0];
            spi_mode_cg.sample(spi_sckmode, spi_csmode);
        end
    endfunction

    function real total();
        return (reg_read_cg.get_inst_coverage() + reg_write_cg.get_inst_coverage() +
                sysctrl_cg.get_inst_coverage() + gpio_cg.get_inst_coverage() +
                clint_cg.get_inst_coverage() + plic_cg.get_inst_coverage() +
                uart_cg.get_inst_coverage() + spi_cg.get_inst_coverage() +
                spi_mode_cg.get_inst_coverage()) / 9.0;
    endfunction

    virtual function void report_phase(uvm_phase phase);
        super.report_phase(phase);
        `uvm_info("REG_FIELD_COV", $sformatf("Register field coverage (%0d register accesses sampled):", n_sampled), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  register reads   %6.2f%%", reg_read_cg.get_inst_coverage()), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  register writes  %6.2f%%", reg_write_cg.get_inst_coverage()), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  SYSCTRL fields   %6.2f%%", sysctrl_cg.get_inst_coverage()), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  GPIO fields      %6.2f%%", gpio_cg.get_inst_coverage()), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  CLINT fields     %6.2f%%", clint_cg.get_inst_coverage()), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  PLIC fields      %6.2f%%", plic_cg.get_inst_coverage()), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  UART fields      %6.2f%%", uart_cg.get_inst_coverage()), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  SPI fields       %6.2f%%", spi_cg.get_inst_coverage()), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  SPI mode x CS    %6.2f%%", spi_mode_cg.get_inst_coverage()), UVM_LOW)
        `uvm_info("REG_FIELD_COV", $sformatf("  REGISTER FIELD COVERAGE TOTAL %6.2f%%", total()), UVM_LOW)
    endfunction

endclass : soc_reg_field_cov

`endif // SOC_REG_FIELD_COV_SV
