# R4 acceptance summary recomputed from raw per-frame JSONL.
#
# Unified definitions (read from scripts/r4-config.json by every entry):
#   cpu_work_us = input_us + state_us + layout_us + draw_us
#   work_us     = cpu_work_us + present_us
#   wall_us     = frame_end_us - frame_start_us
# Phases are required to be non-negative and non-overlapping; overlap is
# checked against the recorded input/state/snapshot/present timeline.
# GPU time is reported separately and never added to CPU phases.
#
# Modes:
#   default (collection): exit 0 when raw data is readable and has samples,
#     exit 2 when missing/empty. Reports the full acceptance fields.
#   -Enforce (strict acceptance): never returns 0 for FAIL, BLOCKED or
#     PENDING_APPROVAL. Exit codes: 0 PASS, 1 functional/run failure,
#     2 raw data missing/corrupt, 3 performance gate failure,
#     4 key measurement evidence insufficient (BLOCKED), 5 needs approval.
param(
  [Parameter(Mandatory = $true)][string]$Path,
  [string]$ConfigPath = '',
  [switch]$Enforce,
  [switch]$CollectionOnly
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
  $ConfigPath = Join-Path $scriptDir 'r4-config.json'
}
if (-not (Test-Path $ConfigPath)) {
  Write-Host "SUM_R4 ERROR: missing config $ConfigPath"
  exit 2
}
$cfg = Get-Content -Path $ConfigPath -Raw | ConvertFrom-Json
$budgetUs = [double]$cfg.frame_budget_us
$displayMult = [double]$cfg.display_interval_p95_refresh_multiple
$inputMult = [double]$cfg.input_to_display_p95_refresh_multiple
$candidateApproved = [bool]$cfg.candidate_standards_approved
$refreshFallback = [double]$cfg.refresh_period_fallback_us

function Get-Percentile {
  param([double[]]$Values, [double]$P)
  if ($null -eq $Values -or $Values.Count -eq 0) { return $null }
  $sorted = @($Values | Sort-Object)
  $rank = [Math]::Ceiling(($P / 100.0) * $sorted.Count)
  $idx = [Math]::Max(0, [Math]::Min($sorted.Count - 1, $rank - 1))
  return [double]$sorted[$idx]
}

function Test-SaneNumber {
  param($Value)
  if ($null -eq $Value) { return $false }
  try {
    $d = [double]$Value
  } catch { return $false }
  if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { return $false }
  if ($d -lt -10000000000000000.0 -or $d -gt 10000000000000000.0) { return $false }
  return $true
}

if (-not (Test-Path $Path)) {
  Write-Host "SUM_R4 ERROR: missing file $Path"
  exit 2
}
$raw = @(Get-Content -Path $Path -ErrorAction SilentlyContinue)

$rows = @()
$skipped = 0
$missingFields = 0
$badTimestamps = 0
$negativePhases = 0
$nonFinite = 0
$duplicateFrames = 0
$duplicateDisplayTimestamps = 0
$backwardDisplayTimestamps = 0
$duplicateRefreshClock = 0
$backwardRefreshClock = 0
$legacyCircularDisplay = 0
$legacySchemaRows = 0
$missingDisplayIdentity = 0

$required = @(
  'frame_seq','input_seq','snapshot_seq','clock_us',
  'phase_input_us','phase_state_us','phase_layout_us','phase_draw_us',
  'phase_present_us','phase_gpu_us','frame_total_us','present_returned'
)
$newSchema = @('submission_seq','displayed_present_id','display_state','queue_mode',
  'state_version','input_received_us','input_applied_us','snapshot_created_us',
  'present_begin_us','present_return_us','display_observed_us',
  'display_event_valid','refresh_clock_qpc_us','input_source','gpu_attached')

$seenFrames = @{}
$lastClock = $null
$lastDisplayObserved = $null
$lastRefreshClock = $null
$lastPresentedSeqSeen = 0

