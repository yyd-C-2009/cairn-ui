# Runs the release desktop example smoke script three consecutive times with a
# per-run timeout, verifying deterministic post-finalization queue accounting.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$exe = Join-Path $root '_build\native\release\build\examples\desktop\desktop.exe'
if (-not (Test-Path $exe)) {
  Write-Host 'SMOKE SCRIPT ERROR: build the release example first (moon build --target native --release examples/desktop)'
  exit 2
}

function Test-QueueFinalLine {
  param([string]$Line)
  $m = [regex]::Match($Line, '^SMOKE QUEUE_FINAL submitted=(\d+) completed=(\d+) frames=(\d+) replaced=(\d+) cancelled=(\d+) failed=(\d+) pending=(\d+) validation_errors=(\d+) timed_out=(true|false)$')
  if (-not $m.Success) { return $false }
  $submitted = [int]$m.Groups[1].Value
  $completed = [int]$m.Groups[2].Value
  $frames = [int]$m.Groups[3].Value
  $replaced = [int]$m.Groups[4].Value
  $cancelled = [int]$m.Groups[5].Value
  $failed = [int]$m.Groups[6].Value
  $pending = [int]$m.Groups[7].Value
  $validation = [int]$m.Groups[8].Value
  $timedOut = $m.Groups[9].Value
  if ($submitted -ne $completed) { return $false }
  if ($completed -ne $frames) { return $false }
  if ($replaced -ne 0 -or $cancelled -ne 0 -or $failed -ne 0 -or $pending -ne 0 -or $validation -ne 0) { return $false }
  if ($timedOut -ne 'false') { return $false }
  return $true
}

# Mandatory 8 submitted / 7 completed counterexample must be rejected.
$counterexample = 'SMOKE QUEUE_FINAL submitted=8 completed=7 frames=8 replaced=0 cancelled=0 failed=0 pending=0 validation_errors=0 timed_out=false'
if (Test-QueueFinalLine $counterexample) {
  Write-Host 'SMOKE SCRIPT ERROR: 8/7 counterexample was accepted'
  exit 1
}
if (-not (Test-QueueFinalLine 'SMOKE QUEUE_FINAL submitted=8 completed=8 frames=8 replaced=0 cancelled=0 failed=0 pending=0 validation_errors=0 timed_out=false')) {
  Write-Host 'SMOKE SCRIPT ERROR: valid 8/8 reference line was rejected'
  exit 1
}

function Invoke-ExampleWithTimeout {
  param([string]$FilePath, [string]$Arguments, [int]$TimeoutMs)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $FilePath
  $psi.Arguments = $Arguments
  $psi.WorkingDirectory = $root
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $proc = New-Object System.Diagnostics.Process
  $proc.StartInfo = $psi
  $null = $proc.Start()
  $outTask = $proc.StandardOutput.ReadToEndAsync()
  $errTask = $proc.StandardError.ReadToEndAsync()
  $finished = $proc.WaitForExit($TimeoutMs)
  if (-not $finished) {
    try { $proc.Kill() } catch {}
    return @{ ExitCode = $null; TimedOut = $true; Output = '' }
  }
  $stdout = $outTask.Result
  $stderr = $errTask.Result
  return @{ ExitCode = $proc.ExitCode; TimedOut = $false; Output = ($stdout + $stderr) }
}

$rounds = 3
$timeoutMs = 60000
for ($i = 1; $i -le $rounds; $i++) {
  $result = Invoke-ExampleWithTimeout -FilePath $exe -Arguments '--smoke' -TimeoutMs $timeoutMs
  if ($result.TimedOut) {
    Write-Host "SMOKE ROUND $i exit=TIMEOUT"
    exit 1
  }
  Write-Host "SMOKE ROUND $i exit=$($result.ExitCode)"
  Write-Host $result.Output
  if ($result.ExitCode -ne 0) {
    Write-Host "SMOKE ROUND $i FAILED with exit $($result.ExitCode)"
    exit 1
  }
  foreach ($needle in @('SMOKE IMAGE initial_button=0xff3366cc', 'SMOKE IMAGE clicked_button=0xffcc6633', 'SMOKE PASS')) {
    if (-not $result.Output.Contains($needle)) {
      Write-Host "SMOKE ROUND $i missing validation line: $needle"
      exit 1
    }
  }
  $queueLines = @($result.Output -split "`r?`n" | Where-Object { $_.StartsWith('SMOKE QUEUE_FINAL ') })
  if ($queueLines.Count -ne 1) {
    Write-Host "SMOKE ROUND $i missing or duplicate SMOKE QUEUE_FINAL line"
    exit 1
  }
  if (-not (Test-QueueFinalLine $queueLines[0])) {
    Write-Host "SMOKE ROUND $i rejected queue accounting: $($queueLines[0])"
    exit 1
  }
}
Write-Host 'SMOKE ALL ROUNDS PASSED'
exit 0
