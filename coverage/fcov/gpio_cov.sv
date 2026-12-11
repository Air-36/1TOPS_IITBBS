// =============================================================================
// gpio_cov - GPIO (checklist 6.3, 6.4, 6.5)
// Bound into gpio_apb: GPIO unit UVM bench, coreless / full-SoC UVM tests, suite 05.
// Check: an enabled input edge always sets its RISE_IP / FALL_IP bit (unless the same bit
// is cleared by a W1C write in that cycle). gpio_apb skips edge capture in any cycle with
// an APB write to the GPIO (finding F-4); the check reports it (once, or as an error with
// +define+FCOV_FINDINGS_FATAL) and the scenario is a coverage goal.
// =============================================================================
`ifndef GPIO_COV_SV
`define GPIO_COV_SV
module gpio_cov (
  input logic        PCLK, PRESETn,
  input logic        memwrite,
  input logic [ 7:0] PADDR,
  input logic [31:0] PWDATA,
  input logic [31:0] GPIOIN, input_en, gpioin_d, GPIOEN, GPIOOUT,
  input logic [31:0] rise_ie, rise_ip, fall_ie, fall_ip, high_ie, high_ip, low_ie, low_ip,
  input logic        GPIOIntr
);
  timeunit 1ns; timeprecision 1ps;

  localparam logic [7:0] RISE_IP = 8'h1C, FALL_IP = 8'h24, HIGH_IP = 8'h2C, LOW_IP = 8'h34;

  covergroup cg_irq with function sample(logic [3:0] typ_active, logic [3:0] w1c);
    option.per_instance = 1;
    option.name = "gpio_interrupts";
    // interrupt raised by each type (pending & enabled): rise, fall, high, low
    cp_rise: coverpoint typ_active[0] { bins hit = {1}; }
    cp_fall: coverpoint typ_active[1] { bins hit = {1}; }
    cp_high: coverpoint typ_active[2] { bins hit = {1}; }
    cp_low:  coverpoint typ_active[3] { bins hit = {1}; }
    // W1C clear of a pending bit of each type
    cp_w1c_rise: coverpoint w1c[0] { bins hit = {1}; }
    cp_w1c_fall: coverpoint w1c[1] { bins hit = {1}; }
    cp_w1c_high: coverpoint w1c[2] { bins hit = {1}; }
    cp_w1c_low:  coverpoint w1c[3] { bins hit = {1}; }
  endgroup

  covergroup cg_pins with function sample(logic [3:0] rise_lane, logic [3:0] fall_lane,
                                          bit masked_edge, bit edge_on_write, logic [3:0] oe_lane);
    option.per_instance = 1;
    option.name = "gpio_pins";
    // edges detected in each byte lane of the 32 pins
    cp_rise_l0: coverpoint rise_lane[0] { bins hit = {1}; }
    cp_rise_l1: coverpoint rise_lane[1] { bins hit = {1}; }
    cp_rise_l2: coverpoint rise_lane[2] { bins hit = {1}; }
    cp_rise_l3: coverpoint rise_lane[3] { bins hit = {1}; }
    cp_fall_l0: coverpoint fall_lane[0] { bins hit = {1}; }
    cp_fall_l1: coverpoint fall_lane[1] { bins hit = {1}; }
    cp_fall_l2: coverpoint fall_lane[2] { bins hit = {1}; }
    cp_fall_l3: coverpoint fall_lane[3] { bins hit = {1}; }
    // an edge on a pin whose input is disabled (must be ignored)
    cp_masked: coverpoint masked_edge { bins hit = {1}; }
    // an enabled edge in the same cycle as an APB write to the GPIO (F-4)
    cp_edge_on_write: coverpoint edge_on_write { bins hit = {1}; }
    // outputs driven in each byte lane
    cp_oe_l0: coverpoint oe_lane[0] { bins hit = {1}; }
    cp_oe_l1: coverpoint oe_lane[1] { bins hit = {1}; }
    cp_oe_l2: coverpoint oe_lane[2] { bins hit = {1}; }
    cp_oe_l3: coverpoint oe_lane[3] { bins hit = {1}; }
  endgroup

  cg_irq  u_cg_irq  = new();
  cg_pins u_cg_pins = new();

  logic [31:0] exp_rise, exp_fall, clr_rise, clr_fall, oe_d;
  logic [3:0]  act_d;
  logic        chk_v;
  bit          f4_seen;

  function automatic logic [3:0] lanes(logic [31:0] v);
    return {|v[31:24], |v[23:16], |v[15:8], |v[7:0]};
  endfunction

  always @(posedge PCLK) begin
    if (PRESETn) begin
      logic [31:0] in_en, rise, fall;
      logic [3:0]  act, w1c;
      in_en = GPIOIN & input_en;
      rise  = in_en & ~gpioin_d;
      fall  = ~in_en & gpioin_d;
      act   = {|(low_ip & low_ie), |(high_ip & high_ie), |(fall_ip & fall_ie), |(rise_ip & rise_ie)};
      w1c   = {memwrite && PADDR == LOW_IP  && |(PWDATA & low_ip),
               memwrite && PADDR == HIGH_IP && |(PWDATA & high_ip),
               memwrite && PADDR == FALL_IP && |(PWDATA & fall_ip),
               memwrite && PADDR == RISE_IP && |(PWDATA & rise_ip)};
      if ((act & ~act_d) != 4'd0 || w1c != 4'd0)
        u_cg_irq.sample(act & ~act_d, w1c);
      if (rise != 0 || fall != 0 || ((GPIOIN ^ gpioin_d) & ~input_en) != 0 || GPIOEN != oe_d)
        u_cg_pins.sample(lanes(rise), lanes(fall), ((GPIOIN ^ gpioin_d) & ~input_en) != 0,
                         memwrite && (rise | fall) != 0, lanes(GPIOEN & ~oe_d));
      // edge capture check (one cycle later)
      if (chk_v && (((exp_rise & ~clr_rise) & ~rise_ip) != 0 || ((exp_fall & ~clr_fall) & ~fall_ip) != 0)
          && !f4_seen) begin
        f4_seen = 1'b1;
