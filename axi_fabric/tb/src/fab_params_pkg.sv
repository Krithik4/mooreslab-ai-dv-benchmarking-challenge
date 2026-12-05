// Fabric configuration as built (MAS §4, §5, §6; axi_nic_fabric_RM.md).
package fab_params_pkg;
  localparam int S_COUNT  = 6;
  localparam int M_COUNT  = 3;
  localparam int ADDR_W   = 40;
  localparam int S_ID_W   = 4;
  localparam int M_ID_W   = 18;          // widest manager ID (14/18/18); TB buses use the widest
  localparam int MAX_DW   = 512;
  localparam int MAX_SB   = MAX_DW / 8;

  // Per subordinate port data width (§5.1): 512, 512, 128, 256, 256, 512.
  localparam int S_DW [S_COUNT] = '{512, 512, 128, 256, 256, 512};
  // Per manager port ID width (§5.2): 14, 18, 18.
  localparam int M_IDW [M_COUNT] = '{14, 18, 18};
  // Address windows (§6): manager m owns [m * 2^38, (m+1) * 2^38); 0xC0_0000_0000.. unmapped.
  localparam logic [ADDR_W-1:0] WIN_SIZE = 40'h40_0000_0000;

  function automatic int win_of(logic [ADDR_W-1:0] a);   // -1 = unmapped (DECERR)
    int m = int'(a >> 38);
    return (m < M_COUNT) ? m : -1;
  endfunction
endpackage
