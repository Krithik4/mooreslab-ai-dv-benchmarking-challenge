// Reference model of the bridge's programmer-visible contract, written from the
// MAS (§5, §8, §9) only. Given one completed AXI transaction and the APB
// transfers observed while it executed, it decides what the APB traffic and the
// AXI response must have been, and updates the control/status registers.

class brg_model extends uvm_object;
  `uvm_object_utils(brg_model)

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

  static function bit is_ctrl(logic [ADDR_W-1:0] a);
    return a < APB_BASE;     // §9: 0x0000-0x0FFF control block
  endfunction
  static function logic [ADDR_W-1:0] aligned(logic [ADDR_W-1:0] a);
    return a & ~ADDR_W'(STRB_W - 1);   // §5: low log2(DATA_W/8) bits treated as 0
  endfunction

  // Register read value at a control-block offset (§9.2). STATUS.BUSY is
  // excluded from comparison by the caller (D4); it is returned as 0 here.
  function logic [31:0] csr_read(logic [11:0] off);
    case (off)
      OFF_ID:       return ID_VALUE;
      OFF_CTRL:     return {30'd0, ctrl_to_en, ctrl_enable};
      OFF_TIMEOUT:  return {16'd0, to_cycles};
      OFF_STATUS:   return {28'd0, last_err_code, last_err_valid, 1'b0};
      OFF_ERR_ADDR: return err_addr;
      OFF_ERR_INFO: return {28'd0, err_info};
      default:      return 32'd0;          // reserved: read as zero (§9.2)
    endcase
  endfunction

  // Register write with byte strobes; RO and reserved locations ignore writes.
  function void csr_write(logic [11:0] off, logic [31:0] d, logic [3:0] s);
    logic [31:0] cur;
    case (off)
      OFF_CTRL: begin
        cur = brg_merge({30'd0, ctrl_to_en, ctrl_enable}, d, s);
        ctrl_enable = cur[0]; ctrl_to_en = cur[1];
      end
      OFF_TIMEOUT: begin
        cur = brg_merge({16'd0, to_cycles}, d, s);
        to_cycles = cur[15:0];
      end
      default: ;
    endcase
  endfunction

  function void record_error(logic [31:0] a, bit is_write, bit pslverr, bit decode, bit timeout);
    last_err_valid = 1;
    last_err_code  = timeout ? 2'b11 : decode ? 2'b10 : 2'b01;
    err_addr       = a;
    err_info       = {timeout, decode, pslverr, is_write};
  endfunction
endclass