foreach ($line in $raw) {
  if ($null -eq $line -or $line.Trim().Length -eq 0) { continue }
  if ($line.StartsWith('BENCH_TRACE_JSONL_BEGIN') -or
      $line.StartsWith('BENCH_TRACE_JSONL_END') -or
      $line -notmatch '^\s*\{') {
    # Marker/prose lines inside a bench log are not data rows.
    if ($line -match '^\s*\{') { $skipped++ }
    continue
  }
  $obj = $null
  try {
    $obj = $line | ConvertFrom-Json
  } catch {
    $skipped++
    continue
  }
  if ($null -eq $obj) { $skipped++; continue }
  $missing = $false
  foreach ($n in $required) {
    if ($null -eq $obj.PSObject.Properties[$n]) { $missing = $true }
  }
  foreach ($n in $required) {
    if ($null -eq $obj.PSObject.Properties[$n]) { continue }
    if (-not (Test-SaneNumber $obj.$n)) {
      if ($n -match '_us$' -or $n -eq 'clock_us') { $nonFinite++ }
    }
  }
  if ($missing) { $missingFields++; continue }
  $hasNewSchema = $true
  foreach ($n in $newSchema) {
    if ($null -eq $obj.PSObject.Properties[$n]) { $hasNewSchema = $false }
  }
  if (-not $hasNewSchema) { $legacySchemaRows++ }

  $frameSeq = 0.0
  $clock = 0.0
  $total = 0.0
  try {
    $frameSeq = [double]$obj.frame_seq
    $clock = [double]$obj.clock_us
    $total = [double]$obj.frame_total_us
  } catch { $badTimestamps++; continue }
  if (-not (Test-SaneNumber $frameSeq) -or -not (Test-SaneNumber $clock) -or
      -not (Test-SaneNumber $total)) { $nonFinite++; continue }
  if ($frameSeq -le 0 -or $clock -le 0 -or $total -lt 0) {
    $badTimestamps++
    continue
  }
  $fkey = [string]$frameSeq
  if ($seenFrames.ContainsKey($fkey)) { $duplicateFrames++ }
  $seenFrames[$fkey] = $true
  if ($null -ne $lastClock -and $clock -le $lastClock) { $badTimestamps++ }
  $lastClock = $clock

  $ph = @{}
  $phaseFinite = $true
  foreach ($pn in @('phase_input_us','phase_state_us','phase_layout_us','phase_draw_us','phase_present_us','phase_gpu_us')) {
    $v = 0.0
    try { $v = [double]$obj.$pn } catch { $phaseFinite = $false }
    if (-not (Test-SaneNumber $v)) { $nonFinite++; $phaseFinite = $false; $v = 0.0 }
    if ($v -lt 0.0) { $negativePhases++ }
    $ph[$pn] = $v
  }
  if (-not $phaseFinite) { continue }

  $cpuWork = $ph['phase_input_us'] + $ph['phase_state_us'] + $ph['phase_layout_us'] + $ph['phase_draw_us']
  $workUs = $cpuWork + $ph['phase_present_us']
  $presentReturned = [bool]$obj.present_returned

  # Non-overlap checks using timestamps when present in the new schema.
  $overlap = $false
  $stateVersion = $null
  if ($hasNewSchema) {
    $stateVersion = $obj.state_version
    $inRecv = [double]$obj.input_received_us
    $inApply = [double]$obj.input_applied_us
    $snapAt = [double]$obj.snapshot_created_us
    $pb = [double]$obj.present_begin_us
    $pr = [double]$obj.present_return_us
    if ($inRecv -gt 0) {
      if ($inApply -lt $inRecv -or ($snapAt -gt 0 -and $snapAt -lt $inApply)) { $overlap = $true }
      if ($pb -gt 0 -and $snapAt -gt 0 -and $pb -lt $snapAt) { $overlap = $true }
      if ($pr -gt 0 -and $pb -gt 0 -and $pr -lt $pb) { $overlap = $true }
    }
    if ($total -gt 0 -and ($ph['phase_present_us'] -gt $total + 1.0)) { $overlap = $true }
    if ($cpuWork -gt $total + 1.0) { $overlap = $true }
  }
  if ($overlap) { $negativePhases++ }

  # Display identity: new schema must never use presented_seq==frame_seq as proof.
  $displayObserved = 0.0
  $displayEventValid = $false
  $displayState = 'missing'
  $displaySource = ''
  $displayPresentId = -1.0
  $displayQpc = 0.0
  if ($hasNewSchema) {
    $displaySource = [string]$obj.display_source
    $displayState = [string]$obj.display_state
    $displayEventValid = [bool]$obj.display_event_valid
    $displayPresentId = [double]$obj.displayed_present_id
    $displayQpc = [double]$obj.display_qpc_us
    $displayObserved = [double]$obj.display_observed_us
    if ($displayEventValid) {
      if ($displayPresentId -lt 0 -or $displayObserved -le 0) {
        $missingDisplayIdentity++
        $displayEventValid = $false
      }
      if ($null -ne $lastDisplayObserved) {
        if ($displayObserved -eq $lastDisplayObserved) {
          $duplicateDisplayTimestamps++
          $displayEventValid = $false
        } elseif ($displayObserved -lt $lastDisplayObserved) {
          $backwardDisplayTimestamps++
          $displayEventValid = $false
        }
      }
      if ($displayEventValid) { $lastDisplayObserved = $displayObserved }
    }
  } else {
    # Legacy rows: display_qpc_us was DWM vBlank treated as per-frame display,
    # and presented_seq == frame_seq was circular. Flag both explicitly.
    $displaySource = [string]$obj.display_source
    $displayQpc = [double]$obj.display_qpc_us
    if ($null -ne $obj.PSObject.Properties['presented_seq'] -and
        [double]$obj.presented_seq -eq [double]$obj.frame_seq -and
        $displaySource -eq 'dwm_vblank') {
      $legacyCircularDisplay++
    }
    if ($displayQpc -gt 0) {
      if ($null -ne $lastDisplayObserved) {
        if ($displayQpc -eq $lastDisplayObserved) { $duplicateDisplayTimestamps++ }
        elseif ($displayQpc -lt $lastDisplayObserved) { $backwardDisplayTimestamps++ }
      }
      $lastDisplayObserved = $displayQpc
    }
  }
  if ($hasNewSchema -and $obj.PSObject.Properties['refresh_clock_qpc_us']) {
    $rc = [double]$obj.refresh_clock_qpc_us
    if ($rc -gt 0) {
      if ($null -ne $lastRefreshClock) {
        if ($rc -eq $lastRefreshClock) { $duplicateRefreshClock++ }
        elseif ($rc -lt $lastRefreshClock) { $backwardRefreshClock++ }
      }
      $lastRefreshClock = $rc
    }
  }

  $rows += [pscustomobject]@{
    frame_seq = $frameSeq
    clock_us = $clock
    cpu_work_us = $cpuWork
    work_us = $workUs
    wall_us = $total
    present_us = $ph['phase_present_us']
    gpu_us = $ph['phase_gpu_us']
    display_event_valid = $displayEventValid
    display_observed_us = $displayObserved
    display_refresh_clock_us = if ($hasNewSchema -and $obj.PSObject.Properties['refresh_clock_qpc_us']) { [double]$obj.refresh_clock_qpc_us } else { 0.0 }
    input_received_us = if ($hasNewSchema) { [double]$obj.input_received_us } else { 0.0 }
    input_applied_us = if ($hasNewSchema) { [double]$obj.input_applied_us } else { 0.0 }
    snapshot_created_us = if ($hasNewSchema) { [double]$obj.snapshot_created_us } else { 0.0 }
    present_begin_us = if ($hasNewSchema) { [double]$obj.present_begin_us } else { 0.0 }
    present_return_us = if ($hasNewSchema) { [double]$obj.present_return_us } else { 0.0 }
    input_source = if ($hasNewSchema -and $obj.PSObject.Properties['input_source']) { [string]$obj.input_source } else { 'legacy_unknown' }
    gpu_status = if ($obj.PSObject.Properties['gpu_status']) { [string]$obj.gpu_status } else { '' }
    gpu_attached = if ($obj.PSObject.Properties['gpu_attached']) { [bool]$obj.gpu_attached } else { $false }
    queue_mode = if ($hasNewSchema -and $obj.PSObject.Properties['queue_mode']) { [string]$obj.queue_mode } else { 'legacy' }
    state_version = $stateVersion
    present_returned = $presentReturned
    display_source = $displaySource
    display_state = $displayState
  }
}

