// Unit test of pg_timebase: are the ticks exactly where they should be?
`timescale 1ns / 1ps
module tb_timebase;
  logic clk = 0, rst_n = 0;
  logic [15:0] period = 10, phase = 4;
  logic [7:0]  frac = 0;
  logic sync_phase = 0, sync_period = 0, rx_edge = 0, tick;
  logic [15:0] cnt;
  pg_timebase dut (.*);
  always #5 clk = ~clk;

  // "gap" = clock cycles since the last tick
  int gap = 0, errors = 0, i, total;
  always @(posedge clk) gap <= tick ? 1 : gap + 1;

  task check(input string what, input int got, input int want);
    if (got !== want) begin
      $display("FAIL %s: got %0d, expected %0d", what, got, want);
      errors++;
    end
  endtask

  // wait for the next tick and return how many clock cycles it took
  task next_tick(output int cycles);
    cycles = 0;
    do begin
      @(negedge clk);
      cycles++;
    end while (!tick);
  endtask

  // set one input to 1 for one clock cycle
  task pulse(input int which);
    if (which == 0) sync_phase = 1;
    if (which == 1) sync_period = 1;
    if (which == 2) rx_edge = 1;
    @(negedge clk);
    sync_phase = 0; sync_period = 0; rx_edge = 0;
  endtask

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1;
    next_tick(i);

    // 1. whole periods
    for (int p = 1; p < 40; p++) begin
      period = p;
      next_tick(i); next_tick(i); next_tick(i);
      check("period", i, p);
    end

    // 2. the fraction: 256 ticks take 256*period + frac cycles
    for (int n = 0; n < 6; n++) begin
      period = 3 + ($urandom % 20);
      frac   = $urandom;
      next_tick(i); next_tick(i);
      total = 0;
      repeat (256) begin
        next_tick(i);
        total += i;
      end
      check("fraction", total, 256 * period + frac);
    end
    frac = 0;

    // 3. sync: the next tick comes PHASE (or PERIOD) cycles later, whenever it is asked
    for (int n = 0; n < 200; n++) begin
      period = 8 + ($urandom % 20);
      phase  = 2 + ($urandom % 30);
      next_tick(i);
      repeat ($urandom % 6) @(negedge clk);
      pulse(n % 2);
      next_tick(i);
      check("sync", i + 1, (n % 2) ? period : phase);
    end

    // 4. an edge works like a sync, but only the first one after a tick
    for (int n = 0; n < 200; n++) begin
      period = 20;
      phase  = 12;
      next_tick(i);
      next_tick(i);
      @(negedge clk);
      pulse(2);                            // used: tick 12 cycles after this
      repeat ($urandom % 8) begin @(negedge clk); end
      rx_edge = 1; @(negedge clk); rx_edge = 0;     // ignored
      next_tick(i);
      check("edge blanking", gap, 2 + phase - 1);
    end

    if (errors == 0) $display("PASS tb_timebase");
    else $fatal(1, "%0d errors", errors);
    $finish;
  end
endmodule
