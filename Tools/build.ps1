param(
    [ValidateSet('Win32', 'Win64')]
    [string]$Platform = 'Win32',
    [switch]$RunTests,
    [switch]$LocalFixtures
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
$compilerName = if ($Platform -eq 'Win32') { 'dcc32' } else { 'dcc64' }
$compiler = Get-Command $compilerName -ErrorAction Stop
$radRoot = Split-Path (Split-Path $compiler.Source -Parent) -Parent
$buildOutput = Join-Path $projectRoot "Output\Build\$Platform"
New-Item -ItemType Directory -Force -Path $buildOutput | Out-Null

Push-Location (Join-Path $projectRoot 'Source')
try {
    foreach ($project in @('ExtraerSysmac.dpr', 'ExtraerSysmacGUI.dpr')) {
        # Compilacion independiente del IDE, con comprobaciones de rango y overflow.
        & $compiler.Source '-B' '-Q' '-NSSystem;Winapi;Vcl' "-U$radRoot\lib\$($Platform.ToLowerInvariant())\release" "-E$buildOutput" "-N0$buildOutput" '-$R+' '-$Q+' $project
        if ($LASTEXITCODE -ne 0) { throw "Fallo al compilar $project" }
    }
} finally {
    Pop-Location
}

if ($RunTests) {
    $previousExtractor = $env:EXTRACTOR_EXE
    $previousFixtures = $env:RUN_LOCAL_FIXTURES
    try {
        $env:EXTRACTOR_EXE = Join-Path $buildOutput 'ExtraerSysmac.exe'
        $env:RUN_LOCAL_FIXTURES = if ($LocalFixtures) { '1' } else { '0' }
        & python -m unittest discover -s (Join-Path $projectRoot 'Tests') -p 'test_*.py' -v
        if ($LASTEXITCODE -ne 0) { throw 'Fallaron las pruebas de regresion' }
    } finally {
        $env:EXTRACTOR_EXE = $previousExtractor
        $env:RUN_LOCAL_FIXTURES = $previousFixtures
    }
}
Write-Output "Ejecutables: $buildOutput"
