# R5 portable package layout (default under apps/cairn-measure/_build/r5-package).
# Copies the Release exe plus runtime resources the app resolves relative to
# the exe: language catalog and MathJax worker tree. Node.js itself is an
# installed system dependency (CAIRN_NODE can override) and is not bundled.
param(
  [string]$OutDir = "",
  [string]$AppExe = ""
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root "apps\cairn-measure"
if ($OutDir -eq "") {
  $OutDir = Join-Path $app "_build\r5-package\CairnMeasureR5"
}
$exe = if ($AppExe -ne "") {
  $AppExe
} else {
  Join-Path $app "_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe"
}
if (!(Test-Path $exe)) { throw "release exe missing: $exe (run scripts/r5-build-release.ps1 first)" }
if (Test-Path $OutDir) { Remove-Item -Recurse -Force $OutDir }
New-Item -ItemType Directory -Force $OutDir | Out-Null
Copy-Item $exe (Join-Path $OutDir "cairn-measure-app.exe")
$catalogSrc = Resolve-Path (Join-Path $root "..\..\cairn-measure\src\web\config\language-catalog.json")
$catalogDst = Join-Path $OutDir "cairn-measure\src\web\config"
New-Item -ItemType Directory -Force $catalogDst | Out-Null
Copy-Item $catalogSrc (Join-Path $catalogDst "language-catalog.json")
$workerSrc = Join-Path $root "tools\mathjax"
if (Test-Path $workerSrc) {
  $workerDst = Join-Path $OutDir "tools\mathjax"
  New-Item -ItemType Directory -Force $workerDst | Out-Null
  Copy-Item (Join-Path $workerSrc "worker.mjs") (Join-Path $workerDst "worker.mjs")
  if (Test-Path (Join-Path $workerSrc "package.json")) {
    Copy-Item (Join-Path $workerSrc "package.json") (Join-Path $workerDst "package.json")
  }
  if (Test-Path (Join-Path $workerSrc "node_modules")) {
    Copy-Item -Recurse (Join-Path $workerSrc "node_modules") (Join-Path $workerDst "node_modules")
  }
}
$measure = Join-Path $root "..\..\cairn-measure"
Copy-Item "$app\mathjax-demo.cmeasure","$app\Demo.cmd","$measure\examples\web-tour.cmeasure","$measure\LICENSE","$measure\SOURCES.md" $OutDir
Copy-Item "$workerSrc\THIRD_PARTY_NOTICES.md" $workerDst
New-Item "$OutDir\odr" -ItemType Directory -Force | Out-Null
Copy-Item "$measure\src\core\odr\*LICENSE","$measure\src\core\odr\THIRD_PARTY_NOTICES.md" "$OutDir\odr"
Write-Host "R5_PACKAGE_DIR=$OutDir"
Write-Host "R5_PACKAGE_EXE=$(Join-Path $OutDir 'cairn-measure-app.exe')"