if ($rows.Count -eq 0) {
  Write-Host "SUM_R4 EMPTY: samples=0 skipped=$skipped missing_fields=$missingFields bad_timestamps=$badTimestamps"
  exit 2
}

$cpu = @($rows | ForEach-Object { $_.cpu_work_us })
$work = @($rows | ForEach-Object { $_.work_us })
$wall = @($rows | ForEach-Object { $_.wall_us })
$present = @($rows | ForEach-Object { $_.present_us })
$gpu = @($rows | ForEach-Object { $_.gpu_us })

$overCpu = @($cpu | Where-Object { $_ -gt $budgetUs }).Count
$overWork = @($work | Where-Object { $_ -gt $budgetUs }).Count
$overWall = @($wall | Where-Object { $_ -gt $budgetUs }).Count

# Display evidence: only explicit valid display events count. Refresh clock is
# reported separately and never used for display_interval_p95.
$displayTimes = @()
$refreshTimes = @()
foreach ($r in $rows) {
  if ($r.display_event_valid -and $r.display_observed_us -gt 0) { $displayTimes += $r.display_observed_us }
  if ($r.display_refresh_clock_us -gt 0) { $refreshTimes += $r.display_refresh_clock_us }
}
$displayIntervals = @()
for ($i = 1; $i -lt $displayTimes.Count; $i++) {
  $d = $displayTimes[$i] - $displayTimes[$i - 1]
  if ($d -gt 0) { $displayIntervals += $d } elseif ($d -le 0) { $badTimestamps++ }
}
$refreshIntervals = @()
for ($i = 1; $i -lt $refreshTimes.Count; $i++) {
  $d = $refreshTimes[$i] - $refreshTimes[$i - 1]
  if ($d -gt 0) { $refreshIntervals += $d }
}
$refreshPeriod = $null
if ($refreshIntervals.Count -gt 0) {
  $refreshPeriod = Get-Percentile $refreshIntervals 50
}
if ($null -eq $refreshPeriod -or $refreshPeriod -le 0) {
  $refreshPeriod = $refreshFallback
}

