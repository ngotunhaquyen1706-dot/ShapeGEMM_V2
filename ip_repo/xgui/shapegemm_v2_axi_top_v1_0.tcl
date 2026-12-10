# Definitional proc to organize widgets for parameters.
proc init_gui { IPINST } {
  ipgui::add_param $IPINST -name "Component_Name"
  #Adding Page
  set Page_0 [ipgui::add_page $IPINST -name "Page 0"]
  ipgui::add_param $IPINST -name "COEFFICIENT_FILE" -parent ${Page_0}
  ipgui::add_param $IPINST -name "WORKSPACE_TILES" -parent ${Page_0}


}

proc update_PARAM_VALUE.COEFFICIENT_FILE { PARAM_VALUE.COEFFICIENT_FILE } {
	# Procedure called to update COEFFICIENT_FILE when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.COEFFICIENT_FILE { PARAM_VALUE.COEFFICIENT_FILE } {
	# Procedure called to validate COEFFICIENT_FILE
	return true
}

proc update_PARAM_VALUE.WORKSPACE_TILES { PARAM_VALUE.WORKSPACE_TILES } {
	# Procedure called to update WORKSPACE_TILES when any of the dependent parameters in the arguments change
}

proc validate_PARAM_VALUE.WORKSPACE_TILES { PARAM_VALUE.WORKSPACE_TILES } {
	# Procedure called to validate WORKSPACE_TILES
	return true
}


proc update_MODELPARAM_VALUE.COEFFICIENT_FILE { MODELPARAM_VALUE.COEFFICIENT_FILE PARAM_VALUE.COEFFICIENT_FILE } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.COEFFICIENT_FILE}] ${MODELPARAM_VALUE.COEFFICIENT_FILE}
}

proc update_MODELPARAM_VALUE.WORKSPACE_TILES { MODELPARAM_VALUE.WORKSPACE_TILES PARAM_VALUE.WORKSPACE_TILES } {
	# Procedure called to set VHDL generic/Verilog parameter value(s) based on TCL parameter value
	set_property value [get_property value ${PARAM_VALUE.WORKSPACE_TILES}] ${MODELPARAM_VALUE.WORKSPACE_TILES}
}

