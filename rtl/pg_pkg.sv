// Polyglot: numbers shared by all blocks (opcodes, field codes, host command codes).
// The assembler (tools/pgasm.py) and the reference model (tools/pgsim.py) use the same numbers.
`default_nettype none

package pg_pkg;

  // ---- opcode, instruction bits [15:12] -------------------------------------------------
  localparam logic [3:0] OP_MISC  = 4'd0;   // nop, halt, ret, sync, irq, sig, clr, tog
  localparam logic [3:0] OP_PIN   = 4'd1;   // set pin values or pin directions
  localparam logic [3:0] OP_OUT   = 4'd2;   // send bits
  localparam logic [3:0] OP_IN    = 4'd3;   // receive bits
  localparam logic [3:0] OP_WAIT  = 4'd4;   // wait for a pin or an event
  localparam logic [3:0] OP_JMP   = 4'd5;   // conditional jump
  localparam logic [3:0] OP_DJNZ  = 4'd6;   // decrement, jump if not zero
  localparam logic [3:0] OP_CALL  = 4'd7;   // call a subroutine (one level)
  localparam logic [3:0] OP_IMM1  = 4'd8;   // ldi, ldih, addi, subi
  localparam logic [3:0] OP_IMM2  = 4'd9;   // andi, ori, xori, cmpi
  localparam logic [3:0] OP_ALU   = 4'd10;  // register to register
  localparam logic [3:0] OP_MOVS  = 4'd11;  // register to special register
  localparam logic [3:0] OP_QUEUE = 4'd12;  // pull, push
  localparam logic [3:0] OP_CFG   = 4'd13;  // write one configuration byte
  localparam logic [3:0] OP_MEM   = 4'd14;  // load, store (shared data memory)
  // 15 is not used: the lane stops and raises the "illegal" flag.

  // ---- OP_MISC sub-operation, argument bits [8:5] ----------------------------------------
  localparam logic [3:0] M_NOP  = 4'd0;
  localparam logic [3:0] M_HALT = 4'd1;
  localparam logic [3:0] M_RET  = 4'd2;
  localparam logic [3:0] M_SYNC = 4'd3;     // arg[0]=0: next tick after PHASE, 1: after PERIOD
  localparam logic [3:0] M_IRQ  = 4'd4;
  localparam logic [3:0] M_SIG  = 4'd5;     // set event flags arg[3:0]
  localparam logic [3:0] M_CLR  = 4'd6;     // arg: 0 crc=0, 1 crc=ones, 2 bit path, 3 flags
  localparam logic [3:0] M_TOG  = 4'd7;     // toggle pins arg[4:0] = {CK,P3,P2,P1,P0}

  // ---- OP_WAIT kind, argument bits [8:6] -------------------------------------------------
  localparam logic [2:0] W_LOW  = 3'd0;
  localparam logic [2:0] W_HIGH = 3'd1;
  localparam logic [2:0] W_RISE = 3'd2;
  localparam logic [2:0] W_FALL = 3'd3;
  localparam logic [2:0] W_EDGE = 3'd4;
  localparam logic [2:0] W_EVT  = 3'd5;

  // ---- OP_ALU function, argument bits [8:6] ----------------------------------------------
  localparam logic [2:0] F_MOV = 3'd0;
  localparam logic [2:0] F_ADD = 3'd1;
  localparam logic [2:0] F_SUB = 3'd2;
  localparam logic [2:0] F_AND = 3'd3;
  localparam logic [2:0] F_OR  = 3'd4;
  localparam logic [2:0] F_XOR = 3'd5;
  localparam logic [2:0] F_SHR = 3'd6;
  localparam logic [2:0] F_SWP = 3'd7;

  // ---- host SPI command, bits [6:4] (bit 7 = write) --------------------------------------
  localparam logic [2:0] H_REG  = 3'd0;     // global registers
  localparam logic [2:0] H_PROG = 3'd1;     // program memory of one lane
  localparam logic [2:0] H_QUE  = 3'd2;     // transmit / receive queue of one lane
  localparam logic [2:0] H_MEM  = 3'd3;     // shared data memory

endpackage

`default_nettype wire
