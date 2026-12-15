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
class wrr_cycle_item extends uvm_sequence_item;
  `uvm_object_utils(wrr_cycle_item)

  longint unsigned       cycle;
  bit                    rst;
  bit [N-1:0]            req;
  bit                    ack;
  bit [N-1:0]            gnt_w;
  bit [ID_BITS-1:0]      gnt_id;
  bit                    prio_upt;
  bit [ID_BITS-1:0]      prio_id;
  bit [PRIORITY_W-1:0]   prio;

  function new(string name = "wrr_cycle_item");
    super.new(name);
  endfunction

  function string convert2string();
    return $sformatf("cyc=%0d rst=%0b req=%h ack=%0b gnt_w=%h gnt_id=%0d upt=%0b id=%0d prio=%0d",
                     cycle, rst, req, ack, gnt_w, gnt_id, prio_upt, prio_id, prio);
  endfunction
endclass
