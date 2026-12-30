# Runs the release desktop example smoke script three consecutive times with a
# per-run timeout, recording exit codes and image validation lines.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$exe = Join-Path $root '_build\native\release\build\examples\desktop\desktop.exe'
if (-not (Test-Path $exe)) {
  Write-Host 'SMOKE SCRIPT ERROR: build the release example first (moon build --target native --release examples/desktop)'
  exit 2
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
}
Write-Host 'SMOKE ALL ROUNDS PASSED'
exit 0
