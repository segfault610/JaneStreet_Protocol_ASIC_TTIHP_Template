// Host port: SPI target (mode 0, most significant bit first) for the controlling computer.
//
//   byte 0     command: [7] write, [6:4] space, [3:0] part
//   byte 1     address
//   byte 2     reads only: filler byte (queues: the fill level)
//   then       data bytes, the address counts up by itself
//
//   space 0    registers, see the list below
//   space 1    program memory of lane "part": the address is the instruction number, data is
//              high byte then low byte. The lane must be stopped.
//   space 2    queues of lane part[2:0]. Write: push to the transmit queue. Read: pop from the
//              receive queue. part[3]=1 on a read: the filler byte is the transmit level instead.
//   space 3    data memory, address = {part, byte 1}
//
// SCK is sampled with the chip clock, so SCK may be at most 1/4 of the chip clock. MISO changes
// shortly after the *rising* edge of SCK. The host has taken the old bit at that edge, and the
// new bit gets a full SCK period to arrive.
`default_nettype none

module pg_host #(
    parameter int LANES = 8,
    parameter int LW    = 3
) (
    input  wire logic                   clk,
    input  wire logic                   rst_n,
    input  wire logic                   sck,
    input  wire logic                   cs_n,
    input  wire logic                   mosi,
    output logic                        miso,
    output logic                        irq,
    // program memories
    output logic [LANES-1:0]            im_sel,
    output logic                        im_we,
    output logic [7:0]                  im_addr,
    output logic                        im_low,       // low byte of the instruction
    output logic [7:0]                  im_wdata,
    input  wire logic [LANES-1:0][7:0]  debug,        // lane runs: its pc, lane stopped: program byte
    // queues and data memory
    output logic                        q_req,
    output logic [1:0]                  q_op,
    output logic [11:0]                 q_addr,
    output logic [LW-1:0]               q_lane,
    output logic                        q_next,
    output logic                        q_ahead,
    output logic [7:0]                  q_wdata,
    input  wire logic                   q_ack,
    input  wire logic [7:0]             q_rdata,
    input  wire logic [7:0]             q_tx_level,   // of the lane in q_lane
    input  wire logic [7:0]             q_rx_level,
    input  wire logic [LANES-1:0]       tx_empty,
    input  wire logic [LANES-1:0]       rx_filled,
    // lanes
    output logic [LANES-1:0]            run,
    output logic [LANES-1:0]            flush,
    output logic [3:0]                  evt_set,
    input  wire logic [3:0]             evt,
    input  wire logic [LANES-1:0]       lane_irq,
    input  wire logic [LANES-1:0]       halted,
    input  wire logic [LANES-1:0]       illegal,
    input  wire logic [LANES-1:0]       missed,
    output logic [LANES-1:0][LW:0]      route,
    output logic [13:0][7:0]            out_cfg,
    output logic [16*LANES-1:0]         in_cfg       // 4 bits per lane input
);
  // ---- SPI pins into our clock -----------------------------------------------------------
  logic [2:0] sck_s;
  logic [1:0] cs_s, mosi_s;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      sck_s  <= '0;
      cs_s   <= '1;
      mosi_s <= '0;
    end else begin
      sck_s  <= {sck_s[1:0], sck};
      cs_s   <= {cs_s[0], cs_n};
      mosi_s <= {mosi_s[0], mosi};
    end
  end
  wire logic active = !cs_s[1];
  wire logic rise   = active && sck_s[1] && !sck_s[2];

  // ---- bits to bytes ---------------------------------------------------------------------
  logic [2:0] bitn;
  logic [6:0] sh_in;
  logic [7:0] sh_out;
  wire logic       byte_done = rise && (bitn == 3'd7);
  wire logic [7:0] rx        = {sh_in, mosi_s[1]};
  assign miso = sh_out[7];

  // ---- transfer state --------------------------------------------------------------------
  logic [1:0]  phase;                        // 0 command, 1 address, 2 filler, 3 data
  logic [7:0]  cmd;
  logic [11:0] ad;                           // present address
  logic        low_half;                     // program memory: the next byte is the low one
  logic [7:0]  buffer;                       // data read ahead

  wire logic          wr    = cmd[7];
  wire logic [2:0]    space = cmd[6:4];
  wire logic [LW-1:0] ln    = cmd[LW-1:0];

  wire logic got_addr  = byte_done && phase == 2'd1;
  wire logic fill_done = byte_done && phase == 2'd2;
  wire logic got_data  = byte_done && phase == 2'd3;
  wire logic wr_data   = got_data && wr;
  wire logic rd_data   = got_data && !wr;

  // A read starts when the address is known, and again each time the buffer was used.
  wire logic rd_start  = (got_addr && !wr) || fill_done || rd_data;
  logic      rd_go;                          // one cycle later, when "ad" is up to date
  // Go to the next byte: after every byte that was read ahead or written.
  wire logic next_byte = fill_done || rd_data || im_we || (q_ack && wr) || (wr_data && space == pg_pkg::H_REG);

  // ---- registers -------------------------------------------------------------------------
  logic [LANES-1:0] irq_flag, irq_mask;
  logic [7:0]       reg_rdata;
  wire logic [7:0]  ra = ad[7:0];
  integer k;
  always_comb begin
    reg_rdata = 8'd0;
    case (ra)
      8'h00:   reg_rdata = 8'h50;            // "P"
      8'h01:   reg_rdata = 8'(LANES);
      8'h02:   reg_rdata = 8'(run);
      8'h03:   reg_rdata = 8'(irq_flag);
      8'h04:   reg_rdata = 8'(irq_mask);
      8'h05:   reg_rdata = 8'(halted);
      8'h06:   reg_rdata = 8'(missed);
      8'h07:   reg_rdata = 8'(illegal);
      8'h08:   reg_rdata = 8'(rx_filled);
      8'h09:   reg_rdata = 8'(tx_empty);
      8'h0A:   reg_rdata = {4'd0, evt};
      default: ;
    endcase
    for (k = 0; k < LANES; k = k + 1) begin
      if (ra == 8'h40 + 8'(k)) reg_rdata = 8'(route[k]);
      if (ra == 8'h48 + 8'(k) && run[k]) reg_rdata = debug[k];
    end
    for (k = 0; k < 2*LANES; k = k + 1)
      if (ra == 8'h20 + 8'(k)) reg_rdata = in_cfg[8*k+:8];
    for (k = 0; k < 14; k = k + 1)
      if (ra == 8'h10 + 8'(k)) reg_rdata = out_cfg[k];
  end

  // ---- outputs to the memories -----------------------------------------------------------
  assign im_sel   = (space == pg_pkg::H_PROG && (rd_go || im_we)) ? ({{(LANES-1){1'b0}}, 1'b1} << ln) : '0;
  assign im_addr  = ad[7:0];
  assign im_low   = low_half;
  assign im_wdata = q_wdata;
  assign q_addr   = ad;
  assign q_lane   = ln;
  assign irq      = |(irq_flag & irq_mask);

  integer m;
  logic im_got;                              // the program memory output is valid
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bitn     <= '0;
      sh_in    <= '0;
      sh_out   <= '0;
      phase    <= '0;
      cmd      <= '0;
      ad       <= '0;
      low_half <= 1'b0;
      buffer   <= '0;
      rd_go    <= 1'b0;
      im_we    <= 1'b0;
      im_got   <= 1'b0;
      q_req    <= 1'b0;
      q_op     <= '0;
      q_next   <= 1'b0;
      q_ahead  <= 1'b0;
      q_wdata  <= '0;
      run      <= '0;
      flush    <= '0;
      evt_set  <= '0;
      irq_flag <= '0;
      irq_mask <= '0;
      route    <= '0;
      out_cfg  <= '0;
      in_cfg   <= '1;
    end else begin
      rd_go   <= rd_start;
      im_we   <= 1'b0;
      im_got  <= rd_go && space == pg_pkg::H_PROG;
      flush   <= '0;
      evt_set <= '0;

      // ---- shift registers ----
      if (!active) begin
        bitn     <= '0;
        phase    <= '0;
        low_half <= 1'b0;
        sh_out   <= 8'(irq_flag);            // sent during the command byte
      end else if (rise) begin
        bitn   <= bitn + 3'd1;
        sh_in  <= {sh_in[5:0], mosi_s[1]};
        sh_out <= {sh_out[6:0], 1'b0};
      end

      // ---- command, address, data ----
      if (byte_done) begin
        case (phase)
          2'd0: begin
            cmd   <= rx;
            phase <= 2'd1;
          end
          2'd1: begin
            ad    <= {cmd[3:0], rx};
            phase <= wr ? 2'd3 : 2'd2;
            if (space == pg_pkg::H_QUE) sh_out <= cmd[3] ? q_tx_level : q_rx_level;
          end
          default: begin
            phase <= 2'd3;
            if (!wr) sh_out <= buffer;
          end
        endcase
      end

      // ---- address counting: after every byte, program memory: after every second byte ----
      if (next_byte) begin
        low_half <= (space == pg_pkg::H_PROG) && !low_half;
        if (space != pg_pkg::H_PROG || low_half) ad <= ad + 12'd1;
      end

      // ---- read ahead ----
      if (rd_go) begin
        case (space)
          pg_pkg::H_REG:   buffer <= reg_rdata;
          pg_pkg::H_QUE, pg_pkg::H_MEM: q_req <= 1'b1;
          default: ;
        endcase
        q_op <= (space == pg_pkg::H_QUE) ? 2'd2 : 2'd0;
      end
      if (got_addr) q_next  <= 1'b0;
      if (got_addr) q_ahead <= 1'b0;
      if (fill_done) q_ahead <= 1'b1;
      if (rd_data)   q_next  <= 1'b1;
      if (im_got) buffer <= debug[ln];
      if (q_ack) begin
        q_req <= 1'b0;
        if (!wr) buffer <= q_rdata;
      end

      // ---- writes ----
      if (wr_data) begin
        q_wdata <= rx;
        case (space)
          pg_pkg::H_PROG: im_we <= 1'b1;
          pg_pkg::H_QUE: begin
            q_req <= 1'b1;
            q_op  <= 2'd3;
          end
          pg_pkg::H_MEM: begin
            q_req <= 1'b1;
            q_op  <= 2'd1;
          end
          default: ;
        endcase
      end

      irq_flag <= irq_flag | lane_irq;
      if (wr_data && space == pg_pkg::H_REG) begin
        case (ra)
          8'h02:   run      <= rx[LANES-1:0];
          8'h03:   irq_flag <= (irq_flag & ~rx[LANES-1:0]) | lane_irq;      // write 1 to clear
          8'h04:   irq_mask <= rx[LANES-1:0];
          8'h07:   flush    <= rx[LANES-1:0];
          8'h0A:   evt_set  <= rx[3:0];
          default: ;
        endcase
        for (m = 0; m < LANES; m = m + 1)
          if (ra == 8'h40 + 8'(m)) route[m] <= rx[LW:0];
        for (m = 0; m < 2*LANES; m = m + 1)
          if (ra == 8'h20 + 8'(m)) in_cfg[8*m+:8] <= rx;
        for (m = 0; m < 14; m = m + 1)
          if (ra == 8'h10 + 8'(m)) out_cfg[m] <= rx;
      end
    end
  end
endmodule

`default_nettype wire
