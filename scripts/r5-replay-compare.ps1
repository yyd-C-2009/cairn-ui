# R5 E12 replay: run example documents (and edited trajectory copies) through
# the new desktop app headless replay and compare raw kernel output against
# the browser kernel bundle. Requires cairn-measure kernel.js + examples.
param(
  [string]$AppExe = "",
  [string]$MeasureRepo = ""
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if ($AppExe -eq "") {
  $AppExe = Join-Path $root "apps\cairn-measure\_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe"
}
if ($MeasureRepo -eq "") {
  $MeasureRepo = Resolve-Path (Join-Path $root "..\..\cairn-measure")
}
if (!(Test-Path $AppExe)) { throw "release exe missing: $AppExe (run scripts/r5-build-release.ps1 first)" }
$examples = Join-Path $MeasureRepo "examples"
$tmp = Join-Path $env:TEMP "cairn-r5-replay-trajectory"
New-Item -ItemType Directory -Force $tmp | Out-Null

# Operation trajectory: open a real file, edit a variable, save a copy.
& $AppExe --hidden --isolated --open (Join-Path $examples "pendulum.cmeasure") `
  --set "c_t1a" "t1a = 24.30 ± 0.10 s" `
  --save-as (Join-Path $tmp "pendulum-edited.cmeasure") --quit-ms 900 | Out-Null
if ($LASTEXITCODE -ne 0) { throw "pendulum edit trajectory failed" }
& $AppExe --hidden --isolated --open (Join-Path $examples "demo.cmeasure") `
  --set "c_y" "y = {0,1.2,3.9,_,16.2}" `
  --save-as (Join-Path $tmp "demo-edited.cmeasure") --quit-ms 900 | Out-Null
if ($LASTEXITCODE -ne 0) { throw "demo edit trajectory failed" }

$docs = @(
  "demo.cmeasure", "pendulum.cmeasure", "poles.cmeasure", "fitnl.cmeasure",
  "nist-misra1a.cmeasure", "r31-data.cmeasure", "r33-spectra.cmeasure",
  "r40-data.cmeasure", "r41-functions.cmeasure", "r42-for-loop.cmeasure",
  "bindings.cmeasure", "t2-axis.cmeasure", "web-tour.cmeasure"
) | ForEach-Object { Join-Path $examples $_ }
$docs += Join-Path $tmp "pendulum-edited.cmeasure"
$docs += Join-Path $tmp "demo-edited.cmeasure"
$env:CAIRN_R5_EXE = $AppExe
$env:CAIRN_MEASURE_REPO = $MeasureRepo
& node (Join-Path $PSScriptRoot "r5-replay-compare.mjs") @docs
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
