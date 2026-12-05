//------------------------------------------------------------------------------
// Module : apb_slave
// Spec   : docs/hw/apb_uart/spec/apb_slave_spec.md
// Summary: APB4 slave (no FSM: combinational phase decode + minimal registers).
//          - SETUP  (PSEL=1, PENABLE=0): latch addr, dir, PSTRB-masked wdata.
//          - ACCESS (PSEL=1, PENABLE=1): wait counter or I_REG_ACK handshake;
//            PREADY holds after completion until next SETUP; O_REG_ERR_ACK pulses
//            1 cycle on w_pdone.
//------------------------------------------------------------------------------
module apb_slave #(
  parameter p_use_ack = 0,          // 0: wait counter / 1: I_REG_ACK handshake
  parameter p_wr_wait = 4'h0,       // extra write wait cycles in ACCESS
  parameter p_rd_wait = 4'h1        // extra read wait cycles in ACCESS
)(
  //-- APB4 Master Interface
  input              I_PCLK,
  input              I_PRESET,      // active-low reset
  input       [31:0] I_PADDR,
  input       [ 2:0] I_PPROT,       // unused
  input              I_PSEL,
  input              I_PENABLE,
  input              I_PWRITE,      // 1: write, 0: read
  input       [31:0] I_PWDATA,
  input       [ 3:0] I_PSTRB,       // byte write strobes
  output             O_PREADY,
  output      [31:0] O_PRDATA,      // registered read data
  output             O_PSLVERR,

  //-- Register Block Interface
  input       [31:0] I_REG_RD_DATA,
  input              I_REG_ACK,     // valid when p_use_ack=1
  input              I_REG_ERR,
  output      [31:0] O_REG_ADDR,
  output             O_REG_WR,
  output             O_REG_RD,
  output      [31:0] O_REG_WR_DATA,
  output             O_REG_ERR_ACK
);

  //----------------------------------------------------------------------------
  // 1. Phase & Edge Decode
  //----------------------------------------------------------------------------
  wire        w_psel        = I_PSEL & ~I_PENABLE;    // SETUP phase
  wire        w_penable     = I_PSEL &  I_PENABLE;    // ACCESS phase
  wire        w_pdone       = I_PENABLE & O_PREADY;   // transfer completion

  reg         r_penable;
  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      r_penable <= 1'b0;
    else
      r_penable <= w_penable;
  end

  wire        w_penable_pos = w_penable & ~r_penable; // ACCESS entry pulse

  //----------------------------------------------------------------------------
  // 2. Setup Latch (Address, Direction, Byte-Masked Write Data)
  //----------------------------------------------------------------------------
  reg         wr_d;
  reg  [31:0] r_reg_addr;
  reg  [31:0] r_reg_wr_data;

  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      wr_d <= 1'b0;
    else if (w_psel)
      wr_d <= I_PWRITE;
  end

  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      r_reg_addr <= 32'h0;
    else if (w_psel)
      r_reg_addr <= I_PADDR;
  end

  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      r_reg_wr_data <= 32'h0;
    else if (w_psel & I_PWRITE) begin
      if (I_PSTRB[0]) r_reg_wr_data[ 7: 0] <= I_PWDATA[ 7: 0];
      if (I_PSTRB[1]) r_reg_wr_data[15: 8] <= I_PWDATA[15: 8];
      if (I_PSTRB[2]) r_reg_wr_data[23:16] <= I_PWDATA[23:16];
      if (I_PSTRB[3]) r_reg_wr_data[31:24] <= I_PWDATA[31:24];
    end
  end

  //----------------------------------------------------------------------------
  // 3. Wait-State Counter (p_use_ack=0)
  //----------------------------------------------------------------------------
  reg  [3:0]  wait_cnt;
  wire [3:0]  w_wait_target = wr_d ? p_wr_wait : p_rd_wait;
  wire        w_wait_done   = (wait_cnt >= w_wait_target);

  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      wait_cnt <= 4'h0;
    else if (w_psel | w_pdone)
      wait_cnt <= 4'h0;
    else if (w_penable & ~w_wait_done & ~p_use_ack)
      wait_cnt <= wait_cnt + 4'h1;
  end

  //----------------------------------------------------------------------------
  // 4. Register Request Control (Pulse vs. ACK Handshake)
  //----------------------------------------------------------------------------
  wire        w_wr_pulse = w_penable_pos &  I_PWRITE;
  wire        w_rd_pulse = w_penable_pos & ~I_PWRITE;

  reg         r_wr_req;
  reg         r_rd_req;

  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      r_wr_req <= 1'b0;
    else if (p_use_ack) begin
      if (w_pdone)
        r_wr_req <= 1'b0;
      else if (w_wr_pulse)
        r_wr_req <= 1'b1;
    end
  end

  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      r_rd_req <= 1'b0;
    else if (p_use_ack) begin
      if (w_pdone)
        r_rd_req <= 1'b0;
      else if (w_rd_pulse)
        r_rd_req <= 1'b1;
    end
  end

  //----------------------------------------------------------------------------
  // 5. Ready Generation (Counter Mode & ACK Mode)
  //----------------------------------------------------------------------------
  reg         r_pready;
  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      r_pready <= 1'b0;
    else if (w_psel)
      r_pready <= 1'b0;
    else if (w_wait_done)
      r_pready <= 1'b1;
  end

  reg         r_ack_ready;
  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      r_ack_ready <= 1'b0;
    else if (w_psel)
      r_ack_ready <= 1'b0;
    else if (I_REG_ACK)
      r_ack_ready <= 1'b1;
  end

  //----------------------------------------------------------------------------
  // 6. Read Data & Error Response
  //----------------------------------------------------------------------------
  reg  [31:0] r_reg_rd_data;
  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      r_reg_rd_data <= 32'h0;
    else if (O_REG_RD)
      r_reg_rd_data <= I_REG_RD_DATA;
  end

  reg         r_slv_err;
  always @(posedge I_PCLK or negedge I_PRESET) begin
    if (!I_PRESET)
      r_slv_err <= 1'b0;
    else if (w_pdone)
      r_slv_err <= 1'b0;
    else if (w_penable & I_REG_ERR)
      r_slv_err <= 1'b1;
  end

  //----------------------------------------------------------------------------
  // 7. Output Assignments
  //----------------------------------------------------------------------------
  assign O_REG_ADDR    = r_reg_addr;
  assign O_REG_WR_DATA = r_reg_wr_data;
  assign O_REG_WR      = (p_use_ack) ? r_wr_req : w_wr_pulse;
  assign O_REG_RD      = (p_use_ack) ? r_rd_req : w_rd_pulse;
  assign O_PRDATA      = r_reg_rd_data;
  assign O_PREADY      = (p_use_ack) ? r_ack_ready : r_pready;
  assign O_PSLVERR     = r_slv_err;
  assign O_REG_ERR_ACK = w_pdone;

endmodule