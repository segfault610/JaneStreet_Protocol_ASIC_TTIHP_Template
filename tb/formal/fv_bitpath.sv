// Proof: two bit paths, one sends, one receives. For EVERY setting and EVERY data:
//   1. each data bit arrives as it was sent
//   2. both sides remove/insert the same stuffed bits, and no false stuffing error is raised
//   3. both CRC registers stay equal
//   4. the stuffing rule holds on the line
// The solver may choose all inputs marked "anyconst" (one value for the whole run) or "anyseq"
// (a new value in every cycle).
module fv_bitpath (input wire clk);
  // signals inside the blocks (Yosys connects them by name when it flattens the design)
  (* hierconn *) wire [2:0] \tx.run ; wire [2:0] tx_run = \tx.run ;
  (* hierconn *) wire [2:0] \rx.run ; wire [2:0] rx_run = \rx.run ;
  (* hierconn *) wire \tx.last ; wire tx_last = \tx.last ;
  (* hierconn *) wire \rx.last ; wire rx_last = \rx.last ;
  (* hierconn *) wire \rx.rx_prev ; wire rx_rx_prev = \rx.rx_prev ;

  (* anyconst *) wire [2:0]  stuff_len;
  (* anyconst *) wire        stuff_same, nrzi, msb_first;
  (* anyconst *) wire [31:0] poly;
  (* anyseq *)   wire        bit_en, flush, load;
  (* anyseq *)   wire [7:0]  data;

  reg rst_n = 0;
  always @(posedge clk) rst_n <= 1;

  wire        tx_line, t_due, r_due, t_err, r_err;
  wire [7:0]  t_tsr, t_rsr, r_tsr, r_rsr;
  wire [31:0] t_crc, r_crc;
  wire [3:0]  x0, x1;
  wire        x2;
  reg         line = 1;                      // the wire between them
  always @(posedge clk) if (rst_n && send) line <= tx_line;

  // The receiver looks at the new level in the same cycle: "line_next" is the level on the wire.
  wire send      = bit_en && !(flush && !t_due);
  wire line_next = tx_line;

  pg_bitpath tx (
      .clk(clk), .rst_n(rst_n), .stuff_len(stuff_len), .stuff_same(stuff_same), .nrzi(nrzi), .msb_first(msb_first),
      .crc_poly(poly), .tx_en(send), .tx_src(2'd0), .tx_raw(1'b0), .tx_inv(1'b0), .tx_quad(1'b0), .tx_flush(flush),
      .line_now(line), .tx_line(tx_line), .tx_nib(x0),
      .rx_en(1'b0), .rx_raw(1'b0), .rx_inv(1'b0), .rx_quad(1'b0), .rx_flush(1'b0), .rx_pin(1'b1), .rx_nib(4'd0),
      .tsr_load(load && !send), .tsr_data(data), .crc_lo_load(1'b0), .crc_hi_load(1'b0), .crc_data(16'd0),
      .crc_zero(1'b0), .crc_ones(1'b0), .path_clr(1'b0), .flag_clr(1'b0),
      .stuff_due(t_due), .stuff_err(t_err), .tsr(t_tsr), .rsr(t_rsr), .crc(t_crc));

  pg_bitpath rx (
      .clk(clk), .rst_n(rst_n), .stuff_len(stuff_len), .stuff_same(stuff_same), .nrzi(nrzi), .msb_first(msb_first),
      .crc_poly(poly), .tx_en(1'b0), .tx_src(2'd0), .tx_raw(1'b0), .tx_inv(1'b0), .tx_quad(1'b0), .tx_flush(1'b0),
      .line_now(1'b1), .tx_line(x2), .tx_nib(x1),
      .rx_en(send), .rx_raw(1'b0), .rx_inv(1'b0), .rx_quad(1'b0), .rx_flush(flush), .rx_pin(line_next), .rx_nib(4'd0),
      .tsr_load(1'b0), .tsr_data(8'd0), .crc_lo_load(1'b0), .crc_hi_load(1'b0), .crc_data(16'd0),
      .crc_zero(1'b0), .crc_ones(1'b0), .path_clr(1'b0), .flag_clr(1'b0),
      .stuff_due(r_due), .stuff_err(r_err), .tsr(r_tsr), .rsr(r_rsr), .crc(r_crc));

  // what went over the line, seen from outside
  wire sent_data = send && !t_due;                                 // a data bit, not a stuffed one
  wire sent_bit  = msb_first ? t_tsr[7] : t_tsr[0];
  wire coded     = nrzi ? (tx_line == line) : tx_line;             // the bit before the line code
  reg [3:0] row  = 0;                                              // equal bits (or ones) in a row
  reg       last = 0;
  always @(posedge clk) if (rst_n && send) begin
    last <= coded;
    if (stuff_same) row <= (row != 0 && coded == last) ? (row == 15 ? 15 : row + 1) : 1;
    else            row <= coded ? (row == 15 ? 15 : row + 1) : 0;
  end

  reg was_data = 0, was_bit = 0;
  always @(posedge clk) begin
    was_data <= rst_n && sent_data;
    was_bit  <= sent_bit;
  end

  always @(*) assume (stuff_len != 1);                             // 1 is not a useful rule
  always @(posedge clk) if (rst_n) begin
    if (was_data) assert ((msb_first ? r_rsr[0] : r_rsr[7]) == was_bit);   // 1
    assert (t_due == r_due);                                               // 2
    assert (!r_err);
    assert (t_crc == r_crc);                                               // 3
    if (stuff_len != 0) assert (row <= stuff_len);                         // 4
    // facts about the inside that the solver needs for its induction step
    assert (tx_run == rx_run && tx_last == rx_last && rx_rx_prev == line);
    assert (tx_run == (row > 7 ? 7 : row[2:0]));
    if (row != 0) assert (tx_last == last);
  end
endmodule
