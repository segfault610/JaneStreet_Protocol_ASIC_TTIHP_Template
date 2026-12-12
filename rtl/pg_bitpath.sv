// Bit path: everything that happens to a bit between a byte and a pin.
//
//   send:    TSR / CRC / constant -> (CRC update) -> invert -> bit stuffing -> NRZI -> pin
//   receive: pin -> invert -> NRZI -> bit un-stuffing -> (CRC update) -> RSR
//
// No protocol is fixed here. The CRC polynomial, the stuffing rule and the line code are all
// settings that the program writes.
//
// The CRC register always shifts right. A CRC that is normally drawn shifting left (CAN, SD
// card, SMBus) gives the same bits on the wire when its polynomial is written mirrored.
`default_nettype none

module pg_bitpath (
    input  wire logic        clk,
    input  wire logic        rst_n,
    // settings
    input  wire logic [2:0]  stuff_len,    // run length that forces a stuffed bit, 0 = off
    input  wire logic        stuff_same,   // 0: count ones (USB, HDLC), 1: count equal bits (CAN)
    input  wire logic        nrzi,         // 0: level = bit, 1: a 0 bit toggles the line
    input  wire logic        msb_first,
    input  wire logic [31:0] crc_poly,
    // send one bit (or 4 bits when tx_quad)
    input  wire logic        tx_en,
    input  wire logic [1:0]  tx_src,       // 0 TSR, 1 CRC, 2 constant 0, 3 constant 1
    input  wire logic        tx_raw,       // skip CRC and stuffing
    input  wire logic        tx_inv,
    input  wire logic        tx_quad,
    input  wire logic        tx_flush,     // only send a stuffed bit that is still due
    input  wire logic        line_now,     // present level of the data pin
    output logic             tx_line,      // new level of the data pin
    output logic [3:0]       tx_nib,
    // receive one bit (or 4 bits when rx_quad)
    input  wire logic        rx_en,
    input  wire logic        rx_raw,
    input  wire logic        rx_inv,
    input  wire logic        rx_quad,
    input  wire logic        rx_flush,     // only take a stuffed bit that is still due
    input  wire logic        rx_pin,
    input  wire logic [3:0]  rx_nib,
    // loads and clears
    input  wire logic        tsr_load,
    input  wire logic [7:0]  tsr_data,
    input  wire logic        crc_lo_load,
    input  wire logic        crc_hi_load,
    input  wire logic [15:0] crc_data,
    input  wire logic        crc_zero,
    input  wire logic        crc_ones,
    input  wire logic        path_clr,     // forget the run of bits, take the pin as idle level
    input  wire logic        flag_clr,
    // results
    output logic             stuff_due,    // the next bit on the line is a stuffed one
    output logic             stuff_err,
    output logic [7:0]       tsr,
    output logic [7:0]       rsr,
    output logic [31:0]      crc
);
  logic [2:0]  run;        // length of the present run
  logic        last;       // last bit of the run
  logic        rx_prev;    // last level seen on the receive pin

  assign stuff_due = (stuff_len != 3'd0) && (run == stuff_len);

  // ---- send ------------------------------------------------------------------------------
  wire logic tx_stuff = stuff_due && (tx_flush || !tx_raw);      // this bit is a stuffed bit
  wire logic tx_tsr   = msb_first ? tsr[7] : tsr[0];
  logic      tx_data;
  always_comb begin
    case (tx_src)
      2'd0:    tx_data = tx_tsr;
      2'd1:    tx_data = crc[0];
      2'd2:    tx_data = 1'b0;
      default: tx_data = 1'b1;
    endcase
  end
  wire logic stuff_bit = stuff_same ? !last : 1'b0;
  wire logic tx_bit    = tx_stuff ? stuff_bit : (tx_data ^ tx_inv);
  wire logic tx_take   = tx_en && !tx_stuff && !tx_flush;        // one data bit is used up

  assign tx_line = nrzi ? (tx_bit ? line_now : !line_now) : tx_bit;
  always_comb begin
    case (tx_src)
      2'd0:    tx_nib = (msb_first ? tsr[7:4] : tsr[3:0]) ^ {4{tx_inv}};
      2'd1:    tx_nib = crc[3:0] ^ {4{tx_inv}};
      2'd2:    tx_nib = {4{tx_inv}};
      default: tx_nib = {4{!tx_inv}};
    endcase
  end

  // ---- receive ---------------------------------------------------------------------------
  wire logic rx_lvl   = rx_pin ^ rx_inv;
  wire logic rx_bit   = nrzi ? (rx_lvl == rx_prev) : rx_lvl;
  wire logic rx_stuff = stuff_due && (rx_flush || !rx_raw);
  wire logic rx_take  = rx_en && !rx_stuff && !rx_flush;

  // ---- run counter, shared by send and receive -------------------------------------------
  wire logic bit_en = (tx_en && !tx_raw && !tx_quad) || (rx_en && !rx_raw && !rx_quad);
  wire logic bit_v  = tx_en ? tx_bit : rx_bit;
  wire logic [2:0] run_inc  = (run == 3'd7) ? 3'd7 : run + 3'd1;          // stops at 7
  wire logic       run_goes = stuff_same ? (run != 3'd0 && bit_v == last) : bit_v;
  wire logic [2:0] run_next = run_goes ? run_inc : {2'b00, stuff_same};

  // ---- CRC -------------------------------------------------------------------------------
  wire logic crc_step = (tx_take && !tx_raw && !tx_quad && tx_src != 2'd1) ||
                        (rx_take && !rx_raw && !rx_quad);
  wire logic crc_fb   = crc[0] ^ (tx_en ? tx_data : rx_bit);
  // "preset to ones" must only fill the width of the CRC. The top bit of the mirrored
  // polynomial marks that width, so every bit at or below it becomes 1.
  logic [31:0] ones;
  integer i;
  always_comb begin
    for (i = 0; i < 32; i = i + 1) ones[i] = |(crc_poly >> i);
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      tsr       <= 8'd0;
      rsr       <= 8'd0;
      crc       <= 32'd0;
      run       <= 3'd0;
      last      <= 1'b0;
      rx_prev   <= 1'b1;
      stuff_err <= 1'b0;
    end else begin
      if (tsr_load) tsr <= tsr_data;
      else if (tx_take && tx_src == 2'd0) begin
        if (tx_quad) tsr <= msb_first ? {tsr[3:0], 4'd0} : {4'd0, tsr[7:4]};
        else         tsr <= msb_first ? {tsr[6:0], 1'b0} : {1'b0, tsr[7:1]};
      end

      if (rx_take) begin
        if (rx_quad) rsr <= msb_first ? {rsr[3:0], rx_nib ^ {4{rx_inv}}} : {rx_nib ^ {4{rx_inv}}, rsr[7:4]};
        else         rsr <= msb_first ? {rsr[6:0], rx_bit}               : {rx_bit, rsr[7:1]};
      end

      if (crc_zero)      crc <= 32'd0;
      else if (crc_ones) crc <= ones;
      else if (crc_lo_load || crc_hi_load) begin
        if (crc_lo_load) crc[15:0]  <= crc_data;
        if (crc_hi_load) crc[31:16] <= crc_data;
      end
      else if (tx_take && tx_src == 2'd1) crc <= tx_quad ? crc >> 4 : crc >> 1;
      else if (crc_step) crc <= (crc >> 1) ^ (crc_fb ? crc_poly : 32'd0);

      if (path_clr) begin
        run     <= 3'd0;
        last    <= 1'b0;
        rx_prev <= rx_lvl;
      end else begin
        if (bit_en) begin
          run  <= run_next;
          last <= bit_v;
        end
        if (rx_en && !rx_quad) rx_prev <= rx_lvl;
      end

      if (flag_clr) stuff_err <= 1'b0;
      else if (rx_en && rx_stuff && rx_bit != stuff_bit) stuff_err <= 1'b1;
    end
  end
endmodule

`default_nettype wire
