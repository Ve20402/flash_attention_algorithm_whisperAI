class encoder_env extends uvm_env;
	`uvm_component_utils(encoder_env)
	m_agent master_agent;
	s_agent slave_agent;
	encoder_protocol_checker protocol_checker;
	encoder_reset_observer reset_observer;
	encoder_reference_model reference_model;
	encoder_scoreboard scoreboard;
	encoder_coverage coverage;

	function new(string name, uvm_component parent); super.new(name,parent); endfunction

	function void build_phase(uvm_phase phase);
		super.build_phase(phase);
		master_agent = m_agent::type_id::create("master_agent",this);
		slave_agent = s_agent::type_id::create("slave_agent",this);
		protocol_checker = encoder_protocol_checker::type_id::create("protocol_checker",this);
		reset_observer = encoder_reset_observer::type_id::create("reset_observer",this);
		reference_model = encoder_reference_model::type_id::create("reference_model",this);
		scoreboard = encoder_scoreboard::type_id::create("scoreboard",this);
		coverage = encoder_coverage::type_id::create("coverage",this);
	endfunction

	function void connect_phase(uvm_phase phase);
		super.connect_phase(phase);
		scoreboard.reference_model = reference_model;
		master_agent.monitor.input_sample_ap.connect(scoreboard.read_export);
		master_agent.monitor.input_sample_ap.connect(coverage.input_export);
		slave_agent.monitor.output_ap.connect(scoreboard.actual_export);
		slave_agent.monitor.output_ap.connect(coverage.output_export);
		reset_observer.reset_ap.connect(scoreboard.reset_export);
	endfunction
endclass
