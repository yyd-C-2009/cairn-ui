# R5 real-application load benchmark for the new cairn-measure native app.
# Each scenario launches the Release app in isolated hidden-window automation
# mode, waits for the automatic dump marker (visible result ready) and records
# launch-to-result wall time, total process lifetime, peak working set, rendered
# frames and compute serial from the JSON dump. Repeats produce P50/P95/P99.
param(
  [string]$AppExe = "",
  [int]$Repeats = 5,
  [int]$QuitMs = 1600,
  [string]$OutDir = "_build/r5-app-bench"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if ($AppExe -eq "") {
  $AppExe = Join-Path $root "apps\cairn-measure\_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe"
}
if (!(Test-Path $AppExe)) { throw "release exe missing: $AppExe (run scripts/r5-build-release.ps1 first)" }
$outAbs = if ([System.IO.Path]::IsPathRooted($OutDir)) { $OutDir } else { Join-Path $root $OutDir }
New-Item -ItemType Directory -Force -Path $outAbs | Out-Null
$measure = Resolve-Path (Join-Path $root "..\..\cairn-measure")
$examples = Join-Path $measure "examples"
$tmp = Join-Path $env:TEMP "cairn-r5-app-bench"
if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
New-Item -ItemType Directory -Force $tmp | Out-Null

# Batch formula workload (24 distinct display formulas in one document).
$formulaCells = @()
for ($k = 1; $k -le 24; $k++) {
  $tex = "E_{$k}=\\frac{x^{$k}}{2}+\\sqrt{a_{$k}}"
  $formulaCells += ("{""id"":""f$k"",""kind"":""formula"",""source"":""$tex""}")
}
$formulaDoc = Join-Path $tmp "formula-batch.cmeasure"
Set-Content -Path $formulaDoc -Encoding UTF8 -Value ("{""schema"":1,""language"":""0.1"",""id"":""formula-bench"",""cells"":[" + ($formulaCells -join ",") + "]}")

function Quote-Arg([string]$a) {
  if ($a -match '[\s"]') { return '"' + $a.Replace('"', '\"') + '"' }
  return $a
}

function Invoke-AppRun([string[]]$AppArgs, [string]$dumpPath, [string]$logPath) {
  if (Test-Path $dumpPath) { Remove-Item -Force $dumpPath }
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $AppExe
  $psi.Arguments = (($AppArgs | ForEach-Object { Quote-Arg $_ }) -join ' ')
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
  $proc = New-Object System.Diagnostics.Process
  $proc.StartInfo = $psi
  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  $null = $proc.Start()
  $outTask = $proc.StandardOutput.ReadToEndAsync()
  $errTask = $proc.StandardError.ReadToEndAsync()
  # stdout/stderr are block-buffered when redirected, so the automatic dump file
  # appearing on disk is the reliable "visible result ready" marker.
  $dumpMs = -1
  $peakBytes = 0
  while (-not $proc.HasExited) {
    try {
      $proc.Refresh()
      $pk = $proc.PeakWorkingSet64
      if ($pk -gt $peakBytes) { $peakBytes = $pk }
    } catch {}
    if ($dumpMs -lt 0 -and (Test-Path $dumpPath)) {
      try {
        if ((Get-Item $dumpPath).Length -gt 0) { $dumpMs = $sw.ElapsedMilliseconds }
      } catch {}
    }
    Start-Sleep -Milliseconds 5
  }
  $proc.WaitForExit()
  $totalMs = $sw.ElapsedMilliseconds
  if ($dumpMs -lt 0 -and (Test-Path $dumpPath)) { $dumpMs = $totalMs }
  try {
    $proc.Refresh()
    $pk = $proc.PeakWorkingSet64
    if ($pk -gt $peakBytes) { $peakBytes = $pk }
  } catch {}
  $peakMb = [math]::Round($peakBytes / 1MB, 2)
  $exit = $proc.ExitCode
  $outText = ""; $errText = ""
  try { $outText = $outTask.Result } catch {}
  try { $errText = $errTask.Result } catch {}
  Set-Content -Path $logPath -Encoding UTF8 -Value ($outText + "`n" + $errText)
  $d = $null
  if (Test-Path $dumpPath) {
    try { $d = Get-Content -Raw -Encoding UTF8 $dumpPath | ConvertFrom-Json } catch {}
  }
  return [pscustomobject]@{
    ExitCode = $exit
    StartedMs = -1
    OpenMs = -1
    DumpMs = $dumpMs
    TotalMs = $totalMs
    PeakMb = $peakMb
    Frames = if ($d) { $d.frames } else { -1 }
    ComputeSerial = if ($d) { $d.compute_serial } else { -1 }
    Status = if ($d) { $d.status } else { "" }
    MathRequests = if ($d) { $d.math_worker_requests } else { -1 }
  }
}

function Get-Percentile($values, [double]$p) {
  $s = @($values | Sort-Object)
  if ($s.Count -eq 0) { return 0 }
  $idx = [math]::Ceiling($p * $s.Count) - 1
  if ($idx -lt 0) { $idx = 0 }
  if ($idx -ge $s.Count) { $idx = $s.Count - 1 }
  return $s[$idx]
}

$pend = Join-Path $examples "pendulum.cmeasure"
$tour = Join-Path $examples "web-tour.cmeasure"
$r31 = Join-Path $examples "r31-data.cmeasure"
$nist = Join-Path $examples "nist-misra1a.cmeasure"
$spec = Join-Path $examples "r33-spectra.cmeasure"

$scrollCmds = @()
for ($k = 1; $k -le 14; $k++) {
  $scrollCmds += "--cmd-at"
  $scrollCmds += [string]($k * 100)
  $scrollCmds += "scroll:6"
}

$scenarios = @(
  @{ Name = "open-edit-pendulum"; Doc = "pendulum.cmeasure"; Args = @("--hidden", "--isolated", "--open", $pend, "--set", "c_t1a", "t1a = 24.30 ± 0.10 s") },
  @{ Name = "long-doc-webtour"; Doc = "web-tour.cmeasure"; Args = @("--hidden", "--isolated", "--open", $tour) },
  @{ Name = "scroll-webtour"; Doc = "web-tour.cmeasure"; Args = (@("--hidden", "--isolated", "--open", $tour) + $scrollCmds) },
  @{ Name = "chart-r31-data"; Doc = "r31-data.cmeasure"; Args = @("--hidden", "--isolated", "--open", $r31) },
  @{ Name = "formula-batch-24"; Doc = "formula-batch.cmeasure"; Args = @("--hidden", "--isolated", "--open", $formulaDoc) },
  @{ Name = "fit-nist-misra1a"; Doc = "nist-misra1a.cmeasure"; Args = @("--hidden", "--isolated", "--open", $nist) },
  @{ Name = "fit-spectrum-r33"; Doc = "r33-spectra.cmeasure"; Args = @("--hidden", "--isolated", "--open", $spec) },
  @{ Name = "open-pendulum-async"; Doc = "pendulum.cmeasure"; Args = @("--hidden", "--isolated", "--async-compute", "--open", $pend) }
)

$rows = New-Object System.Collections.Generic.List[object]
$summaries = @()
foreach ($sc in $scenarios) {
  $dumpTimes = @(); $peaks = @(); $frames = @(); $totals = @()
  for ($r = 1; $r -le $Repeats; $r++) {
    $dumpPath = Join-Path $tmp ("dump-" + $sc.Name + "-" + $r + ".json")
    $logPath = Join-Path $outAbs ("run-" + $sc.Name + "-r" + $r + ".log")
    $argsList = @($sc.Args) + @("--dump", $dumpPath, "--quit-ms", [string]$QuitMs)
    $res = Invoke-AppRun $argsList $dumpPath $logPath
    if ($res.ExitCode -ne 0) { throw "$($sc.Name) run $r exited $($res.ExitCode)" }
    if ($res.DumpMs -lt 0) { throw "$($sc.Name) run $r missing R5_AUTO_DUMP_OK" }
    $row = [pscustomobject]@{
      scenario = $sc.Name
      doc = $sc.Doc
      run = $r
      launch_to_result_ms = $res.DumpMs
      open_ok_ms = $res.OpenMs
      started_ms = $res.StartedMs
      total_process_ms = $res.TotalMs
      peak_working_set_mb = $res.PeakMb
      frames = $res.Frames
      compute_serial = $res.ComputeSerial
      math_requests = $res.MathRequests
      status = $res.Status
    }
    $rows.Add($row)
    $dumpTimes += $res.DumpMs
    $peaks += $res.PeakMb
    $frames += $res.Frames
    $totals += $res.TotalMs
  }
  $summary = [pscustomobject]@{
    scenario = $sc.Name
    doc = $sc.Doc
    repeats = $Repeats
    launch_to_result_p50_ms = Get-Percentile $dumpTimes 0.50
    launch_to_result_p95_ms = Get-Percentile $dumpTimes 0.95
    launch_to_result_p99_ms = Get-Percentile $dumpTimes 0.99
    total_process_p50_ms = Get-Percentile $totals 0.50
    peak_working_set_p50_mb = Get-Percentile $peaks 0.50
    peak_working_set_max_mb = Get-Percentile $peaks 1.0
    frames_p50 = Get-Percentile $frames 0.50
  }
  $summaries += $summary
  Write-Host ("R5_APP_BENCH " + ($summary | ConvertTo-Json -Compress))
}
$rows | Export-Csv -Path (Join-Path $outAbs "r5-app-bench-runs.csv") -NoTypeInformation -Encoding UTF8
$summaries | ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $outAbs "r5-app-bench-summary.json") -Encoding UTF8
Write-Host ("R5_APP_BENCH_OK repeats=$Repeats out=" + $outAbs)
