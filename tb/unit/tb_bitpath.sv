// Unit test of pg_bitpath. Two copies are connected like two chips: one sends, one receives.
//  * the received bytes must be the sent bytes, for every line code and stuffing rule
//  * on the line, the stuffing rule must hold (never more than N equal bits / ones in a row)
//  * the CRC must match the published check values for the text "123456789"
`timescale 1ns / 1ps
module tb_bitpath;
  logic clk = 0, rst_n = 0;
  always #5 clk = ~clk;

  // settings, the same for both sides
  logic [2:0]  stuff_len = 0;
  logic        stuff_same = 0, nrzi = 0, msb_first = 0;
  logic [31:0] crc_poly = 0;
  // controls
  logic        tx_en = 0, tx_flush = 0, rx_en = 0, rx_flush = 0, load = 0, crc_zero = 0, crc_ones = 0, clear = 0;
  logic [1:0]  tx_src = 0;
  logic        tx_inv = 0;
  logic [7:0]  data = 0;
  // results
  logic        line = 1, tx_line, t_due, r_due, r_err;
  logic [7:0]  rsr, u1, u2;
  logic [31:0] t_crc, r_crc;
  logic [3:0]  n1, n2;
  logic        u3, u4;

  pg_bitpath tx (
      .clk, .rst_n, .stuff_len, .stuff_same, .nrzi, .msb_first, .crc_poly,
      .tx_en, .tx_src, .tx_raw(1'b0), .tx_inv, .tx_quad(1'b0), .tx_flush, .line_now(line), .tx_line, .tx_nib(n1),
      .rx_en(1'b0), .rx_raw(1'b0), .rx_inv(1'b0), .rx_quad(1'b0), .rx_flush(1'b0), .rx_pin(line), .rx_nib(4'd0),
      .tsr_load(load), .tsr_data(data), .crc_lo_load(1'b0), .crc_hi_load(1'b0), .crc_data(16'd0),
      .crc_zero, .crc_ones, .path_clr(clear), .flag_clr(clear),
      .stuff_due(t_due), .stuff_err(u3), .tsr(u1), .rsr(u2), .crc(t_crc));

  logic [7:0] u5;
  logic       u6;
  pg_bitpath rx (
      .clk, .rst_n, .stuff_len, .stuff_same, .nrzi, .msb_first, .crc_poly,
      .tx_en(1'b0), .tx_src(2'd0), .tx_raw(1'b0), .tx_inv(1'b0), .tx_quad(1'b0), .tx_flush(1'b0),
      .line_now(1'b1), .tx_line(u6), .tx_nib(n2),
      .rx_en, .rx_raw(1'b0), .rx_inv(1'b0), .rx_quad(1'b0), .rx_flush, .rx_pin(line), .rx_nib(4'd0),
      .tsr_load(1'b0), .tsr_data(8'd0), .crc_lo_load(1'b0), .crc_hi_load(1'b0), .crc_data(16'd0),
      .crc_zero, .crc_ones, .path_clr(clear), .flag_clr(clear),
      .stuff_due(r_due), .stuff_err(r_err), .tsr(u5), .rsr(rsr), .crc(r_crc));

  int errors = 0, run = 0, stuffed = 0;
  logic last, level, bit_seen;

  // one bit time: the sender changes the line, then the receiver samples it
  task one_bit;
    level = line;
    tx_en = 1;
    if (t_due) stuffed++;
    @(negedge clk);
    tx_en = 0;
    // watch the rule on the line
    bit_seen = nrzi ? (line == level) : line;
    if (stuff_same) run = (run > 0 && bit_seen == last) ? run + 1 : 1;
    else            run = bit_seen ? run + 1 : 0;
    last = bit_seen;
    if (stuff_len != 0 && run > stuff_len) begin
      $display("FAIL: %0d bits in a row on the line", run);
      errors++;
    end
    rx_en = 1;
    @(negedge clk);
    rx_en = 0;
  endtask
  always @(posedge clk) if (tx_en) line <= tx_line;

  task send_byte(input logic [7:0] b);
    int n;
    data = b; load = 1;
    @(negedge clk);
    load = 0;
    n = 0;
    while (n < 8) begin
      if (!t_due) n++;                     // a stuffed bit does not count
      one_bit();
    end
    if (rsr !== b) begin
      $display("FAIL: sent %h, received %h (len %0d same %b nrzi %b msb %b)", b, rsr, stuff_len, stuff_same, nrzi, msb_first);
      errors++;
    end
  endtask

  task start_frame;
    crc_ones = 1; clear = 1; run = 0;
    @(negedge clk);
    crc_ones = 0; clear = 0;
  endtask

  task check_crc(input string name, input logic [31:0] poly, input logic ones, input logic msb, input logic [31:0] want);
    string text;
    text = "123456789";
    stuff_len = 0; nrzi = 0; msb_first = msb; crc_poly = poly;
    start_frame();
    if (!ones) begin crc_zero = 1; @(negedge clk); crc_zero = 0; end
    for (int i = 0; i < 9; i++) send_byte(text[i]);
    if (t_crc !== want || r_crc !== want) begin
      $display("FAIL CRC %s: sender %h, receiver %h, expected %h", name, t_crc, r_crc, want);
      errors++;
    end
  endtask

  initial begin
    repeat (3) @(negedge clk);
    rst_n = 1;

    // published check values (before the final inversion where the standard has one)
    check_crc("Ethernet CRC-32", 32'hEDB88320, 1, 0, ~32'hCBF43926);
    check_crc("USB CRC-16",      32'h0000A001, 1, 0, {16'd0, ~16'hB4C8});
    check_crc("MODBUS CRC-16",   32'h0000A001, 1, 0, 32'h00004B37);
    // CAN sends its CRC highest bit first, so the register holds it mirrored: 059E <-> 3CD0
    check_crc("CAN CRC-15",      32'h00004CD1, 0, 1, 32'h00003CD0);

    // every mix of settings with random bytes, many of them 00 and FF to force stuffing
    crc_poly = 32'hEDB88320;
    for (int mix = 0; mix < 64; mix++) begin
      {msb_first, nrzi, stuff_same, stuff_len} = mix[5:0];
      if (stuff_len == 1) stuff_len = 5;                    // 1 is not a useful rule
      start_frame();
      repeat (60) begin
        case ($urandom % 4)
          0:       send_byte(8'h00);
          1:       send_byte(8'hFF);
          default: send_byte($urandom);
        endcase
      end
      if (t_crc !== r_crc) begin $display("FAIL: CRCs differ"); errors++; end
      if (r_err) begin $display("FAIL: false stuffing error"); errors++; end
    end
    if (stuffed < 100) begin $display("FAIL: hardly any stuffing happened"); errors++; end

    // a wrong stuffed bit must be noticed: 6 ones, then a 1 where the 0 must be
    stuff_len = 6; stuff_same = 0; nrzi = 0; msb_first = 0;
    start_frame();
    line = 1;
    repeat (7) begin rx_en = 1; @(negedge clk); end
    rx_en = 0;
    if (!r_err) begin $display("FAIL: stuffing error not noticed"); errors++; end

    if (errors == 0) $display("PASS tb_bitpath (%0d stuffed bits)", stuffed);
    else $fatal(1, "%0d errors", errors);
    $finish;
  end
endmodule
