class encoder_stimulus extends uvm_object;
	`uvm_object_utils(encoder_stimulus)
	data_t initial_x[ROWS_TB][COLS_TB];
	data_t parameters[longint unsigned];
	data_t activations[longint unsigned];

	function new(string name="encoder_stimulus"); super.new(name); endfunction

	function longint unsigned address(int layer, int tensor_id, int row, int col);
		return ((longint'(layer)*27+tensor_id)*MAX_TENSOR_DIM+row)*MAX_TENSOR_DIM+col;
	endfunction

	function data_t parameter_value(int layer, int tensor_id, int row, int col);
		longint unsigned key;
		key = address(layer,tensor_id,row,col);
		if (parameters.exists(key)) return parameters[key];
		return 0;
	endfunction

	function int directed_value(int layer, int tensor_id, int row, int col);
		case (tensor_id)
			ID_LN1_W, ID_LN2_W: return FIXED_ONE;
			ID_Q_W, ID_K_W: return row == col ? FIXED_ONE/8 : 0;
			ID_V_W, ID_FC1_W, ID_FC2_W: return row == col ? FIXED_ONE/2 : 0;
			ID_OUT_W: return row == col ? FIXED_ONE/4 : 0;
			ID_FC2_B: return col == 0 ? (layer+1)*FIXED_ONE/8 : 0;
			default: return 0;
		endcase
	endfunction

	function void reset_memory();
		activations.delete();
		foreach (initial_x[r,c])
			activations[address(0,ID_X,r,c)] = initial_x[r][c];
	endfunction

	function void prepare(bit random_data);
		int value;
		parameters.delete();
		foreach (initial_x[r,c]) begin
			if (random_data)
				initial_x[r][c] = (int'($urandom_range(8,0))-4)*FIXED_ONE/8;
			else
				initial_x[r][c] = ((r+c)%2 == 0) ? FIXED_ONE/2 : -FIXED_ONE/2;
		end
		for (int layer=0; layer<LAYERS_TB; layer++)
			for (int id=ID_LN1_W; id<=ID_FC2_B; id++)
				for (int row=0; row<tensor_rows(id); row++)
					for (int col=0; col<tensor_cols(id); col++) begin
						if (random_data) begin
							value = (int'($urandom_range(8,0))-4)*FIXED_ONE/256;
							if (id == ID_LN1_W || id == ID_LN2_W) value += FIXED_ONE;
						end else
							value = directed_value(layer,id,row,col);
						if (value != 0)
							parameters[address(layer,id,row,col)] = data_t'(value);
					end
		reset_memory();
	endfunction

	function data_t read_word(int layer, int tensor_id, int row, int col);
		longint unsigned key;
		if (!valid_address(layer,tensor_id,row,col,0))
			`uvm_fatal("MEM_READ","Invalid memory read address")
		if (tensor_id > ID_Y) return parameter_value(layer,tensor_id,row,col);
		key = address(0,tensor_id,row,col);
		if (!activations.exists(key))
			`uvm_fatal("MEM_READ",$sformatf("Unwritten tensor=%0d row=%0d col=%0d",tensor_id,row,col))
		return activations[key];
	endfunction

	function void write_word(int layer, int tensor_id, int row, int col, data_t value);
		if (!valid_address(layer,tensor_id,row,col,1))
			`uvm_fatal("MEM_WRITE","Invalid memory write address")
		activations[address(0,tensor_id,row,col)] = value;
	endfunction
endclass
