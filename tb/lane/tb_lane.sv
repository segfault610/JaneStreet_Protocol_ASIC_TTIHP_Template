// Lane against the reference model.
//
// gen_vectors.py ran random programs on the Python model and wrote one line per clock cycle:
// the inputs, the expected registers, and what the lane must do in that cycle. This testbench
// replays the file on the RTL and compares everything, every cycle.
//
//   make -C tb lane            (Icarus)
`timescale 1ns / 1ps

module tb_lane;
  logic clk = 0, rst_n = 0;
  always #5 clk = !clk;

  // ---- program memory, as in pg_imem ----
  logic [15:0] mem [0:255];
  logic [15:0] instr;
  logic        im_en;
  logic [7:0]  im_addr;
  always_ff @(posedge clk) if (im_en) instr <= mem[im_addr];

  // ---- the lane ----
  logic [3:0]  pin_in, evt, evt_set, evt_clr, pin_dir;
  logic [4:0]  pin_out;
  logic [7:0]  txq_data, rxq_data, mem_wdata, mem_rdata, pc;
  logic        txq_valid, txq_empty, txq_pop, rxq_push, rxq_ready, mem_req, mem_we, mem_ack, irq;
  logic [11:0] mem_addr;
  logic        halted, illegal, missed;
  pg_lane dut (.*);

  // ---- one line of the file ----
  integer x_pins, x_tx, x_txv, x_empty, x_ready, x_evt, x_ack, x_data;
  integer e_pc, e_out, e_dir, e_st, e_r0, e_r1, e_r2, e_r3, e_tsr, e_rsr, e_crc, e_flags, e_quiet;
  integer e_pop, e_push, e_pdata, e_irq, e_set, e_clr, e_mem, e_we, e_addr, e_wdata;

  integer file, got, i, errors, cycles, programs;
  reg [7:0] kind;

  task check(input [8*8-1:0] name, input [31:0] seen, input [31:0] want);
    if (seen !== want) begin
      errors = errors + 1;
      if (errors < 20)
        $display("program %0d pc %02x instr %04x: %0s is %0h, must be %0h", programs, pc, instr, name, seen, want);
    end
  endtask

  initial begin
    errors = 0; cycles = 0; programs = 0;
    file = $fopen("vectors.txt", "r");
    if (file == 0) begin $display("FAIL: vectors.txt is missing"); $finish; end
    got = $fscanf(file, " %c", kind);
    while (kind == "P" || kind == "C") begin
      if (kind == "P") begin
        // new program: reset the lane, then let it run from the next cycle on
        @(negedge clk) rst_n = 0;
        programs = programs + 1;
        for (i = 0; i < 256; i = i + 1) got = $fscanf(file, "%h", mem[i]);
        pin_in = 4'hF; txq_valid = 0; mem_ack = 0;
        @(negedge clk) rst_n = 1;
      end else begin
        got = $fscanf(file, "%h %h %h %h %h %h %h %h", x_pins, x_tx, x_txv, x_empty, x_ready, x_evt, x_ack, x_data);
        got = $fscanf(file, "%h %h %h %h %h %h %h %h %h %h %h %h %h", e_pc, e_out, e_dir, e_st,
                      e_r0, e_r1, e_r2, e_r3, e_tsr, e_rsr, e_crc, e_flags, e_quiet);
        got = $fscanf(file, "%h %h %h %h %h %h %h %h %h %h", e_pop, e_push, e_pdata, e_irq, e_set, e_clr,
                      e_mem, e_we, e_addr, e_wdata);
        pin_in = x_pins; txq_data = x_tx; txq_valid = x_txv; txq_empty = x_empty; rxq_ready = x_ready;
        evt = x_evt; mem_ack = x_ack; mem_rdata = x_data;
        #4;                                           // just before the rising edge
        check("pc", pc, e_pc);
        check("pins", pin_out, e_out);
        check("dirs", pin_dir, e_dir);
        check("status", {halted, illegal, missed}, e_st);
        check("r0", dut.r[0], e_r0);
        check("r1", dut.r[1], e_r1);
        check("r2", dut.r[2], e_r2);
        check("r3", dut.r[3], e_r3);
        check("tsr", dut.tsr, e_tsr);
        check("rsr", dut.rsr, e_rsr);
        check("crc", dut.crc, e_crc);
        check("flags", {dut.z, dut.c, dut.f, dut.stuff_err}, e_flags);
        check("quiet", dut.quiet, e_quiet);
        check("pop", txq_pop, e_pop);
        check("push", rxq_push, e_push);
        if (e_push) check("pushdata", rxq_data, e_pdata);
        check("irq", irq, e_irq);
        check("evt_set", evt_set, e_set);
        check("evt_clr", evt_clr, e_clr);
        check("mem_req", mem_req, e_mem);
        if (e_mem) begin
          check("mem_we", mem_we, e_we);
          check("mem_addr", mem_addr, e_addr);
          if (e_we) check("mem_data", mem_wdata, e_wdata);
        end
        cycles = cycles + 1;
        @(negedge clk);
      end
      got = $fscanf(file, " %c", kind);
      if (errors > 200) kind = "E";
    end
    if (errors == 0 && cycles > 0) $display("PASS: %0d programs, %0d cycles, RTL = model", programs, cycles);
    else                           $display("FAIL: %0d differences in %0d cycles", errors, cycles);
    $finish;
  end
endmodule
