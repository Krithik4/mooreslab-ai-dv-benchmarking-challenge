// Reference model of the bridge's programmer-visible contract, written from the
// MAS (§5, §8, §9) only. Given one completed AXI transaction and the APB
// transfers observed while it executed, the scoreboard uses it to decide what
// the APB traffic and the AXI response must have been, and it holds the
// control/status registers.
//
// Register access at DATA_W = 64 (testplan FD-2): §5 ignores AxADDR[2:0], so an
// access reaches the 8-byte word at the aligned address; §5.2 puts the lowest
// byte address in lane 0; §9.2 places 32-bit registers at word offsets. So the
// beat at 0x000 carries ID in lanes 0-3 and CTRL in lanes 4-7, 0x008 carries
// TIMEOUT and STATUS, 0x010 ERR_ADDR and ERR_INFO. beat_read/beat_write
// implement that rule; at DATA_W = 32 a beat is one register.

class brg_model extends uvm_object;
  `uvm_object_utils(brg_model)

  localparam int REGS_PER_BEAT = DATA_W / 32;

  // Control block state (§9.2-§9.6), reset values from §4.1/§9.2.
  bit          ctrl_enable;
  bit          ctrl_to_en;
  logic [15:0] to_cycles;
  bit          last_err_valid;
  logic [1:0]  last_err_code;   // 01 PSLVERR, 10 DECERR, 11 TIMEOUT (§9.5)
  logic [31:0] err_addr;
  logic [3:0]  err_info;        // {TIMEOUT, DECODE_ERR, APB_PSLVERR, IS_WRITE} (§9.6)

  function new(string name = "brg_model");
    super.new(name);
    reset();
  endfunction

  function void reset();
    ctrl_enable = 1; ctrl_to_en = 0; to_cycles = 16'h1000;
    last_err_valid = 0; last_err_code = 0; err_addr = 0; err_info = 0;
  endfunction

  function void copy_from(brg_model o);
    ctrl_enable = o.ctrl_enable; ctrl_to_en = o.ctrl_to_en; to_cycles = o.to_cycles;
    last_err_valid = o.last_err_valid; last_err_code = o.last_err_code;
    err_addr = o.err_addr; err_info = o.err_info;
  endfunction

  // The writable state (CTRL, TIMEOUT) of two models is the same.
  function bit same_rw(brg_model o);
    return ctrl_enable == o.ctrl_enable && ctrl_to_en == o.ctrl_to_en && to_cycles == o.to_cycles;
  endfunction

  static function bit is_ctrl(logic [ADDR_W-1:0] a);
    return a < APB_BASE;     // §9: 0x0000-0x0FFF control block
  endfunction
  static function logic [ADDR_W-1:0] aligned(logic [ADDR_W-1:0] a);
    return a & ~ADDR_W'(STRB_W - 1);   // §5: low log2(DATA_W/8) bits treated as 0
  endfunction

  // One 32-bit register at a word offset (§9.2). STATUS.BUSY reads 1: an AXI
  // read of STATUS is itself the transaction in progress (§9.5, §2; FD-1).
  function logic [31:0] csr_read(logic [11:0] off);
    case (off)
      OFF_ID:       return ID_VALUE;
      OFF_CTRL:     return {30'd0, ctrl_to_en, ctrl_enable};
      OFF_TIMEOUT:  return {16'd0, to_cycles};
      OFF_STATUS:   return {28'd0, last_err_code, last_err_valid, 1'b1};
      OFF_ERR_ADDR: return err_addr;
      OFF_ERR_INFO: return {28'd0, err_info};
      default:      return 32'd0;          // reserved, or not a word offset: read as zero (§9.2)
    endcase
  endfunction

  // One 32-bit register with byte strobes; RO and reserved locations ignore writes.
  function void csr_write(logic [11:0] off, logic [31:0] d, logic [3:0] s);
    logic [31:0] cur;
    case (off)
      OFF_CTRL: begin
        cur = brg_merge32({30'd0, ctrl_to_en, ctrl_enable}, d, s);
        ctrl_enable = cur[0]; ctrl_to_en = cur[1];
      end
      OFF_TIMEOUT: begin
        cur = brg_merge32({16'd0, to_cycles}, d, s);
        to_cycles = cur[15:0];
      end
      default: ;
    endcase
  endfunction

  // A whole data beat at any control-block address (§5, §5.2, §9.2; FD-2).
  function logic [DATA_W-1:0] beat_read(logic [11:0] off);
    logic [DATA_W-1:0] r;
    logic [11:0] base = off & ~12'(STRB_W - 1);
    for (int i = 0; i < REGS_PER_BEAT; i++) r[32*i +: 32] = csr_read(base + 12'(4 * i));
    return r;
  endfunction
  function void beat_write(logic [11:0] off, logic [DATA_W-1:0] d, logic [STRB_W-1:0] s);
    logic [11:0] base = off & ~12'(STRB_W - 1);
    for (int i = 0; i < REGS_PER_BEAT; i++) csr_write(base + 12'(4 * i), d[32*i +: 32], s[4*i +: 4]);
  endfunction

  function void record_error(logic [31:0] a, bit is_write, bit pslverr, bit decode, bit timeout);
    last_err_valid = 1;
    last_err_code  = timeout ? 2'b11 : decode ? 2'b10 : 2'b01;
    err_addr       = a;
    err_info       = {timeout, decode, pslverr, is_write};
  endfunction
endclass
