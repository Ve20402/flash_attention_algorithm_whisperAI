`ifndef ENC_ROWS
	`define ENC_ROWS 3
`endif
`ifndef ENC_HEADS
	`define ENC_HEADS 1
`endif
`ifndef ENC_LAYERS
	`define ENC_LAYERS 6
`endif
`ifndef ENC_B
	`define ENC_B 2
`endif
`ifndef ENC_BC
	`define ENC_BC 2
`endif

localparam int ROWS_TB = `ENC_ROWS;
localparam int HEADS_TB = `ENC_HEADS;
localparam int LAYERS_TB = `ENC_LAYERS;
localparam int B_TB = `ENC_B;
localparam int BC_TB = `ENC_BC;
localparam int DIM_TB = 64;
localparam int COLS_TB = HEADS_TB * DIM_TB;
localparam int FF_COLS_TB = 4 * COLS_TB;
localparam int MAX_TENSOR_DIM = ROWS_TB > FF_COLS_TB ? ROWS_TB : FF_COLS_TB;
localparam int OUTPUT_WORDS = ROWS_TB * COLS_TB;
localparam int Q_BLOCKS = (ROWS_TB+B_TB-1)/B_TB;
localparam int KV_BLOCKS = (ROWS_TB+BC_TB-1)/BC_TB;
localparam int FIXED_ONE = 1 << 18;
localparam int DATA_MIN = -(1 << 23);
localparam int DATA_MAX = (1 << 23)-1;

localparam int ID_X = 0, ID_LN1 = 1, ID_Q = 2, ID_K = 3, ID_V = 4,
	ID_ATTN = 5, ID_PROJ = 6, ID_RES1 = 7, ID_LN2 = 8, ID_FF1 = 9,
	ID_FF2 = 10, ID_Y = 11;
localparam int ID_LN1_W = 12, ID_LN1_B = 13, ID_Q_W = 14, ID_Q_B = 15,
	ID_K_W = 16, ID_V_W = 17, ID_V_B = 18, ID_OUT_W = 19, ID_OUT_B = 20,
	ID_LN2_W = 21, ID_LN2_B = 22, ID_FC1_W = 23, ID_FC1_B = 24,
	ID_FC2_W = 25, ID_FC2_B = 26;

typedef logic signed [23:0] data_t;
typedef real tensor_t[ROWS_TB][FF_COLS_TB];

function automatic int tensor_rows(int tensor_id);
	case (tensor_id)
		ID_Q_W, ID_K_W, ID_V_W, ID_OUT_W, ID_FC2_W: return COLS_TB;
		ID_FC1_W: return FF_COLS_TB;
		default: return tensor_id <= ID_Y ? ROWS_TB : 1;
	endcase
endfunction

function automatic int tensor_cols(int tensor_id);
	case (tensor_id)
		ID_FF1, ID_FC1_B, ID_FC2_W: return FF_COLS_TB;
		default: return COLS_TB;
	endcase
endfunction

function automatic bit valid_address(int layer, int tensor_id, int row, int col, bit is_write);
	if (tensor_id < ID_X || tensor_id > ID_FC2_B)
		return 0;
	if (row < 0 || row >= tensor_rows(tensor_id) || col < 0 || col >= tensor_cols(tensor_id))
		return 0;
	if (tensor_id <= ID_Y)
		return layer == 0;
	return !is_write && layer >= 0 && layer < LAYERS_TB;
endfunction
