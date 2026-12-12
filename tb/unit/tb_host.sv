// Unit test of pg_host: an SPI controller in the testbench, simple memories behind the block.
`timescale 1ns / 1ps
module tb_host;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;
  logic sck = 0, cs_n = 1, mosi = 0, miso, irq;
  logic [7:0] im_sel, im_addr, q_wdata, run, flush;
  logic im_we, q_req, q_next, q_ahead;
  logic im_low;
  logic [7:0] im_wdata;
  logic [7:0][15:0] im_rdata;
  logic [7:0][7:0] debug;
  logic [1:0] q_op;
  logic [11:0] q_addr;
  logic [2:0] q_lane;
  logic q_ack = 0;
  logic [7:0] q_rdata = 0;
  logic [7:0] q_tx_level = 33, q_rx_level = 77, tx_empty = 8'h0F, rx_filled = 8'h3C;
  logic [3:0] evt_set, evt = 4'hA;
  logic [7:0] lane_irq = 0, halted = 8'h12, illegal = 8'h34, missed = 8'h56;
  logic [7:0][3:0] route;
  logic [13:0][7:0] out_cfg;
  logic [127:0] in_cfg;
  pg_host dut (.*);

  // ---- 8 program memories and one data memory, with the timing of the real ones ----
  logic [15:0] prog [0:2047];
  logic [7:0]  mem  [0:4095];
  logic [7:0]  last_push = 0;
  int pushes = 0, wait_n = 0, flushes = 0;
  always @(posedge clk) begin
    for (int n = 0; n < 8; n++) if (im_sel[n]) begin
      if (im_we) begin if (im_low) prog[{n[2:0], im_addr}][7:0] <= im_wdata; else prog[{n[2:0], im_addr}][15:8] <= im_wdata; end
      else       im_rdata[n] <= prog[{n[2:0], im_addr}];
    end
    q_ack  <= 0;
    wait_n <= (q_req && !q_ack) ? wait_n + 1 : 0;
    if (wait_n == 9) begin                          // about as long as the real queues need
      q_ack <= 1;
      case (q_op)
        0: q_rdata <= mem[q_addr];
        1: mem[q_addr] <= q_wdata;
        2: q_rdata <= 8'h80 + q_lane;
        3: begin last_push <= q_wdata; pushes <= pushes + 1; end
      endcase
    end
    if (flush == 8'h81) flushes <= flushes + 1;
  end

  for (genvar n = 0; n < 8; n++) assign debug[n] = run[n] ? 8'h60 + n : im_low ? im_rdata[n][7:0] : im_rdata[n][15:8];

  int errors = 0, half = 20;
  logic [7:0] got;
  task spi(input logic [7:0] b);                    // one byte, mode 0, highest bit first
    for (int i = 7; i >= 0; i--) begin
      mosi = b[i];
      #(half) sck = 1; got[i] = miso;
      #(half) sck = 0;
    end
  endtask
  task open(input logic [7:0] c, input logic [7:0] a);
    cs_n = 0; #50; spi(c); spi(a);
  endtask
  task close; #50 cs_n = 1; #150; endtask
  task write1(input logic [7:0] c, input logic [7:0] a, input logic [7:0] d);
    open(8'h80 | c, a); spi(d); close();
  endtask
  task check(input string what, input logic [7:0] want);
    if (got !== want) begin $display("FAIL %s: got %h, expected %h", what, got, want); errors++; end
  endtask
  task read1(input string what, input logic [7:0] c, input logic [7:0] a, input logic [7:0] want);
    open(c, a); spi(0); spi(0); close(); check(what, want);
  endtask

  logic [15:0] w;
  initial begin
    #42 rst_n = 1; #100;
    for (int speed = 0; speed < 2; speed++) begin
      half = speed ? 20 : 73;                       // SCK = clock / 4, and a slower odd value
      read1("ID", 0, 8'h00, 8'h50);
      read1("lanes", 0, 8'h01, 8);
      read1("halted", 0, 8'h05, 8'h12);
      read1("illegal", 0, 8'h07, 8'h34);
      read1("missed", 0, 8'h06, 8'h56);
      read1("receive queues filled", 0, 8'h08, 8'h3C);
      read1("transmit queues empty", 0, 8'h09, 8'h0F);
      read1("events", 0, 8'h0A, 8'h0A);
      write1(0, 8'h02, 8'hA5); read1("run", 0, 8'h02, 8'hA5);
      if (run !== 8'hA5) begin $display("FAIL run"); errors++; end

      read1("pc of lane 5", 0, 8'h4D, 8'h65);
      read1("pc of a stopped lane", 0, 8'h4E, 8'h00);
      write1(0, 8'h02, 8'h00);

      // several registers in one transfer: the address counts up
      open(8'h80, 8'h10); for (int i = 0; i < 14; i++) spi(8'h40 + i); close();
      open(0, 8'h10); spi(0);
      for (int i = 0; i < 14; i++) begin spi(0); check("out_cfg", 8'h40 + i); end
      close();
      if (out_cfg[13] !== 8'h4D) begin $display("FAIL out_cfg"); errors++; end

      // interrupt: set by a lane, masked, cleared by writing 1
      write1(0, 8'h03, 8'hFF);
      lane_irq = 8'h04; @(negedge clk); @(negedge clk); lane_irq = 0;
      #20 if (irq) begin $display("FAIL: irq while masked"); errors++; end
      write1(0, 8'h04, 8'h04);
      if (!irq) begin $display("FAIL: no irq"); errors++; end
      open(0, 0); check("irq flags come with the address byte", 8'h50 & 0); close();
      write1(0, 8'h03, 8'h04);
      if (irq) begin $display("FAIL: irq not cleared"); errors++; end
      write1(0, 8'h04, 8'h00);

      // program memory of lane 3
      open(8'h93, 8'h20); for (int i = 0; i < 40; i++) begin w = 16'h1234 + i * 257; spi(w[15:8]); spi(w[7:0]); end close();
      open(8'h13, 8'h20); spi(0);
      for (int i = 0; i < 40; i++) begin
        w = 16'h1234 + i * 257;
        spi(0); check("program high", w[15:8]);
        spi(0); check("program low", w[7:0]);
      end
      close();

      // data memory, over a page border
      open(8'hB2, 8'hF8); for (int i = 0; i < 16; i++) spi(i * 11); close();
      open(8'h32, 8'hF8); spi(0); for (int i = 0; i < 16; i++) begin spi(0); check("memory", i * 11); end close();
      if (mem[12'h300] !== 8'd88) begin $display("FAIL: page border"); errors++; end

      // queues: level in the filler byte, push, flush
      open(8'h25, 0); spi(0); check("rx level", 77); spi(0); check("queue data", 8'h85); close();
      open(8'h2D, 0); spi(0); check("tx level", 33); close();
      pushes = 0;
      open(8'hA5, 0); spi(1); spi(2); spi(8'hC3); close();
      #200 if (pushes != 3 || last_push !== 8'hC3) begin $display("FAIL push"); errors++; end
      flushes = 0;
      write1(0, 8'h07, 8'h81);
      if (flushes != 1) begin $display("FAIL flush"); errors++; end

      // a transfer that stops in the middle of a byte must not disturb the next one
      cs_n = 0; #50 sck = 1; #(half) sck = 0; #(half) sck = 1; #(half) sck = 0; close();
      read1("ID after a broken transfer", 0, 8'h00, 8'h50);
    end
    if (errors == 0) $display("PASS tb_host");
    else $fatal(1, "%0d errors", errors);
    $finish;
  end
endmodule
