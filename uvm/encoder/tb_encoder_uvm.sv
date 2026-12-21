`timescale 1ns/1ps
module tb_encoder_uvm;
	import uvm_pkg::*;
	import encoder_pkg::*;
	logic aclk = 0;
	always #5 aclk = ~aclk;
	encoder_if bus(aclk);

	encoder_stack_top #(
		.LAYERS_G(LAYERS_TB), .ROWS_G(ROWS_TB), .HEADS(HEADS_TB),
		.TILE_ROWS(B_TB), .KV_ROWS(BC_TB)
	) dut (
		.clk(aclk), .rst(bus.rst), .run(bus.run), .all_done(bus.all_done),
		.output_tensor(bus.output_tensor), .mem_req(bus.mem_req), .mem_we(bus.mem_we),
		.mem_layer(bus.mem_layer), .mem_tensor(bus.mem_tensor), .mem_row(bus.mem_row), .mem_col(bus.mem_col),
		.mem_wdata(bus.mem_wdata), .mem_ack(bus.mem_ack), .mem_rdata(bus.mem_rdata)
	);

	assign bus.encoder_run = dut.encoder_run;
	assign bus.encoder_done = dut.encoder_done;
	assign bus.fa_start = dut.encoder.fa_start;
	assign bus.q_ack = dut.encoder.q_ack;
	assign bus.kv_ack = dut.encoder.kv_ack;
	assign bus.y_ack = dut.encoder.y_ack;
	assign bus.compute_active = dut.encoder.attention_core.c_en;

	initial begin
		uvm_config_db#(virtual encoder_if)::set(null,"uvm_test_top*","vif",bus);
		run_test("encoder_test");
	end
endmodule