# Input latency stages (only frames with a real input timestamp).
$inputToState = @()
$inputToSnapshot = @()
$inputToPresent = @()
$inputToDisplay = @()
$inputSources = @{}
foreach ($r in $rows) {
  if ($r.input_received_us -gt 0) {
    $src = if ([string]::IsNullOrWhiteSpace($r.input_source)) { 'unknown' } else { $r.input_source }
    if (-not $inputSources.ContainsKey($src)) { $inputSources[$src] = 0 }
    $inputSources[$src] += 1
    if ($r.input_applied_us -ge $r.input_received_us) { $inputToState += ($r.input_applied_us - $r.input_received_us) }
    if ($r.snapshot_created_us -ge $r.input_received_us) { $inputToSnapshot += ($r.snapshot_created_us - $r.input_received_us) }
    if ($r.present_return_us -ge $r.input_received_us) { $inputToPresent += ($r.present_return_us - $r.input_received_us) }
    if ($r.display_event_valid -and $r.display_observed_us -ge $r.input_received_us) {
      $inputToDisplay += ($r.display_observed_us - $r.input_received_us)
    }
  }
}

$cpuP50 = Get-Percentile $cpu 50
$cpuP95 = Get-Percentile $cpu 95
$cpuP99 = Get-Percentile $cpu 99
$cpuMax = Get-Percentile $cpu 100
$workP50 = Get-Percentile $work 50
$workP95 = Get-Percentile $work 95
$workP99 = Get-Percentile $work 99
$workMax = Get-Percentile $work 100
$wallP50 = Get-Percentile $wall 50
$wallP95 = Get-Percentile $wall 95
$wallP99 = Get-Percentile $wall 99
$wallMax = Get-Percentile $wall 100
$displayP50 = Get-Percentile $displayIntervals 50
$displayP95 = Get-Percentile $displayIntervals 95
$refreshP50 = Get-Percentile $refreshIntervals 50
$refreshP95 = Get-Percentile $refreshIntervals 95
$inputToDisplayP95 = Get-Percentile $inputToDisplay 95

