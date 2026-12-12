// Pin map: connects the pins of the lanes to the pins of the chip.
//
// Output setting, one byte per chip pin:  [7:6] mode   [5:3] lane   [2:0] lane pin (0-3 P0-P3, 4 CK)
//   mode 0 off, 1 normal, 2 open drain (only ever pulls low), 3 inverted
// Input setting, 4 bits per lane input: which of the 16 sources below it listens to.
//   0-7 uio[0-7], 8-12 ui[3-7], 13 uo[2], 14 uo[3] (to listen to another lane), 15 constant 1
`default_nettype none

module pg_pinmux #(
    parameter int LANES = 8,
    parameter int LW    = 3
) (
    input  wire logic                      clk,
    input  wire logic                      rst_n,
    input  wire logic [LANES-1:0][4:0]     lane_out,
    input  wire logic [LANES-1:0][3:0]     lane_dir,
    output logic [LANES-1:0][3:0]          lane_in,
    input  wire logic [13:0][7:0]          out_cfg,      // 0-7 uio[0-7], 8-13 uo[2-7]
    input  wire logic [16*LANES-1:0]       in_cfg,
    input  wire logic [7:0]                uio_in,
    input  wire logic [4:0]                ui_in,        // ui[7:3]
    output logic [7:0]                     uio_out,
    output logic [7:0]                     uio_oe,
    output logic [5:0]                     uo_out        // uo[7:2]
);
  // Two flip-flops per input: the first one may catch a signal while it changes.
  logic [14:0] s1, s2;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s1 <= '1;
      s2 <= '1;
    end else begin
      s1 <= {uo_out[1:0], ui_in, uio_in};
      s2 <= s1;
    end
  end
  wire logic [15:0] src = {1'b1, s2};

  genvar l, p;
  generate
    for (l = 0; l < LANES; l = l + 1) begin : in_lane
      for (p = 0; p < 4; p = p + 1) begin : in_pin
        assign lane_in[l][p] = src[in_cfg[16*l+4*p+:4]];
      end
    end
  endgenerate

  // All lane pins in one row. Lane pins 5-7 do not exist: never driven.
  logic [8*LANES-1:0] all_out, all_dir;
  logic [13:0]        val, drv;
  logic [7:0]         oc;                    // setting of the pin being worked on
  integer i;
  always_comb begin
    for (i = 0; i < LANES; i = i + 1) begin
      all_out[8*i+:8] = {3'b000, lane_out[i]};
      all_dir[8*i+:8] = {3'b000, 1'b1, lane_dir[i]};
    end
    for (i = 0; i < 14; i = i + 1) begin
      oc     = out_cfg[i];
      val[i] = all_out[oc[LW+2:0]];
      drv[i] = all_dir[oc[LW+2:0]];
    end
    for (i = 0; i < 8; i = i + 1) begin
      oc = out_cfg[i];
      case (oc[7:6])
        2'd0:    begin uio_out[i] = 1'b0;    uio_oe[i] = 1'b0;             end
        2'd1:    begin uio_out[i] = val[i];  uio_oe[i] = drv[i];           end
        2'd2:    begin uio_out[i] = 1'b0;    uio_oe[i] = drv[i] && !val[i]; end
        default: begin uio_out[i] = !val[i]; uio_oe[i] = drv[i];           end
      endcase
    end
    // The uo pins cannot be released, so a released pin shows a 1, like a pulled-up wire.
    for (i = 0; i < 6; i = i + 1) begin
      oc = out_cfg[i+8];
      case (oc[7:6])
        2'd0:    uo_out[i] = 1'b0;
        2'd3:    uo_out[i] = drv[i+8] ? !val[i+8] : 1'b0;
        default: uo_out[i] = drv[i+8] ?  val[i+8] : 1'b1;
      endcase
    end
  end
endmodule

`default_nettype wire
