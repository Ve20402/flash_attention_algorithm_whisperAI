`uvm_analysis_imp_decl(_read)
`uvm_analysis_imp_decl(_reset)

class encoder_scoreboard extends uvm_scoreboard;
	`uvm_component_utils(encoder_scoreboard)
	uvm_analysis_imp #(encoder_sample, encoder_scoreboard) actual_export;
	uvm_analysis_imp_read #(encoder_sample, encoder_scoreboard) read_export;
	uvm_analysis_imp_reset #(int, encoder_scoreboard) reset_export;
	encoder_reference_model reference_model;
	encoder_config cfg;
	encoder_stimulus stimulus;
	int layer_count, count, attention_count;
	int writes_per_tensor[12];
	bit attention_seen[ROWS_TB][COLS_TB];
	real max_error;

	function new(string name, uvm_component parent);
		super.new(name,parent);
		actual_export = new("actual_export",this);
		read_export = new("read_export",this);
		reset_export = new("reset_export",this);
	endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		if (!uvm_config_db#(encoder_config)::get(this,"","cfg",cfg))
			`uvm_fatal("NO_CFG","Scoreboard has no configuration")
		if (!uvm_config_db#(encoder_stimulus)::get(this,"","stimulus",stimulus))
			`uvm_fatal("NO_STIMULUS","Scoreboard has no memory model")
	endfunction

	function void clear_layer();
		foreach (attention_seen[r,c]) attention_seen[r][c] = 0;
		foreach (writes_per_tensor[i]) writes_per_tensor[i] = 0;
		attention_count = 0;
	endfunction

	function void write_reset(int epoch);
		layer_count = 0;
		count = 0;
		max_error = 0.0;
		clear_layer();
	endfunction

	function void write_read(encoder_sample item);
		if ($isunknown(item.data)) `uvm_fatal("UNKNOWN_READ","Unknown read data")
		if (layer_count >= LAYERS_TB)
			`uvm_fatal("EXTRA_READ","Memory read after the final layer output")
		if (item.tensor_id > ID_Y && item.layer != layer_count)
			`uvm_fatal("WEIGHT_LAYER",$sformatf("Expected layer %0d, got %0d",layer_count,item.layer))
		if (item.tensor_id > ID_Y && item.data !== stimulus.parameter_value(layer_count,item.tensor_id,item.row,item.col))
			`uvm_fatal("WEIGHT_DATA","Incorrect parameter value on the memory interface")
		if (layer_count == 0 && item.tensor_id == ID_X && item.data !== stimulus.initial_x[item.row][item.col])
			`uvm_fatal("INPUT_DATA","Incorrect initial hidden state on the memory interface")
	endfunction

	function void compare_value(encoder_sample item, real expected);
		real got, error;
		got = real'($signed(item.data))/FIXED_ONE;
		error = got-expected;
		if (error < 0.0) error = -error;
		if (error > max_error) max_error = error;
		if (error > cfg.tolerance)
			`uvm_fatal("VALUE",$sformatf("layer=%0d tensor=%0d row=%0d col=%0d expected=%f got=%f error=%f",
				layer_count,item.tensor_id,item.row,item.col,expected,got,error))
	endfunction

	function void write(encoder_sample item);
		int expected_tensor, expected_index, cols, expected_writes;
		if (layer_count >= LAYERS_TB)
			`uvm_fatal("EXTRA_WRITE","Write after the final layer output")
		if ($isunknown(item.data) || !valid_address(item.layer,item.tensor_id,item.row,item.col,1))
			`uvm_fatal("WRITE","Invalid output transfer")
		expected_tensor = layer_count%2 == 0 ? ID_Y : ID_X;
		if (item.tensor_id == ID_ATTN) begin
			if (attention_seen[item.row][item.col])
				`uvm_fatal("ATTENTION_DUP","Attention output was written twice")
			attention_seen[item.row][item.col] = 1;
			attention_count++;
			compare_value(item,reference_model.expected_attention[layer_count][item.row][item.col]);
		end else begin
			cols = tensor_cols(item.tensor_id);
			expected_index = writes_per_tensor[item.tensor_id]%(ROWS_TB*cols);
			if (item.row != expected_index/cols || item.col != expected_index%cols)
				`uvm_fatal("WRITE_ORDER","Tensor write is out of order")
		end
		writes_per_tensor[item.tensor_id]++;
		expected_writes = ROWS_TB*tensor_cols(item.tensor_id);
		if (item.tensor_id == ID_FF1) expected_writes *= 2;
		if (writes_per_tensor[item.tensor_id] > expected_writes)
			`uvm_fatal("EXTRA_WRITE","Too many writes to tensor")

		if (item.tensor_id == ID_X || item.tensor_id == ID_Y) begin
			if (item.tensor_id != expected_tensor)
				`uvm_fatal("OUTPUT_BUFFER","Wrong output buffer selected")
			compare_value(item,reference_model.expected_y[layer_count][item.row][item.col]);
			count++;
			if (writes_per_tensor[item.tensor_id] == OUTPUT_WORDS) begin
				for (int id=ID_LN1; id<=ID_FF2; id++) begin
					expected_writes = ROWS_TB*tensor_cols(id);
					if (id == ID_FF1) expected_writes *= 2;
					if (writes_per_tensor[id] != expected_writes)
						`uvm_fatal("MISSING_TENSOR",$sformatf("Layer %0d tensor %0d: %0d/%0d writes",
							layer_count,id,writes_per_tensor[id],expected_writes))
				end
				`uvm_info("LAYER_PASS",$sformatf("Layer %0d, %0d output words checked",layer_count+1,OUTPUT_WORDS),UVM_LOW)
				layer_count++;
				clear_layer();
			end
		end
	endfunction
endclass
