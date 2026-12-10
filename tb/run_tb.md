**AT TCL CONSOLE**
1. Set Workspace = 64

set_property generic {WORKSPACE_TILES=64} [get_filesets sim_1]

3. Set vectors.dat file


set_property -name xsim.simulate.xsim.more_options -value {-testplusarg VECTORS=D:/GEMM/GEMM_final_DSP/ShapeGEMM_V2/fix_after_review/build/sim-64/vectors.dat} -objects [get_filesets sim_1]

5. run simulation

launch_simulation
run all 
