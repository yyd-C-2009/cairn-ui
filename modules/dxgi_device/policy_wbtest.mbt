///|
/// Fixture/mock-based tests for DXGI adapter selection, fallback reasons,
/// explicit WARP policy, validation, and recovery reason composition. These
/// do NOT claim real hardware validation.

///|
fn test_adapter(
  index : Int32,
  desc : String,
  low : UInt32,
  high : Int32,
  software : Bool,
  feature_level : Int32,
  probe_hresult : Int32,
) -> AdapterInfo {
  {
    index,
    description: desc,
    vendor_id: 0x10DEU,
    device_id: 0x1234U,
    subsystem_id: 0U,
    revision: 0U,
    luid: { low, high, },
    dedicated_video_memory: 1024UL,
    dedicated_system_memory: 0UL,
    shared_system_memory: 2048UL,
    kind: if software {
      Software
    } else {
      Hardware
    },
    is_remote: false,
    feature_level,
    feature_level_name: feature_level_name(feature_level),
    probe_hresult,
    fallback_reasons: [],
  }
}

///|
fn test_details(
  adapter : AdapterInfo,
  is_warp : Bool,
  flip_fallback : Bool,
  flip_hr : Int32,
) -> AttemptDetails {
  {
    native_handle: 0x1000UL,
    adapter,
    feature_level: adapter.feature_level,
    is_warp,
    width: 640,
    height: 480,
    format: DXGI_FORMAT_B8G8R8A8_UNORM,
    swap_effect: if flip_fallback {
      SWAP_EFFECT_FLIP_SEQUENTIAL
    } else {
      SWAP_EFFECT_FLIP_DISCARD
    },
    buffer_count: 2,
    owns_window: true,
    flip_discard_hresult: flip_hr,
    flip_fallback_used: flip_fallback,
  }
}

///|
priv struct MockBackend {
  outcomes : Array[AttemptOutcome]
  calls : Array[AttemptTarget]
}

///|
impl AttemptBackend for MockBackend with fn attempt(self, target) {
  let index = self.calls.length()
  self.calls.push(target)
  if index < self.outcomes.length() {
    self.outcomes[index]
  } else {
    AttemptFailed({
      hresult: -1,
      stage: D3d11CreateDevice,
      detail: "mock: no scripted attempt outcome",
    })
  }
}

///|
fn test_device_info(adapter : AdapterInfo) -> DeviceInfo {
  {
    adapter,
    feature_level: adapter.feature_level,
    feature_level_name: feature_level_name(adapter.feature_level),
    is_warp: false,
    width: 640,
    height: 480,
    format: DXGI_FORMAT_B8G8R8A8_UNORM,
    format_name: format_name(DXGI_FORMAT_B8G8R8A8_UNORM),
    swap_effect: SWAP_EFFECT_FLIP_DISCARD,
    swap_effect_name: swap_effect_name(SWAP_EFFECT_FLIP_DISCARD),
    buffer_count: 2,
    owns_window: true,
    fallback_reasons: [],
    recovery_count: 0,
  }
}

///|
test "fixture policy: hardware adapter selected with empty fallback reasons" {
  let adapter = test_adapter(
    0,
    "Fixture GPU",
    1U,
    0,
    false,
    FEATURE_LEVEL_11_0,
    0,
  )
  let adapters = [adapter]
  let backend : MockBackend = {
    outcomes: [AttemptSucceeded(test_details(adapter, false, false, 0))],
    calls: [],
  }
  match plan_create(backend, adapters, DeviceOptions::new(640, 480)) {
    Ok(outcome) => {
      assert_eq(outcome.fallback_reasons.length(), 0)
      assert_eq(outcome.details.adapter.luid.low, 1U)
      assert_eq(outcome.details.swap_effect, SWAP_EFFECT_FLIP_DISCARD)
    }
    Err(err) => {
      println(err.to_string())
      assert_true(false)
    }
  }
  assert_eq(backend.calls.length(), 1)
  match backend.calls[0] {
    Hardware(luid) => assert_eq(luid.low, 1U)
    Warp => assert_true(false)
  }
}

