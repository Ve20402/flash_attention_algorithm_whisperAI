class encoder_config extends uvm_object;
	`uvm_object_utils(encoder_config)
	string test_name = "directed";
	bit random_data;
	bit random_stalls;
	bit reset_compute;
	real tolerance = 0.05;
	longint unsigned timeout_cycles;

	function new(string name="encoder_config"); super.new(name); endfunction

	function void configure();
		void'($value$plusargs("ENC_TEST=%s",test_name));
		case (test_name)
			"directed": begin end
			"random_stalls": begin
				random_data = 1;
				random_stalls = 1;
			end
			"reset_compute": begin
				random_data = 1;
				reset_compute = 1;
			end
			default: `uvm_fatal("CONFIG","Unknown encoder test")
		endcase
		if (LAYERS_TB < 1 || ROWS_TB < 1 || HEADS_TB < 1 || HEADS_TB > 8 ||
			B_TB < 1 || B_TB > 32 || BC_TB < 1 || BC_TB > 64)
			`uvm_fatal("CONFIG","Unsupported encoder dimensions")
		timeout_cycles = 100_000 + 100 * longint'(LAYERS_TB)*ROWS_TB*COLS_TB*COLS_TB
			+ 512 * longint'(LAYERS_TB)*ROWS_TB*ROWS_TB*HEADS_TB;
	endfunction
endclass
