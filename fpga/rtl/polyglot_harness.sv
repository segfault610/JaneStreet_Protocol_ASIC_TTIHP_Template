// FPGA test harness: the unchanged chip RTL plus registers that Linux on the board can reach.
// Everything here runs on the chip clock (60 MHz from a PLL).
//
//   word 0  read  0x504F4C59 ("POLY"), proves that the right image is loaded
//   word 1  read  cycle counter
//   word 2  write one byte to the chip's SPI host port; read: bit 8 = busy, bits 7:0 = answer
//   word 3  [0] CS_n  [1] hold the chip in reset  [7:4] tie uio pairs 0-1, 2-3, 4-5, 6-7
//           [12:8] level of ui[7:3]
//   word 4  [7:0] drive uio from outside, [15:8] the level
//   word 5  read  [7:0] uo, [15:8] uio wires, [23:16] uio_oe
`default_nettype none

module polyglot_harness (
    input  wire logic        clk,
    input  wire logic        reset,
    input  wire logic [2:0]  avs_address,
    input  wire logic        avs_write,
    input  wire logic [31:0] avs_writedata,
    input  wire logic        avs_read,
    output logic [31:0]      avs_readdata
);
  logic [31:0] cycles;
  logic [12:0] ctrl;
  logic [15:0] ext;
  logic [7:0]  uo, uio, uio_out, uio_oe;

  // ---- SPI: SCK = clock / 4, mode 0 --------------------------------------------------------
  logic [7:0] sh;
  logic [5:0] step;                          // 32 clock cycles per byte, 0 = idle
  logic       sck;
  logic       miso;                          // sampled together with the rising SCK
  always_ff @(posedge clk) begin
    if (reset) begin
      step <= 6'd0;
      sck  <= 1'b0;
      sh   <= 8'd0;
    end else if (step == 6'd0) begin
      if (avs_write && avs_address == 3'd2) begin
        sh   <= avs_writedata[7:0];
        step <= 6'd32;
      end
    end else begin
      step <= step - 6'd1;
      if (step[1:0] == 2'd3) sck <= 1'b1;    // MOSI = sh[7] has been stable for 2 cycles
      if (step[1:0] == 2'd1) sck <= 1'b0;
      if (step[1:0] == 2'd1) sh <= {sh[6:0], miso};
    end
  end
  always_ff @(posedge clk) if (step[1:0] == 2'd3) miso <= uo[0];

  // ---- registers ---------------------------------------------------------------------------
  always_ff @(posedge clk) begin
    if (reset) begin
      cycles <= 32'd0;
      ctrl   <= 13'h1F03;
      ext    <= 16'd0;
    end else begin
      cycles <= cycles + 32'd1;
      if (avs_write && avs_address == 3'd3) ctrl <= avs_writedata[12:0];
      if (avs_write && avs_address == 3'd4) ext  <= avs_writedata[15:0];
    end
    if (avs_read) begin
      case (avs_address)
        3'd0:    avs_readdata <= 32'h504F4C59;
        3'd1:    avs_readdata <= cycles;
        3'd2:    avs_readdata <= {23'd0, step != 6'd0, sh};
        3'd3:    avs_readdata <= {19'd0, ctrl};
        3'd4:    avs_readdata <= {16'd0, ext};
        3'd5:    avs_readdata <= {8'd0, uio_oe, uio, uo};
        default: avs_readdata <= 32'd0;
      endcase
    end
  end

  // ---- the wires: every one has a pull-up, a 0 from anyone wins -----------------------------
  logic [7:0] pad;
  always_comb begin
    pad = ~(uio_oe & ~uio_out) & ~(ext[7:0] & ~ext[15:8]);
    uio = pad;
    for (int i = 0; i < 4; i = i + 1)
      if (ctrl[4+i]) uio[2*i +: 2] = {2{&pad[2*i +: 2]}};
  end

  tt_um_segfault610_polyglot u_chip (
      .ui_in({ctrl[12:8], sh[7], ctrl[0], sck}), .uo_out(uo),
      .uio_in(uio), .uio_out, .uio_oe,
      .ena(1'b1), .clk, .rst_n(!ctrl[1])
  );
endmodule

`default_nettype wire
