// Proof for a small version of the queues (4 lanes, queues of 4 bytes; the RTL is the same):
//   1. a lane never waits longer than one round + 2 cycles for the data memory, whatever the others do
//   2. a queue never holds more bytes than fit
//   3. a byte pushed by the host reaches the lane unchanged and in order ("marked byte" method:
//      the solver picks any one byte of the stream, the proof follows it)
module fv_queues (input wire clk);
  // signals inside the blocks (Yosys connects them by name when it flattens the design)
  (* hierconn *) wire \dut.do_push ; wire dut_do_push = \dut.do_push ;
  (* hierconn *) wire \dut.host_slot ; wire dut_host_slot = \dut.host_slot ;

  localparam L = 4;
  reg rst_n = 0;
  always @(posedge clk) rst_n <= 1;

  (* anyseq *) wire [L-1:0] tx_pop_w, rx_push_w;
  (* anyseq *) wire [L-1:0][7:0] rx_data, mem_wdata;
  (* anyseq *) wire [L-1:0] mem_start, mem_we_w;
  (* anyseq *) wire h_start, h_push;
  (* anyseq *) wire [7:0] h_wdata_w;
  (* anyseq *) wire [1:0] h_lane_w;
  wire [L-1:0][7:0] tx_data;
  wire [L-1:0] tx_valid, tx_empty, rx_ready, mem_ack, rx_filled;
  wire [7:0] mem_rdata, h_rdata, h_tx_level, h_rx_level;
  wire h_ack;

  // requests are held until they are answered, as the lanes and the host do it
  reg [L-1:0] mem_req = 0;
  reg h_req = 0, h_is_push = 0;
  reg [1:0] h_lane = 0;
  reg [7:0] h_wdata = 0;
  wire [L-1:0] tx_pop  = tx_pop_w & tx_valid;
  wire [L-1:0] rx_push = rx_push_w & rx_ready & ~mem_req;
  always @(posedge clk) if (rst_n) begin
    mem_req <= (mem_req & ~mem_ack) | (mem_start & ~mem_req);
    if (h_ack) h_req <= 0;
    else if (!h_req && h_start && !busy_tail) begin
      h_req <= 1; h_is_push <= h_push; h_wdata <= h_wdata_w; h_lane <= h_lane_w;
    end
  end
  reg busy_tail = 0;
  always @(posedge clk) busy_tail <= h_ack;

  pg_queues #(.LANES(L), .LW(2), .AW(5)) dut (
      .clk(clk), .rst_n(rst_n), .tx_data(tx_data), .tx_valid(tx_valid), .tx_empty(tx_empty), .tx_pop(tx_pop),
      .rx_data(rx_data), .rx_push(rx_push), .rx_ready(rx_ready),
      .mem_req(mem_req), .mem_we({L{1'b0}}), .mem_addr({L{12'd0}}), .mem_wdata(mem_wdata), .mem_ack(mem_ack), .mem_rdata(mem_rdata),
      .h_req(h_req), .h_op(h_is_push ? 2'd3 : 2'd2), .h_addr(12'd0), .h_lane(h_lane), .h_next(1'b1), .h_ahead(1'b0),
      .h_wdata(h_wdata), .h_ack(h_ack), .h_rdata(h_rdata), .flush({L{1'b0}}), .route({L{3'b000}}),
      .rx_filled(rx_filled), .h_tx_level(h_tx_level), .h_rx_level(h_rx_level));

  // 1. waiting time
  reg [4:0] w0 = 0;
  always @(posedge clk) w0 <= (rst_n && mem_req[0] && !mem_ack[0]) ? w0 + 1 : 0;

  // 3. follow the byte number "pick" that the host pushes to lane 0
  (* anyconst *) wire [3:0] pick;
  reg [3:0] pushed = 0, popped = 0;
  reg [7:0] byte_in = 0;
  wire accepted = dut_do_push && dut_host_slot && h_lane == 0;
  always @(posedge clk) if (rst_n) begin
    if (accepted) begin
      pushed <= pushed + 1;
      if (pushed == pick) byte_in <= h_wdata;
    end
    if (tx_pop[0]) popped <= popped + 1;
  end

  always @(posedge clk) if (rst_n) begin
    assert (w0 <= L + 3);
    assert (h_tx_level <= 4 && h_rx_level <= 4);
    if (tx_valid[0] && popped == pick && pushed < 15) assert (tx_data[0] == byte_in);
    if (!tx_empty[0] && pushed < 15) assert (pushed != popped);        // "not empty" is never a lie
  end
endmodule
