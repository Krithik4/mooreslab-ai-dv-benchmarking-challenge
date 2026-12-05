// Shared types, configuration, fatal-exit guard, monitor event.

class dma_cfg extends uvm_object;
  `uvm_object_utils(dma_cfg)
  virtual AXI4_if #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W)) axi_vif;
  virtual APB_if      apb_vif;
  virtual dma_sync_if sync_vif;
  virtual dma_tap_if  tap;
  int unsigned min_transfers = 1;   // completion check
  function new(string name = "dma_cfg");
    super.new(name);
  endfunction
endclass

// Under this Verilator a UVM_FATAL (including the global timeout) ends the run
// through $finish with exit status 0. Turn it into $fatal so the run fails.
class dma_fatal_exit_catcher extends uvm_report_catcher;
  function new(string name = "dma_fatal_exit_catcher");
    super.new(name);
  endfunction
  function action_e catch();
    if (get_severity() == UVM_FATAL)
      $fatal(1, "UVM_FATAL [%s] %s", get_id(), get_message());
    return THROW;
  endfunction
endclass

// Weighted coin: `dist` weights are not honored by this Verilator.
function automatic bit dma_chance(int unsigned pct);
  return $urandom_range(99) < pct;
endfunction

// Known-defect waivers (docs/bugs.md): +waive_DMA_BUG_00n downgrades only the
// matching check to a counted warning.
function automatic bit dma_waived(int bug);
  return $test$plusargs($sformatf("waive_DMA_BUG_%03d", bug));
endfunction

// One observed event on the DMA boundary (built by dma_monitor).
typedef enum {EV_APB, EV_AR, EV_AW, EV_R, EV_W, EV_B, EV_SYNC, EV_IRQ, EV_RESET} dma_ev_e;
class dma_evt extends uvm_object;
  `uvm_object_utils(dma_evt)
  dma_ev_e           kind;
  longint unsigned   cycle;
  // APB
  bit                write;
  logic [11:0]       paddr;
  logic [31:0]       pdata;      // PWDATA or PRDATA
  // AXI
  logic [ID_W-1:0]   id;
  logic [ADDR_W-1:0] addr;
  logic [7:0]        len;
  logic [2:0]        size;
  logic [1:0]        burst;
  logic [DATA_W-1:0] data;
  logic [BYTES-1:0]  strb;
  logic              last;
  logic [1:0]        resp;
  // Side band
  logic [N_CH-1:0]   bits;       // ch_sync or ch_irq
  logic              dma_irq;
  function new(string name = "dma_evt");
    super.new(name);
  endfunction
endclass
