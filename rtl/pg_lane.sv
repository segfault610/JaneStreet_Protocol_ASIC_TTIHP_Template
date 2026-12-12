// Lane: one small processor that plays one protocol.
//
// One instruction per clock cycle, jumps included. An instruction marked "@t" waits for the
// next tick of the timebase before it acts, so pin changes land on an exact cycle no matter how
// the program got there. If a tick goes by while the program was late, the MISS flag is set.
//
// The program memory sits outside (pg_sram_256x16). Its output register holds the instruction
// that is being executed; while an instruction waits, the memory is not clocked.
`default_nettype none

module pg_lane (
    input  wire logic        clk,
    input  wire logic        rst_n,        // low while the lane is stopped
    // program memory
    output logic             im_en,
    output logic [7:0]       im_addr,
    input  wire logic [15:0] instr,
    // pins of this lane (after the pin map)
    input  wire logic [3:0]  pin_in,       // I3..I0
    output logic [4:0]       pin_out,      // CK, P3..P0
    output logic [3:0]       pin_dir,      // 1 = drive, for P3..P0 (CK is always driven)
    // queues
    input  wire logic [7:0]  txq_data,
    input  wire logic        txq_valid,
    input  wire logic        txq_empty,
    output logic             txq_pop,
    output logic [7:0]       rxq_data,
    output logic             rxq_push,
    input  wire logic        rxq_ready,
    // data memory
    output logic             mem_req,
    output logic             mem_we,
    output logic [11:0]      mem_addr,
    output logic [7:0]       mem_wdata,
    input  wire logic        mem_ack,
    input  wire logic [7:0]  mem_rdata,
    // shared
    input  wire logic [3:0]  evt,
    output logic [3:0]       evt_set,
    output logic [3:0]       evt_clr,
    output logic             irq,
    // status
    output logic [7:0]       pc,
    output logic             halted,
    output logic             illegal,
    output logic             missed
);
  // ======================================================================================
  // Instruction fields
  // ======================================================================================
  wire logic [3:0] op   = instr[15:12];
  wire logic       t    = instr[11];
  wire logic [1:0] side = instr[10:9];       // 0 keep CK, 1 toggle, 2 low, 3 high
  wire logic [8:0] arg  = instr[8:0];
  wire logic [3:0] sub  = arg[8:5];

  logic valid;                               // "instr" holds an instruction to execute
  wire logic is_misc = valid && op == pg_pkg::OP_MISC;
  wire logic is_pin  = valid && op == pg_pkg::OP_PIN;
  wire logic is_out  = valid && op == pg_pkg::OP_OUT;
  wire logic is_in   = valid && op == pg_pkg::OP_IN;
  wire logic is_wait = valid && op == pg_pkg::OP_WAIT;
  wire logic is_jmp  = valid && op == pg_pkg::OP_JMP;
  wire logic is_djnz = valid && op == pg_pkg::OP_DJNZ;
  wire logic is_call = valid && op == pg_pkg::OP_CALL;
  wire logic is_imm1 = valid && op == pg_pkg::OP_IMM1;
  wire logic is_imm2 = valid && op == pg_pkg::OP_IMM2;
  wire logic is_alu  = valid && op == pg_pkg::OP_ALU;
  wire logic is_movs = valid && op == pg_pkg::OP_MOVS;
  wire logic is_pull = valid && op == pg_pkg::OP_QUEUE && !arg[8];
  wire logic is_push = valid && op == pg_pkg::OP_QUEUE &&  arg[8];
  wire logic is_cfg  = valid && op == pg_pkg::OP_CFG;
  wire logic is_mem  = valid && op == pg_pkg::OP_MEM;
  wire logic is_bad  = valid && op == 4'd15;

  // ======================================================================================
  // Registers
  // ======================================================================================
  logic [15:0] r [0:3];
  logic [7:0]  link;                         // return address of CALL
  logic        z, c, f;                      // zero, carry/borrow, timeout
  logic [3:0]  bits_done;                    // progress of OUT n / IN n
  logic [3:0]  pin_q;                        // inputs one cycle ago, to see edges
  logic [3:0]  quiet;                        // ticks since the last edge on I0 (stops at 15)
  logic        armed;                        // the last @t was followed by no waiting

  // settings, written by CFG and MOVS
  logic [15:0] period, phase;
  logic [7:0]  frac;
  logic [6:0]  bitcfg;                       // diff, msb, nrzi, stuff_same, stuff_len[2:0]
  logic [5:0]  edgecfg;                      // idle_n[3:0], sync on falling, sync on rising
  logic [31:0] crc_poly;

  // ======================================================================================
  // When does the instruction act?
  //   go   : this cycle the instruction does (a piece of) its work
  //   done : this cycle it finishes, and the next instruction is fetched
  // ======================================================================================
  logic        tick;
  logic [15:0] left;                         // clock cycles until the next tick
  logic stuff_due, stuff_err;
  wire logic on_time = !t || tick;

  wire logic [3:0] n      = arg[8:5];        // bit count of OUT / IN
  wire logic       raw    = arg[4];
  wire logic       flush  = (n == 4'd0);
  wire logic       q_ok   = is_pull ? txq_valid : rxq_ready;

  // WAIT
  wire logic [1:0] w_idx = arg[5:4];
  wire logic       w_to  = arg[2];           // give up after r3 ticks
  logic            w_cond;
  always_comb begin
    case (arg[8:6])
      pg_pkg::W_LOW:   w_cond = !pin_in[w_idx];
      pg_pkg::W_HIGH:  w_cond =  pin_in[w_idx];
      pg_pkg::W_RISE:  w_cond =  pin_in[w_idx] && !pin_q[w_idx];
      pg_pkg::W_FALL:  w_cond = !pin_in[w_idx] &&  pin_q[w_idx];
      pg_pkg::W_EDGE:  w_cond =  pin_in[w_idx] !=  pin_q[w_idx];
      pg_pkg::W_EVT:   w_cond = evt[w_idx];
      default: w_cond = 1'b1;
    endcase
  end
  wire logic w_hit     = is_wait && on_time && w_cond;
  wire logic w_count   = is_wait && w_to && tick && !w_hit;       // one tick of the timeout
  wire logic w_timeout = w_count && (r[3] == 16'd0);

  // OUT / IN
  wire logic bit_go   = (is_out || is_in) && on_time && !(flush && !stuff_due);
  wire logic bit_data = bit_go && !flush && !(stuff_due && !raw); // a data bit, not a stuffed one
  wire logic bit_end  = flush ? (!stuff_due || on_time)
                              : (bit_data && (bits_done + 4'd1 == n));

  // The same decision as "go", for one kind of instruction each. The registers use these: "go" collects the
  // conditions of all kinds and is the slowest signal of the lane.
  wire logic alu_go  = is_alu  && on_time;
  wire logic pull_go = is_pull && on_time && txq_valid;
  wire logic push_go = is_push && on_time && rxq_ready;
  wire logic mem_go  = is_mem  && mem_ack;

  logic go, done;
  always_comb begin
    go = 1'b0;
    if (valid) begin
      case (op)
        pg_pkg::OP_MISC, pg_pkg::OP_PIN, pg_pkg::OP_ALU, pg_pkg::OP_MOVS:                     go = on_time;
        pg_pkg::OP_OUT, pg_pkg::OP_IN:                                        go = bit_go;
        pg_pkg::OP_WAIT:                                              go = w_hit || w_timeout;
        pg_pkg::OP_QUEUE:                                             go = on_time && q_ok;
        pg_pkg::OP_MEM:                                               go = mem_ack;
        pg_pkg::OP_JMP, pg_pkg::OP_DJNZ, pg_pkg::OP_CALL, pg_pkg::OP_IMM1, pg_pkg::OP_IMM2, pg_pkg::OP_CFG:   go = 1'b1;
        default:                                              go = 1'b0;
      endcase
    end
    done = (is_out || is_in) ? bit_end : go;
  end

  // ======================================================================================
  // Next instruction address
  // ======================================================================================
  logic jump;
  always_comb begin
    case (instr[11:8])
      4'd0:    jump = 1'b1;
      4'd1:    jump = z;
      4'd2:    jump = !z;
      4'd3:    jump = c;
      4'd4:    jump = !c;
      4'd5:    jump = pin_in[0];
      4'd6:    jump = !pin_in[0];
      4'd7:    jump = pin_in[1];
      4'd8:    jump = !pin_in[1];
      4'd9:    jump = f;
      4'd10:   jump = txq_empty;
      4'd11:   jump = !rxq_ready;
      4'd12:   jump = (quiet >= edgecfg[5:2]);
      4'd13:   jump = stuff_err;
      4'd14:   jump = (pin_in[0] != pin_out[0]);
      default: jump = missed;
    endcase
  end
  wire logic       is_halt = (is_misc && sub == pg_pkg::M_HALT && on_time) || is_bad;
  wire logic       is_ret  = is_misc && sub == pg_pkg::M_RET;
  wire logic       taken   = (is_jmp && jump) || (is_djnz && r[instr[9:8]] != 16'd1) || is_call;
  wire logic [7:0] pc_inc  = pc + 8'd1;

  assign im_en   = !halted && !is_halt && (!valid || done);
  assign im_addr = !valid ? 8'd0 : taken ? instr[7:0] : is_ret ? link : pc_inc;

  // ======================================================================================
  // Arithmetic. One adder serves ADD, SUB, compare, DJNZ, the WAIT timeout and pointer + 1.
  // ======================================================================================
  logic [1:0]  ra;                           // register that is operand A and the target
  logic [15:0] b;
  logic        subtract;
  logic [31:0] crc;
  logic [7:0]  tsr, rsr;

  always_comb begin
    case (op)
      pg_pkg::OP_ALU:  ra = arg[5:4];
      pg_pkg::OP_MEM:  ra = arg[5:4];
      pg_pkg::OP_WAIT: ra = 2'd3;
      default: ra = instr[9:8];
    endcase
  end
  wire logic [15:0] a = r[ra];

  always_comb begin
    b = {8'd0, instr[7:0]};
    case (op)
      pg_pkg::OP_ALU: begin
        case (arg[3:0])
          4'd0, 4'd1, 4'd2, 4'd3: b = r[arg[1:0]];
          4'd4:    b = {8'd0, tsr};
          4'd5:    b = {8'd0, rsr};
          4'd6:    b = crc[15:0];
          4'd7:    b = crc[31:16];
          4'd8:    b = left;
          4'd9:    b = {12'd0, pin_in};
          4'd10:   b = {8'd0, missed, stuff_err, f, c, quiet};
          default: b = 16'd0;
        endcase
      end
      pg_pkg::OP_DJNZ, pg_pkg::OP_WAIT, pg_pkg::OP_MEM: b = 16'd1;
      default: ;
    endcase
  end

  assign subtract = (op == pg_pkg::OP_ALU)  ? (arg[8:6] == pg_pkg::F_SUB)
                  : (op == pg_pkg::OP_IMM1) ? (instr[11:10] == 2'd3)
                  : (op != pg_pkg::OP_MEM);          // DJNZ, WAIT, CMPI
  wire logic [16:0] sum = {1'b0, a} + {1'b0, b ^ {16{subtract}}} + {16'd0, subtract};

  logic [15:0] res;
  logic        res_c;                        // new carry
  always_comb begin
    res   = sum[15:0];
    res_c = c;
    case (op)
      pg_pkg::OP_IMM1: begin
        case (instr[11:10])
          2'd0:    res = {8'd0, instr[7:0]};               // ldi
          2'd1:    res = {instr[7:0], a[7:0]};             // ldih
          default: res_c = sum[16] ^ subtract;             // addi, subi
        endcase
      end
      pg_pkg::OP_IMM2: begin
        case (instr[11:10])
          2'd0:    res = a & b;                            // andi
          2'd1:    res = a | b;                            // ori
          2'd2:    res = a ^ b;                            // xori
          default: res_c = sum[16] ^ subtract;             // cmpi
        endcase
      end
      pg_pkg::OP_ALU: begin
        case (arg[8:6])
          pg_pkg::F_MOV:   res = b;
          pg_pkg::F_AND:   res = a & b;
          pg_pkg::F_OR:    res = a | b;
          pg_pkg::F_XOR:   res = a ^ b;
          pg_pkg::F_SHR:   begin res = {1'b0, b[15:1]}; res_c = b[0]; end
          pg_pkg::F_SWP:   res = {b[7:0], b[15:8]};
          default: res_c = sum[16] ^ subtract;             // add, sub
        endcase
      end
      default: ;
    endcase
  end

  // ======================================================================================
  // Blocks of this lane
  // ======================================================================================
  wire logic        movs_go  = is_movs && on_time;
  wire logic [15:0] movs_src = r[arg[1:0]];
  wire logic        edge_now = pin_in[0] != pin_q[0];
  wire logic        misc_go  = is_misc && on_time;
  wire logic        clr_go   = misc_go && sub == pg_pkg::M_CLR;
  wire logic        sync_go  = misc_go && sub == pg_pkg::M_SYNC;

  pg_timebase u_time (
      .clk, .rst_n, .period, .frac, .phase, .tick, .cnt(left),
      .sync_phase ((sync_go && !arg[0]) || (w_hit && arg[3])),
      .sync_period(sync_go && arg[0]),
      .rx_edge    (edge_now && (pin_in[0] ? edgecfg[0] : edgecfg[1]))
  );

  logic       tx_line;
  logic [3:0] tx_nib;
  wire logic  quad = arg[2];

  pg_bitpath u_bits (
      .clk, .rst_n,
      .stuff_len(bitcfg[2:0]), .stuff_same(bitcfg[3]), .nrzi(bitcfg[4]), .msb_first(bitcfg[5]),
      .crc_poly,
      .tx_en(is_out && bit_go), .tx_src(arg[1:0]), .tx_raw(raw), .tx_inv(arg[3]),
      .tx_quad(quad), .tx_flush(flush), .line_now(pin_out[0]), .tx_line, .tx_nib,
      .rx_en(is_in && bit_go), .rx_raw(raw), .rx_inv(is_in && arg[3]), .rx_quad(quad), .rx_flush(flush),
      .rx_pin(pin_in[is_in ? arg[1:0] : 2'd0]), .rx_nib(pin_in),
      .tsr_load((pull_go && arg[2]) || (mem_go && !arg[8] && arg[2]) ||
                (movs_go && arg[7:4] == 4'd0)),
      .tsr_data(is_pull ? txq_data : is_mem ? mem_rdata : movs_src[7:0]),
      .crc_lo_load(movs_go && arg[7:4] == 4'd1),
      .crc_hi_load(movs_go && arg[7:4] == 4'd2),
      .crc_data(movs_src),
      .crc_zero(clr_go && arg[0]), .crc_ones(clr_go && arg[1]), .path_clr(clr_go && arg[2]),
      .flag_clr(clr_go && arg[3]),
      .stuff_due, .stuff_err, .tsr, .rsr, .crc
  );

  // ======================================================================================
  // Queues, data memory, events
  // ======================================================================================
  wire logic [15:0] store = arg[2] ? {8'd0, rsr} : r[arg[1:0]];

  assign txq_pop   = pull_go;
  assign rxq_push  = push_go;
  assign rxq_data  = arg[6] ? store[15:8] : store[7:0];
  assign mem_req   = is_mem;
  assign mem_we    = arg[8];
  assign mem_addr  = a[11:0];
  assign mem_wdata = store[7:0];

  assign evt_set = (misc_go && sub == pg_pkg::M_SIG) ? arg[3:0] : 4'd0;
  assign evt_clr = (w_hit && arg[8:6] == pg_pkg::W_EVT) ? (4'd1 << w_idx) : 4'd0;
  assign irq     = misc_go && sub == pg_pkg::M_IRQ;

  // ======================================================================================
  // State
  // ======================================================================================
  wire logic res_wen = is_imm1 || (is_imm2 && instr[11:10] != 2'd3) || alu_go || is_djnz ||
                       (w_count && !w_timeout) ||
                       (mem_go && arg[7]);                        // pointer + 1
  wire logic        load_go   = (pull_go || (mem_go && !arg[8])) && !arg[2];
  wire logic [15:0] load_data = is_mem ? {8'd0, mem_rdata}
                              : arg[6] ? {txq_data, store[7:0]} : {8'd0, txq_data};
  wire logic tog_go  = misc_go && sub == pg_pkg::M_TOG;

  // Deadline check: a tick passed, the program had to use it, and it did not.
  wire logic uses_t    = op == pg_pkg::OP_MISC || op == pg_pkg::OP_PIN || op == pg_pkg::OP_OUT || op == pg_pkg::OP_IN || op == pg_pkg::OP_WAIT ||
                         op == pg_pkg::OP_ALU  || op == pg_pkg::OP_MOVS || op == pg_pkg::OP_QUEUE;
  wire logic tick_used = tick && valid && t && uses_t && !(op == pg_pkg::OP_QUEUE && !q_ok);
  wire logic idle      = (is_wait && !go) || (is_pull && !txq_valid && !arg[7]) || sync_go;

  integer k;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid     <= 1'b0;
      pc        <= 8'd0;
      halted    <= 1'b0;
      illegal   <= 1'b0;
      for (k = 0; k < 4; k = k + 1) r[k] <= 16'd0;
      link      <= 8'd0;
      z         <= 1'b0;
      c         <= 1'b0;
      f         <= 1'b0;
      bits_done <= 4'd0;
      pin_q     <= 4'hF;
      quiet     <= 4'd0;
      armed     <= 1'b0;
      missed    <= 1'b0;
      pin_out   <= 5'd0;
      pin_dir   <= 4'd0;
      period    <= 16'd0;
      phase     <= 16'd0;
      frac      <= 8'd0;
      bitcfg    <= 7'd0;
      edgecfg   <= 6'd0;
      crc_poly  <= 32'd0;
    end else begin
      // ---- sequencing ----
      if (im_en) begin
        pc    <= im_addr;
        valid <= 1'b1;
      end
      if (is_halt) begin
        valid   <= 1'b0;
        halted  <= 1'b1;
        illegal <= is_bad;
      end
      if (is_call) link <= pc_inc;

      if (is_out || is_in) begin
        if (done)          bits_done <= 4'd0;
        else if (bit_data) bits_done <= bits_done + 4'd1;
      end

      // ---- registers and flags ----
      for (k = 0; k < 4; k = k + 1) begin
        if (load_go && arg[1:0] == k[1:0])   r[k] <= load_data;
        else if (res_wen && ra == k[1:0])    r[k] <= res;
      end
      if ((is_imm1 && instr[11]) || is_imm2 || alu_go) begin     // ldi, ldih keep the flags
        z <= (res == 16'd0);
        c <= res_c;
      end
      if (is_wait && go)        f <= w_timeout;
      else if (clr_go && arg[3]) f <= 1'b0;

      // ---- settings ----
      if (is_cfg) begin
        case (instr[11:8])
          4'd0:    period[7:0]     <= instr[7:0];
          4'd1:    period[15:8]    <= instr[7:0];
          4'd2:    frac            <= instr[7:0];
          4'd3:    phase[7:0]      <= instr[7:0];
          4'd4:    phase[15:8]     <= instr[7:0];
          4'd5:    bitcfg          <= instr[6:0];
          4'd6:    edgecfg         <= instr[5:0];
          4'd8:    crc_poly[7:0]   <= instr[7:0];
          4'd9:    crc_poly[15:8]  <= instr[7:0];
          4'd10:   crc_poly[23:16] <= instr[7:0];
          4'd11:   crc_poly[31:24] <= instr[7:0];
          default: ;
        endcase
      end
      if (movs_go && arg[7:4] == 4'd3) period <= movs_src;
      if (movs_go && arg[7:4] == 4'd4) phase  <= movs_src;

      // ---- pins ----
      if (is_pin && on_time) begin
        if (arg[8]) pin_dir      <= (pin_dir      & ~arg[7:4]) | (arg[3:0] & arg[7:4]);
        else        pin_out[3:0] <= (pin_out[3:0] & ~arg[7:4]) | (arg[3:0] & arg[7:4]);
      end
      if (is_out && bit_go) begin
        if (quad) pin_out[3:0] <= tx_nib;
        else begin
          pin_out[0] <= tx_line;
          if (bitcfg[6]) pin_out[1] <= !tx_line;                        // differential pair
        end
      end
      if (movs_go && arg[7:4] == 4'd5) pin_out[3:0] <= movs_src[3:0];
      if (movs_go && arg[7:4] == 4'd6) pin_dir      <= movs_src[3:0];
      if (tog_go) pin_out <= pin_out ^ arg[4:0];
      if (go && uses_t) begin
        case (side)
          2'd1:    pin_out[4] <= !pin_out[4];
          2'd2:    pin_out[4] <= 1'b0;
          2'd3:    pin_out[4] <= 1'b1;
          default: ;
        endcase
      end
      if (is_djnz) begin
        case (instr[11:10])
          2'd1:    pin_out[4] <= !pin_out[4];
          2'd2:    pin_out[4] <= 1'b0;
          2'd3:    pin_out[4] <= 1'b1;
          default: ;
        endcase
      end

      // ---- watching the line ----
      pin_q <= pin_in;
      if (edge_now)                     quiet <= 4'd0;
      else if (tick && quiet != 4'd15)  quiet <= quiet + 4'd1;

      // ---- deadline check ----
      if (idle || halted)   armed <= 1'b0;
      else if (tick_used)   armed <= 1'b1;
      if (clr_go && arg[3]) missed <= 1'b0;
      else if (tick && armed && !tick_used && !idle && valid) missed <= 1'b1;
    end
  end
endmodule

`default_nettype wire
