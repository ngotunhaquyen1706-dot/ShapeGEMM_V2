param(
    [ValidateRange(1,64)][int]$WorkspaceTiles = 64,
    [switch]$Large,
    [switch]$Dense,
    [switch]$Directed,
    [switch]$Recovery,
    [switch]$PredictorRegression,
    [switch]$PredictorOnly,
    [switch]$FullPrimitiveSimulation,
    [string]$VivadoBin = 'C:\VIVADO\Vivado\2022.2\bin',
    [string]$BuildRoot,
    [string]$PredictorVectors = "$PSScriptRoot/predictor_vectors.dat"
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$legacy = "$root/GEMM_final_DSP/GEMM_final_DSP.srcs/sources_1/imports/src"
$localDeps = "$legacy/verification/python_deps"
$shape = "$root/ShapeGEMM_V2"
if (!$BuildRoot) { $BuildRoot = "$shape/fix_after_review/build" }
$build = "$BuildRoot/sim-$WorkspaceTiles"
if ($Dense) { $build += '-dense' }
if ($Directed) { $build += '-directed' }
if ($Recovery) { $build += '-recovery' }
if ($PredictorOnly) { $build = "$BuildRoot/predictor-regression" }
New-Item -ItemType Directory -Force "$build/ShapeGEMM_V2/sim" | Out-Null
Copy-Item "$PSScriptRoot/coefficients_test.mem" "$build/ShapeGEMM_V2/sim"
Copy-Item $PredictorVectors "$build/ShapeGEMM_V2/sim/predictor_vectors.dat"
$oldPythonPath = $env:PYTHONPATH

function Run-Native($program, [string[]]$arguments) {
    & $program @arguments
    if ($LASTEXITCODE -ne 0) { throw "$program failed ($LASTEXITCODE)" }
}

function Run-Snapshot($name, [string[]]$options, $marker) {
    Run-Native "$VivadoBin/xsim.bat" (@($name, '-runall', '-log', "$name.log") + $options)
    $log = Get-Content "$name.log" -Raw
    if ($log -match 'Fatal:|ERROR:' -or $log -notmatch $marker) { throw "$name failed, see $build/$name.log" }
}

Push-Location $build
try {
    $rtl = @(Get-ChildItem "$shape/rtl/*.sv" | ForEach-Object FullName)
    if (!$PredictorOnly) {
        if (Test-Path $localDeps) {
            $env:PYTHONPATH = if ($oldPythonPath) { "$localDeps;$oldPythonPath" } else { $localDeps }
        }
        $vectorArgs = @("$PSScriptRoot/generate_system_vectors.py", 'vectors.dat', '--workspace', "$WorkspaceTiles")
        if ($Large) { $vectorArgs += '--large' }
        if ($Dense) { $vectorArgs += '--dense' }
        if ($Directed) { $vectorArgs += '--directed' }
        if ($Recovery) { $vectorArgs += '--recovery' }
        Run-Native python $vectorArgs
        $legacyRtl = @('PE.v','PE_row.v','PE_array.v','Gemm_compute_core.v' | ForEach-Object { "$legacy/$_" })
        $libs = @('-L','unisims_ver')
        if (!$FullPrimitiveSimulation) {
            Run-Native "$VivadoBin/xvlog.bat" @('--sv','--work','fast_dsp',"$legacy/verification/dsp_mac_fast.v")
            $libs = @('-L','fast_dsp') + $libs
        }
        Run-Native "$VivadoBin/xvlog.bat" (@('--sv') + $rtl + $legacyRtl +
            @("$PSScriptRoot/tb_shapegemm_v2.sv","$VivadoBin/../data/verilog/src/glbl.v"))
        ('tb_shapegemm_v2 work.glbl -generic_top "WORKSPACE_TILES={0}" -s shapegemm_system {1}' -f
            $WorkspaceTiles, ($libs -join ' ')) | Set-Content system-elab.args -Encoding ASCII
        Run-Native "$VivadoBin/xelab.bat" @('-f','system-elab.args')
        'shapegemm_system -runall -log shapegemm_system.log -testplusarg VECTORS=vectors.dat' |
            Set-Content system-sim.args -Encoding ASCII
        Run-Native "$VivadoBin/xsim.bat" @('-f','system-sim.args')
        $systemLog = Get-Content shapegemm_system.log -Raw
        if ($systemLog -match 'Fatal:|ERROR:' -or $systemLog -notmatch 'SHAPEGEMM SYSTEM PASS') {
            throw "System test failed, see $build/shapegemm_system.log"
        }
    }
    if ($PredictorRegression -or $PredictorOnly) {
        $tests = Get-ChildItem "$PSScriptRoot/tb_*.sv" | Where-Object BaseName -ne 'tb_shapegemm_v2'
        $testSources = @($tests | ForEach-Object FullName)
        if ($PredictorOnly) { $testSources = $rtl + $testSources }
        Run-Native "$VivadoBin/xvlog.bat" (@('--sv') + $testSources)
        foreach ($test in $tests) {
            $name = $test.BaseName
            Run-Native "$VivadoBin/xelab.bat" @($name,'-s',$name)
            Run-Snapshot $name @() 'PASS'
        }
    }
} finally {
    Pop-Location
    $env:PYTHONPATH = $oldPythonPath
}
