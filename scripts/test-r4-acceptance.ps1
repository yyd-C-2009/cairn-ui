# Regression tests for scripts/summarize-r4.ps1 and unified acceptance gates.
# Generates fixtures under _build/r4/fixtures41 and verifies strict mode never
# reports FAIL/BLOCKED/PENDING_APPROVAL as pass.
$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $scriptDir
Set-Location $root
$summarize = Join-Path $scriptDir 'summarize-r4.ps1'
$config = Join-Path $scriptDir 'r4-config.json'
$dir = Join-Path $root '_build/r4/fixtures41'
New-Item -ItemType Directory -Force -Path $dir | Out-Null

$failures = 0
function Assert-True {
  param([bool]$Cond, [string]$Message)
  if (-not $Cond) {
    Write-Host "ACCEPT_TEST FAIL: $Message"
    $script:failures += 1
  }
}

function New-R4Row {
  param(
    [int]$Seq,
    [double]$InUs = 10,
    [double]$State = 5,
    [double]$Layout = 10,
    [double]$Draw = 25,
    [double]$Present = 100,
    [double]$Wall = 0,
    [long]$PresentId = 0,
    [double]$DisplayObserved = 0,
    [bool]$DisplayValid = $false,
    [string]$QueueMode = 'synchronous_not_applicable',
    [string]$InputSource = 'injected',
    [string]$GpuStatus = 'ready',
    [double]$Clock = 0,
    [bool]$RefClock = $true,
    [double]$InputReceived = 0,
    [double]$InputApplied = 0,
    [double]$SnapshotAt = 0,
    [double]$PresentBegin = 0,
    [double]$PresentReturn = 0,
    [bool]$FakeDisplayIdentity = $false,
    [bool]$BadNumber = $false
  )
  if ($Clock -le 0) { $Clock = 1000000 + $Seq * 16667 }
  if ($Wall -le 0) { $Wall = $InUs + $State + $Layout + $Draw + $Present }
  if ($InputReceived -le 0) { $InputReceived = $Clock - 1000 }
  if ($InputApplied -le 0) { $InputApplied = $Clock - 900 }
  if ($SnapshotAt -le 0) { $SnapshotAt = $Clock - 500 }
  if ($PresentBegin -le 0) { $PresentBegin = $Clock - 100 }
  if ($PresentReturn -le 0) { $PresentReturn = $Clock + 50 }
  if ($PresentId -le 0) { $PresentId = 1000 + $Seq }
  if ($DisplayObserved -le 0 -and $DisplayValid) { $DisplayObserved = $Clock + 20000 }
  $displayedId = if ($DisplayValid -and -not $FakeDisplayIdentity) { $PresentId } else { -1 }
  $dispState = if ($DisplayValid) { 'display_observed' } else { 'refresh_clock_only' }
  $dispSource = if ($DisplayValid) { 'dxgi_frame_statistics' } else { 'dwm_vblank_refresh_clock' }
  $refQpc = if ($RefClock) { $Clock + 100000 + $Seq * 16667 } else { 0 }
  $inputField = if ($BadNumber) { 'NaN' } else { $InUs }
  $row = [ordered]@{
    frame_seq = $Seq
    input_seq = $Seq
    state_version = $Seq
    snapshot_seq = $Seq
    submission_seq = $Seq
    present_id = $PresentId
    displayed_present_id = $displayedId
    presented_seq = $Seq
    thread_id = 1
    clock_us = $Clock
    input_received_us = $InputReceived
    input_applied_us = $InputApplied
    snapshot_created_us = $SnapshotAt
    present_begin_us = $PresentBegin
    present_return_us = $PresentReturn
    display_observed_us = $DisplayObserved
    refresh_clock_qpc_us = $refQpc
    input_source = $InputSource
    phase_input_us = $inputField
    phase_state_us = $State
    phase_layout_us = $Layout
    phase_draw_us = $Draw
    phase_gpu_us = 0
    phase_present_us = $Present
    frame_total_us = $Wall
    queue_submitted = 0
    queue_completed = 0
    queue_replaced = 0
    queue_cancelled = 0
    queue_failed = 0
    queue_pending = 0
    queue_validation_errors = 0
    queue_wait_us = 0
    queue_mode = $QueueMode
    present_returned = $true
    display_source = $dispSource
    display_state = $dispState
    display_qpc_us = $(if ($DisplayValid) { $DisplayObserved } else { 0 })
    display_refresh_count = $Seq
    display_event_valid = $DisplayValid
    display_duplicate_ts = $false
    display_anomaly = ''
    display_missing = $(if ($DisplayValid) { '' } else { 'refresh_clock_only' })
    gpu_status = $GpuStatus
    gpu_device_generation = 1
    gpu_attached = $true
    etw_enabled = $true
  }
  return ($row | ConvertTo-Json -Compress -Depth 4)
}