///|
test "fixture policy: explicit WARP is recorded and skips hardware" {
  let hw = test_adapter(0, "Fixture GPU", 7U, 0, false, FEATURE_LEVEL_11_0, 0)
  let warp_adapter = test_adapter(
    1,
    "Fixture WARP",
    0U,
    0,
    true,
    FEATURE_LEVEL_11_0,
    0,
  )
  let backend : MockBackend = {
    outcomes: [AttemptSucceeded(test_details(warp_adapter, true, false, 0))],
    calls: [],
  }
  let options = DeviceOptions::warp(320, 200)
  match plan_create(backend, [hw], options) {
    Ok(outcome) => {
      assert_true(outcome.details.is_warp)
      assert_eq(outcome.fallback_reasons.length(), 1)
      match outcome.fallback_reasons[0] {
        ExplicitWarpRequested => assert_true(true)
        _ => assert_true(false)
      }
    }
    Err(err) => {
      println(err.to_string())
      assert_true(false)
    }
  }
  assert_eq(backend.calls.length(), 1)
  match backend.calls[0] {
    Warp => assert_true(true)
    Hardware(_) => assert_true(false)
  }
}

///|
test "fixture policy: hardware failures fall back to WARP with reasons preserved" {
  let hw1 = test_adapter(0, "GPU One", 10U, 0, false, FEATURE_LEVEL_11_0, 0)
  let hw2 = test_adapter(1, "GPU Two", 20U, 1, false, FEATURE_LEVEL_11_1, 0)
  let warp_adapter = test_adapter(
    2,
    "Fixture WARP",
    0U,
    0,
    true,
    FEATURE_LEVEL_11_0,
    0,
  )
  let fail1 : HResultStage = {
    hresult: -2005270524,
    stage: D3d11CreateDevice,
    detail: "first hardware create failed",
  }
  let fail2 : HResultStage = {
    hresult: -2005270521,
    stage: SwapChainCreate,
    detail: "second hardware swapchain failed",
  }
  let backend : MockBackend = {
    outcomes: [
      AttemptFailed(fail1),
      AttemptFailed(fail2),
      AttemptSucceeded(test_details(warp_adapter, true, false, 0)),
    ],
    calls: [],
  }
  match plan_create(backend, [hw1, hw2], DeviceOptions::new(640, 480)) {
    Ok(outcome) => {
      assert_true(outcome.details.is_warp)
      assert_eq(backend.calls.length(), 3)
      assert_eq(outcome.fallback_reasons.length(), 4)
      match outcome.fallback_reasons[0] {
        HardwareAttemptFailed(err) => {
          assert_eq(err.hresult, -2005270524)
          match err.stage {
            D3d11CreateDevice => assert_true(true)
            _ => assert_true(false)
          }
        }
        _ => assert_true(false)
      }
      match outcome.fallback_reasons[1] {
        HardwareAttemptFailed(err) => {
          assert_eq(err.hresult, -2005270521)
          match err.stage {
            SwapChainCreate => assert_true(true)
            _ => assert_true(false)
          }
        }
        _ => assert_true(false)
      }
      match outcome.fallback_reasons[2] {
        HardwareUnavailable => assert_true(true)
        _ => assert_true(false)
      }
      match outcome.fallback_reasons[3] {
        FallbackToWarp => assert_true(true)
        _ => assert_true(false)
      }
    }
    Err(err) => {
      println(err.to_string())
      assert_true(false)
    }
  }
  match backend.calls[2] {
    Warp => assert_true(true)
    Hardware(_) => assert_true(false)
  }
}

///|
test "fixture policy: WARP failure preserves exact HRESULT and stage" {
  let hw = test_adapter(0, "GPU One", 10U, 0, false, FEATURE_LEVEL_11_0, 0)
  let fail_hw : HResultStage = {
    hresult: -2005270524,
    stage: D3d11CreateDevice,
    detail: "hardware failed",
  }
  let fail_warp : HResultStage = {
    hresult: -2005270523,
    stage: SwapChainCreate,
    detail: "warp swapchain failed",
  }
  let backend : MockBackend = {
    outcomes: [AttemptFailed(fail_hw), AttemptFailed(fail_warp)],
    calls: [],
  }
  match plan_create(backend, [hw], DeviceOptions::new(640, 480)) {
    Ok(_) => assert_true(false)
    Err(err) => {
      assert_eq(err.hresult, -2005270523)
      match err.stage {
        SwapChainCreate => assert_true(true)
        _ => assert_true(false)
      }
      assert_eq(err.fallback_reasons.length(), 4)
      match err.fallback_reasons[2] {
        FallbackToWarp => assert_true(true)
        _ => assert_true(false)
      }
      match err.fallback_reasons[3] {
        WarpAttemptFailed(warp_err) => assert_eq(warp_err.hresult, -2005270523)
        _ => assert_true(false)
      }
    }
  }
  assert_eq(backend.calls.length(), 2)
}

