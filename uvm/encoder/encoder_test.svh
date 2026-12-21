class encoder_test extends uvm_test;
	`uvm_component_utils(encoder_test)
	encoder_env env;
	encoder_config cfg;
	encoder_stimulus stimulus;
	virtual encoder_if vif;

	function new(string name, uvm_component parent); super.new(name,parent); endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		cfg = encoder_config::type_id::create("cfg");
		stimulus = encoder_stimulus::type_id::create("stimulus");
		cfg.configure();
		stimulus.prepare(cfg.random_data);
		uvm_config_db#(encoder_config)::set(this,"env.*","cfg",cfg);
		uvm_config_db#(encoder_stimulus)::set(this,"env.*","stimulus",stimulus);
		if (!uvm_config_db#(virtual encoder_if)::get(this,"","vif",vif))
			`uvm_fatal("NO_VIF","Encoder test has no interface")
		env = encoder_env::type_id::create("env",this);
	endfunction

	task control(m_item::action_t action);
		m_sequence seq;
		seq = m_sequence::type_id::create("control_seq");
		seq.action = action;
		seq.start(env.master_agent.sequencer);
	endtask

	task reset_during_compute();
		int target_layer;
		target_layer = LAYERS_TB > 1 ? 1 : 0;
		do @(vif.mon_cb); while (env.scoreboard.layer_count != target_layer || vif.mon_cb.compute_active !== 1'b1);
		control(m_item::RESET);
		stimulus.reset_memory();
		repeat (8) begin
			@(negedge vif.aclk);
			if (vif.mem_req !== 1'b0 || vif.all_done !== 1'b0 || vif.compute_active !== 1'b0 || vif.encoder_run !== 1'b0)
				`uvm_fatal("RESET_STALE","DUT resumed without a new RUN after reset")
		end
		if (env.scoreboard.count != 0 || env.scoreboard.layer_count != 0 ||
			env.master_agent.monitor.input_count != 0 || env.slave_agent.monitor.output_count != 0 ||
			env.reset_observer.compute_reset_count != 1)
			`uvm_fatal("RESET_CLEAR","Verification state was not cleared after compute reset")
		control(m_item::START);
	endtask

	task check_completion();
		string status_path;
		int fd, expected_output;
		expected_output = LAYERS_TB%2 == 0 ? ID_X : ID_Y;
		repeat (8) begin
			@(negedge vif.aclk);
			if (vif.all_done !== 1'b1 || vif.mem_req !== 1'b0)
				`uvm_fatal("DONE","DONE was not held or another memory request arrived")
		end
		if (vif.output_tensor !== expected_output || env.scoreboard.layer_count != LAYERS_TB ||
			env.scoreboard.count != LAYERS_TB*OUTPUT_WORDS || env.protocol_checker.layer_dones != LAYERS_TB)
			`uvm_fatal("RESULT_COUNT","Incomplete encoder stack")
		if (cfg.random_stalls && (env.protocol_checker.read_wait_cycles == 0 || env.protocol_checker.write_wait_cycles == 0))
			`uvm_fatal("NO_STALLS","Requested read and write stalls were not observed")
		`uvm_info("ENCODER_PASS",$sformatf("layers=%0d outputs=%0d max_abs_error=%f reads=%0d writes=%0d",
			env.scoreboard.layer_count,env.scoreboard.count,env.scoreboard.max_error,
			env.master_agent.monitor.input_count,env.slave_agent.monitor.output_count),UVM_NONE)
		if ($value$plusargs("ENC_STATUS_FILE=%s",status_path)) begin
			fd = $fopen(status_path,"w");
			if (fd == 0) `uvm_fatal("STATUS","Cannot open status file")
			$fdisplay(fd,"PASS,%0d,%0d,%f",env.scoreboard.layer_count,env.scoreboard.count,env.scoreboard.max_error);
			$fclose(fd);
		end
	endtask

	task run_phase(uvm_phase phase);
		s_sequence memory_seq;
		phase.raise_objection(this);
		env.reference_model.predict(stimulus);
		memory_seq = s_sequence::type_id::create("memory_seq");
		memory_seq.random_stalls = cfg.random_stalls;
		control(m_item::RESET);
		fork
			begin : watchdog
				repeat (cfg.timeout_cycles) @(negedge vif.aclk);
				`uvm_fatal("TIMEOUT",$sformatf("layers=%0d/%0d outputs=%0d",env.scoreboard.layer_count,LAYERS_TB,env.scoreboard.count))
			end
			begin : scenario
				fork
					memory_seq.start(env.slave_agent.sequencer);
					begin
						control(m_item::START);
						if (cfg.reset_compute) reset_during_compute();
					end
				join
				check_completion();
			end
		join_any
		disable fork;
		phase.drop_objection(this);
	endtask
endclass