`ifdef FCOV_FINDINGS_FATAL
        $error("[FCOV FINDING F-4] gpio: input edge lost (RISE_IP 0x%08h FALL_IP 0x%08h, expected bits 0x%08h / 0x%08h)",
               rise_ip, fall_ip, exp_rise, exp_fall);
`else
        $warning("[FCOV FINDING F-4] gpio: input edge lost (RISE_IP 0x%08h FALL_IP 0x%08h, expected bits 0x%08h / 0x%08h); reported once, see coverage_impl.md",
                 rise_ip, fall_ip, exp_rise, exp_fall);
`endif
      end
    end
  end

  always_ff @(posedge PCLK or negedge PRESETn) begin
    if (!PRESETn) begin
      exp_rise <= '0; exp_fall <= '0; clr_rise <= '0; clr_fall <= '0; chk_v <= 1'b0;
      act_d <= '0; oe_d <= '0;
    end else begin
      exp_rise <= (GPIOIN & input_en) & ~gpioin_d;
      exp_fall <= ~(GPIOIN & input_en) & gpioin_d;
      clr_rise <= (memwrite && PADDR == RISE_IP) ? PWDATA : 32'd0;
      clr_fall <= (memwrite && PADDR == FALL_IP) ? PWDATA : 32'd0;
      chk_v    <= 1'b1;
      act_d    <= {|(low_ip & low_ie), |(high_ip & high_ie), |(fall_ip & fall_ie), |(rise_ip & rise_ie)};
      oe_d     <= GPIOEN;
    end
  end
endmodule

module cov_bind_gpio;
  timeunit 1ns; timeprecision 1ps;
  bind gpio_apb gpio_cov u_gpio_cov (
    .PCLK(PCLK), .PRESETn(PRESETn), .memwrite(memwrite), .PADDR(PADDR), .PWDATA(PWDATA),
    .GPIOIN(GPIOIN), .input_en(input_en), .gpioin_d(gpioin_d), .GPIOEN(GPIOEN), .GPIOOUT(GPIOOUT),
    .rise_ie(rise_ie), .rise_ip(rise_ip), .fall_ie(fall_ie), .fall_ip(fall_ip),
    .high_ie(high_ie), .high_ip(high_ip), .low_ie(low_ie), .low_ip(low_ip), .GPIOIntr(GPIOIntr)
  );
endmodule
`endif
