class s_sequence extends uvm_sequence #(s_item, s_response);
	`uvm_object_utils(s_sequence)
	bit random_stalls;
	function new(string name="s_sequence"); super.new(name); endfunction

	task body();
		s_item item;
		s_response rsp;
		item = s_item::type_id::create("memory_service");
		start_item(item);
		item.random_stalls = random_stalls;
		finish_item(item);
		get_response(rsp);
	endtask
endclass

class s_driver extends uvm_driver #(s_item, s_response);
	`uvm_component_utils(s_driver)
	virtual encoder_if vif;
	encoder_stimulus stimulus;
	longint unsigned accepted_count;

	function new(string name, uvm_component parent); super.new(name,parent); endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		if (!uvm_config_db#(virtual encoder_if)::get(this,"","vif",vif))
			`uvm_fatal("NO_VIF","Slave driver has no interface")
		if (!uvm_config_db#(encoder_stimulus)::get(this,"","stimulus",stimulus))
			`uvm_fatal("NO_STIMULUS","Slave driver has no memory model")
	endfunction

	task run_phase(uvm_phase phase);
		s_item item;
		s_response rsp;
		bit pending;
		int unsigned wait_cycles;
		forever begin
			seq_item_port.get_next_item(item);
			pending = 0;
			accepted_count = 0;
			do begin
				@(negedge vif.aclk);
				vif.mem_ack = 0;
				if (vif.rst) begin
					pending = 0;
					accepted_count = 0;
				end else if (vif.mem_req) begin
					if (!pending) begin
						wait_cycles = item.random_stalls ? $urandom_range(3,0) : 0;
						pending = 1;
					end
					if (wait_cycles > 0) wait_cycles--;
					else begin
						if (!vif.mem_we)
							vif.mem_rdata = stimulus.read_word(vif.mem_layer,vif.mem_tensor,vif.mem_row,vif.mem_col);
						vif.mem_ack = 1;
					end
				end
				@(vif.mon_cb);
				if (!vif.mon_cb.rst && vif.mon_cb.mem_req && vif.mon_cb.mem_ack) begin
					if (vif.mon_cb.mem_we)
						stimulus.write_word(vif.mon_cb.mem_layer,vif.mon_cb.mem_tensor,
							vif.mon_cb.mem_row,vif.mon_cb.mem_col,vif.mon_cb.mem_wdata);
					accepted_count++;
					pending = 0;
				end
			end while (vif.mon_cb.all_done !== 1'b1);
			@(negedge vif.aclk);
			vif.mem_ack = 0;
			rsp = s_response::type_id::create("rsp");
			rsp.set_id_info(item);
			rsp.accepted_count = accepted_count;
			seq_item_port.item_done(rsp);
		end
	endtask
endclass

class s_monitor extends uvm_monitor;
	`uvm_component_utils(s_monitor)
	virtual encoder_if vif;
	uvm_analysis_port #(encoder_sample) output_ap;
	longint unsigned output_count;
	int unsigned stalls;

	function new(string name, uvm_component parent);
		super.new(name,parent);
		output_ap = new("output_ap",this);
	endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		if (!uvm_config_db#(virtual encoder_if)::get(this,"","vif",vif))
			`uvm_fatal("NO_VIF","Slave monitor has no interface")
	endfunction

	task run_phase(uvm_phase phase);
		encoder_sample item;
		forever begin
			@(vif.mon_cb);
			if (vif.mon_cb.rst) begin
				output_count = 0;
				stalls = 0;
			end else if (vif.mon_cb.mem_req && vif.mon_cb.mem_we) begin
				if (vif.mon_cb.mem_ack) begin
					item = encoder_sample::type_id::create("write_sample");
					item.layer = vif.mon_cb.mem_layer;
					item.tensor_id = vif.mon_cb.mem_tensor;
					item.row = vif.mon_cb.mem_row;
					item.col = vif.mon_cb.mem_col;
					item.data = vif.mon_cb.mem_wdata;
					item.stall_cycles = stalls;
					output_ap.write(item);
					output_count++;
					stalls = 0;
				end else stalls++;
			end
		end
	endtask
endclass