# Evidence/anomaly checks.
$nonNewSchema = $legacySchemaRows -gt 0
$traceValid = ($skipped -eq 0 -and $missingFields -eq 0 -and $badTimestamps -eq 0 -and
  $negativePhases -eq 0 -and $nonFinite -eq 0 -and $duplicateFrames -eq 0 -and
  $duplicateDisplayTimestamps -eq 0 -and $backwardDisplayTimestamps -eq 0 -and
  $legacyCircularDisplay -eq 0 -and $legacySchemaRows -eq 0 -and
  $missingDisplayIdentity -eq 0)
$functionalOk = ($rows.Count -gt 0)
$frameGateOk = ($workP95 -le $budgetUs -and $cpuP95 -le $budgetUs)
$wallGateOk = ($wallP95 -le $budgetUs)
$gpuMeasurementValid = $false
$gpuReady = @($rows | Where-Object { $_.gpu_status -eq 'ready' -and $_.gpu_attached -eq $true }).Count
if ($gpuReady -gt 0 -and $rows.Count -gt 0) { $gpuMeasurementValid = $true }

$displayEvidenceAvailable = ($displayTimes.Count -gt 0)
$displayCandidateOk = $null
if ($displayEvidenceAvailable) {
  $displayCandidateOk = ($displayP95 -le ($displayMult * $refreshPeriod))
}
$inputEvidenceAvailable = ($inputToDisplay.Count -gt 0)
$inputCandidateOk = $null
if ($inputEvidenceAvailable) {
  $inputCandidateOk = ($inputToDisplayP95 -le ($inputMult * $refreshPeriod))
}

$productionModePresent = (@($rows | Where-Object { $_.queue_mode -ne 'legacy' }).Count -eq $rows.Count -and
  @($rows | Where-Object { $_.input_source -ne 'legacy_unknown' }).Count -eq $rows.Count)
$productionIntegrationOk = $productionModePresent

$acceptance = 'PASS'
$exitCode = 0
if (-not $functionalOk -or $rows.Count -eq 0) {
  $acceptance = 'FAIL'; $exitCode = 1
} elseif (-not $traceValid) {
  $acceptance = 'BLOCKED'; $exitCode = 4
} elseif (-not $frameGateOk -or -not $wallGateOk) {
  $acceptance = 'FAIL'; $exitCode = 3
} elseif (-not $gpuMeasurementValid -or -not $productionIntegrationOk) {
  $acceptance = 'BLOCKED'; $exitCode = 4
} elseif (-not $displayEvidenceAvailable -or -not $inputEvidenceAvailable) {
  # Missing display/input correlation evidence is insufficient evidence, never
  # a pass and never merely "pending approval".
  $acceptance = 'BLOCKED'; $exitCode = 4
} elseif (-not $displayCandidateOk -or -not $inputCandidateOk) {
  if (-not $candidateApproved) {
    $acceptance = 'PENDING_APPROVAL'; $exitCode = 5
  } else {
    $acceptance = 'FAIL'; $exitCode = 3
  }
} elseif (-not $candidateApproved) {
  $acceptance = 'PENDING_APPROVAL'; $exitCode = 5
} else {
  $acceptance = 'PASS'; $exitCode = 0
}

if ($skipped -gt 0 -or $missingFields -gt 0 -or $badTimestamps -gt 0 -or
    $negativePhases -gt 0 -or $nonFinite -gt 0 -or $duplicateFrames -gt 0 -or
    $duplicateDisplayTimestamps -gt 0 -or $backwardDisplayTimestamps -gt 0 -or
    $legacyCircularDisplay -gt 0 -or $legacySchemaRows -gt 0 -or
    $missingDisplayIdentity -gt 0) {
  if ($exitCode -eq 0) { $exitCode = 4 }
  if ($acceptance -eq 'PASS') { $acceptance = 'BLOCKED' }
}

