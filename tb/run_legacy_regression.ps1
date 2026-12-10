param(
    [switch]$Original,
    [string]$BuildRoot,
    [string]$VivadoBin = 'C:\VIVADO\Vivado\2022.2\bin'
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$project = "$root/GEMM_final_DSP/GEMM_final_DSP.srcs"
$source = "$project/sources_1/imports/src"
$build = if ($BuildRoot) { $BuildRoot } else { "$root/ShapeGEMM_V2/build/legacy-regression" }
$target = "$build/sources_1/imports/src"
New-Item -ItemType Directory -Force "$target/verification" | Out-Null
Copy-Item -Force "$source/*.v" $target
Get-ChildItem "$source/verification" -File |
    Where-Object Extension -in '.ps1','.sv','.v','.tcl','.py' |
    Copy-Item -Force -Destination "$target/verification"
New-Item -ItemType Directory -Force "$target/verification/baseline" | Out-Null
Copy-Item -Force "$source/verification/baseline/*.v" "$target/verification/baseline"
$oldPythonPath = $env:PYTHONPATH
try {
    $dependencies = "$source/verification/python_deps"
    if (Test-Path $dependencies) {
        $env:PYTHONPATH = if ($oldPythonPath) { "$dependencies;$oldPythonPath" } else { $dependencies }
    }
    if ($Original) {
        New-Item -ItemType Directory -Force "$build/sim_1/imports/sim" | Out-Null
        Copy-Item -Force "$project/sim_1/imports/sim/*.sv" "$build/sim_1/imports/sim"
        & "$target/verification/run_original_tests.ps1" -VivadoBin $VivadoBin
    } else {
        New-Item -ItemType Directory -Force "$target/verification/pre_mac" | Out-Null
        Copy-Item -Force "$source/verification/pre_mac/*.v" "$target/verification/pre_mac"
        foreach ($case in 0..6) {
            $fixture = "$source/verification/case$case/pre_mac.trace"
            if (Test-Path $fixture) {
                New-Item -ItemType Directory -Force "$target/verification/case$case" | Out-Null
                Copy-Item -Force $fixture "$target/verification/case$case"
            }
        }
        & "$target/verification/run_tests.ps1" -VivadoBin $VivadoBin
    }
} finally {
    $env:PYTHONPATH = $oldPythonPath
}
