set script_dir [file dirname [file normalize [info script]]]
set uvm_dir [file dirname $script_dir]
set root_dir [file dirname $uvm_dir]

if {[llength [get_projects -quiet]] != 0} {
	error "Close the current Vivado project before running run_encoder.tcl"
}

set rtl_dir [file join $root_dir rtl hdl]
set rtl_files {}
foreach name {fa_types_pkg memory exp_rom recip_rom datapath_v2 controlpath_real top_qkt_v2 encoder_types_pkg linear_top layer_norm_top gelu_top residual_top encoder_top encoder_stack_top} {
	lappend rtl_files [file join $rtl_dir ${name}.vhd]
}
set encoder_dir [file join $uvm_dir encoder]
set tb_files [list \
	[file join $encoder_dir encoder_if.sv] \
	[file join $encoder_dir encoder_pkg.sv] \
	[file join $encoder_dir tb_encoder_uvm.sv]]
foreach path [concat $rtl_files $tb_files] {
	if {![file isfile $path]} { error "Missing source file: $path" }
}

set fd [open [file join $script_dir encoder_tests.tsv] r]
set tests [lrange [split [string trim [read $fd]] \n] 1 end]
close $fd

set stamp [clock format [clock seconds] -format %Y%m%d_%H%M%S]
set project_dir [file join $uvm_dir build encoder_$stamp]
set results_dir [file join $uvm_dir results encoder_$stamp]
if {[file exists $project_dir] || [file exists $results_dir]} {
	error "Encoder run directory already exists"
}
file mkdir $results_dir

create_project encoder_uvm $project_dir -part xc7z010clg400-1
set failures {}
try {
	set_property target_language VHDL [current_project]
	set_property target_simulator XSim [current_project]
	set_property simulator_language Mixed [current_project]
	add_files -fileset sources_1 -norecurse $rtl_files
	set_property file_type {VHDL 2008} [get_files $rtl_files]
	set_property top encoder_stack_top [get_filesets sources_1]

	add_files -fileset sim_1 -norecurse $tb_files
	set_property file_type SystemVerilog [get_files $tb_files]
	set sim_set [get_filesets sim_1]
	set_property top tb_encoder_uvm $sim_set
	set_property include_dirs [list $uvm_dir] $sim_set
	set_property xsim.compile.xvlog.more_options {-L uvm} $sim_set
	set_property xsim.elaborate.xelab.more_options {-L uvm} $sim_set
	set_property xsim.simulate.runtime 0ns $sim_set
	update_compile_order -fileset sources_1

	foreach line $tests {
		set fields [split [string trimright $line \r] \t]
		if {[llength $fields] != 8} { error "Invalid encoder test row: $line" }
		lassign $fields name seed rows heads layers b bc purpose
		set test_dir [file join $results_dir $name]
		file mkdir $test_dir
		set status_path [file join $test_dir status.csv]
		set_property verilog_define [list ENC_ROWS=$rows ENC_HEADS=$heads ENC_LAYERS=$layers ENC_B=$b ENC_BC=$bc] $sim_set
		set_property xsim.simulate.xsim.more_options [list -sv_seed $seed \
			-testplusarg "ENC_TEST=$name" -testplusarg "ENC_STATUS_FILE=$status_path"] $sim_set
		update_compile_order -fileset sim_1
		puts "ENCODER START: $name"
		set failed [catch {
			launch_simulation -simset sim_1 -mode behavioral
			::run all
			write_xsim_coverage -cov_db_dir [file join $test_dir coverage] -cov_db_name encoder
		} message]
		catch {close_sim}
		set simulation_dir [file join $project_dir encoder_uvm.sim sim_1 behav xsim]
		foreach log {compile.log xvlog.log xvhdl.log elaborate.log xelab.log simulate.log xsim.log} {
			set path [file join $simulation_dir $log]
			if {[file exists $path]} { file copy -force $path [file join $test_dir $log] }
		}
		set pass 0
		if {!$failed && [file exists $status_path]} {
			set fd [open $status_path r]
			set fields [split [string trim [read $fd]] ,]
			close $fd
			if {[llength $fields] == 4} {
				lassign $fields status checked_layers checked_words max_error
				set pass [expr {$status eq "PASS" && $checked_layers == $layers && $checked_words == $layers*$rows*$heads*64}]
			}
		}
		if {$pass} {
			puts "ENCODER PASS: $name"
		} else {
			lappend failures $name
			puts "ENCODER FAIL: $name $message"
		}
	}
} finally {
	catch {close_sim}
	close_project
}
if {[llength $failures] != 0} { error "Encoder tests failed: $failures" }
puts "ENCODER REGRESSION PASS: $results_dir"
