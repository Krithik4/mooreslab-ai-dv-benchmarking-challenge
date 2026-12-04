// apb_if.sv : APB3 interface (subset) with MASTER/SLAVE modports
interface APB_if;
  logic        Pclk;
  logic        Presetn;
  logic        Pwrite;
  logic        Penable;
  logic        Psel;
  logic [11:0] Paddr;
  logic [31:0] Pwdata;
  logic [31:0] Prdata;
  logic        Pready;

  modport MASTER (
    input  Pclk, Presetn, Prdata, Pready,
    output Pwrite, Penable, Psel, Paddr, Pwdata
  );

  modport SLAVE (
    input  Pclk, Presetn, Pwrite, Penable, Psel, Paddr, Pwdata,
    output Prdata, Pready
  );
endinterface
