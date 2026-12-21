class m_sequence extends uvm_sequence #(m_item);
	`uvm_object_utils(m_sequence)
	m_item::action_t action;
	function new(string name="m_sequence"); super.new(name); endfunction

	task body();
		m_item item;
		item = m_item::type_id::create("item");
		start_item(item);
		item.action = action;
		finish_item(item);
	endtask
endclass

class m_driver extends uvm_driver #(m_item);
	`uvm_component_utils(m_driver)
	virtual encoder_if vif;
	function new(string name, uvm_component parent); super.new(name,parent); endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		if (!uvm_config_db#(virtual encoder_if)::get(this,"","vif",vif))
			`uvm_fatal("NO_VIF","Master driver has no interface")
	endfunction

	task run_phase(uvm_phase phase);
		m_item item;
		forever begin
			seq_item_port.get_next_item(item);
			@(negedge vif.aclk);
			case (item.action)
				m_item::RESET: begin
					vif.run = 0;
					vif.rst = 1;
					repeat (10) @(negedge vif.aclk);
					vif.rst = 0;
				end
				m_item::START: begin
					vif.run = 1;
					@(negedge vif.aclk);
					vif.run = 0;
				end
			endcase
			seq_item_port.item_done();
		end
	endtask
endclass

class m_monitor extends uvm_monitor;
	`uvm_component_utils(m_monitor)
	virtual encoder_if vif;
	uvm_analysis_port #(encoder_sample) input_sample_ap;
	longint unsigned input_count;
	int unsigned stalls;

	function new(string name, uvm_component parent);
		super.new(name,parent);
		input_sample_ap = new("input_sample_ap",this);
	endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		if (!uvm_config_db#(virtual encoder_if)::get(this,"","vif",vif))
			`uvm_fatal("NO_VIF","Master monitor has no interface")
	endfunction

	task run_phase(uvm_phase phase);
		encoder_sample item;
		forever begin
			@(vif.mon_cb);
			if (vif.mon_cb.rst) begin
				input_count = 0;
				stalls = 0;
			end else if (vif.mon_cb.mem_req && !vif.mon_cb.mem_we) begin
				if (vif.mon_cb.mem_ack) begin
					item = encoder_sample::type_id::create("read_sample");
					item.layer = vif.mon_cb.mem_layer;
					item.tensor_id = vif.mon_cb.mem_tensor;
					item.row = vif.mon_cb.mem_row;
					item.col = vif.mon_cb.mem_col;
					item.data = vif.mon_cb.mem_rdata;
					item.stall_cycles = stalls;
					input_sample_ap.write(item);
					input_count++;
					stalls = 0;
				end else stalls++;
			end
		end
	endtask
endclass
