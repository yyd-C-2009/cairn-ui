# R5 reproducible checks: main repo + new cairn-measure app, native Debug/Release.
param(
  [ValidateSet("app-debug", "app-release", "main-debug", "main-release", "all")]
  [string]$Mode = "all"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$app = Join-Path $root "apps\cairn-measure"

function Invoke-Moon([string]$dir, [string[]]$moonArgs) {
  Write-Host "== moon $($moonArgs -join ' ') (in $dir)"
  Push-Location $dir
  try {
    & moon @moonArgs
    if ($LASTEXITCODE -ne 0) {
      throw "moon $($moonArgs -join ' ') failed with exit code $LASTEXITCODE"
    }
  } finally {
    Pop-Location
  }
}

function Check-App([bool]$release) {
  $extra = @()
  if ($release) { $extra += "--release" }
  Invoke-Moon $app (@("check", "--target", "native") + $extra + @("."))
  Invoke-Moon $app (@("build", "--target", "native") + $extra + @("."))
  Invoke-Moon $app (@("test", "--target", "native") + $extra + @("."))
}

function Check-Main([bool]$release) {
  $extra = @()
  if ($release) { $extra += "--release" }
  Invoke-Moon $root (@("check", "--target", "native") + $extra)
  Invoke-Moon $root (@("build", "--target", "native") + $extra)
  Invoke-Moon $root (@("test", "--target", "native") + $extra)
}

switch ($Mode) {
  "app-debug" { Check-App $false }
  "app-release" { Check-App $true }
  "main-debug" { Check-Main $false }
  "main-release" { Check-Main $true }
  "all" {
    Check-App $false
    Check-App $true
    Check-Main $false
    Check-Main $true
  }
}
Write-Host "R5_CHECK_OK $Mode"
