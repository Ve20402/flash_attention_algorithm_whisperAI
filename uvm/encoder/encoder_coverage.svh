`uvm_analysis_imp_decl(_coverage_write)

class encoder_coverage extends uvm_component;
	`uvm_component_utils(encoder_coverage)
	uvm_analysis_imp #(encoder_sample, encoder_coverage) input_export;
	uvm_analysis_imp_coverage_write #(encoder_sample, encoder_coverage) output_export;
	virtual encoder_if vif;

	covergroup read_cg with function sample(int tensor_id, int layer, int stalls);
		option.per_instance = 1;
		tensor_cp: coverpoint tensor_id { bins tensors[] = {[ID_X:ID_FC2_B]}; }
		layer_cp: coverpoint layer iff (tensor_id >= ID_LN1_W) { bins layers[] = {[0:LAYERS_TB-1]}; }
		stall_cp: coverpoint stalls { bins none = {0}; bins waiting = {[1:3]}; }
	endgroup

	covergroup write_cg with function sample(int tensor_id, int stalls);
		option.per_instance = 1;
		tensor_cp: coverpoint tensor_id { bins tensors[] = {[ID_X:ID_Y]}; }
		stall_cp: coverpoint stalls { bins none = {0}; bins waiting = {[1:3]}; }
	endgroup

	covergroup shape_cg with function sample(bit partial_q, bit partial_kv, bit reset_compute);
		option.per_instance = 1;
		q_cp: coverpoint partial_q;
		kv_cp: coverpoint partial_kv;
		reset_cp: coverpoint reset_compute;
	endgroup

	function new(string name, uvm_component parent);
		super.new(name,parent);
		input_export = new("input_export",this);
		output_export = new("output_export",this);
		read_cg = new();
		write_cg = new();
		shape_cg = new();
	endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		if (!uvm_config_db#(virtual encoder_if)::get(this,"","vif",vif))
			`uvm_fatal("NO_VIF","Coverage has no interface")
	endfunction

	function void write(encoder_sample item);
		read_cg.sample(item.tensor_id,item.layer,item.stall_cycles);
	endfunction

	function void write_coverage_write(encoder_sample item);
		write_cg.sample(item.tensor_id,item.stall_cycles);
	endfunction

	task run_phase(uvm_phase phase);
		bit was_computing;
		forever begin
			@(vif.mon_cb);
			if (vif.mon_cb.rst && was_computing)
				shape_cg.sample(ROWS_TB%B_TB != 0,ROWS_TB%BC_TB != 0,1);
			else if (!vif.mon_cb.rst && vif.mon_cb.fa_start)
				shape_cg.sample(ROWS_TB%B_TB != 0,ROWS_TB%BC_TB != 0,0);
			was_computing = !vif.mon_cb.rst && vif.mon_cb.compute_active;
		end
	endtask
endclass
