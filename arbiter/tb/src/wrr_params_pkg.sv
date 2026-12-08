// Build-time configuration of the arbiter under test. One simulator build per
// configuration; the Makefile passes the values as defines (see CONFIGS there).
// MAS §15: N is a power of 2; §12.4/§19 bound the size, so builds use N = 4..128
// (testplan D9). PRIORITY_W default 4, CREDIT_W default 8.
`ifndef WRR_N
  `define WRR_N 32
`endif
`ifndef WRR_PRIORITY_W
  `define WRR_PRIORITY_W 4
`endif
`ifndef WRR_CREDIT_W
  `define WRR_CREDIT_W 8
`endif

package wrr_params_pkg;
  localparam int N          = `WRR_N;
  localparam int PRIORITY_W = `WRR_PRIORITY_W;
  localparam int CREDIT_W   = `WRR_CREDIT_W;
  // WRR_ID_BITS overrides the RTL default only for the illegal `badid`
  // configuration (make cfg-check), which must be rejected.
`ifdef WRR_ID_BITS
  localparam int ID_BITS    = `WRR_ID_BITS;
`else
  localparam int ID_BITS    = $clog2(N);
`endif
  localparam int MAX_PRIO   = (1 << PRIORITY_W) - 1;
endpackage
