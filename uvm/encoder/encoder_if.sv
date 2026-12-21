`timescale 1ns/1ps
interface encoder_if(input logic aclk);
	logic rst = 1;
	logic run = 0;
	wire all_done;
	wire [31:0] output_tensor;
	wire mem_req, mem_we;
	wire [31:0] mem_layer, mem_tensor, mem_row, mem_col;
	wire signed [23:0] mem_wdata;
	logic mem_ack = 0;
	logic signed [23:0] mem_rdata = 0;

	wire encoder_run, encoder_done;
	wire fa_start, q_ack, kv_ack, y_ack, compute_active;

	clocking mon_cb @(posedge aclk);
		default input #1step;
		input rst, run, all_done, output_tensor;
		input mem_req, mem_we, mem_layer, mem_tensor, mem_row, mem_col;
		input mem_wdata, mem_ack, mem_rdata;
		input encoder_run, encoder_done, fa_start, q_ack, kv_ack, y_ack, compute_active;
	endclocking
endinterface
