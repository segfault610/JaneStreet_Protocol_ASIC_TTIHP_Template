// System testbench: the whole chip with its pins as real wires. The Python side (test_*.py)
// plays the host computer and the devices on the pins.
`default_nettype none
`timescale 1ns / 1ps

module tb;
  logic       clk, rst_n;
  logic       sck, cs_n, mosi;             // host port
  logic [4:0] ui_ext;                      // ui[7:3]
  logic [7:0] ext_oe, ext_val;             // what the devices do on uio
  logic [7:0] ext_pull;                    // resistor on each wire: 1 to 3.3 V, 0 to ground
  wire  [7:0] uio;                         // the wires
  wire  [7:0] uo, uio_out, uio_oe;

  genvar g;
  generate
    for (g = 0; g < 8; g = g + 1) begin : pad
      assign (pull1, pull0) uio[g] = ext_pull[g];
      assign uio[g] = uio_oe[g] ? uio_out[g] : 1'bz;
      assign uio[g] = ext_oe[g] ? ext_val[g] : 1'bz;
    end
  endgenerate

  tt_um_segfault610_polyglot dut (
      .ui_in({ui_ext, mosi, cs_n, sck}), .uo_out(uo),
      .uio_in(uio), .uio_out(uio_out), .uio_oe(uio_oe),
      .ena(1'b1), .clk(clk), .rst_n(rst_n)
  );

`ifdef WAVES
  initial begin
    $dumpfile("tb.fst");
    $dumpvars(0, tb);
  end
`endif
endmodule
