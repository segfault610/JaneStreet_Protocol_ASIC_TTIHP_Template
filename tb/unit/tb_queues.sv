// Unit test of pg_queues: random traffic from all lanes and the host at the same time.
// For every queue the testbench keeps its own list of bytes, and compares.
// It also measures the longest time a lane waits for the memory.
`timescale 1ns / 1ps
module tb_queues;
  localparam int L = 8;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;

  logic [L-1:0][7:0]  tx_data, rx_data = 0, mem_wdata = 0;
  logic [L-1:0]       tx_valid, tx_empty, tx_pop = 0, rx_push = 0, rx_ready, mem_req = 0, mem_we = 0, mem_ack, flush = 0, rx_filled;
  logic [7:0]         h_tx_level, h_rx_level;
  logic [L-1:0][11:0] mem_addr = 0;
  logic [7:0]         mem_rdata, h_wdata = 0, h_rdata;
  logic               h_req = 0, h_next = 0, h_ahead = 0, h_ack;
  logic [1:0]         h_op = 0;
  logic [11:0]        h_addr = 0;
  logic [2:0]         h_lane = 0;
  logic [L-1:0][3:0]  route = 0;
  pg_queues #(.LANES(L), .LW(3), .AW(11)) dut (.*);

  // the testbench's own copy of every queue: a ring with a head and a tail
  logic [7:0] txm [0:L-1][0:4095], rxm [0:L-1][0:4095];
  int txh [0:L-1], txt [0:L-1], rxh [0:L-1], rxt [0:L-1];
  int errors = 0, worst = 0, pops = 0, pushes = 0, hpops = 0, pick, i;
  logic [7:0] b, hb;                         // b: lane traffic, hb: host

  // A lane that is told "not empty" must get a byte soon, or its PULL would hang. (While the lane
  // itself pushes, its pushes go first; a real lane does one thing at a time.)
  int starving [0:L-1];
  always @(negedge clk) for (int n = 0; n < L; n++) begin
    starving[n] = (rst_n && !tx_empty[n] && !tx_valid[n] && !rx_push[n]) ? starving[n] + 1 : 0;
    if (starving[n] == 3 * L) begin $display("FAIL: lane %0d waits for a byte that does not exist", n); errors++; end
  end

  // ---- lanes: pop and push at random ----
  logic quiet = 0;
  always @(negedge clk) if (rst_n) begin
    tx_pop  <= 0;
    rx_push <= 0;
    for (int n = 0; n < L; n++) begin
      if (!quiet && tx_valid[n] && !tx_pop[n] && ($urandom % 4 == 0)) begin
        if (tx_data[n] !== txm[n][txt[n] % 4096] || txt[n] == txh[n]) begin
          $display("FAIL lane %0d popped %h, expected %h", n, tx_data[n], txm[n][txt[n] % 4096]);
          errors++;
        end
        txt[n]++;
        pops++;
        tx_pop[n] <= 1;
      end
      if (!quiet && rx_ready[n] && !rx_push[n] && ($urandom % 20 == 0)) begin
        b = $urandom;
        rx_data[n] <= b;
        rx_push[n] <= 1;
        rxm[n][rxh[n] % 4096] = b;
        rxh[n]++;
        pushes++;
      end
    end
  end

  task host(input logic [1:0] op, input logic [2:0] lane, input logic [11:0] addr, input logic [7:0] data, input logic next);
    h_op = op; h_lane = lane; h_addr = addr; h_wdata = data; h_next = next; h_req = 1;
    do @(posedge clk); while (!h_ack);
    hb = h_rdata;
    #1 h_req = 0;
    @(negedge clk); @(negedge clk);
  endtask

  // a lane reads or writes the data memory; returns the byte and the time it took
  task lane_mem(input int n, input logic we, input logic [11:0] addr, input logic [7:0] data, output logic [7:0] got);
    i = 0;
    mem_we[n] = we; mem_addr[n] = addr; mem_wdata[n] = data; mem_req[n] = 1;
    do begin @(posedge clk); i++; end while (!mem_ack[n]);
    got = mem_rdata;
    #1 mem_req[n] = 0;
    if (i > worst) worst = i;
    repeat ($urandom % 12) @(negedge clk);
    @(negedge clk);
  endtask

  logic [7:0] got;
  initial begin
    for (int n = 0; n < L; n++) begin txh[n] = 0; txt[n] = 0; rxh[n] = 0; rxt[n] = 0; end
    repeat (3) @(negedge clk);
    rst_n = 1;

    repeat (6000) begin
      pick = $urandom % L;
      if ($urandom % 2) begin                                // host sends a byte
        if (txh[pick] - txt[pick] < 127) begin
          hb = $urandom;
          txm[pick][txh[pick] % 4096] = hb;
          txh[pick]++;
          host(3, pick, 0, hb, 0);
        end
      end else if (rx_filled[pick]) begin                    // host takes a byte
        host(2, pick, 0, 0, 0);                              // look at the oldest byte...
        if (hb !== rxm[pick][rxt[pick] % 4096]) begin
          $display("FAIL host read %h, expected %h", hb, rxm[pick][rxt[pick] % 4096]);
          errors++;
        end
        rxt[pick]++;
        hpops++;
        host(2, pick, 0, 0, 1);                              // ...then remove it
      end
    end

    // the level the host sees, while the lanes keep still
    quiet = 1;
    for (int n = 0; n < L; n++) begin
      h_lane = n;
      repeat (40) @(negedge clk);
      // not counted: one byte may wait in front of a full queue, one in front of the lane
      if (h_rx_level !== 8'(rxh[n] - rxt[n] - !rx_ready[n])) begin $display("FAIL rx level %0d", h_rx_level); errors++; end
      if (h_tx_level !== 8'(txh[n] - txt[n] - tx_valid[n])) begin $display("FAIL tx level %0d", h_tx_level); errors++; end
      if (tx_empty[n] !== (txh[n] == txt[n])) begin $display("FAIL empty"); errors++; end
    end

    // stop the traffic; use a queue region as memory while nobody else does
    flush = 8'hFF; @(negedge clk); flush = 0;
    repeat (20) @(negedge clk);
    if (tx_empty !== 8'hFF || rx_filled !== 0) begin $display("FAIL flush"); errors++; end
    fork : all_lanes
      begin
        for (int k = 0; k < 300; k++) begin
          lane_mem(k % L, 1, 12'h100 + k, k * 7, got);
          lane_mem((k + 3) % L, 0, 12'h100 + k, 0, got);
          if (got !== 8'(k * 7)) begin $display("FAIL memory: %h", got); errors++; end
        end
      end
      repeat (900) host(1, 0, 12'h700, 8'h55, 0);            // the host is busy all the time
    join_any
    disable all_lanes;
    if (worst > L + 4) begin $display("FAIL: a lane waited %0d cycles", worst); errors++; end

    if (errors == 0) $display("PASS tb_queues (%0d pops, %0d pushes, %0d host reads, longest memory wait %0d cycles)", pops, pushes, hpops, worst);
    else $fatal(1, "%0d errors", errors);
    $finish;
  end
endmodule
