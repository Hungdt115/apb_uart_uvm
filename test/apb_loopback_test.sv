//--------------------------------------------------------------------
//-- Class: apb_loopback_test
//-- Description: System-level flow test driven only through APB.
//--
//--   1. Configure BRG / MODE / CSR (DBITS + LOOPBACK_EN) / UART_EN.
//--   2. Push words into the TX FIFO through UART_TXD (0x100).
//--   3. In loopback mode the internal TXD is routed back to RXD, so the
//--      receiver must deliver exactly the same words.
//--   4. Poll UART_STA until the transmitter is idle and the RX FIFO
//--      holds the expected number of words.
//--   5. Read the words back through UART_RXD (0x200) and compare.
//--   6. Check UART_STA / UART_IF error and done flags.
//--
//-- Segments: 8N1 (8-bit), 9N1 (9-bit), 8E2 (even parity, 2 stop bits).
//-- This exercises the uart_tx data-bit fix and the uart_rx word-alignment
//-- fix end-to-end through the APB register interface.
//--------------------------------------------------------------------
class apb_loopback_test extends apb_base_test;
  `uvm_component_utils(apb_loopback_test)

  localparam bit [31:0] A_EN   = 32'h0000_0000;
  localparam bit [31:0] A_CSR  = 32'h0000_0004;
  localparam bit [31:0] A_STA  = 32'h0000_0008;
  localparam bit [31:0] A_MODE = 32'h0000_000C;
  localparam bit [31:0] A_BRG  = 32'h0000_0010;
  localparam bit [31:0] A_IF   = 32'h0000_0018;
  localparam bit [31:0] A_TXD  = 32'h0000_0100;
  localparam bit [31:0] A_RXD  = 32'h0000_0200;

  int errs = 0;

  function new(string name = "apb_loopback_test", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  //------------------------------------------------------------------
  //-- Local check helper (prints PASS / counts failures)
  //------------------------------------------------------------------
  task automatic check_cond(input bit cond, input string msg);
    if (!cond) begin
      `uvm_error(get_full_name(), msg)
      errs++;
    end else
      `uvm_info(get_full_name(), {"PASS: ", msg}, UVM_LOW)
  endtask

  //------------------------------------------------------------------
  //-- Program frame config: MODE + CSR (LOOPBACK_EN + DBITS)
  //------------------------------------------------------------------
  task automatic cfg_loopback(input logic [2:0] dbits_sel,
                              input logic [3:0] mode_sel);
    logic [31:0] csr_val;
    begin
      apb_single_write(A_MODE, {28'd0, mode_sel});
      csr_val      = 32'h0000_0010;     // LOOPBACK_EN
      csr_val[10:8] = dbits_sel;
      apb_single_write(A_CSR, csr_val);
      repeat (10) @(posedge vif.PCLK);
    end
  endtask

  //------------------------------------------------------------------
  //-- Run one loopback segment: push, wait, read back, check flags
  //------------------------------------------------------------------
  task automatic run_segment(input string tag, input bit [8:0] payload[]);
    int n;
    int i;
    int polls;
    bit done;
    logic [31:0] rd;

    n = payload.size();
    `uvm_info(get_full_name(), $sformatf("[%s] pushing %0d word(s) via UART_TXD",
              tag, n), UVM_LOW)

    // Push the payload into the TX FIFO through APB writes of UART_TXD.
    for (i = 0; i < n; i = i + 1)
      apb_single_write(A_TXD, {23'd0, payload[i]});

    // The transmitter must have started (busy) or still have data buffered.
    repeat (100) @(posedge vif.PCLK);
    apb_single_read(A_STA, rd);
    check_cond(rd[0] === 1'b1 || rd[8:3] != 6'd0 || rd[1] === 1'b1,
          {tag, ": TX started / data buffered"});

    // Wait until TX is idle and the RX FIFO contains every word.
    done  = 1'b0;
    polls = 0;
    while (!done && polls < 4000) begin
      apb_single_read(A_STA, rd);
      if (rd[1] === 1'b1 && rd[26:21] == n[5:0]) done = 1'b1;
      polls++;
    end
    check_cond(done, {tag, ": TX idle and RX FIFO count reached"});
    check_cond(rd[2]  === 1'b0, {tag, ": no TX overflow"});
    check_cond(rd[18] === 1'b0, {tag, ": no RX overflow"});
    check_cond(rd[19] === 1'b0, {tag, ": no RX parity error"});
    check_cond(rd[20] === 1'b0, {tag, ": no RX framing error"});
    check_cond(rd[10] === 1'b1, {tag, ": TX FIFO empty"});
    check_cond(rd[16] === 1'b0, {tag, ": RX not busy"});

    // Read every word back through APB (each read pops the RX FIFO head).
    for (i = 0; i < n; i = i + 1) begin
      repeat (10) @(posedge vif.PCLK);   // > 1 UART_CLK, avoids head re-read
      apb_single_read(A_RXD, rd);
      if (rd[8:0] !== payload[i]) begin
        `uvm_error(get_full_name(),
                   $sformatf("[%s] word %0d mismatch: got 0x%03h exp 0x%03h",
                             tag, i, rd[8:0], payload[i]))
        errs++;
      end else
        `uvm_info(get_full_name(),
                  $sformatf("[%s] word %0d OK = 0x%03h", tag, i, rd[8:0]), UVM_LOW)
    end

    // RX FIFO must be drained, IF must show the done/ready flags.
    repeat (20) @(posedge vif.PCLK);
    apb_single_read(A_STA, rd);
    check_cond(rd[26:21] == 6'd0, {tag, ": RX FIFO drained"});
    check_cond(rd[28] === 1'b1, {tag, ": RX FIFO empty"});

    apb_single_read(A_IF, rd);
    check_cond(rd[0] === 1'b1, {tag, ": IF TX_EMPTY set"});
    check_cond(rd[1] === 1'b0, {tag, ": IF RX_READY deasserted"});
    check_cond(rd[8] === 1'b1, {tag, ": IF TX_DONE set"});
    check_cond(rd[9] === 1'b1, {tag, ": IF RX_DONE set"});
  endtask

  //------------------------------------------------------------------
  //-- Test body
  //------------------------------------------------------------------
  virtual task run_phase(uvm_phase phase);
    logic [31:0] rd;
    int polls;
    bit done;
    bit [8:0] p8[5];
    bit [8:0] p9[3];
    bit [8:0] pe[3];

    phase.raise_objection(this, "apb_loopback_test");

    // Wait for reset release and APB idle.
    wait (vif.PRESETN === 1'b1);
    repeat (100) @(posedge vif.PCLK);

    `uvm_info(get_full_name(), "== APB loopback flow test: configure ==", UVM_LOW)
    apb_single_write(A_BRG,  32'd3);     // 921600 bps @ 50 MHz UART_CLK
    apb_single_write(A_MODE, 32'd0);     // 8N1
    apb_single_write(A_CSR,  32'h0000_0010); // LOOPBACK_EN = 1
    apb_single_write(A_EN,   32'd1);     // UART enable
    repeat (20) @(posedge vif.PCLK);

    // Segment 1: 8-bit data, 8N1
    p8[0] = 9'h055; p8[1] = 9'h0AA; p8[2] = 9'h000; p8[3] = 9'h0FF; p8[4] = 9'h0A5;
    cfg_loopback(3'b000, 4'b0000);
    run_segment("8N1", p8);

    // Segment 2: 9-bit data, 9N1
    p9[0] = 9'h1A5; p9[1] = 9'h000; p9[2] = 9'h1FF;
    cfg_loopback(3'b100, 4'b0000);
    run_segment("9N1", p9);

    // Segment 3: 8-bit data, even parity, 2 stop bits
    pe[0] = 9'h03C; pe[1] = 9'h055; pe[2] = 9'h0AA;
    cfg_loopback(3'b000, 4'b0011);
    run_segment("8E2", pe);

    // ---- APB-driven flush via CSR w1s pulses (bit0 TX, bit1 RX) ----
    cfg_loopback(3'b000, 4'b0000);

    // RX flush: receive 2 words, then clear the RX FIFO with CSR[1].
    apb_single_write(A_TXD, 32'h011);
    apb_single_write(A_TXD, 32'h022);
    polls = 0;
    done  = 1'b0;
    while (!done && polls < 4000) begin
      apb_single_read(A_STA, rd);
      if (rd[26:21] == 6'd2) done = 1'b1;
      polls++;
    end
    check_cond(done, "flush: 2 words received before RX flush");
    apb_single_write(A_CSR, 32'h0000_0012);   // RX_FIFO_CLR + LOOPBACK_EN
    repeat (20) @(posedge vif.PCLK);
    apb_single_read(A_STA, rd);
    check_cond(rd[26:21] == 6'd0 && rd[28] === 1'b1,
               "RX flush pulse (CSR[1]) empties RX FIFO");
    apb_single_read(A_IF, rd);
    check_cond(rd[1] === 1'b0, "RX flush: RX_READY deasserted");

    // TX flush: buffer 3 words with the UART disabled, then CSR[0] flush.
    apb_single_write(A_EN, 32'd0);
    apb_single_write(A_TXD, 32'h033);
    apb_single_write(A_TXD, 32'h044);
    apb_single_write(A_TXD, 32'h055);
    repeat (20) @(posedge vif.PCLK);
    apb_single_read(A_STA, rd);
    check_cond(rd[8:3] == 6'd3, "TX flush: 3 words buffered while UART disabled");
    apb_single_write(A_CSR, 32'h0000_0011);   // TX_FIFO_CLR + LOOPBACK_EN
    repeat (20) @(posedge vif.PCLK);
    apb_single_read(A_STA, rd);
    check_cond(rd[8:3] == 6'd0 && rd[2] === 1'b0,
               "TX flush pulse (CSR[0]) empties TX FIFO");
    apb_single_write(A_EN, 32'd1);

    // Leave the UART in a known 8N1 configuration.
    cfg_loopback(3'b000, 4'b0000);
    apb_single_read(A_STA, rd);
    check_cond(rd[2] === 1'b0 && rd[18] === 1'b0 && rd[19] === 1'b0 && rd[20] === 1'b0,
          "final: no TX/RX error flags");

    repeat (50) @(posedge vif.PCLK);
    if (errs == 0)
      `uvm_info(get_full_name(), "APB LOOPBACK FLOW TEST PASSED", UVM_LOW)
    else
      `uvm_error(get_full_name(),
                 $sformatf("APB LOOPBACK FLOW TEST FAILED (%0d errors)", errs))

    phase.drop_objection(this, "apb_loopback_test done");
  endtask

endclass
