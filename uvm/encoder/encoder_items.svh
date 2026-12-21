class m_item extends uvm_sequence_item;
	`uvm_object_utils(m_item)
	typedef enum {RESET, START} action_t;
	action_t action;
	function new(string name="m_item"); super.new(name); endfunction
endclass

class s_item extends uvm_sequence_item;
	`uvm_object_utils(s_item)
	bit random_stalls;
	function new(string name="s_item"); super.new(name); endfunction
endclass

class s_response extends uvm_sequence_item;
	`uvm_object_utils(s_response)
	longint unsigned accepted_count;
	function new(string name="s_response"); super.new(name); endfunction
endclass

class encoder_sample extends uvm_sequence_item;
	`uvm_object_utils(encoder_sample)
	int layer, tensor_id, row, col;
	data_t data;
	int unsigned stall_cycles;
	function new(string name="encoder_sample"); super.new(name); endfunction
endclass
