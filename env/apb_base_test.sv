//------------------------------------------------------------------
//-- Class: apb_single_sequence
//-- Description: Inline sequence used by the apb_single_read/write
//--              helpers — sends one item through the sequencer.
//------------------------------------------------------------------
class apb_single_sequence extends uvm_sequence #(apb_transaction);
  `uvm_object_utils(apb_single_sequence)

  bit [31:0]                   PADDR;
  bit [31:0]                   DATA;
  apb_transaction::trans_type  PWRITE;

  function new(string name = "apb_single_sequence");
    super.new(name);
  endfunction

  virtual task body();
    apb_transaction tr;
    tr = apb_transaction::type_id::create("tr");
    tr.PADDR  = PADDR;
    tr.DATA   = DATA;
    tr.PWRITE = PWRITE;
    start_item(tr);
    finish_item(tr);
    DATA = tr.DATA;   // read result propagated back for read accesses
  endtask
endclass

//------------------------------------------------------------------
//-- Class: apb_base_test
//-- Description: Base class for all APB tests. It builds the common
//--              testbench environment. The actual test sequence is
//--              controlled by derived test classes.
//------------------------------------------------------------------
class apb_base_test extends uvm_test;
  `uvm_component_utils(apb_base_test)

  //-- Number of transactions to generate
  int sequence_length;

  //-- Flag to track whether config_db provided sequence_length
  bit status = 0;

  //-- Environment handle
  apb_env env;

  //-- Sequencer handle (used by the single-access helpers)
  apb_sequencer m_sqr;

  //-- The sequence that will be run by this test
  uvm_sequence #(apb_transaction) m_sequence;

  virtual apb_if vif;


  function new(string name = "apb_base_test", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  // Build phase - Construct the env class and pass virtual interface
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    env = apb_env::type_id::create("env", this);

    if (!uvm_config_db#(virtual apb_if)::get(this, "", "vif", vif)) begin
      `uvm_fatal("build_phase", "No virtual interface specified for this test instance")
    end

    uvm_config_db#(virtual apb_if)::set(this, "env", "vif", vif);

    // Get number of transactions from config_db
    if (uvm_config_db#(int)::get(this, "*", "sequence_length", sequence_length)) begin
      status = 1;
      `uvm_info(get_full_name(), $sformatf("sequence_length configured as: %0d", sequence_length),
                UVM_LOW)
    end else begin
      `uvm_info(get_full_name(), "sequence_length not set via config_db. Will randomize in body()",
                UVM_LOW)
    end
  endfunction

  // Connect phase - resolve the sequencer handle after the whole
  // component tree has been built
  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    m_sqr = env.mst_agt.sqr;
    if (m_sqr == null)
      `uvm_fatal("connect_phase", "Sequencer handle is null")
  endfunction

  function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    if (!status) begin
      assert (this.randomize());
      `uvm_info(get_full_name(), $sformatf("Randomized sequence_length = %0d", sequence_length),
                UVM_LOW)
    end
  endfunction


  //-- End of Elaboration Phase: prints the testbench topology
  function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    `uvm_info(get_full_name(), "Printing testbench topology...", UVM_LOW)
    uvm_top.print_topology();
  endfunction


  //------------------------------------------------------------------
  //-- Single APB access helpers (for test scenarios):
  //------------------------------------------------------------------
  virtual task apb_single_write(input bit [31:0] addr, input bit [31:0] data);
    apb_single_sequence seq;
    seq = apb_single_sequence::type_id::create("seq_write");
    seq.PADDR  = addr;
    seq.DATA   = data;
    seq.PWRITE = apb_transaction::APB_WRITE;
    seq.start(m_sqr);
  endtask

  virtual task apb_single_read(input bit [31:0] addr, output logic [31:0] data);
    apb_single_sequence seq;
    seq = apb_single_sequence::type_id::create("seq_read");
    seq.PADDR  = addr;
    seq.PWRITE = apb_transaction::APB_READ;
    seq.start(m_sqr);
    data = seq.DATA;
  endtask

endclass