$sourcesFlat = @{}
foreach ($k in $inputSources.Keys) { $sourcesFlat[$k] = $inputSources[$k] }

$summary = [ordered]@{
  path = $Path
  config = $ConfigPath
  samples = $rows.Count
  skipped_lines = $skipped
  missing_fields = $missingFields
  bad_timestamps = $badTimestamps
  negative_phases = $negativePhases
  non_finite_values = $nonFinite
  duplicate_frames = $duplicateFrames
  duplicate_display_timestamps = $duplicateDisplayTimestamps
  backward_display_timestamps = $backwardDisplayTimestamps
  legacy_circular_present = $legacyCircularDisplay
  legacy_schema_rows = $legacySchemaRows
  missing_display_identity = $missingDisplayIdentity
  duplicate_refresh_clock = $duplicateRefreshClock
  backward_refresh_clock = $backwardRefreshClock
  budget_us = $budgetUs
  cpu_work_p50_us = $cpuP50
  cpu_work_p95_us = $cpuP95
  cpu_work_p99_us = $cpuP99
  cpu_work_max_us = $cpuMax
  cpu_over_budget_count = $overCpu
  cpu_over_budget_ratio = [Math]::Round($overCpu / [double]$rows.Count, 6)
  work_p50_us = $workP50
  work_p95_us = $workP95
  work_p99_us = $workP99
  work_max_us = $workMax
  work_over_budget_count = $overWork
  work_over_budget_ratio = [Math]::Round($overWork / [double]$rows.Count, 6)
  wall_p50_us = $wallP50
  wall_p95_us = $wallP95
  wall_p99_us = $wallP99
  wall_max_us = $wallMax
  wall_over_budget_count = $overWall
  wall_over_budget_ratio = [Math]::Round($overWall / [double]$rows.Count, 6)
  present_p95_us = Get-Percentile $present 95
  gpu_overlap_note = 'gpu time is separate and never added to cpu phases'
  gpu_ready_frames = $gpuReady
  refresh_period_us = $refreshPeriod
  refresh_clock_samples = $refreshTimes.Count
  refresh_interval_p50_us = $refreshP50
  refresh_interval_p95_us = $refreshP95
  display_samples = $displayTimes.Count
  display_evidence_available = $displayEvidenceAvailable
  display_interval_p50_us = $displayP50
  display_interval_p95_us = $displayP95
  input_samples = $inputToState.Count
  input_sources = $sourcesFlat
  input_to_state_p95_us = Get-Percentile $inputToState 95
  input_to_snapshot_p95_us = Get-Percentile $inputToSnapshot 95
  input_to_present_p95_us = Get-Percentile $inputToPresent 95
  input_to_display_available = $inputEvidenceAvailable
  input_to_display_p95_us = $inputToDisplayP95
  input_source_kinds = @($inputSources.Keys | Sort-Object)
  candidate_standards_approved = $candidateApproved
  display_candidate_threshold_us = [Math]::Round($displayMult * $refreshPeriod, 2)
  input_candidate_threshold_us = [Math]::Round($inputMult * $refreshPeriod, 2)
  functional_ok = $functionalOk
  trace_valid = $traceValid
  frame_gate_ok = $frameGateOk
  wall_gate_ok = $wallGateOk
  display_candidate_ok = $displayCandidateOk
  input_candidate_ok = $inputCandidateOk
  gpu_measurement_valid = $gpuMeasurementValid
  production_integration_ok = $productionIntegrationOk
  self_check_ok = ($functionalOk -and $traceValid)
  acceptance_status = $acceptance
  exit_code = $exitCode
}
Write-Host ("SUM_R4 " + ($summary | ConvertTo-Json -Compress -Depth 6))

if (-not $CollectionOnly -and $Enforce) {
  exit $exitCode
}
if ($CollectionOnly) {
  if ($rows.Count -eq 0 -or $missingFields -gt 0) { exit 2 }
  exit 0
}
# Default compatibility collection mode: raw corruption still exits 2.
if ($badTimestamps -gt 0 -and $rows.Count -eq 0) { exit 2 }
exit 0
