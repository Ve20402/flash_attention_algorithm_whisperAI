class encoder_protocol_checker extends uvm_component;
	`uvm_component_utils(encoder_protocol_checker)
	virtual encoder_if vif;
	bit pending, active, previous_done, previous_all_done;
	logic [152:0] previous_request;
	longint unsigned read_wait_cycles, write_wait_cycles;
	int layer_starts, layer_dones, fa_starts, q_acks, kv_acks, y_acks;

	function new(string name, uvm_component parent); super.new(name,parent); endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		if (!uvm_config_db#(virtual encoder_if)::get(this,"","vif",vif))
			`uvm_fatal("NO_VIF","Protocol checker has no interface")
	endfunction

	task run_phase(uvm_phase phase);
		logic [152:0] request_data;
		forever begin
			@(vif.mon_cb);
			if (vif.mon_cb.rst) begin
				pending = 0;
				active = 0;
				previous_done = 0;
				previous_all_done = 0;
				read_wait_cycles = 0;
				write_wait_cycles = 0;
				layer_starts = 0;
				layer_dones = 0;
				fa_starts = 0;
				q_acks = 0;
				kv_acks = 0;
				y_acks = 0;
			end else begin
				if ($isunknown({vif.mon_cb.mem_req,vif.mon_cb.mem_ack,vif.mon_cb.mem_we,vif.mon_cb.all_done}))
					`uvm_fatal("MEM_UNKNOWN","Unknown memory control signal")
				if (vif.mon_cb.run) begin
					if (active) `uvm_fatal("RUN","RUN asserted during an active operation")
					active = 1;
				end
				request_data = {vif.mon_cb.mem_we,vif.mon_cb.mem_layer,vif.mon_cb.mem_tensor,
					vif.mon_cb.mem_row,vif.mon_cb.mem_col,vif.mon_cb.mem_wdata};
				if (pending && (vif.mon_cb.mem_req !== 1'b1 || request_data !== previous_request))
					`uvm_fatal("MEM_HOLD","DUT changed a stalled memory request")
				if (vif.mon_cb.mem_req) begin
					if (!active || $isunknown(request_data) ||
						!valid_address(vif.mon_cb.mem_layer,vif.mon_cb.mem_tensor,vif.mon_cb.mem_row,
							vif.mon_cb.mem_col,vif.mon_cb.mem_we))
						`uvm_fatal("MEM_REQ","Invalid or unexpected memory request")
				end
				if (vif.mon_cb.mem_ack && !vif.mon_cb.mem_req)
					`uvm_fatal("MEM_ACK","ACK without request")
				pending = vif.mon_cb.mem_req && !vif.mon_cb.mem_ack;
				previous_request = request_data;
				if (pending) begin
					if (vif.mon_cb.mem_we) write_wait_cycles++;
					else read_wait_cycles++;
				end
				if ($isunknown({vif.mon_cb.encoder_run,vif.mon_cb.encoder_done,vif.mon_cb.fa_start,
					vif.mon_cb.q_ack,vif.mon_cb.kv_ack,vif.mon_cb.y_ack,vif.mon_cb.compute_active}))
					`uvm_fatal("GREY_UNKNOWN","Unknown encoder control signal")
				if (!active && (vif.mon_cb.encoder_run || vif.mon_cb.fa_start || vif.mon_cb.q_ack ||
					vif.mon_cb.kv_ack || vif.mon_cb.y_ack || vif.mon_cb.compute_active))
					`uvm_fatal("GREY_IDLE","Internal computation outside an active RUN")

				if (vif.mon_cb.encoder_run) 
					layer_starts++;
				if (vif.mon_cb.fa_start) 
					fa_starts++;
				if (vif.mon_cb.q_ack) 
					q_acks++;
				if (vif.mon_cb.kv_ack) 
					kv_acks++;
				if (vif.mon_cb.y_ack) 
					y_acks++;
				if (vif.mon_cb.encoder_done && !previous_done) begin
					layer_dones++;
					if (layer_dones != layer_starts || fa_starts != layer_dones*Q_BLOCKS ||
						q_acks != layer_dones*Q_BLOCKS*HEADS_TB ||
						kv_acks != layer_dones*Q_BLOCKS*HEADS_TB*KV_BLOCKS ||
						y_acks != q_acks)
						`uvm_fatal("GREY_BOX","Incorrect number of layer, query or KV tile handshakes")
				end
				if (vif.mon_cb.all_done && !previous_all_done) begin
					if (!active || layer_starts != LAYERS_TB || layer_dones != LAYERS_TB || vif.mon_cb.mem_req)
						`uvm_fatal("DONE","Stack ended before all layers completed")
					active = 0;
				end
				previous_done = vif.mon_cb.encoder_done;
				previous_all_done = vif.mon_cb.all_done;
			end
		end
	endtask
endclass

class encoder_reset_observer extends uvm_component;
	`uvm_component_utils(encoder_reset_observer)
	virtual encoder_if vif;
	uvm_analysis_port #(int) reset_ap;
	bit in_reset, was_computing;
	int epoch, compute_reset_count;

	function new(string name, uvm_component parent);
		super.new(name,parent);
		reset_ap = new("reset_ap",this);
	endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		if (!uvm_config_db#(virtual encoder_if)::get(this,"","vif",vif))
			`uvm_fatal("NO_VIF","Reset observer has no interface")
	endfunction

	task run_phase(uvm_phase phase);
		forever begin
			@(vif.mon_cb);
			if (vif.mon_cb.rst) begin
				if (!in_reset) begin
					epoch++;
					if (was_computing) compute_reset_count++;
					reset_ap.write(epoch);
				end
				in_reset = 1;
				was_computing = 0;
			end else begin
				in_reset = 0;
				was_computing = vif.mon_cb.compute_active;
			end
		end
	endtask
endclass
