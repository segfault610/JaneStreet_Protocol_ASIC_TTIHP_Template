// Polyglot: top level for Tiny Tapeout. Only wiring: host port, queues, lanes, pin map.
//
//   ui[0] host SCK   ui[1] host CS_n   ui[2] host MOSI   uo[0] host MISO   uo[1] interrupt
//   ui[7:3] protocol inputs   uo[7:2] protocol outputs   uio[7:0] protocol pins, both ways
`default_nettype none

module tt_um_segfault610_polyglot #(
    parameter int LANES = 8,
    parameter int LW    = 3,
    parameter int AW    = 11
) (
    input  wire logic [7:0] ui_in,
    output wire logic [7:0] uo_out,
    input  wire logic [7:0] uio_in,
    output wire logic [7:0] uio_out,
    output wire logic [7:0] uio_oe,
    input  wire logic       ena,
    input  wire logic       clk,
    input  wire logic       rst_n
);
  // Reset: starts at once, ends together with a clock edge.
  logic [1:0] rst_s;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) rst_s <= 2'b00;
    else        rst_s <= {rst_s[0], 1'b1};
  end
  wire logic rstn = rst_s[1];

  logic [3:0]  evt, h_evt_set;

  logic [LANES-1:0]            run, flush, lane_irq, halted, illegal, missed;
  logic [LANES-1:0][7:0]       debug;
  logic [LANES-1:0][3:0]       evt_set, evt_clr;
  logic [LANES-1:0][LW:0]      route;
  logic [13:0][7:0]            out_cfg;
  logic [16*LANES-1:0]         in_cfg;

  logic [LANES-1:0]            h_im_sel;
  logic                        h_im_we, h_im_low;
  logic [7:0]                  h_im_addr;
  logic [7:0]                  h_im_wdata;

  logic                        q_req, q_next, q_ahead, q_ack;
  logic [1:0]                  q_op;
  logic [11:0]                 q_addr;
  logic [LW-1:0]               q_lane;
  logic [7:0]                  q_wdata, q_rdata;
  logic [LANES-1:0]            rx_filled;
  logic [7:0]                  q_tx_level, q_rx_level;

  logic [LANES-1:0][7:0]       tx_data, rx_data, mem_wdata;
  logic [LANES-1:0]            tx_valid, tx_empty, tx_pop, rx_push, rx_ready;
  logic [LANES-1:0]            mem_req, mem_we, mem_ack;
  logic [LANES-1:0][11:0]      mem_addr;
  logic [7:0]                  mem_rdata;

  logic [LANES-1:0][4:0]       lane_out;
  logic [LANES-1:0][3:0]       lane_dir, lane_in;

  pg_host #(.LANES(LANES), .LW(LW)) u_host (
      .clk, .rst_n(rstn), .sck(ui_in[0]), .cs_n(ui_in[1]), .mosi(ui_in[2]),
      .miso(uo_out[0]), .irq(uo_out[1]),
      .im_sel(h_im_sel), .im_we(h_im_we), .im_addr(h_im_addr), .im_low(h_im_low), .im_wdata(h_im_wdata), .debug,
      .q_req, .q_op, .q_addr, .q_lane, .q_next, .q_ahead, .q_wdata, .q_ack, .q_rdata,
      .q_tx_level, .q_rx_level, .tx_empty, .rx_filled, .run, .flush, .evt_set(h_evt_set), .evt,
      .lane_irq, .halted, .illegal, .missed, .route, .out_cfg, .in_cfg
  );

  pg_queues #(.LANES(LANES), .LW(LW), .AW(AW)) u_queues (
      .clk, .rst_n(rstn),
      .tx_data, .tx_valid, .tx_empty, .tx_pop, .rx_data, .rx_push, .rx_ready,
      .mem_req, .mem_we, .mem_addr, .mem_wdata, .mem_ack, .mem_rdata,
      .h_req(q_req), .h_op(q_op), .h_addr(q_addr), .h_lane(q_lane), .h_next(q_next), .h_ahead(q_ahead),
      .h_wdata(q_wdata), .h_ack(q_ack), .h_rdata(q_rdata), .flush, .route, .rx_filled,
      .h_tx_level(q_tx_level), .h_rx_level(q_rx_level)
  );

  pg_pinmux #(.LANES(LANES), .LW(LW)) u_pins (
      .clk, .rst_n(rstn), .lane_out, .lane_dir, .lane_in, .out_cfg, .in_cfg,
      .uio_in, .ui_in(ui_in[7:3]), .uio_out, .uio_oe, .uo_out(uo_out[7:2])
  );

  genvar g;
  generate
    for (g = 0; g < LANES; g = g + 1) begin : lane
      logic       lrst_n;                    // a stopped lane is a lane in reset
      logic       im_en;
      logic [7:0] im_addr, pc;
      logic [15:0] instr;
      always_ff @(posedge clk or negedge rstn) begin
        if (!rstn) lrst_n <= 1'b0;
        else       lrst_n <= run[g];
      end

      pg_imem u_imem (
          .clk, .en(lrst_n ? im_en : h_im_sel[g]), .we(!lrst_n && h_im_we), .low(h_im_low),
          .addr(lrst_n ? im_addr : h_im_addr), .wdata(h_im_wdata), .rdata(instr)
      );
      // What the host can see of a lane: where it is, or (stopped) a byte of its program.
      assign debug[g] = lrst_n ? pc : h_im_low ? instr[7:0] : instr[15:8];

      pg_lane u_lane (
          .clk, .rst_n(lrst_n), .im_en, .im_addr, .instr,
          .pin_in(lane_in[g]), .pin_out(lane_out[g]), .pin_dir(lane_dir[g]),
          .txq_data(tx_data[g]), .txq_valid(tx_valid[g]), .txq_empty(tx_empty[g]), .txq_pop(tx_pop[g]),
          .rxq_data(rx_data[g]), .rxq_push(rx_push[g]), .rxq_ready(rx_ready[g]),
          .mem_req(mem_req[g]), .mem_we(mem_we[g]), .mem_addr(mem_addr[g]), .mem_wdata(mem_wdata[g]),
          .mem_ack(mem_ack[g]), .mem_rdata,
          .evt, .evt_set(evt_set[g]), .evt_clr(evt_clr[g]), .irq(lane_irq[g]),
          .pc, .halted(halted[g]), .illegal(illegal[g]), .missed(missed[g])
      );
    end
  endgenerate

  // ---- shared by all lanes: the 4 event flags --------------------------------------------
  logic [3:0] any_set, any_clr;
  integer i;
  always_comb begin
    any_set = h_evt_set;
    any_clr = 4'd0;
    for (i = 0; i < LANES; i = i + 1) begin
      any_set = any_set | evt_set[i];
      any_clr = any_clr | evt_clr[i];
    end
  end
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) evt <= 4'd0;
    else       evt <= (evt & ~any_clr) | any_set;
  end

  wire logic unused = &{ena, 1'b0};
endmodule

`default_nettype wire
