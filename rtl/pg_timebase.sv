// Timebase: gives one "tick" every PERIOD + FRAC/256 clock cycles.
//
//  * sync_phase : the program asks for the next tick exactly PHASE cycles from now
//  * sync_period: the same, but PERIOD cycles from now
//  * rx_edge    : an edge on the receive pin. It does the same as sync_phase, but only once
//                 per tick. That one rule recovers the clock of NRZ/NRZI *and* Manchester
//                 signals: the extra Manchester edge between two bits is ignored, because
//                 it comes after the edge that was already used and before the tick.
`default_nettype none

module pg_timebase (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic [15:0] period,
    input  wire logic [7:0]  frac,
    input  wire logic [15:0] phase,
    input  wire logic        sync_phase,
    input  wire logic        sync_period,
    input  wire logic        rx_edge,
    output logic             tick,
    output logic [15:0]      cnt         // counts down, the tick is at 1
);
  logic [7:0]  acc;      // adds up FRAC; when it overflows, one period is 1 cycle longer
  logic        stretch;  // this period is the longer one
  logic        blank;    // an edge was already used since the last tick

  wire resync = rx_edge && !blank;

  assign tick = (cnt[15:1] == 15'd0);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cnt     <= 16'd0;
      acc     <= 8'd0;
      stretch <= 1'b0;
      blank   <= 1'b0;
    end else begin
      if (sync_phase || resync) begin
        cnt     <= phase;
        stretch <= 1'b0;
      end else if (sync_period) begin
        cnt     <= period;
        stretch <= 1'b0;
      end else if (tick) begin
        cnt            <= period;
        {stretch, acc} <= {1'b0, acc} + {1'b0, frac};
      end else if (stretch) begin
        stretch <= 1'b0;
      end else begin
        cnt <= cnt - 16'd1;
      end

      if (resync)    blank <= 1'b1;
      else if (tick) blank <= 1'b0;
    end
  end
endmodule

`default_nettype wire
