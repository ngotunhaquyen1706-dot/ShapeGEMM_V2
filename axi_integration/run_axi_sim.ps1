param(
    [string]$Vectors,
    [ValidateRange(1,64)][int]$WorkspaceTiles = 64,
    [switch]$Smoke,
    [string]$VivadoBin = 'C:/VIVADO/Vivado/2022.2/bin'
)
$ErrorActionPreference = 'Stop'
$shape = (Resolve-Path "$PSScriptRoot/..").Path
if (!$Vectors) { $Vectors = "$shape/fix_after_review/pipeline_optimization/build/sim-64/vectors.dat" }
$Vectors = (Resolve-Path $Vectors).Path
$legacy = "$shape/../GEMM_final_DSP/GEMM_final_DSP.srcs/sources_1/imports/src"
$build = "$PSScriptRoot/build/sim-$WorkspaceTiles-$([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff'))"
New-Item -ItemType Directory $build -Force | Out-Null
Copy-Item $Vectors "$build/vectors.dat"
Copy-Item "$shape/sim/coefficients_test.mem" $build
function Run-Native($tool, [string[]]$arguments) {
    & "$VivadoBin/$tool.bat" @arguments
    if ($LASTEXITCODE -ne 0) { throw "$tool failed ($LASTEXITCODE) in $build" }
}
Push-Location $build
try {
    $rtl = @(Get-ChildItem "$shape/rtl/*.sv" | ForEach-Object FullName)
    $legacyRtl = @('PE.v','PE_row.v','PE_array.v','Gemm_compute_core.v' | ForEach-Object { "$legacy/$_" })
    Run-Native xvlog @('--sv','--work','fast_dsp',"$legacy/verification/dsp_mac_fast.v")
    Run-Native xvlog (@('--sv') + $rtl + $legacyRtl +
        @("$PSScriptRoot/shapegemm_v2_axi_top.sv","$PSScriptRoot/tb_shapegemm_v2_axi.sv",
          "$VivadoBin/../data/verilog/src/glbl.v"))
    "tb_shapegemm_v2_axi work.glbl -generic_top `"WORKSPACE_TILES=$WorkspaceTiles`" -s shapegemm_axi -L fast_dsp -L unisims_ver" |
        Set-Content elab.args -Encoding ASCII
    Run-Native xelab @('-f','elab.args')
    $simArgs = 'shapegemm_axi -runall -log shapegemm_axi.log -testplusarg VECTORS=vectors.dat'
    if ($Smoke) { $simArgs += ' -testplusarg SMOKE' }
    $simArgs | Set-Content sim.args -Encoding ASCII
    Run-Native xsim @('-f','sim.args')
    $log = Get-Content shapegemm_axi.log -Raw
    if ($log -match 'Fatal:|ERROR:' -or $log -notmatch 'SHAPEGEMM AXI PASS') { throw "AXI test failed in $build" }
} finally {
    Pop-Location
}
