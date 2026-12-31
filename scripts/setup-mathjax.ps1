# Cairn UI R4.4 MathJax 4 development environment setup.
# Installs the pinned lockfile into tools/mathjax/node_modules without
# modifying the system Node.js installation or installing global npm packages.
param(
  [switch]$Force
)

$ErrorActionPreference = "Stop"

function Fail([string]$Message) {
  Write-Host "MATHJAX_SETUP FAIL: $Message" -ForegroundColor Red
  exit 1
}

$root = Split-Path -Parent $PSScriptRoot
$toolDir = Join-Path $root "tools\mathjax"
$packageJson = Join-Path $toolDir "package.json"
$lockFile = Join-Path $toolDir "package-lock.json"
$worker = Join-Path $toolDir "worker.mjs"
$smoke = Join-Path $toolDir "smoke.mjs"

if (-not (Test-Path $packageJson)) { Fail "missing $packageJson" }
if (-not (Test-Path $lockFile)) { Fail "missing lockfile $lockFile" }
if (-not (Test-Path $worker)) { Fail "missing worker $worker" }
if (-not (Test-Path $smoke)) { Fail "missing smoke script $smoke" }

$nodeCmd = Get-Command node.exe -ErrorAction SilentlyContinue
if (-not $nodeCmd) { $nodeCmd = Get-Command node -ErrorAction SilentlyContinue }
if (-not $nodeCmd) {
  Fail "Node.js not found in PATH. Install Node.js 20+ or set CAIRN_NODE."
}
$nodePath = $nodeCmd.Source
$nodeVersion = (& $nodePath --version) 2>&1
if ($LASTEXITCODE -ne 0) { Fail "failed to run node --version: $nodeVersion" }
$nodeVersion = "$nodeVersion".Trim()
if ($nodeVersion -notmatch '^v(\d+)\.(\d+)\.(\d+)') {
  Fail "unrecognized Node.js version: $nodeVersion"
}
$major = [int]$Matches[1]
if ($major -lt 20) {
  Fail "Node.js 20+ required for MathJax 4 worker, found $nodeVersion"
}

$npmCmd = Get-Command npm.cmd -ErrorAction SilentlyContinue
if (-not $npmCmd) { $npmCmd = Get-Command npm -ErrorAction SilentlyContinue }
if (-not $npmCmd) {
  # nvm4w installs npm as node_modules/npm/bin/npm-cli.js next to node.exe.
  $nodeDir = Split-Path -Parent $nodePath
  $npmCli = Join-Path $nodeDir "node_modules\npm\bin\npm-cli.js"
  if (Test-Path $npmCli) {
    $npmPath = $nodePath
    $npmPrefix = @($npmCli)
  } else {
    Fail "npm not found in PATH and npm-cli.js not found next to node.exe."
  }
} else {
  $npmPath = $npmCmd.Source
  $npmPrefix = @()
}

$nodeModules = Join-Path $toolDir "node_modules"
if ($Force -and (Test-Path $nodeModules)) {
  Remove-Item -Recurse -Force $nodeModules
}

if (-not (Test-Path (Join-Path $nodeModules "mathjax\package.json"))) {
  Write-Host "Installing pinned MathJax dependencies with npm ci in $toolDir ..."
  Push-Location $toolDir
  try {
    if ($npmPrefix.Count -gt 0) {
      & $npmPath @($npmPrefix[0]) ci --no-audit --no-fund
    } else {
      & $npmPath ci --no-audit --no-fund
    }
    if ($LASTEXITCODE -ne 0) { Fail "npm ci failed with exit code $LASTEXITCODE" }
  } finally {
    Pop-Location
  }
} else {
  Write-Host "node_modules already present; verifying lockfile via smoke test (use -Force to reinstall)."
}

$mathjaxPkg = Join-Path $nodeModules "mathjax\package.json"
$fontPkg = Join-Path $nodeModules "@mathjax\mathjax-newcm-font\svg.js"
if (-not (Test-Path $mathjaxPkg)) { Fail "mathjax package missing at $mathjaxPkg" }
if (-not (Test-Path $fontPkg)) { Fail "New Computer Modern SVG font resource missing at $fontPkg" }

$mathjaxVersion = (& $nodePath -e "console.log(require(process.argv[1]).version)" $mathjaxPkg) 2>&1
if ($LASTEXITCODE -ne 0) { Fail "failed to read MathJax version: $mathjaxVersion" }
$mathjaxVersion = "$mathjaxVersion".Trim()
if ($mathjaxVersion -notmatch '^4\.') { Fail "expected MathJax 4.x, found $mathjaxVersion" }

Write-Host "Running minimal TeX -> SVG validation ..."
& $nodePath $smoke --no-fixtures
if ($LASTEXITCODE -ne 0) { Fail "smoke.mjs failed with exit code $LASTEXITCODE" }

Write-Host "MATHJAX_SETUP PASS node=$nodeVersion nodePath=$nodePath npm=$npmPath mathjax=$mathjaxVersion toolDir=$toolDir"
Write-Host "Font: New Computer Modern (@mathjax/mathjax-newcm-font) at $fontPkg"
exit 0
