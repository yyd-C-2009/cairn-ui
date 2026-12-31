# R4 benchmark driver. Runs one or all five release bench executables with
# fixed seed, warmup, sample duration and repeats. Raw stdout/stderr and the
# bench-mixed per-frame JSONL are preserved under -OutDir. Returns a nonzero
# exit code if any run failed, timed out, missed key data or failed its gate,
# while continuing the remaining runnable items.
param(
  [string]$Bench = 'all',
  [string]$Seed = '1',
  [int]$WarmupSeconds = 10,
  [int]$SampleSeconds = 60,
  [int]$Repeats = 3,
  [string]$OutDir = '_build/r4/results',
  [int]$TimeoutSeconds = 300,
  [switch]$Warp
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root
$all = @('bench-scroll', 'bench-editor', 'bench-chart', 'bench-layout', 'bench-mixed')
if ($Bench -eq 'all') {
  $selected = $all
} else {
  $selected = @($Bench -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
  foreach ($b in $selected) {
    if ($all -notcontains $b) {
      Write-Host "BENCH-R4 ERROR: unknown bench '$b'"
      exit 2
    }
  }
}
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

function Invoke-Bench {
  param([string]$Exe, [string]$Arguments, [int]$TimeoutMs)
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $Exe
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
    return @{ ExitCode = $null; TimedOut = $true; Output = ''; Error = '' }
  }
  return @{ ExitCode = $proc.ExitCode; TimedOut = $false; Output = $outTask.Result; Error = $errTask.Result }
}

$failed = $false
foreach ($b in $selected) {
  $exe = Join-Path $root "_build\native\release\build\examples\$b\$b.exe"
  if (-not (Test-Path $exe)) {
    Write-Host "BENCH_R4_MISSING $b exe=$exe (build release first)"
    $failed = $true
    continue
  }
  for ($r = 1; $r -le $Repeats; $r++) {
    $tag = "s$Seed-r$r"
    $args = "--seed $Seed --warmup $WarmupSeconds --sample $SampleSeconds --tag $tag"
    if ($Warp -and $b -eq 'bench-mixed') { $args += ' --warp' }
    $result = Invoke-Bench -Exe $exe -Arguments $args -TimeoutMs ($TimeoutSeconds * 1000)
    $logPath = Join-Path $OutDir "$b-$tag.log"
    if ($result.TimedOut) {
      Set-Content -Path $logPath -Value "BENCH_R4_TIMEOUT $b tag=$tag timeout_s=$TimeoutSeconds"
      Write-Host "BENCH_R4_TIMEOUT $b tag=$tag timeout_s=$TimeoutSeconds"
      $failed = $true
      continue
    }
    Set-Content -Path $logPath -Value ($result.Output + $result.Error)
    $code = $result.ExitCode
    $summary = @($result.Output -split "`r?`n" | Where-Object { $_.StartsWith('BENCH_RESULT ') })
    if ($summary.Count -eq 0) {
      Write-Host "BENCH_R4_NODATA $b tag=$tag exit=$code"
      $failed = $true
    } else {
      Write-Host "$b tag=$tag exit=$code $($summary[0])"
    }
    if ($b -eq 'bench-mixed') {
      $lines = @($result.Output -split "`r?`n")
      $begin = [Array]::IndexOf($lines, 'BENCH_TRACE_JSONL_BEGIN')
      $end = [Array]::IndexOf($lines, 'BENCH_TRACE_JSONL_END')
      if ($begin -ge 0 -and $end -gt $begin) {
        $jsonlPath = Join-Path $OutDir "$b-$tag.jsonl"
        $slice = @($lines[($begin + 1)..($end - 1)] | Where-Object { $_.Trim().StartsWith('{') })
        Set-Content -Path $jsonlPath -Value $slice
        Write-Host "BENCH_R4_RAW $b tag=$tag jsonl=$jsonlPath frames=$($slice.Count)"
      } else {
        Write-Host "BENCH_R4_NODATA $b tag=$tag missing jsonl markers"
        $failed = $true
      }
    }
    if ($code -ne 0) {
      $failed = $true
      Write-Host "BENCH_R4_FAIL $b tag=$tag exit=$code"
    }
  }
}
if ($failed) {
  Write-Host 'BENCH-R4 COMPLETED WITH FAILURES'
  exit 1
}
Write-Host 'BENCH-R4 ALL RUNS PASSED'
exit 0
