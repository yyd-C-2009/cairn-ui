# Cairn UI R4.4 MathJax 4 environment check (read-only; never installs).
$ErrorActionPreference = "Stop"

function Fail([string]$Message) {
  Write-Host "MATHJAX_CHECK FAIL: $Message" -ForegroundColor Red
  exit 1
}

$root = Split-Path -Parent $PSScriptRoot
$toolDir = Join-Path $root "tools\mathjax"
$lockFile = Join-Path $toolDir "package-lock.json"
$worker = Join-Path $toolDir "worker.mjs"
$smoke = Join-Path $toolDir "smoke.mjs"
$nodeModules = Join-Path $toolDir "node_modules"

$nodeCmd = Get-Command node.exe -ErrorAction SilentlyContinue
if (-not $nodeCmd) { $nodeCmd = Get-Command node -ErrorAction SilentlyContinue }
if (-not $nodeCmd) { Fail "Node.js not found in PATH (install Node.js 20+ or set CAIRN_NODE)" }
$nodePath = $nodeCmd.Source
$nodeVersion = "$((& $nodePath --version) 2>&1)".Trim()
if ($LASTEXITCODE -ne 0) { Fail "node --version failed: $nodeVersion" }
if ($nodeVersion -notmatch '^v(\d+)\.(\d+)\.(\d+)') { Fail "unrecognized Node version $nodeVersion" }
if ([int]$Matches[1] -lt 20) { Fail "Node.js 20+ required, found $nodeVersion" }

if (-not (Test-Path $lockFile)) { Fail "missing $lockFile" }
if (-not (Test-Path $worker)) { Fail "missing $worker" }
if (-not (Test-Path $smoke)) { Fail "missing $smoke" }

$mathjaxPkg = Join-Path $nodeModules "mathjax\package.json"
$fontPkg = Join-Path $nodeModules "@mathjax\mathjax-newcm-font\package.json"
$fontSvg = Join-Path $nodeModules "@mathjax\mathjax-newcm-font\svg.js"
if (-not (Test-Path $mathjaxPkg)) {
  Fail "MathJax dependency not installed at $mathjaxPkg; run scripts/setup-mathjax.ps1"
}
if (-not (Test-Path $fontPkg)) { Fail "New Computer Modern font package missing at $fontPkg" }
if (-not (Test-Path $fontSvg)) { Fail "New Computer Modern SVG font resource missing at $fontSvg" }

$mathjaxVersion = "$((& $nodePath -e "console.log(require(process.argv[1]).version)" $mathjaxPkg) 2>&1)".Trim()
if ($LASTEXITCODE -ne 0) { Fail "failed to read installed MathJax version: $mathjaxVersion" }
if ($mathjaxVersion -notmatch '^4\.') { Fail "expected MathJax 4.x, found $mathjaxVersion" }

$lockText = Get-Content -Raw $lockFile
if ($lockText -notmatch '"mathjax"\s*:\s*"4\.') { Fail "lockfile does not pin MathJax 4.x" }

Write-Host "Running minimal TeX -> SVG validation ..."
& $nodePath $smoke --no-fixtures
if ($LASTEXITCODE -ne 0) { Fail "smoke.mjs failed with exit code $LASTEXITCODE" }

Write-Host "MATHJAX_CHECK PASS node=$nodeVersion nodePath=$nodePath mathjax=$mathjaxVersion font=NewComputerModern lockfile=$lockFile toolDir=$toolDir"
exit 0
