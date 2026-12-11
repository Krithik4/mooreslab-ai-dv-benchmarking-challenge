// AXI4-Lite transaction: stimulus fields plus fields the monitor fills in.
// The stimulus fields are rand; c_legal keeps them in the legal space
// (addresses in the APB window or the control block, §5; bounded delays).
// Constrained-random sequences call randomize() with {...}; directed ones set
// the fields directly.
class brg_axi_item extends uvm_sequence_item;
  `uvm_object_utils(brg_axi_item)
  brg_kind_e              kind;
  rand logic [ADDR_W-1:0] addr;
  rand logic [DATA_W-1:0] data;     // write data, or read data observed
  rand logic [STRB_W-1:0] strb;
  logic [1:0]             resp;     // observed BRESP/RRESP
  // Driver timing knobs (cycles).
  rand int unsigned  aw_delay;      // write: cycles before AWVALID
  rand int unsigned  w_delay;       // write: cycles before WVALID
  rand int unsigned  ar_delay;      // read, or the racing read of a write: cycles before ARVALID
  rand int unsigned  resp_delay;    // READY policy delay (see ready_first)
  rand bit           ready_first;   // 1: raise BREADY/RREADY before VALID (resp_delay after issue)
                                    // 0: wait for VALID, then hold READY low for resp_delay cycles
  rand bit           with_read;     // write only: also raise ARVALID (§8.2 race)
  rand logic [ADDR_W-1:0] race_addr;  // address of that concurrent read
  constraint c_legal {
    addr >= APB_BASE || addr < 32'h0000_1000;
    race_addr >= APB_BASE || race_addr < 32'h0000_1000;
    aw_delay <= 16; w_delay <= 16; ar_delay <= 16; resp_delay <= 16;
  }
  // Observation.
  longint unsigned   t_accept;      // cycle the request was fully accepted
  longint unsigned   t_resp;        // cycle of the response handshake
  int                aw_minus_w;    // AW handshake cycle minus W handshake cycle
  bit                race;          // ARVALID seen while this write was in progress
  brg_race_e         race_kind;     // write only: state of the write when that read was first seen
  bit                during_write;  // read only: accepted while a write was captured or presented
  bit                during_read;   // write only: AW or W accepted while a read was unanswered
  bit                overlap_odd;   // that overlap does not have the BRG-BUG-002 signature: a read
                                    // accepted after a write channel was captured, or a write channel
                                    // accepted while the read was being served (PSEL or a response up)
  int unsigned       req_stall;     // cycles AWVALID (write) / ARVALID (read) waited for READY
  int unsigned       backpressure;  // cycles BVALID/RVALID waited for READY
  bit                ready_early;   // BREADY/RREADY was already high when VALID rose

  function new(string name = "brg_axi_item");
    super.new(name);
  endfunction
  function string convert2string();
    if (kind == AXI_WRITE)
      return $sformatf("WRITE addr=%08h data=%h strb=%b resp=%0d", addr, data, strb, resp);
    return $sformatf("READ  addr=%08h data=%h resp=%0d", addr, data, resp);
  endfunction
endclass

// One APB transfer as seen on the bus (completed or aborted by the bridge).
class brg_apb_item extends uvm_sequence_item;
  `uvm_object_utils(brg_apb_item)
  logic [ADDR_W-1:0] addr;
  bit                write;
  logic [DATA_W-1:0] wdata;
  logic [DATA_W-1:0] rdata;
  bit                slverr;
  int unsigned       waits;     // ACCESS cycles with PREADY low
  bit                aborted;   // PSEL dropped without PREADY (timeout)
  bit                noisy;     // PSLVERR seen high in a wait state (must be ignored, IHI0024 §3.4)
  int unsigned       gap;       // idle cycles between the previous transfer's end and this SETUP
  bit                gap_valid; // 0 for the first transfer after reset (no previous transfer)
  longint unsigned   t_end;
  function new(string name = "brg_apb_item");
    super.new(name);
  endfunction
  function string convert2string();
    return $sformatf("APB %s addr=%08h wdata=%h rdata=%h slverr=%0b waits=%0d%s",
                     write ? "WR" : "RD", addr, wdata, rdata, slverr, waits, aborted ? " ABORTED" : "");
  endfunction
endclass
