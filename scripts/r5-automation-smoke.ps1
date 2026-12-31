# R5 automated smoke for the new native app (isolated provider, hidden window).
# Covers: open/edit/compute/save/reopen, MathJax engine/fallback/theme cache,
# formula inline/display/error, import preview/mapping/persist, chart exports,
# async kernel worker, and small-window layout collapse.
param(
  [string]$AppExe = ""
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if ($AppExe -eq "") {
  $AppExe = Join-Path $root "apps\cairn-measure\_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe"
}
if (!(Test-Path $AppExe)) { throw "release exe missing: $AppExe" }
$measure = Resolve-Path (Join-Path $root "..\..\cairn-measure")
$tmp = Join-Path $env:TEMP "cairn-r5-smoke"
if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
New-Item -ItemType Directory -Force $tmp | Out-Null

function Invoke-App([string[]]$appArgs, [string]$tag) {
  $out = & $AppExe @appArgs 2>&1 | Out-String
  $code = $LASTEXITCODE
  Set-Content -Path (Join-Path $tmp "$tag.log") -Value $out -Encoding UTF8
  if ($code -ne 0) { throw "$tag failed exit=$code : $out" }
  return $out
}
function Assert-Contains([string]$text, [string]$needle, [string]$tag) {
  if (!$text.Contains($needle)) { throw "$tag missing '$needle'" }
}
function Assert-FileContains([string]$path, [string]$needle, [string]$tag) {
  if (!(Test-Path $path)) { throw "$tag missing file $path" }
  Assert-Contains (Get-Content -Raw -Encoding UTF8 $path) $needle $tag
}

# 1) Open real file -> edit variable -> compute -> save copy -> reopen.
$pend = Join-Path $measure "examples\pendulum.cmeasure"
$edited = Join-Path $tmp "pendulum-edited.cmeasure"
$dump = Join-Path $tmp "pendulum-dump.json"
$out = Invoke-App @("--hidden","--isolated","--open",$pend,"--set","c_t1a","t1a = 24.30 ± 0.10 s",
  "--save-as",$edited,"--dump",$dump,"--quit-ms","1200") "pendulum"
Assert-Contains $out "R5_OPEN_OK" "pendulum"
Assert-Contains $out "R5_AUTO_SAVE_OK" "pendulum"
Assert-FileContains $dump '"math_engine_ok":true' "pendulum dump"
Assert-FileContains $dump '"dirty":false' "pendulum dump"
Assert-FileContains $edited 't1a = 24.30 ± 0.10 s' "pendulum saved doc"
Assert-FileContains $dump '"id":"c_t1a","kind":"code","source":"t1a = 24.30 ± 0.10 s"' "pendulum dump"
Assert-FileContains $dump '"result":"(24.30 ± 0.10) s"' "pendulum dump computed"

# 2) Formula block: inline + display TeX, invalid TeX retains old preview.
$formulaDoc = Join-Path $tmp "formula.cmeasure"
@'
{"schema":1,"language":"0.1","id":"formula-smoke","cells":[
 {"id":"f1","kind":"formula","source":"y=\\frac{x^2}{a_n}"},
 {"id":"f2","kind":"formula","source":"$a^2+b^2=c^2$"},
 {"id":"f3","kind":"formula","source":"\\frac{1}{"}
]}
'@ | Set-Content -Path $formulaDoc -Encoding UTF8
$fdump = Join-Path $tmp "formula-dump.json"
$fout = Invoke-App @("--hidden","--isolated","--open",$formulaDoc,"--dump",$fdump,"--quit-ms","1600") "formula"
Assert-FileContains $fdump '"formula_ok":true' "formula"
Assert-FileContains $fdump '"formula_display":false' "formula"
Assert-FileContains $fdump '"formula_error":"TEX_PARSE_ERROR' "formula"
$themeDump = Join-Path $tmp "formula-theme-dump.json"
Invoke-App @("--hidden","--isolated","--open",$formulaDoc,"--cmd-at","150","theme",
  "--dump",$themeDump,"--quit-ms","1600") "formula-theme" | Out-Null
$baseReq = (Get-Content -Raw -Encoding UTF8 $fdump | ConvertFrom-Json).math_worker_requests
$themeObj = Get-Content -Raw -Encoding UTF8 $themeDump | ConvertFrom-Json
if ($themeObj.math_worker_requests -ne $baseReq) { throw "theme switch re-requested MathJax worker" }
if ($themeObj.dark -ne $true) { throw "theme switch did not toggle dark" }

# 3) Worker startup failure must report explicit fallback, never MathJax pass.
$badWorker = Join-Path $tmp "invalid-worker.mjs"
Set-Content -Path $badWorker -Value "process.exit(1);" -Encoding UTF8
$fdump2 = Join-Path $tmp "formula-fallback-dump.json"
$oldWorker = $env:CAIRN_MATHJAX_WORKER
$oldNode = $env:CAIRN_NODE
$env:CAIRN_MATHJAX_WORKER = $badWorker
$env:CAIRN_NODE = "Z:\nonexistent-node\node.exe"
try {
  $fb = Invoke-App @("--hidden","--isolated","--open",$formulaDoc,"--dump",$fdump2,"--quit-ms","1600") "formula-fallback"
} finally {
  $env:CAIRN_MATHJAX_WORKER = $oldWorker
  $env:CAIRN_NODE = $oldNode
}
Assert-Contains $fb "fallback=true" "fallback"
Assert-FileContains $fdump2 '"math_engine_ok":false' "fallback dump"
Assert-FileContains $fdump2 '"math_fallback":true' "fallback dump"

# 4) CSV/TSV import through kernel preview + mapping + dataset persistence.
$csv = Join-Path $tmp "data.csv"
@"
time [s],signal,sigma,note
1,2.5,0.05,ok
2,NA,0.06,"a, b"
3,3.5,0.07,ok
"@ | Set-Content -Path $csv -Encoding UTF8
$importDoc = Join-Path $tmp "import-doc.cmeasure"
@'
{"schema":1,"language":"0.1","id":"import-smoke","cells":[
 {"id":"c_ds","source":"ds = dataset[\"data\"]"},
 {"id":"c_y","source":"y = col[ds, \"y\"]"}
]}
'@ | Set-Content -Path $importDoc -Encoding UTF8
$importDump = Join-Path $tmp "import-dump.json"
$savedImport = Join-Path $tmp "import-saved.cmeasure"
$iout = Invoke-App @("--hidden","--isolated","--open",$importDoc,"--import",$csv,
  "--cmd","import:name:1:y","--cmd","import:error:2:y","--cmd","import_apply",
  "--save-as",$savedImport,"--dump",$importDump,"--quit-ms","1200") "import"
Assert-FileContains $importDump '"import_kernel":true' "import"
Assert-FileContains $savedImport '"errorOf":"y"' "import saved"

# 5) Charts: real demo scatter/fit exports SVG/TikZ/report.
$demo = Join-Path $measure "examples\demo.cmeasure"
$svg = Join-Path $tmp "demo.svg"
$tikz = Join-Path $tmp "demo-tikz.tex"
$rep = Join-Path $tmp "demo-report.tex"
$cout = Invoke-App @("--hidden","--isolated","--open",$demo,
  "--export-svg",$svg,"--export-tikz",$tikz,"--export-report",$rep,"--quit-ms","900") "charts"
Assert-Contains $cout "R5_EXPORT_SVG_OK" "charts"
Assert-FileContains $svg "<svg" "svg export"
Assert-FileContains $tikz "\begin{tikzpicture}" "tikz export"
Assert-FileContains $rep "\begin{document}" "report export"

# 6) Background kernel worker + small window collapse.
$asyncDump = Join-Path $tmp "async-dump.json"
$smallDump = Join-Path $tmp "small-dump.json"
Invoke-App @("--hidden","--isolated","--async-compute","--open",$pend,
  "--dump",$asyncDump,"--quit-ms","2000") "async" | Out-Null
Assert-FileContains $asyncDump '"async_compute":true' "async"
Assert-FileContains $asyncDump '"compute_active":false' "async"
Invoke-App @("--hidden","--isolated","--open",$pend,"--resize","460","360",
  "--dump",$smallDump,"--quit-ms","900") "small" | Out-Null
$smallObj = Get-Content -Raw -Encoding UTF8 $smallDump | ConvertFrom-Json
if ($smallObj.width -ne 460 -or $smallObj.sidebar_w -ne 0 -or $smallObj.content_h -le 0) {
  throw "small window layout did not collapse sidebar / keep content"
}
Write-Host "R5_AUTOMATION_SMOKE_OK"
