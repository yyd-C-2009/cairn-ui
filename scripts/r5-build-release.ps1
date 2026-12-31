# R5 Release build for the new cairn-measure native app. Prints the exe path.
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root "apps\cairn-measure"
Push-Location $app
try {
  & moon build --target native --release .
  if ($LASTEXITCODE -ne 0) { throw "moon build --target native --release . failed" }
} finally {
  Pop-Location
}
$exe = Join-Path $app "_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe"
if (!(Test-Path $exe)) { throw "release exe missing: $exe" }
Write-Host "R5_RELEASE_EXE=$exe"
