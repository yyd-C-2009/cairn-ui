# R3 per-package acceptance check.
# Maps task ids (C01..C10, D01..D06) to semantic module directories, verifies
# required files, rejects same-round imports, runs native Debug and Release
# tests, requires non-zero executed test counts, and checks REPORT.md is present.
param(
  [string]$Package = 'ALL'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$map = [ordered]@{
  'C01' = 'modules/controls'
  'C02' = 'modules/containers'
  'C03' = 'modules/virtual_list'
  'C04' = 'modules/scrolling'
  'C05' = 'modules/text_buffer'
  'C06' = 'modules/editor'
  'C07' = 'modules/theme'
  'C08' = 'modules/charts'
  'C09' = 'modules/downsampling'
  'C10' = 'modules/math_layout'
  'D01' = 'modules/ime'
  'D02' = 'modules/system_services'
  'D03' = 'modules/accessibility'
  'D04' = 'modules/canvas'
  'D05' = 'modules/compositor'
  'D06' = 'modules/tracing'
}

$allPaths = @($map.Values)
if ($Package -eq 'ALL') {
  $selected = @($map.Keys)
} elseif ($map.Contains($Package)) {
  $selected = @($Package)
} else {
  Write-Host "CHECK R3 ERROR: unknown package '$Package'"
  exit 2
}

function Fail([string]$message) {
  Write-Host "CHECK R3 FAIL: $message"
  exit 1
}

foreach ($id in $selected) {
  $path = $map[$id]
  if (-not (Test-Path (Join-Path $root $path))) {
    Fail "$id missing directory $path"
  }
  foreach ($required in @('moon.pkg', 'REPORT.md')) {
    $f = Join-Path $root (Join-Path $path $required)
    if (-not (Test-Path $f)) {
      Fail "$id missing $path/$required"
    }
    if ((Get-Item $f).Length -le 0) {
      Fail "$id empty $path/$required"
    }
  }
  $tests = @(Get-ChildItem -Path (Join-Path $root $path) -Filter '*_test.mbt' -File -ErrorAction SilentlyContinue)
  if ($tests.Count -eq 0) {
    Fail "$id has no *_test.mbt file"
  }
  $mbtCount = @(Get-ChildItem -Path (Join-Path $root $path) -Filter '*.mbt' -File -ErrorAction SilentlyContinue).Count
  if ($mbtCount -le $tests.Count) {
    Fail "$id has no non-test source file"
  }
  $pkgText = Get-Content -Raw (Join-Path $root (Join-Path $path 'moon.pkg'))
  foreach ($other in $allPaths) {
    if ($other -ne $path -and $pkgText -match [regex]::Escape("cairn-ui/$other")) {
      Fail "$id imports same-round module $other"
    }
  }
  foreach ($mode in @('debug', 'release')) {
    $args = @('test', '--target', 'native')
    if ($mode -eq 'release') { $args += '--release' }
    $args += $path
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $output = & moon @args 2>&1
    $code = $LASTEXITCODE
    $ErrorActionPreference = $previousPreference
    $text = ($output | Out-String)
    if ($code -ne 0) {
      Write-Host $text
      Fail "$id $mode tests exited $code"
    }
    $match = [regex]::Match($text, 'Total tests: (\d+), passed: (\d+), failed: (\d+)')
    if (-not $match.Success) {
      Write-Host $text
      Fail "$id $mode test summary missing"
    }
    $total = [int]$match.Groups[1].Value
    $passed = [int]$match.Groups[2].Value
    $failed = [int]$match.Groups[3].Value
    if ($total -le 0 -or $passed -ne $total -or $failed -ne 0) {
      Write-Host $text
      Fail "$id $mode invalid test counts total=$total passed=$passed failed=$failed"
    }
    Write-Host "CHECK R3 $id $mode tests=$total passed=$passed"
  }
  Write-Host "CHECK R3 $id OK ($path)"
}

if ($Package -eq 'ALL') {
  Write-Host 'CHECK R3 ALL PACKAGES PASSED'
}
exit 0
