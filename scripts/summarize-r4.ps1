# Recompute a summary from raw bench-mixed per-frame JSONL.
# Handles empty input, missing fields, malformed lines and abnormal timestamps;
# reports counts and nearest-rank percentiles; -Enforce returns exit 3 when the
# P95 frame work exceeds -BudgetUs. Exit 2 when no usable samples exist.
param(
  [Parameter(Mandatory = $true)][string]$Path,
  [int]$BudgetUs = 16667,
  [switch]$Enforce
)

$ErrorActionPreference = 'Stop'

function Get-Percentile {
  param([double[]]$Values, [double]$P)
  if ($null -eq $Values -or $Values.Count -eq 0) { return $null }
  $sorted = @($Values | Sort-Object)
  $rank = [Math]::Ceiling(($P / 100.0) * $sorted.Count)
  $idx = [Math]::Max(0, [Math]::Min($sorted.Count - 1, $rank - 1))
  return $sorted[$idx]
}

if (-not (Test-Path $Path)) {
  Write-Host "SUM_R4 ERROR: missing file $Path"
  exit 2
}
$raw = Get-Content -Path $Path -ErrorAction SilentlyContinue
$skipped = 0
$missingFields = 0
$badTimestamps = 0
$cpu = @()
$wall = @()
$present = @()
$display = @()
$inputLatency = @()
$intervals = @()
$prevDisplay = $null
foreach ($line in @($raw)) {
  if ($null -eq $line -or $line.Trim().Length -eq 0) { continue }
  try {
    $obj = $line | ConvertFrom-Json
  } catch {
    $skipped++
    continue
  }
  $names = @('frame_seq','clock_us','phase_input_us','phase_state_us','phase_layout_us','phase_draw_us','phase_present_us','phase_gpu_us','frame_total_us','present_returned','display_qpc_us')
  $missing = $false
  foreach ($n in $names) {
    if ($null -eq $obj.PSObject.Properties[$n]) { $missing = $true }
  }
  if ($missing) { $missingFields++; continue }
  if ($obj.frame_seq -le 0 -or $obj.clock_us -le 0 -or $obj.frame_total_us -lt 0) {
    $badTimestamps++
    continue
  }
  $cpuWork = [double]$obj.phase_input_us + [double]$obj.phase_state_us + [double]$obj.phase_layout_us + [double]$obj.phase_draw_us
  $cpu += $cpuWork
  $wall += [double]$obj.frame_total_us
  $present += [double]$obj.phase_present_us
  if ([double]$obj.display_qpc_us -gt 0) {
    $d = [double]$obj.display_qpc_us
    if ($null -ne $prevDisplay) {
      if ($d -gt $prevDisplay) { $intervals += ($d - $prevDisplay) } else { $badTimestamps++ }
    }
    $prevDisplay = $d
    $lat = $d - [double]$obj.clock_us
    if ($lat -lt 0) { $lat = 0 }
    $inputLatency += $lat
    $display += $d
  }
}
if ($cpu.Count -eq 0) {
  Write-Host "SUM_R4 EMPTY: samples=0 skipped=$skipped missing_fields=$missingFields bad_timestamps=$badTimestamps"
  exit 2
}
$cpuP95 = Get-Percentile $cpu 95
$over = @($cpu | Where-Object { $_ -gt $BudgetUs }).Count
$summary = [ordered]@{
  path = $Path
  samples = $cpu.Count
  skipped_lines = $skipped
  missing_fields = $missingFields
  bad_timestamps = $badTimestamps
  budget_us = $BudgetUs
  cpu_work_p50_us = Get-Percentile $cpu 50
  cpu_work_p95_us = $cpuP95
  cpu_work_p99_us = Get-Percentile $cpu 99
  cpu_work_max_us = Get-Percentile $cpu 100
  wall_p95_us = Get-Percentile $wall 95
  present_p95_us = Get-Percentile $present 95
  over_budget_count = $over
  over_budget_ratio = [Math]::Round($over / [double]$cpu.Count, 6)
  display_samples = $display.Count
  display_interval_p50_us = Get-Percentile $intervals 50
  display_interval_p95_us = Get-Percentile $intervals 95
  display_interval_max_us = Get-Percentile $intervals 100
  input_to_display_p50_us = Get-Percentile $inputLatency 50
  input_to_display_p95_us = Get-Percentile $inputLatency 95
  input_to_display_max_us = Get-Percentile $inputLatency 100
  gate_p95_le_budget = ($cpuP95 -le $BudgetUs)
}
Write-Host ("SUM_R4 " + ($summary | ConvertTo-Json -Compress -Depth 4))
if ($Enforce -and -not $summary.gate_p95_le_budget) {
  exit 3
}
exit 0
