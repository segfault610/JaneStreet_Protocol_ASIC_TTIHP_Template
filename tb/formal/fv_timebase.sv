// Proof: the timebase can never stop, and no tick comes early.
//   1. the next tick is never further away than PERIOD+1 (or PHASE after a sync) clock cycles
//   2. after a sync there is no tick for exactly PHASE-1 cycles, then there is one
//   3. between two ticks at most one edge moves the timebase
module fv_timebase (input wire clk);
  // signals inside the blocks (Yosys connects them by name when it flattens the design)
  (* hierconn *) wire \dut.blank ; wire dut_blank = \dut.blank ;
  (* hierconn *) wire \dut.stretch ; wire dut_stretch = \dut.stretch ;

  (* anyconst *) wire [15:0] period, phase;
  (* anyconst *) wire [7:0]  frac;
  (* anyseq *)   wire        sync_phase, sync_period, rx_edge;
  wire tick;
  wire [15:0] cnt;
  reg rst_n = 0;
  always @(posedge clk) rst_n <= 1;
  pg_timebase dut (.*);

  always @(*) assume (period >= 2 && phase >= 2);

  reg [16:0] wait_n = 0;                     // cycles since the last tick or sync
  reg [16:0] goal = 0;                       // when the tick must come, set by a sync
  reg        known = 0;
  reg        moved = 0;                      // an edge was used since the last tick
  wire       used = rx_edge && !moved;

  always @(posedge clk) if (rst_n) begin
    if (sync_phase || used)  begin wait_n <= 1; goal <= phase;  known <= 1; end
    else if (sync_period)    begin wait_n <= 1; goal <= period; known <= 1; end
    else if (tick)           begin wait_n <= 1; known <= 0; end
    else                     wait_n <= wait_n + 1;
    if (used) moved <= 1; else if (tick) moved <= 0;
  end

  always @(posedge clk) if (rst_n) begin
    if (known) assert (tick == (wait_n == goal));                           // 2
    else       assert (wait_n <= {1'b0, period} + 1);                       // 1
    assert (moved == dut_blank);                                            // 3
    // facts for the induction step
    if (known) assert (wait_n >= 1 && wait_n <= goal && cnt == goal - wait_n + 1 && !dut_stretch && goal >= 2);
    else if (wait_n != 0) assert (cnt + dut_stretch + wait_n <= {1'b0, period} + 2 && cnt >= 1 && cnt <= period);
    else assert (cnt == 0 && !dut_stretch);
    if (!known && wait_n != 0) assert (dut_stretch ? (wait_n == 1 && cnt == period) : 1);
  end
endmodule
