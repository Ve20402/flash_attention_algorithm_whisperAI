class encoder_reference_model extends uvm_component;
	`uvm_component_utils(encoder_reference_model)
	real expected_y[LAYERS_TB][ROWS_TB][COLS_TB];
	real expected_attention[LAYERS_TB][ROWS_TB][COLS_TB];

	function new(string name, uvm_component parent); super.new(name,parent); endfunction

	function real to_real(data_t value);
		return real'($signed(value))/FIXED_ONE;
	endfunction

	function real fixed_value(real value);
		real raw;
		raw = $floor(value*FIXED_ONE);
		if (raw > DATA_MAX) raw = DATA_MAX;
		if (raw < DATA_MIN) raw = DATA_MIN;
		return raw/FIXED_ONE;
	endfunction

	function real param(encoder_stimulus stimulus, int layer, int id, int row, int col);
		return to_real(stimulus.parameter_value(layer,id,row,col));
	endfunction

	function void linear(encoder_stimulus stimulus, int layer, int weight_id, int bias_id,
		int in_cols, int out_cols, input tensor_t x, output tensor_t y, input bit scale_q=0);
		real total;
		for (int r=0; r<ROWS_TB; r++)
			for (int c=0; c<out_cols; c++) begin
				total = 0.0;
				if (bias_id >= 0) total = param(stimulus,layer,bias_id,0,c);
				for (int k=0; k<in_cols; k++)
					total += x[r][k]*param(stimulus,layer,weight_id,c,k);
				if (scale_q) total /= 8.0;
				y[r][c] = fixed_value(total);
			end
	endfunction

	function void layer_norm(encoder_stimulus stimulus, int layer, int weight_id, int bias_id,
		input tensor_t x, output tensor_t y);
		real mean, variance, difference, deviation;
		for (int r=0; r<ROWS_TB; r++) begin
			mean = 0.0;
			variance = 0.0;
			for (int c=0; c<COLS_TB; c++) mean += x[r][c];
			mean /= COLS_TB;
			for (int c=0; c<COLS_TB; c++) begin
				difference = x[r][c]-mean;
				variance += difference*difference;
			end
			deviation = $sqrt(variance/COLS_TB+0.00001);
			for (int c=0; c<COLS_TB; c++)
				y[r][c] = fixed_value((x[r][c]-mean)/deviation*
					param(stimulus,layer,weight_id,0,c)+param(stimulus,layer,bias_id,0,c));
		end
	endfunction

	function void attention(input tensor_t q, k, v, output tensor_t y);
		real scores[ROWS_TB], weights[ROWS_TB];
		real maximum, denominator, total;
		int col;
		for (int h=0; h<HEADS_TB; h++)
			for (int r=0; r<ROWS_TB; r++) begin
				for (int kr=0; kr<ROWS_TB; kr++) begin
					scores[kr] = 0.0;
					for (int d=0; d<DIM_TB; d++) begin
						col = h*DIM_TB+d;
						scores[kr] += q[r][col]*k[kr][col];
					end
				end
				maximum = scores[0];
				foreach (scores[i])
					if (scores[i] > maximum) maximum = scores[i];
				denominator = 0.0;
				foreach (weights[i]) begin
					weights[i] = $exp(scores[i]-maximum);
					denominator += weights[i];
				end
				for (int d=0; d<DIM_TB; d++) begin
					col = h*DIM_TB+d;
					total = 0.0;
					foreach (weights[i]) total += weights[i]*v[i][col]/denominator;
					y[r][col] = fixed_value(total);
				end
			end
	endfunction

	function real gelu(real x);
		real z;
		if (x <= -8.0) return 0.0;
		if (x >= 8.0) return x;
		z = $sqrt(2.0/3.14159265358979)*(x+0.044715*x*x*x);
		return fixed_value(x/(1.0+$exp(-2.0*z)));
	endfunction

	function void residual(input tensor_t a, b, output tensor_t y);
		for (int r=0; r<ROWS_TB; r++)
			for (int c=0; c<COLS_TB; c++) y[r][c] = fixed_value(a[r][c]+b[r][c]);
	endfunction

	function void predict(encoder_stimulus stimulus);
		tensor_t x, ln, q, k, v, attn, proj, res1, ff1, ff2, y;
		for (int r=0; r<ROWS_TB; r++)
			for (int c=0; c<COLS_TB; c++) x[r][c] = to_real(stimulus.initial_x[r][c]);
		for (int l=0; l<LAYERS_TB; l++) begin
			layer_norm(stimulus,l,ID_LN1_W,ID_LN1_B,x,ln);
			linear(stimulus,l,ID_Q_W,ID_Q_B,COLS_TB,COLS_TB,ln,q,1);
			linear(stimulus,l,ID_K_W,-1,COLS_TB,COLS_TB,ln,k);
			linear(stimulus,l,ID_V_W,ID_V_B,COLS_TB,COLS_TB,ln,v);
			attention(q,k,v,attn);
			linear(stimulus,l,ID_OUT_W,ID_OUT_B,COLS_TB,COLS_TB,attn,proj);
			residual(x,proj,res1);
			layer_norm(stimulus,l,ID_LN2_W,ID_LN2_B,res1,ln);
			linear(stimulus,l,ID_FC1_W,ID_FC1_B,COLS_TB,FF_COLS_TB,ln,ff1);
			for (int r=0; r<ROWS_TB; r++)
				for (int c=0; c<FF_COLS_TB; c++) ff1[r][c] = gelu(ff1[r][c]);
			linear(stimulus,l,ID_FC2_W,ID_FC2_B,FF_COLS_TB,COLS_TB,ff1,ff2);
			residual(res1,ff2,y);
			for (int r=0; r<ROWS_TB; r++)
				for (int c=0; c<COLS_TB; c++) begin
					expected_y[l][r][c] = y[r][c];
					expected_attention[l][r][c] = attn[r][c];
					x[r][c] = y[r][c];
				end
		end
	endfunction
endclass
