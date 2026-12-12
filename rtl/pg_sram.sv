// Memory wrappers. Both memories have one port and a registered output: the data of an address
// given in one cycle is there in the next cycle, and stays until the next access.
//
//   chip       : SRAM macros of the IHP process
//   FPGA / fast simulation (define PG_GENERIC_SRAM): a plain array, Quartus turns it into M10K
`default_nettype none

// Program memory of one lane: 256 instructions of 16 bits. It is written one byte at a time.
module pg_imem (
    input  wire logic        clk,
    input  wire logic        en,
    input  wire logic        we,
    input  wire logic        low,         // write: 1 = low byte, 0 = high byte
    input  wire logic [7:0]  addr,
    input  wire logic [7:0]  wdata,
    output logic [15:0]      rdata
);
`ifdef PG_GENERIC_SRAM
  logic [7:0] hi [0:255];                    // two byte arrays: Quartus needs this form to use RAM blocks
  logic [7:0] lo [0:255];
  always_ff @(posedge clk) begin
    if (en) begin
      if (!we)      rdata[15:8] <= hi[addr];
      else if (!low) hi[addr]   <= wdata;
    end
  end
  always_ff @(posedge clk) begin
    if (en) begin
      if (!we)     rdata[7:0] <= lo[addr];
      else if (low) lo[addr]  <= wdata;
    end
  end
`else
  RM_IHPSG13_1P_256x16_c2_bm_bist u_macro (
      .A_CLK(clk), .A_MEN(en), .A_WEN(we), .A_REN(!we), .A_ADDR(addr), .A_DIN({wdata, wdata}),
      .A_DLY(1'b1), .A_DOUT(rdata), .A_BM(low ? 16'h00FF : 16'hFF00),
      .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0), .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0),
      .A_BIST_ADDR(8'd0), .A_BIST_DIN(16'd0), .A_BIST_BM(16'd0)
  );
`endif
endmodule

// Shared data memory, bytes.
module pg_dmem #(
    parameter int AW = 11
) (
    input  wire logic          clk,
    input  wire logic          en,
    input  wire logic          we,
    input  wire logic [AW-1:0] addr,
    input  wire logic [7:0]    wdata,
    output logic [7:0]         rdata
);
`ifdef PG_GENERIC_SRAM
  logic [7:0] mem [0:(1<<AW)-1];
  always_ff @(posedge clk) begin
    if (en) begin
      if (we) mem[addr] <= wdata;
      else    rdata     <= mem[addr];
    end
  end
`else
  // The macro is 1024 words of 16 bits with a write mask: address bit 0 picks the byte.
  logic        odd;                          // byte that was read last
  logic [15:0] word;
  always_ff @(posedge clk) if (en && !we) odd <= addr[0];
  assign rdata = odd ? word[15:8] : word[7:0];
  RM_IHPSG13_1P_1024x16_c2_bm_bist u_macro (
      .A_CLK(clk), .A_MEN(en), .A_WEN(we), .A_REN(!we), .A_ADDR(addr[AW-1:1]), .A_DIN({wdata, wdata}),
      .A_DLY(1'b1), .A_DOUT(word), .A_BM(addr[0] ? 16'hFF00 : 16'h00FF),
      .A_BIST_CLK(1'b0), .A_BIST_EN(1'b0), .A_BIST_MEN(1'b0), .A_BIST_WEN(1'b0), .A_BIST_REN(1'b0),
      .A_BIST_ADDR(10'd0), .A_BIST_DIN(16'd0), .A_BIST_BM(16'd0)
  );
`endif
endmodule

`default_nettype wire
