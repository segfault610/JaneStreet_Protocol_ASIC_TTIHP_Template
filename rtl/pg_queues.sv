// Queues: one shared data memory that holds a transmit and a receive queue for every lane.
//
// The memory has one port. A slot counter gives it to lane 0, lane 1, ... and then the host, one
// clock cycle each, round and round. Nobody can block anybody else, so the longest wait is
// always the same and is easy to know (one round plus two cycles).
//
// Queue number: 0..LANES-1 transmit (host -> lane), LANES..2*LANES-1 receive (lane -> host).
// Queue q occupies the addresses q*SIZE .. q*SIZE+SIZE-1. A program that does not use a queue
// can use its part of the memory for tables or buffers with LD and ST.
//
// "route" lets a lane pull from the receive queue of another lane: a protocol bridge with no host.
`default_nettype none

module pg_queues #(
    parameter int LANES = 8,
    parameter int LW    = 3,                 // bits of a lane number
    parameter int AW    = 11                 // bits of a memory address
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,
    // lanes
    output logic [LANES-1:0][7:0]       tx_data,
    output logic [LANES-1:0]            tx_valid,
    output wire logic [LANES-1:0]       tx_empty,   // nothing queued, nothing on its way
    input  wire logic [LANES-1:0]       tx_pop,
    input  wire logic [LANES-1:0][7:0]  rx_data,
    input  wire logic [LANES-1:0]       rx_push,
    output logic [LANES-1:0]            rx_ready,
    input  wire logic [LANES-1:0]       mem_req,    // held until mem_ack
    input  wire logic [LANES-1:0]       mem_we,
    input  wire logic [LANES-1:0][11:0] mem_addr,
    input  wire logic [LANES-1:0][7:0]  mem_wdata,
    output logic [LANES-1:0]            mem_ack,
    output logic [7:0]                  mem_rdata,
    // host
    input  wire logic                   h_req,      // held until h_ack
    input  wire logic [1:0]             h_op,       // 0 read mem, 1 write mem, 2 pop, 3 push
    /* verilator lint_off UNUSEDSIGNAL */
    input  wire logic [11:0]            h_addr,     // memory address
    /* verilator lint_on UNUSEDSIGNAL */
    input  wire logic [LW-1:0]          h_lane,
    input  wire logic                   h_next,     // pop: the oldest byte was sent, remove it
    input  wire logic                   h_ahead,    // pop: the host block already holds one byte
    input  wire logic [7:0]             h_wdata,
    output logic                        h_ack,
    output logic [7:0]                  h_rdata,
    // settings and status
    input  wire logic [LANES-1:0]       flush,
    input  wire logic [LANES-1:0][LW:0] route,      // {from a receive queue, lane}
    output logic [LANES-1:0]            rx_filled,  // the receive queue holds something
    output logic [7:0]                  h_tx_level, // fill levels of the queues of lane h_lane
    output logic [7:0]                  h_rx_level
);
  localparam int PW = AW - LW - 1;           // bits of a position inside one queue

  logic [PW:0] wptr [0:2*LANES-1];           // one bit more than the position, so that
  logic [PW:0] rptr [0:2*LANES-1];           // "full" and "empty" look different

  logic [LANES-1:0][7:0] hold;               // byte from a lane, waiting for its slot
  logic [LANES-1:0]      hold_valid;
  logic [LANES-1:0]      coming;             // a read for this lane is on its way

  logic [LANES-1:0]      dry;                // the queue this lane pulls from is empty

  // ---- whose turn is it ------------------------------------------------------------------
  logic [LW:0] slot;                         // 0..LANES-1 a lane, LANES the host
  wire logic          host_slot = (slot == LANES[LW:0]);
  wire logic [LW-1:0] ln        = slot[LW-1:0];

  // ---- the two queues this slot can touch ------------------------------------------------
  wire logic [LW:0] wq = host_slot ? {1'b0, h_lane} : {1'b1, ln};
  wire logic [LW:0] rt = route[ln];
  wire logic [LW:0] rq = host_slot ? {1'b1, h_lane} : (rt[LW] ? rt : {1'b0, ln});
  wire logic [PW:0] wlevel = wptr[wq] - rptr[wq];
  wire logic [PW:0] rlevel = wptr[rq] - rptr[rq];
  wire logic        full   = wlevel[PW];

  // The host block reads one byte ahead, but a byte only leaves the queue after its last bit was
  // sent (h_next). A transfer that stops early therefore never loses data.
  wire logic [PW:0] need = {{PW{1'b0}}, h_next} + {{PW{1'b0}}, h_ahead};
  wire logic [PW:0] hptr = rptr[rq] + need;

  // ---- what to do in this slot -----------------------------------------------------------
  logic          do_mem, do_push, do_pull, do_host;
  logic          en, we;
  logic [AW-1:0] addr;
  logic [7:0]    wdata;
  logic          h_busy;
  wire logic [11:0] ma = mem_addr[ln];
  always_comb begin
    do_mem  = 1'b0;
    do_push = 1'b0;
    do_pull = 1'b0;
    do_host = 1'b0;
    en      = 1'b0;
    we      = 1'b0;
    addr    = ma[AW-1:0];
    wdata   = mem_wdata[ln];
    if (host_slot) begin
      do_host = h_req && !h_busy;
      en      = do_host && !(h_op == 2'd3 && full);
      we      = h_op[0];
      wdata   = h_wdata;
      case (h_op)
        2'd2:    addr = {rq, hptr[PW-1:0]};
        2'd3:    addr = {wq, wptr[wq][PW-1:0]};
        default: addr = h_addr[AW-1:0];
      endcase
      do_push = do_host && h_op == 2'd3 && !full;
    end else if (mem_req[ln]) begin
      do_mem = 1'b1;
      en     = 1'b1;
      we     = mem_we[ln];
    end else if (hold_valid[ln] && !full) begin
      do_push = 1'b1;
      en      = 1'b1;
      we      = 1'b1;
      addr    = {wq, wptr[wq][PW-1:0]};
      wdata   = hold[ln];
    end else if (!tx_valid[ln] && !coming[ln] && rlevel != '0) begin
      do_pull = 1'b1;
      en      = 1'b1;
      addr    = {rq, rptr[rq][PW-1:0]};
    end
  end

  // the oldest byte of queue rq leaves
  wire logic do_drop = do_pull || (do_host && h_op == 2'd2 && h_next && rlevel != '0);

  // ---- memory: step 1 registers the request, step 2 is the memory, step 3 uses the data ---
  logic          m_en, m_we;
  logic [AW-1:0] m_addr;
  logic [7:0]    m_wdata, m_rdata;
  logic [2:0]    k1, k2;                     // {host, mem, pull} of the request in step 1 / 2
  logic [LW-1:0] l1, l2;
  logic          e1, e2;                     // host pop: there was a byte

  pg_dmem #(.AW(AW)) u_mem (.clk, .en(m_en), .we(m_we), .addr(m_addr), .wdata(m_wdata), .rdata(m_rdata));

  assign mem_rdata = m_rdata;
  assign h_rdata   = e2 ? m_rdata : 8'd0;
  assign h_ack     = k2[2];
  assign rx_ready  = ~hold_valid;

  genvar g;
  generate
    for (g = 0; g < LANES; g = g + 1) begin : status
      assign mem_ack[g]  = k2[1] && (l2 == LW'(g));
      assign tx_empty[g] = !tx_valid[g] && !coming[g] && dry[g];
    end
  endgenerate

  integer j;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      slot       <= '0;
      for (j = 0; j < 2*LANES; j = j + 1) begin
        wptr[j] <= '0;
        rptr[j] <= '0;
      end
      hold       <= '0;
      hold_valid <= '0;
      coming     <= '0;
      tx_data    <= '0;
      tx_valid   <= '0;
      h_busy     <= 1'b0;
      m_en       <= 1'b0;
      m_we       <= 1'b0;
      m_addr     <= '0;
      m_wdata    <= '0;
      k1         <= '0;
      k2         <= '0;
      l1         <= '0;
      l2         <= '0;
      e1         <= 1'b0;
      e2         <= 1'b0;
      dry        <= '1;
      rx_filled  <= '0;
      h_tx_level <= '0;
      h_rx_level <= '0;
    end else begin
      slot <= host_slot ? '0 : slot + 1'b1;

      m_en    <= en;
      m_we    <= we;
      m_addr  <= addr;
      m_wdata <= wdata;
      k1      <= {do_host, do_mem, do_pull};
      l1      <= ln;
      e1      <= (h_op != 2'd2) || (rlevel > need);
      k2      <= k1;
      l2      <= l1;
      e2      <= e1;

      // Fill levels are looked at once per round, with the subtractors this slot uses anyway.
      // "dry" knows at once when the lane took the last byte, so a lane that sees "not empty"
      // always gets its byte. A new byte is noticed up to one round later.
      if (host_slot) begin
        h_tx_level <= 8'(wlevel);
        h_rx_level <= 8'(rlevel);
      end else begin
        dry[ln]       <= (rlevel == {{PW{1'b0}}, do_pull});
        rx_filled[ln] <= (wlevel != '0);
      end

      for (j = 0; j < 2*LANES; j = j + 1) begin
        if (do_push && wq == j[LW:0]) wptr[j] <= wptr[j] + 1'b1;
        if (do_drop && rq == j[LW:0]) rptr[j] <= rptr[j] + 1'b1;
      end
      if (do_host)    h_busy <= 1'b1;
      else if (h_ack) h_busy <= 1'b0;

      for (j = 0; j < LANES; j = j + 1) begin
        if (tx_pop[j]) tx_valid[j] <= 1'b0;
        if (rx_push[j]) begin
          hold[j]       <= rx_data[j];
          hold_valid[j] <= 1'b1;
        end
      end
      if (do_push && !host_slot) hold_valid[ln] <= 1'b0;
      if (do_pull) coming[ln] <= 1'b1;
      if (k2[0] && coming[l2]) begin          // not when it was flushed meanwhile
        coming[l2]   <= 1'b0;
        tx_valid[l2] <= 1'b1;
        tx_data[l2]  <= m_rdata;
      end

      for (j = 0; j < LANES; j = j + 1) begin
        if (flush[j]) begin
          wptr[j] <= '0;
          rptr[j] <= '0;
          wptr[LANES+j] <= '0;
          rptr[LANES+j] <= '0;
          hold_valid[j]        <= 1'b0;
          tx_valid[j]          <= 1'b0;
          coming[j]            <= 1'b0;
          dry[j]               <= 1'b1;
          rx_filled[j]         <= 1'b0;
        end
      end
    end
  end
endmodule

`default_nettype wire
