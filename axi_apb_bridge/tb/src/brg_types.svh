// Shared types, configuration, waivers and the fatal-exit guard.

typedef enum bit {AXI_WRITE, AXI_READ} brg_kind_e;

// Known-defect waivers (docs/bugs.md). Each one is a plusarg; when set, only
// the named check is downgraded to a counted warning, every other check stays.
//   +waive_BRG_BUG_001  PADDR low address bits not cleared (§5)
//   +waive_BRG_BUG_002  read accepted while a write is pending/arriving (§7.3, §8.2)
//   +waive_BRG_BUG_003  AXI/APB outputs not forced low during reset (§4.1)
//   +waive_BRG_BUG_004  DATA_W=64: control block uses lanes [31:0] only (§5, §5.2, §9.2)
class brg_waivers;
  static function bit on(string id);
    return $test$plusargs({"waive_", id});
  endfunction
endclass

class brg_cfg extends uvm_object;
  `uvm_object_utils(brg_cfg)
  virtual axi4lite_if #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)) axi_vif;
  virtual apb3_if     #(.ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DATA_W)) apb_vif;
  virtual brg_tap_if  tap;
  int unsigned min_axi_txns = 1;   // completion check (set per test from its stimulus)
  int unsigned max_outstanding = 2; // AXI driver: transactions issued ahead of their responses
  function new(string name = "brg_cfg");
    super.new(name);
  endfunction
endclass

// Under this Verilator a UVM_FATAL (including the global timeout) ends the run
// through $finish with exit status 0. Turn it into $fatal so the run fails.
class brg_fatal_exit_catcher extends uvm_report_catcher;
  function new(string name = "brg_fatal_exit_catcher");
    super.new(name);
  endfunction
  function action_e catch();
    if (get_severity() == UVM_FATAL)
      $fatal(1, "UVM_FATAL [%s] %s", get_id(), get_message());
    return THROW;
  endfunction
endclass

// Weighted coin: `dist` weights are not honored by this Verilator.
function automatic bit brg_chance(int unsigned pct);
  return $urandom_range(99) < pct;
endfunction

// Byte-lane merge: lanes with strb=1 from new_d, others from old_d (§5.1).
function automatic logic [DATA_W-1:0] brg_merge(logic [DATA_W-1:0] old_d, logic [DATA_W-1:0] new_d,
                                                logic [STRB_W-1:0] strb);
  logic [DATA_W-1:0] r = old_d;
  for (int i = 0; i < STRB_W; i++) if (strb[i]) r[i*8 +: 8] = new_d[i*8 +: 8];
  return r;
endfunction

function automatic logic [31:0] brg_merge32(logic [31:0] old_d, logic [31:0] new_d, logic [3:0] strb);
  logic [31:0] r = old_d;
  for (int i = 0; i < 4; i++) if (strb[i]) r[i*8 +: 8] = new_d[i*8 +: 8];
  return r;
endfunction

// When a read raced a write (write-first, §7.3, §8.2), by the state of the
// write at the first cycle ARVALID was seen with it:
//   SAME_CYCLE: AW/W presented, neither accepted yet;
//   HALF:       one of AW, W accepted;
//   CAPTURED:   both accepted, response not yet taken.
typedef enum {RACE_NONE, RACE_SAME_CYCLE, RACE_HALF, RACE_CAPTURED} brg_race_e;
