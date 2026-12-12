// Unit test of pg_pinmux: random settings, random levels, compared with a second description.
`timescale 1ns / 1ps
module tb_pinmux;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  logic [7:0][4:0] lane_out = 0;
  logic [7:0][3:0] lane_dir = 0, lane_in;
  logic [13:0][7:0] out_cfg = 0;
  logic [127:0] in_cfg = 0;
  logic [7:0] uio_in = 0, uio_out, uio_oe;
  logic [4:0] ui_in = 0;
  logic [5:0] uo_out;
  pg_pinmux dut (.*);

  int errors = 0;
  logic [15:0] source;
  logic [39:0] outs;                       // the same signals as flat vectors
  logic [31:0] dirs, ins;
  assign outs = lane_out;
  assign dirs = lane_dir;
  assign ins  = lane_in;
  logic level, drive, out, oe;
  logic [1:0] mode;
  logic [2:0] lane, pin;

  initial begin
    repeat (3) @(negedge clk);
    if (uio_oe !== 0) begin $display("FAIL: a pin drives after reset"); errors++; end
    rst_n = 1;
    repeat (3000) begin
      for (int i = 0; i < 8; i++) begin lane_out[i] = $urandom; lane_dir[i] = $urandom; end
      for (int i = 0; i < 14; i++) begin
        out_cfg[i] = {5'($urandom), 3'($urandom % 5)};
      end
      in_cfg = {$urandom, $urandom, $urandom, $urandom};
      uio_in = $urandom;
      ui_in  = $urandom;
      repeat (3) @(negedge clk);             // two flip-flops, then the value is there

      for (int i = 0; i < 14; i++) begin
        {mode, lane, pin} = out_cfg[i];
        level = outs[5*lane+pin];
        drive = (pin == 4) || dirs[4*lane+pin];
        case (mode)
          0: begin oe = 0;               out = 0;      end
          1: begin oe = drive;           out = level;  end
          2: begin oe = drive && !level; out = 0;      end
          3: begin oe = drive;           out = !level; end
        endcase
        if (i < 8) begin
          if (uio_oe[i] !== oe || (oe && uio_out[i] !== out)) begin $display("FAIL uio%0d mode %0d", i, mode); errors++; end
        end else begin
          if (mode == 0) out = 0;
          if (mode == 2) out = drive ? level : 1;
          if (mode == 1 && !drive) out = 1;
          if (mode == 3 && !drive) out = 0;
          if (uo_out[i-8] !== out) begin $display("FAIL uo%0d mode %0d", i - 6, mode); errors++; end
        end
      end
      source = {1'b1, uo_out[1:0], ui_in, uio_in};
      for (int i = 0; i < 32; i++)
        if (ins[i] !== source[in_cfg[4*i+:4]]) begin $display("FAIL input %0d", i); errors++; end
    end
    if (errors == 0) $display("PASS tb_pinmux");
    else $fatal(1, "%0d errors", errors);
    $finish;
  end
endmodule
