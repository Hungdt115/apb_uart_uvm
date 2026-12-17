class apb_scoreboard extends uvm_scoreboard;

  `uvm_component_utils(apb_scoreboard)

  uvm_analysis_imp #(apb_transaction, apb_scoreboard) mon_export;

  apb_transaction exp_queue[$];

  // Associative array indexed by 32-bit APB address
  bit [31:0] sc_mem[bit [31:0]];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    mon_export = new("mon_export", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    sc_mem.delete();
  endfunction

  // write task - receives the pkt from monitor and pushes into queue
  function void write(apb_transaction tr);
    // tr.print();
    exp_queue.push_back(tr);
  endfunction

virtual task run_phase(uvm_phase phase);
    apb_transaction expdata;
    forever begin
      wait (exp_queue.size() > 0);
      expdata = exp_queue.pop_front();
      if (expdata.PWRITE == apb_transaction::APB_WRITE) begin
        sc_mem[expdata.PADDR] = expdata.DATA;
        `uvm_info("APB_SCOREBOARD", $sformatf("WRITE  Addr=0x%08h  Data=0x%08h", expdata.PADDR, expdata.DATA), UVM_LOW)
      end else if (expdata.PWRITE == apb_transaction::APB_READ) begin
        if (!sc_mem.exists(expdata.PADDR)) begin
          `uvm_info("APB_SCOREBOARD", $sformatf("READ_UNWRITTEN  Addr=0x%08h  Data=0x%08h", expdata.PADDR, expdata.DATA), UVM_LOW)
        end else begin
          bit [31:0] mask = get_compare_mask(expdata.PADDR);
          bit [31:0] exp_masked = sc_mem[expdata.PADDR] & mask;
          bit [31:0] got_masked = expdata.DATA & mask;
          if (exp_masked == got_masked) begin
            `uvm_info("APB_SCOREBOARD", $sformatf("READ_MATCH  Addr=0x%08h  Exp=0x%08h  Got=0x%08h  Mask=0x%08h", expdata.PADDR, sc_mem[expdata.PADDR], expdata.DATA, mask), UVM_LOW)
          end else begin
            `uvm_error("APB_SCOREBOARD", $sformatf("READ_MISMATCH  Addr=0x%08h  Exp=0x%08h  Got=0x%08h  Mask=0x%08h", expdata.PADDR, sc_mem[expdata.PADDR], expdata.DATA, mask))
          end
        end
      end
    end
  endtask

  function automatic bit [31:0] get_compare_mask(bit [31:0] addr);
    case (addr)
      32'h0000_0000: return 32'h0000_0001; // UART_EN
      32'h0000_0004: return 32'h0000_07A4; // UART_CSR (bo w1s bits 0,1,5)
      32'h0000_0008: return 32'hFFFF_FFFF; // UART_STA (RO)
      32'h0000_000C: return 32'h0000_000F; // UART_MODE
      32'h0000_0010: return 32'h0000_FFFF; // UART_BRG
      32'h0000_0014: return 32'h0000_03FF; // UART_IE
      32'h0000_0018: return 32'hFFFF_FFFF; // UART_IF (RO)
      32'h0000_001C: return 32'h0000_00FF; // UART_IFCLR
      32'h0000_0100: return 32'h0000_0000; // UART_TXD (wo)
      32'h0000_0200: return 32'h0000_01FF; // UART_RXD (9-bit)
      default:       return 32'hFFFF_FFFF;
    endcase
  endfunction

endclass