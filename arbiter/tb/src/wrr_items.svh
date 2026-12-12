// Stimulus item: what the driver applies during one clock cycle. Fields are
// filled by the sequences (directed values, or draws governed by the
// randomized knobs of wrr_traffic_seq), so they are not rand here.
class wrr_stim_item extends uvm_sequence_item;
  `uvm_object_utils(wrr_stim_item)

  bit [N-1:0]               req_vec;
  wrr_ack_mode_e            ack_mode;
  bit                       upt;
  bit [ID_BITS-1:0]         upt_id;
  bit [PRIORITY_W-1:0]      upt_val;
  bit                       rst;         // synchronous reset for this cycle
  bit                       rst_glitch;  // pulse rst between edges (directed)

  function new(string name = "wrr_stim_item");
    super.new(name);
  endfunction

  function string convert2string();
    return $sformatf("req=%h ack=%s upt=%0b id=%0d val=%0d rst=%0b glitch=%0b",
                     req_vec, ack_mode.name(), upt, upt_id, upt_val, rst, rst_glitch);
  endfunction
endclass

// Observed item: every port value at one rising edge (built by the monitor).
// The pin fields are 4-state (logic), so on a 4-state simulator an X or Z on
// a pin reaches the scoreboard (which compares with !==) instead of being
// turned into 0 here. Under Verilator (2-state) they behave like bit.
class wrr_cycle_item extends uvm_sequence_item;
  `uvm_object_utils(wrr_cycle_item)

  longint unsigned       cycle;
  logic                  rst;
  logic [N-1:0]          req;
  logic                  ack;
  logic [N-1:0]          gnt_w;
  logic [ID_BITS-1:0]    gnt_id;
  logic                  prio_upt;
  logic [ID_BITS-1:0]    prio_id;
  logic [PRIORITY_W-1:0] prio;

  function new(string name = "wrr_cycle_item");
    super.new(name);
  endfunction

  function string convert2string();
    return $sformatf("cyc=%0d rst=%0b req=%h ack=%0b gnt_w=%h gnt_id=%0d upt=%0b id=%0d prio=%0d",
                     cycle, rst, req, ack, gnt_w, gnt_id, prio_upt, prio_id, prio);
  endfunction
endclass
