`timescale 1ns/1ps
package encoder_pkg;
	import uvm_pkg::*;
	`include "uvm_macros.svh"

	`include "encoder/encoder_settings.svh"
	`include "encoder/encoder_items.svh"
	`include "encoder/encoder_config.svh"
	`include "encoder/encoder_stimulus.svh"
	`include "encoder/encoder_reference_model.svh"
	`include "encoder/encoder_master.svh"
	`include "encoder/encoder_slave.svh"
	`include "components/master/m_sequencer.svh"
	`include "components/slave/s_sequencer.svh"
	`include "components/master/m_agent.svh"
	`include "components/slave/s_agent.svh"
	`include "encoder/encoder_protocol_checker.svh"
	`include "encoder/encoder_scoreboard.svh"
	`include "encoder/encoder_coverage.svh"
	`include "encoder/encoder_env.svh"
	`include "encoder/encoder_test.svh"
endpackage