///|
test "fixture policy: no hardware and fallback disabled reports no hardware" {
  let software = test_adapter(
    0,
    "Basic Render Driver",
    0U,
    0,
    true,
    FEATURE_LEVEL_11_0,
    0,
  )
  let backend : MockBackend = { outcomes: [], calls: [], }
  let mut options = DeviceOptions::new(640, 480)
  options = { ..options, allow_warp_fallback: false, }
  match plan_create(backend, [software], options) {
    Ok(_) => assert_true(false)
    Err(err) => {
      assert_eq(err.hresult, 0)
      match err.stage {
        EnumerateAdapters => assert_true(true)
        _ => assert_true(false)
      }
      assert_eq(err.fallback_reasons.length(), 1)
      match err.fallback_reasons[0] {
        NoHardwareAdapter => assert_true(true)
        _ => assert_true(false)
      }
    }
  }
  assert_eq(backend.calls.length(), 0)
}

///|
test "fixture policy: preferred LUID selects preferred adapter or reports missing" {
  let hw1 = test_adapter(0, "GPU One", 10U, 0, false, FEATURE_LEVEL_11_0, 0)
  let hw2 = test_adapter(1, "GPU Two", 20U, 0, false, FEATURE_LEVEL_11_0, 0)
  let backend : MockBackend = {
    outcomes: [AttemptSucceeded(test_details(hw2, false, false, 0))],
    calls: [],
  }
  let options = {
    ..DeviceOptions::new(640, 480),
    preferred_luid: Some({ low: 20U, high: 0, }),
  }
  match plan_create(backend, [hw1, hw2], options) {
    Ok(outcome) => {
      assert_eq(outcome.fallback_reasons.length(), 0)
      assert_eq(outcome.details.adapter.luid.low, 20U)
    }
    Err(err) => {
      println(err.to_string())
      assert_true(false)
    }
  }
  assert_eq(backend.calls.length(), 1)
  match backend.calls[0] {
    Hardware(luid) => assert_eq(luid.low, 20U)
    Warp => assert_true(false)
  }
  let backend2 : MockBackend = {
    outcomes: [AttemptSucceeded(test_details(hw1, false, false, 0))],
    calls: [],
  }
  let options2 = {
    ..DeviceOptions::new(640, 480),
    preferred_luid: Some({ low: 999U, high: 0, }),
  }
  match plan_create(backend2, [hw1, hw2], options2) {
    Ok(outcome) => {
      assert_eq(outcome.fallback_reasons.length(), 1)
      match outcome.fallback_reasons[0] {
        PreferredAdapterNotFound(luid) => assert_eq(luid.low, 999U)
        _ => assert_true(false)
      }
    }
    Err(err) => {
      println(err.to_string())
      assert_true(false)
    }
  }
}

///|
test "fixture policy: probe failure skipped and FLIP_DISCARD fallback recorded" {
  let bad = test_adapter(0, "Broken GPU", 5U, 0, false, 0, -2005270524)
  let backend : MockBackend = { outcomes: [], calls: [], }
  let mut no_fallback = DeviceOptions::new(640, 480)
  no_fallback = { ..no_fallback, allow_warp_fallback: false, }
  match plan_create(backend, [bad], no_fallback) {
    Ok(_) => assert_true(false)
    Err(err) => {
      assert_eq(err.hresult, -2005270524)
      match err.stage {
        AdapterProbe => assert_true(true)
        _ => assert_true(false)
      }
      assert_eq(err.fallback_reasons.length(), 2)
      match err.fallback_reasons[0] {
        AdapterProbeFailed(probe) => assert_eq(probe.hresult, -2005270524)
        _ => assert_true(false)
      }
      match err.fallback_reasons[1] {
        HardwareUnavailable => assert_true(true)
        _ => assert_true(false)
      }
    }
  }
  assert_eq(backend.calls.length(), 0)

  let good = test_adapter(1, "GPU One", 6U, 0, false, FEATURE_LEVEL_11_0, 0)
  let backend2 : MockBackend = {
    outcomes: [AttemptSucceeded(test_details(good, false, true, -2005270524))],
    calls: [],
  }
  match plan_create(backend2, [good], DeviceOptions::new(640, 480)) {
    Ok(outcome) => {
      assert_eq(outcome.details.swap_effect, SWAP_EFFECT_FLIP_SEQUENTIAL)
      assert_eq(outcome.fallback_reasons.length(), 1)
      match outcome.fallback_reasons[0] {
        FlipDiscardUnsupported(err) => {
          assert_eq(err.hresult, -2005270524)
          match err.stage {
            SwapChainCreate => assert_true(true)
            _ => assert_true(false)
          }
        }
        _ => assert_true(false)
      }
    }
    Err(err) => {
      println(err.to_string())
      assert_true(false)
    }
  }
}