function Write-Fixture {
  param([string]$Name, [string[]]$Lines)
  $path = Join-Path $dir $Name
  Set-Content -Path $path -Value $Lines
  return $path
}

function Invoke-Summary {
  param([string]$Path, [switch]$Enforce)
  $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $summarize, '-Path', $Path, '-ConfigPath', $config)
  if ($Enforce) { $psArgs += '-Enforce' }
  $out = & powershell @psArgs 2>&1 | Out-String
  $code = $LASTEXITCODE
  $json = $null
  foreach ($line in ($out -split "`r?`n")) {
    if ($line.StartsWith('SUM_R4 ')) {
      $body = $line.Substring(7)
      try { $json = $body | ConvertFrom-Json } catch {}
    }
  }
  return @{ Code = $code; Json = $json; Output = $out }
}

# 1. Valid data with candidates still needing approval.
$goodRows = @()
for ($i = 1; $i -le 20; $i++) {
  $goodRows += New-R4Row -Seq $i -DisplayValid $true `
    -InputReceived (1000000 + ($i - 1) * 16667 - 1000) `
    -InputApplied (1000000 + ($i - 1) * 16667 - 900) `
    -SnapshotAt (1000000 + ($i - 1) * 16667 - 500) `
    -PresentBegin (1000000 + ($i - 1) * 16667 - 100) `
    -PresentReturn (1000000 + ($i - 1) * 16667 + 50)
}
$good = Write-Fixture 'good.jsonl' $goodRows
$r = Invoke-Summary $good -Enforce
Assert-True ($r.Code -eq 5) "good strict exit expected 5 got $($r.Code)"
Assert-True ($r.Json.acceptance_status -eq 'PENDING_APPROVAL') "good status expected PENDING_APPROVAL got $($r.Json.acceptance_status)"
Assert-True ($r.Json.trace_valid -eq $true) 'good trace_valid expected true'
Assert-True ($r.Json.frame_gate_ok -eq $true) 'good frame gate expected true'
Assert-True ($r.Json.wall_gate_ok -eq $true) 'good wall gate expected true'
Assert-True ($r.Json.display_candidate_ok -eq $true) 'good display candidate expected true'
Assert-True ($r.Json.input_candidate_ok -eq $true) 'good input candidate expected true'
Assert-True ($r.Json.gpu_measurement_valid -eq $true) 'good gpu evidence expected true'
Assert-True ($r.Json.production_integration_ok -eq $true) 'good production integration expected true'

# Collection mode stays compatible with old callers for readable data.
$rc = Invoke-Summary $good
Assert-True ($rc.Code -eq 0) "collection mode expected 0 got $($rc.Code)"

# 2. CPU P95 passes but Work P95 fails.
$workFailRows = @()
for ($i = 1; $i -le 20; $i++) {
  $workFailRows += New-R4Row -Seq $i -InUs 25 -State 25 -Layout 25 -Draw 25 -Present 16800
}
$workFail = Write-Fixture 'cpu_pass_work_fail.jsonl' $workFailRows
$r = Invoke-Summary $workFail -Enforce
Assert-True ($r.Code -eq 3) "work fail expected 3 got $($r.Code)"
Assert-True ($r.Json.acceptance_status -eq 'FAIL') "work fail status expected FAIL got $($r.Json.acceptance_status)"
Assert-True ($r.Json.cpu_work_p95_us -le 16667) 'work fail fixture cpu p95 should pass'
Assert-True ($r.Json.frame_gate_ok -eq $false) 'work fail gate expected false'

# 3. Work passes but Wall fails.
$wallFailRows = @()
for ($i = 1; $i -le 20; $i++) { $wallFailRows += New-R4Row -Seq $i -Wall 16668 }
$wallFail = Write-Fixture 'work_pass_wall_fail.jsonl' $wallFailRows
$r = Invoke-Summary $wallFail -Enforce
Assert-True ($r.Code -eq 3) "wall fail expected 3 got $($r.Code)"
Assert-True ($r.Json.wall_gate_ok -eq $false) 'wall fail gate expected false'
Assert-True ($r.Json.frame_gate_ok -eq $true) 'wall fail fixture frame gate expected true'

# 4. Exact boundary 16667 passes, 16668 fails.
$boundRows = @()
for ($i = 1; $i -le 20; $i++) {
  $boundRows += New-R4Row -Seq $i -InUs 100 -State 0 -Layout 0 -Draw 0 -Present 16567 -Wall 16667 -DisplayValid $true
}
$bound = Write-Fixture 'boundary_16667.jsonl' $boundRows
$r = Invoke-Summary $bound -Enforce
Assert-True ($r.Code -eq 5) "boundary expected 5 got $($r.Code)"
Assert-True ($r.Json.frame_gate_ok -eq $true) 'boundary frame gate expected true'
Assert-True ($r.Json.wall_gate_ok -eq $true) 'boundary wall gate expected true'
$overRows = @()
for ($i = 1; $i -le 20; $i++) {
  $overRows += New-R4Row -Seq $i -InUs 100 -State 0 -Layout 0 -Draw 0 -Present 16568 -Wall 16668
}
$over = Write-Fixture 'over_16668.jsonl' $overRows
$r = Invoke-Summary $over -Enforce
Assert-True ($r.Code -eq 3) "16668 expected 3 got $($r.Code)"
Assert-True ($r.Json.frame_gate_ok -eq $false) '16668 frame gate expected false'

# 5. P95 normal but sample incomplete.
$incomplete = Write-Fixture 'p95_ok_incomplete.jsonl' (@($goodRows) + @('{"frame_seq":'))
$r = Invoke-Summary $incomplete -Enforce
Assert-True ($r.Code -eq 4) "incomplete expected 4 got $($r.Code)"
Assert-True ($r.Json.trace_valid -eq $false) 'incomplete trace_valid expected false'
Assert-True ($r.Json.acceptance_status -eq 'BLOCKED') "incomplete status expected BLOCKED got $($r.Json.acceptance_status)"

# 6. Duplicate display timestamp.
$dupRows = @(
  (New-R4Row -Seq 1 -DisplayValid $true -DisplayObserved 2000000),
  (New-R4Row -Seq 2 -DisplayValid $true -DisplayObserved 2000000)
)
$dup = Write-Fixture 'duplicate_display.jsonl' $dupRows
$r = Invoke-Summary $dup -Enforce
Assert-True ($r.Code -eq 4) "duplicate display expected 4 got $($r.Code)"
Assert-True ($r.Json.duplicate_display_timestamps -ge 1) 'duplicate display timestamp not counted'
Assert-True ($r.Json.trace_valid -eq $false) 'duplicate display trace_valid expected false'

# 7. Forged/unlinked display id.
$fakeRows = @(
  (New-R4Row -Seq 1 -DisplayValid $true -FakeDisplayIdentity $true)
)
$fake = Write-Fixture 'fake_display_id.jsonl' $fakeRows
$r = Invoke-Summary $fake -Enforce
Assert-True ($r.Code -eq 4) "fake display id expected 4 got $($r.Code)"
Assert-True ($r.Json.missing_display_identity -ge 1) 'fake display identity not flagged'
Assert-True ($r.Json.trace_valid -eq $false) 'fake display trace_valid expected false'

# 8. Missing GPU data.
$noGpuRows = @()
for ($i = 1; $i -le 20; $i++) { $noGpuRows += New-R4Row -Seq $i -DisplayValid $true -GpuStatus 'unavailable' }
$noGpu = Write-Fixture 'missing_gpu.jsonl' $noGpuRows
$r = Invoke-Summary $noGpu -Enforce
Assert-True ($r.Code -eq 4) "missing gpu expected 4 got $($r.Code)"
Assert-True ($r.Json.gpu_measurement_valid -eq $false) 'missing gpu measurement valid expected false'

# 9. Negative phase.
$neg = Write-Fixture 'negative_phase.jsonl' @((New-R4Row -Seq 1 -InUs -5))
$r = Invoke-Summary $neg -Enforce
Assert-True ($r.Code -eq 4) "negative phase expected 4 got $($r.Code)"
Assert-True ($r.Json.negative_phases -ge 1) 'negative phase not counted'

# 10. Non-monotonic timestamps.
$nonMono = Write-Fixture 'non_monotonic.jsonl' @(
  (New-R4Row -Seq 1 -Clock 2000000),
  (New-R4Row -Seq 2 -Clock 1500000)
)
$r = Invoke-Summary $nonMono -Enforce
Assert-True ($r.Code -eq 4) "non-monotonic expected 4 got $($r.Code)"
Assert-True ($r.Json.bad_timestamps -ge 1) 'non-monotonic timestamp not counted'

# 11. Empty file.
$empty = Write-Fixture 'empty.jsonl' @()
$r = Invoke-Summary $empty -Enforce
Assert-True ($r.Code -eq 2) "empty expected 2 got $($r.Code)"

# 12. Partially corrupted JSONL.
$partial = Write-Fixture 'partial_corrupt.jsonl' (@($goodRows[0..9]) + @('{not json') + @($goodRows[10..19]))
$r = Invoke-Summary $partial -Enforce
Assert-True ($r.Code -eq 4) "partial corrupt expected 4 got $($r.Code)"
Assert-True ($r.Json.skipped_lines -ge 1) 'partial corrupt skipped count missing'
Assert-True ($r.Json.trace_valid -eq $false) 'partial corrupt trace_valid expected false'

# 12b. Missing display evidence is BLOCKED (insufficient measurement evidence).
$noDispRows = @()
for ($i = 1; $i -le 20; $i++) { $noDispRows += New-R4Row -Seq $i -DisplayValid $false }
$noDisp = Write-Fixture 'missing_display_evidence.jsonl' $noDispRows
$r = Invoke-Summary $noDisp -Enforce
Assert-True ($r.Code -eq 4) "missing display evidence expected 4 got $($r.Code)"
Assert-True ($r.Json.acceptance_status -eq 'BLOCKED') "missing display evidence status expected BLOCKED got $($r.Json.acceptance_status)"
Assert-True ($r.Json.display_samples -eq 0) 'missing display evidence samples expected 0'

# 13. NaN / Infinity / out-of-range.
$badNum = Write-Fixture 'nan_inf.jsonl' @((New-R4Row -Seq 1), (New-R4Row -Seq 2 -BadNumber $true))
$r = Invoke-Summary $badNum -Enforce
Assert-True ($r.Code -eq 4) "NaN expected 4 got $($r.Code)"
Assert-True ($r.Json.non_finite_values -ge 1) 'NaN/non-finite not counted'

# 14. Independent rounds: one fails, the other passes (no merged sample).
$rGood = Invoke-Summary $good -Enforce
$rFail = Invoke-Summary $wallFail -Enforce
Assert-True ($rGood.Json.samples -eq 20 -and $rFail.Json.samples -eq 20) 'rounds were merged or truncated'
Assert-True ($rGood.Json.acceptance_status -ne 'FAIL' -and $rFail.Json.acceptance_status -eq 'FAIL') 'single-round failure masked by another round'

# 15. Audit review-mixed.log evidence must be rejected as misleading.
$reviewLog = Join-Path $root '_build/r4/review-mixed.log'
if (Test-Path $reviewLog) {
  $r = Invoke-Summary $reviewLog -Enforce
  Assert-True ($r.Code -ne 0) "audit review-mixed.log must not pass strict acceptance (code=$($r.Code))"
  Assert-True ($r.Json.trace_valid -eq $false) 'audit review-mixed.log trace_valid expected false'
  Assert-True ($r.Json.duplicate_display_timestamps -gt 0) 'audit duplicate timestamps not detected'
  Assert-True ($r.Json.legacy_circular_present -gt 0) 'audit circular presented_seq proof not detected'
  Assert-True ($r.Json.legacy_schema_rows -eq 300) "audit legacy rows expected 300 got $($r.Json.legacy_schema_rows)"
  Write-Host "ACCEPT_AUDIT_REVIEW_LOG duplicates=$($r.Json.duplicate_display_timestamps) circular=$($r.Json.legacy_circular_present) skipped=$($r.Json.skipped_lines) status=$($r.Json.acceptance_status) code=$($r.Code)"
} else {
  Write-Host 'ACCEPT_TEST NOTE: _build/r4/review-mixed.log not present; skipped audit-log regression'
}

if ($failures -gt 0) {
  Write-Host "ACCEPT_TEST FAILED failures=$failures"
  exit 1
}
Write-Host 'ACCEPT_TEST PASSED'
exit 0
