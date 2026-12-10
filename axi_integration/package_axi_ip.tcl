set here [file dirname [file normalize [info script]]]
set root [file normalize [file join $here ../..]]
if {$argc > 1} { error "Usage: package_axi_ip.tcl ?IP destination?" }
set dest $root/ShapeGEMM_V2/ip_repo/ShapeGEMM_V2_AXI_v2_1
if {$argc == 1} { set dest [file normalize [lindex $argv 0]] }
if {[file exists $dest]} { error "Destination already exists: $dest" }
set work $here/build/package-runtime-[clock seconds]-[pid]
file mkdir $work

cd $root
source ShapeGEMM_V2/synthesis/shapegemm_sources.tcl
create_project pack $work/project -part xck26-sfvc784-2LV-c
add_files -norecurse [concat $shapegemm_sources [list $here/shapegemm_v2_axi_top.sv]]
set_property top shapegemm_v2_axi_top [current_fileset]
update_compile_order -fileset sources_1
ipx::package_project -root_dir $dest -vendor user.org -library accelerator \
    -taxonomy /UserIP -import_files
set core [ipx::current_core]
set_property name ShapeGEMM_V2_AXI $core
set_property display_name ShapeGEMM_V2_AXI $core
set_property version 2.1 $core

proc map_bus {core name prefix family mode signals} {
    set bus [ipx::get_bus_interfaces $name -of_objects $core]
    if {$bus eq ""} { set bus [ipx::add_bus_interface $name $core] }
    set_property bus_type_vlnv xilinx.com:interface:${family}:1.0 $bus
    set_property abstraction_type_vlnv xilinx.com:interface:${family}_rtl:1.0 $bus
    set_property interface_mode $mode $bus
    foreach signal $signals {
        set map [ipx::get_port_maps $signal -of_objects $bus]
        if {$map eq ""} { set map [ipx::add_port_map $signal $bus] }
        set_property physical_name ${prefix}_[string tolower $signal] $map
    }
    return $bus
}
set lite [map_bus $core s_axi s_axi aximm slave {
    AWADDR AWPROT AWVALID AWREADY WDATA WSTRB WVALID WREADY BRESP BVALID BREADY
    ARADDR ARPROT ARVALID ARREADY RDATA RRESP RVALID RREADY
}]
set protocol [ipx::get_bus_parameters PROTOCOL -of_objects $lite]
if {$protocol eq ""} { set protocol [ipx::add_bus_parameter PROTOCOL $lite] }
set_property value AXI4LITE $protocol
foreach {name mode} {s_axiS slave m_axis master} {
    map_bus $core $name [string tolower $name] axis $mode {TDATA TKEEP TVALID TREADY TLAST}
}
set map [ipx::get_memory_maps s_axi -of_objects $core]
if {$map eq ""} { set map [ipx::add_memory_map s_axi $core] }
set block [ipx::get_address_blocks -of_objects $map]
if {$block eq ""} { set block [ipx::add_address_block Reg $map] }
set_property range 256 $block
set_property width 32 $block
set_property usage register $block
set_property slave_memory_map_ref s_axi $lite
foreach {port definition logical direction} {
    aclk clock CLK slave
    aresetn reset RST slave
    irq interrupt INTERRUPT master
} {
    set bus [ipx::get_bus_interfaces $port -of_objects $core]
    if {$bus eq ""} { set bus [ipx::add_bus_interface $port $core] }
    set_property bus_type_vlnv xilinx.com:signal:${definition}:1.0 $bus
    set_property abstraction_type_vlnv xilinx.com:signal:${definition}_rtl:1.0 $bus
    set_property interface_mode $direction $bus
    set pm [ipx::get_port_maps $logical -of_objects $bus]
    if {$pm eq ""} { set pm [ipx::add_port_map $logical $bus] }
    set_property physical_name $port $pm
}
proc bus_param {core interface key value} {
    set bus [ipx::get_bus_interfaces $interface -of_objects $core]
    set p [ipx::get_bus_parameters $key -of_objects $bus]
    if {$p eq ""} { set p [ipx::add_bus_parameter $key $bus] }
    set_property value $value $p
}
bus_param $core aclk ASSOCIATED_BUSIF s_axi:s_axis:m_axis
bus_param $core aclk ASSOCIATED_RESET aresetn
# IP Integrator propagates the connected source frequency to this input clock.
set clock_bus [ipx::get_bus_interfaces aclk -of_objects $core]
if {[llength [ipx::get_bus_parameters FREQ_HZ -of_objects $clock_bus]]} {
    ipx::remove_bus_parameter FREQ_HZ $clock_bus
}
bus_param $core aresetn POLARITY ACTIVE_LOW
bus_param $core irq SENSITIVITY LEVEL_HIGH
ipx::create_xgui_files $core
ipx::update_checksums $core
ipx::check_integrity $core
ipx::save_core $core
puts "Packaged [get_property vlnv $core] at $dest"