///|
test "fixture recovery: reasons compose old + DeviceLost + retry reasons" {
  let old : Array[FallbackReason] = [ExplicitWarpRequested]
  let lost : HResultStage = {
    hresult: HRESULT_DXGI_ERROR_DEVICE_REMOVED,
    stage: DeviceStatus,
    detail: "device removed",
  }
  let retry : Array[FallbackReason] = [FallbackToWarp]
  let reasons = recovery_reasons(old, lost, retry)
  assert_eq(reasons.length(), 3)
  match reasons[0] {
    ExplicitWarpRequested => assert_true(true)
    _ => assert_true(false)
  }
  match reasons[1] {
    DeviceLost(err) => {
      assert_eq(err.hresult, HRESULT_DXGI_ERROR_DEVICE_REMOVED)
      match err.stage {
        DeviceStatus => assert_true(true)
        _ => assert_true(false)
      }
    }
    _ => assert_true(false)
  }
  match reasons[2] {
    FallbackToWarp => assert_true(true)
    _ => assert_true(false)
  }
  // Mutating the returned array must not mutate the old snapshot.
  reasons.push(NoHardwareAdapter)
  assert_eq(old.length(), 1)
}

///|
test "fixture device validation and disposed behavior without hardware" {
  let adapter = test_adapter(
    0,
    "Fixture GPU",
    1U,
    0,
    false,
    FEATURE_LEVEL_11_0,
    0,
  )
  let info = test_device_info(adapter)
  let device : Device = {
    native_handle: 0UL,
    info,
    options: DeviceOptions::new(640, 480),
    disposed: false,
  }
  // native_handle 0 means disposed/unavailable for operations.
  assert_true(device.is_disposed())
  match device.resize(0, 10) {
    Ok(_) => assert_true(false)
    Err(err) => {
      match err.stage {
        DeviceDisposed => assert_true(true)
        _ => assert_true(false)
      }
      assert_eq(err.hresult, HRESULT_E_HANDLE)
    }
  }
  match device.present(sync_interval=9) {
    Ok(_) => assert_true(false)
    Err(err) =>
      match err.stage {
        DeviceDisposed => assert_true(true)
        _ => assert_true(false)
      }
  }
  assert_eq(device.borrowed_device_ptr(), 0UL)
  assert_eq(device.borrowed_swapchain_ptr(), 0UL)
  match device.device_status() {
    Disposed => assert_true(true)
    _ => assert_true(false)
  }
  device.dispose()
  assert_true(device.is_disposed())
  // Invalid dimensions are rejected before touching a native handle.
  let device2 : Device = {
    native_handle: 12345UL,
    info,
    options: DeviceOptions::new(640, 480),
    disposed: false,
  }
  match device2.resize(0, 10) {
    Ok(_) => assert_true(false)
    Err(err) => {
      match err.stage {
        InvalidArgument => assert_true(true)
        _ => assert_true(false)
      }
      assert_eq(err.hresult, HRESULT_E_INVALIDARG)
    }
  }
  match device2.resize(16385, 10) {
    Ok(_) => assert_true(false)
    Err(err) =>
      match err.stage {
        InvalidArgument => assert_true(true)
        _ => assert_true(false)
      }
  }
}

///|
test "fixture helpers: names map expected codes" {
  assert_eq(feature_level_name(FEATURE_LEVEL_11_0), "11_0")
  assert_eq(feature_level_name(FEATURE_LEVEL_11_1), "11_1")
  assert_eq(feature_level_name(FEATURE_LEVEL_10_1), "10_1")
  assert_eq(feature_level_name(0), "unavailable")
  assert_eq(swap_effect_name(SWAP_EFFECT_FLIP_DISCARD), "FLIP_DISCARD")
  assert_eq(swap_effect_name(SWAP_EFFECT_FLIP_SEQUENTIAL), "FLIP_SEQUENTIAL")
  assert_eq(format_name(DXGI_FORMAT_B8G8R8A8_UNORM), "B8G8R8A8_UNORM")
  assert_true(hresult_is_failure(-1))
  assert_false(hresult_is_failure(0))
  let luid : Luid = { low: 42U, high: -1, }
  assert_eq(luid.to_string(), "LUID(high=-1,low=42)")
}
