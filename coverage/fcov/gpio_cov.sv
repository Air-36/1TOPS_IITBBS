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
  input logic        GPIOIntr,
  input logic        PSEL, PENABLE, PWRITE          // register reads (added 2026-12-14)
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

  // every register (and the unmapped offsets) read and written
  typedef enum int {GA_IN_VAL, GA_IN_EN, GA_OUT_EN, GA_OUT_VAL, GA_RISE_IE, GA_RISE_IP, GA_FALL_IE,
                    GA_FALL_IP, GA_HIGH_IE, GA_HIGH_IP, GA_LOW_IE, GA_LOW_IP, GA_HOLE} gareg_e;
  covergroup cg_acc with function sample(gareg_e r, bit wr);
    option.per_instance = 1;
    option.name = "gpio_access";
    cp_r: coverpoint r;
    cp_wr: coverpoint wr { bins read = {0}; bins write = {1}; }
    x_r_wr: cross cp_r, cp_wr;
  endgroup

  // every pin: rising and falling input edge captured
  covergroup cg_pin with function sample(int unsigned pin, bit fall);
    option.per_instance = 1;
    option.name = "gpio_pin_edges";
    cp_pin: coverpoint pin { bins p[] = {[0:31]}; }
    cp_dir: coverpoint fall { bins rise = {0}; bins fall = {1}; }
    x_pin_dir: cross cp_pin, cp_dir;
  endgroup

  // outputs: every byte lane driven 0->1 and 1->0, and its output enable turned off
  covergroup cg_out with function sample(logic [3:0] out_rise, logic [3:0] out_fall, logic [3:0] oe_off);
    option.per_instance = 1;
    option.name = "gpio_outputs";
    cp_r0: coverpoint out_rise[0] { bins hit = {1}; }
    cp_r1: coverpoint out_rise[1] { bins hit = {1}; }
    cp_r2: coverpoint out_rise[2] { bins hit = {1}; }
    cp_r3: coverpoint out_rise[3] { bins hit = {1}; }
    cp_f0: coverpoint out_fall[0] { bins hit = {1}; }
    cp_f1: coverpoint out_fall[1] { bins hit = {1}; }
    cp_f2: coverpoint out_fall[2] { bins hit = {1}; }
    cp_f3: coverpoint out_fall[3] { bins hit = {1}; }
    cp_d0: coverpoint oe_off[0] { bins hit = {1}; }
    cp_d1: coverpoint oe_off[1] { bins hit = {1}; }
    cp_d2: coverpoint oe_off[2] { bins hit = {1}; }
    cp_d3: coverpoint oe_off[3] { bins hit = {1}; }
  endgroup

  // corner cases: an edge made by INPUT_EN (pin already high when enabled / still high when
  // disabled), an interrupt enable set while its pending bit is already set, two or more
  // interrupt types active together
  covergroup cg_corner with function sample(bit rise_by_en, bit fall_by_dis, bit ie_late, bit multi);
    option.per_instance = 1;
    option.name = "gpio_corners";
    cp_rise_by_en:  coverpoint rise_by_en  { bins hit = {1}; }
    cp_fall_by_dis: coverpoint fall_by_dis { bins hit = {1}; }
    cp_ie_late:     coverpoint ie_late     { bins hit = {1}; }
    cp_multi:       coverpoint multi       { bins hit = {1}; }
  endgroup

  cg_irq    u_cg_irq    = new();
  cg_pins   u_cg_pins   = new();
  cg_acc    u_cg_acc    = new();
  cg_pin    u_cg_pin    = new();
  cg_out    u_cg_out    = new();
  cg_corner u_cg_corner = new();

  function automatic gareg_e gareg(logic [7:0] a);
    case (a)
      8'h00: return GA_IN_VAL;  8'h04: return GA_IN_EN;   8'h08: return GA_OUT_EN;  8'h0C: return GA_OUT_VAL;
      8'h18: return GA_RISE_IE; 8'h1C: return GA_RISE_IP; 8'h20: return GA_FALL_IE; 8'h24: return GA_FALL_IP;
      8'h28: return GA_HIGH_IE; 8'h2C: return GA_HIGH_IP; 8'h30: return GA_LOW_IE;  8'h34: return GA_LOW_IP;
      default: return GA_HOLE;
    endcase
  endfunction
  logic [31:0] pin_raw_d, out_d;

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
      // register map, pins, outputs, corners (added 2026-12-14)
      if (PSEL && PENABLE) u_cg_acc.sample(gareg(PADDR), PWRITE);
      for (int b = 0; b < 32; b++) begin
        if (rise[b]) u_cg_pin.sample(b, 1'b0);
        if (fall[b]) u_cg_pin.sample(b, 1'b1);
      end
      if (GPIOOUT != out_d || GPIOEN != oe_d)
        u_cg_out.sample(lanes(GPIOOUT & ~out_d), lanes(~GPIOOUT & out_d), lanes(~GPIOEN & oe_d));
      begin
        bit rbe, fbd, late, multi;
        rbe   = (rise & pin_raw_d) != 32'd0;                  // pin was already high: INPUT_EN made it
        fbd   = (fall & GPIOIN) != 32'd0;                     // pin still high: INPUT_EN removed it
        late  = memwrite && ((PADDR == 8'h18 && |(PWDATA & ~rise_ie & rise_ip)) ||
                             (PADDR == 8'h20 && |(PWDATA & ~fall_ie & fall_ip)) ||
                             (PADDR == 8'h28 && |(PWDATA & ~high_ie & high_ip)) ||
                             (PADDR == 8'h30 && |(PWDATA & ~low_ie  & low_ip)));
        multi = $countones(act) >= 2 && $countones(act_d) < 2;
        if (rbe || fbd || late || multi) u_cg_corner.sample(rbe, fbd, late, multi);
      end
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
      act_d <= '0; oe_d <= '0; pin_raw_d <= '0; out_d <= '0;
    end else begin
      pin_raw_d <= GPIOIN; out_d <= GPIOOUT;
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
    .high_ie(high_ie), .high_ip(high_ip), .low_ie(low_ie), .low_ip(low_ip), .GPIOIntr(GPIOIntr),
    .PSEL(PSEL), .PENABLE(PENABLE), .PWRITE(PWRITE)
  );
endmodule
`endif
