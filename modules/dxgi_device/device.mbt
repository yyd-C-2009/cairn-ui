///|
/// Exact HRESULT bit patterns used by DXGI's MoonBit-side validation paths.
pub const HRESULT_E_INVALIDARG : Int32 = -2147024809

///|
pub const HRESULT_E_HANDLE : Int32 = -2147024890

///|
pub const HRESULT_E_OUTOFMEMORY : Int32 = -2147024882

///|
pub const HRESULT_DXGI_ERROR_DEVICE_REMOVED : Int32 = -2005270523

///|
pub const HRESULT_DXGI_ERROR_DEVICE_RESET : Int32 = -2005270521

///|
/// Internal target for a device+swapchain creation attempt.
priv enum AttemptTarget {
  Hardware(Luid)
  Warp
}

///|
/// Successful backend attempt details, including the owned native handle.
priv struct AttemptDetails {
  native_handle : UInt64
  adapter : AdapterInfo
  feature_level : Int32
  is_warp : Bool
  width : Int32
  height : Int32
  format : Int32
  swap_effect : Int32
  buffer_count : Int32
  owns_window : Bool
  flip_discard_hresult : Int32
  flip_fallback_used : Bool
}

///|
priv enum AttemptOutcome {
  AttemptSucceeded(AttemptDetails)
  AttemptFailed(HResultStage)
}

///|
/// Backend abstraction so adapter-selection/fallback policy can be verified
/// with a local mock, independently from the real Windows stub.
priv trait AttemptBackend {
  fn attempt(Self, AttemptTarget) -> AttemptOutcome
}

///|
priv struct RealBackend {
  width : Int32
  height : Int32
  hwnd : UInt64
}

///|
fn map_flags(flags : UInt32, is_warp : Bool) -> (AdapterKind, Bool) {
  let software = (flags & 2U) != 0U || is_warp
  let remote = (flags & 1U) != 0U
  (if software { Software } else { Hardware }, remote)
}

///|
fn read_device_details(handle : UInt64) -> AttemptDetails {
  let flags = cairn_dxgi_device_adapter_flags(handle)
  let is_warp = cairn_dxgi_device_is_warp(handle) != 0
  let (kind, is_remote) = map_flags(flags, is_warp)
  let feature_level = cairn_dxgi_device_feature_level(handle)
  let description = decode_utf8(cairn_dxgi_device_adapter_description(handle))
  let adapter : AdapterInfo = {
    index: -1,
    description,
    vendor_id: cairn_dxgi_device_vendor_id(handle),
    device_id: cairn_dxgi_device_device_id(handle),
    subsystem_id: cairn_dxgi_device_subsystem_id(handle),
    revision: cairn_dxgi_device_revision(handle),
    luid: {
      low: cairn_dxgi_device_luid_low(handle),
      high: cairn_dxgi_device_luid_high(handle),
    },
    dedicated_video_memory: cairn_dxgi_device_dedicated_video_memory(handle),
    dedicated_system_memory: cairn_dxgi_device_dedicated_system_memory(handle),
    shared_system_memory: cairn_dxgi_device_shared_system_memory(handle),
    kind,
    is_remote,
    feature_level,
    feature_level_name: feature_level_name(feature_level),
    probe_hresult: 0,
    fallback_reasons: [],
  }
  {
    native_handle: handle,
    adapter,
    feature_level,
    is_warp,
    width: cairn_dxgi_device_width(handle),
    height: cairn_dxgi_device_height(handle),
    format: cairn_dxgi_device_format(handle),
    swap_effect: cairn_dxgi_device_swap_effect(handle),
    buffer_count: cairn_dxgi_device_buffer_count(handle),
    owns_window: cairn_dxgi_device_owns_window(handle) != 0,
    flip_discard_hresult: 0,
    flip_fallback_used: false,
  }
}

///|
impl AttemptBackend for RealBackend with fn attempt(self, target) {
  let (force_warp, luid_low, luid_high) = match target {
    Warp => (true, 0U, 0)
    Hardware(luid) => (false, luid.low, luid.high)
  }
  let result = cairn_dxgi_device_attempt_create(
    if force_warp {
      1
    } else {
      0
    },
    luid_low,
    luid_high,
    self.width,
    self.height,
    self.hwnd,
  )
  if result == 0UL {
    return AttemptFailed({
      hresult: HRESULT_E_OUTOFMEMORY,
      stage: Allocate,
      detail: "failed to allocate native create result",
    })
  }
  let ok = cairn_dxgi_result_ok(result) != 0
  let hresult = cairn_dxgi_result_hresult(result)
  let stage = GpuStage::from_code(cairn_dxgi_result_stage(result))
  let detail = decode_utf8(cairn_dxgi_result_detail(result))
  let flip_discard_hresult = cairn_dxgi_result_flip_discard_hresult(result)
  let flip_fallback_used = cairn_dxgi_result_flip_fallback_used(result) != 0
  if !ok {
    cairn_dxgi_result_release(result)
    return AttemptFailed({ hresult, stage, detail, })
  }
  let handle = cairn_dxgi_result_take_device(result)
  cairn_dxgi_result_release(result)
  if handle == 0UL {
    return AttemptFailed({
      hresult: HRESULT_E_OUTOFMEMORY,
      stage: Allocate,
      detail: "native create result had no device handle",
    })
  }
  let details = read_device_details(handle)
  let details = { ..details, flip_discard_hresult, flip_fallback_used, }
  AttemptSucceeded(details)
}

///|
/// Enumerate every DXGI adapter (hardware and software), probe a temporary
/// D3D11 device for each adapter's highest feature level, and record the LUID,
/// feature level, and per-adapter fallback/probe reasons.
pub fn enumerate_adapters() -> Result[Array[AdapterInfo], GpuError] {
  let list = cairn_dxgi_adapters_enumerate()
  if list == 0UL {
    return Err({
      hresult: HRESULT_E_OUTOFMEMORY,
      stage: Allocate,
      detail: "failed to allocate adapter enumeration result",
      fallback_reasons: [],
    })
  }
  let enum_hresult = cairn_dxgi_adapters_hresult(list)
  let enum_stage = GpuStage::from_code(cairn_dxgi_adapters_stage(list))
  if hresult_is_failure(enum_hresult) {
    cairn_dxgi_adapters_release(list)
    return Err({
      hresult: enum_hresult,
      stage: enum_stage,
      detail: "DXGI adapter enumeration failed",
      fallback_reasons: [],
    })
  }
  let count = cairn_dxgi_adapters_count(list)
  let adapters : Array[AdapterInfo] = []
  for index in 0..<count {
    let is_software = cairn_dxgi_adapter_is_software(list, index) != 0
    let flags = cairn_dxgi_adapter_flags(list, index)
    let feature_level = cairn_dxgi_adapter_feature_level(list, index)
    let probe_hresult = cairn_dxgi_adapter_probe_hresult(list, index)
    let reasons : Array[FallbackReason] = []
    if is_software {
      reasons.push(SoftwareAdapter)
    }
    if probe_hresult < 0 || feature_level <= 0 {
      reasons.push(
        AdapterProbeFailed({
          hresult: probe_hresult,
          stage: AdapterProbe,
          detail: "D3D11CreateDevice feature level probe failed",
        }),
      )
    }
    let info : AdapterInfo = {
      index,
      description: decode_utf8(cairn_dxgi_adapter_description(list, index)),
      vendor_id: cairn_dxgi_adapter_vendor_id(list, index),
      device_id: cairn_dxgi_adapter_device_id(list, index),
      subsystem_id: cairn_dxgi_adapter_subsystem_id(list, index),
      revision: cairn_dxgi_adapter_revision(list, index),
      luid: {
        low: cairn_dxgi_adapter_luid_low(list, index),
        high: cairn_dxgi_adapter_luid_high(list, index),
      },
      dedicated_video_memory: cairn_dxgi_adapter_dedicated_video_memory(list, index),
      dedicated_system_memory: cairn_dxgi_adapter_dedicated_system_memory(list, index),
      shared_system_memory: cairn_dxgi_adapter_shared_system_memory(list, index),
      kind: if is_software {
        Software
      } else {
        Hardware
      },
      is_remote: (flags & 1U) != 0U,
      feature_level,
      feature_level_name: feature_level_name(feature_level),
      probe_hresult,
      fallback_reasons: reasons,
    }
    adapters.push(info)
  }
  cairn_dxgi_adapters_release(list)
  Ok(adapters)
}

///|
/// Enumerate only hardware adapters (filters out DXGI software adapters).
pub fn enumerate_hardware_adapters() -> Result[Array[AdapterInfo], GpuError] {
  match enumerate_adapters() {
    Err(err) => Err(err)
    Ok(all) => {
      let hardware : Array[AdapterInfo] = []
      for adapter in all {
        match adapter.kind {
          Hardware => hardware.push(adapter)
          Software => ()
        }
      }
      Ok(hardware)
    }
  }
}

///|
priv struct CreateOutcome {
  details : AttemptDetails
  fallback_reasons : Array[FallbackReason]
}

///|
fn[B : AttemptBackend] plan_create(
  backend : B,
  adapters : Array[AdapterInfo],
  options : DeviceOptions,
) -> Result[CreateOutcome, GpuError] {
  let reasons : Array[FallbackReason] = []
  if options.force_warp {
    reasons.push(ExplicitWarpRequested)
    match backend.attempt(Warp) {
      AttemptSucceeded(details) => {
        if details.flip_fallback_used {
          reasons.push(
            FlipDiscardUnsupported({
              hresult: details.flip_discard_hresult,
              stage: SwapChainCreate,
              detail: "FLIP_DISCARD failed; created FLIP_SEQUENTIAL flip swapchain",
            }),
          )
        }
        return Ok({ details, fallback_reasons: reasons, })
      }
      AttemptFailed(err) => {
        reasons.push(WarpAttemptFailed(err))
        return Err({
          hresult: err.hresult,
          stage: err.stage,
          detail: err.detail,
          fallback_reasons: reasons,
        })
      }
    }
  }
  let hardware : Array[AdapterInfo] = []
  for adapter in adapters {
    match adapter.kind {
      Hardware => hardware.push(adapter)
      Software => ()
    }
  }
  let mut preferred_index = -1
  match options.preferred_luid {
    None => ()
    Some(luid) => {
      for i in 0..<hardware.length() {
        if hardware[i].luid.low == luid.low &&
          hardware[i].luid.high == luid.high {
          preferred_index = i
        }
      }
      if preferred_index < 0 {
        reasons.push(PreferredAdapterNotFound(luid))
      }
    }
  }
  let ordered : Array[AdapterInfo] = []
  if preferred_index >= 0 {
    ordered.push(hardware[preferred_index])
    for i in 0..<hardware.length() {
      if i != preferred_index {
        ordered.push(hardware[i])
      }
    }
  } else {
    for adapter in hardware {
      ordered.push(adapter)
    }
  }
  let mut last_failure : HResultStage? = None
  for adapter in ordered {
    if adapter.feature_level <= 0 || adapter.probe_hresult < 0 {
      let err : HResultStage = {
        hresult: adapter.probe_hresult,
        stage: AdapterProbe,
        detail: "adapter feature level probe unavailable",
      }
      reasons.push(AdapterProbeFailed(err))
      last_failure = Some(err)
      continue
    }
    match backend.attempt(Hardware(adapter.luid)) {
      AttemptSucceeded(details) => {
        if details.flip_fallback_used {
          reasons.push(
            FlipDiscardUnsupported({
              hresult: details.flip_discard_hresult,
              stage: SwapChainCreate,
              detail: "FLIP_DISCARD failed; created FLIP_SEQUENTIAL flip swapchain",
            }),
          )
        }
        return Ok({ details, fallback_reasons: reasons, })
      }
      AttemptFailed(err) => {
        reasons.push(HardwareAttemptFailed(err))
        last_failure = Some(err)
      }
    }
  }
  if hardware.length() == 0 {
    reasons.push(NoHardwareAdapter)
  } else {
    reasons.push(HardwareUnavailable)
  }
  if options.allow_warp_fallback {
    reasons.push(FallbackToWarp)
    match backend.attempt(Warp) {
      AttemptSucceeded(details) => {
        if details.flip_fallback_used {
          reasons.push(
            FlipDiscardUnsupported({
              hresult: details.flip_discard_hresult,
              stage: SwapChainCreate,
              detail: "FLIP_DISCARD failed; created FLIP_SEQUENTIAL flip swapchain",
            }),
          )
        }
        return Ok({ details, fallback_reasons: reasons, })
      }
      AttemptFailed(err) => {
        reasons.push(WarpAttemptFailed(err))
        return Err({
          hresult: err.hresult,
          stage: err.stage,
          detail: err.detail,
          fallback_reasons: reasons,
        })
      }
    }
  }
  match last_failure {
    Some(err) =>
      Err({
        hresult: err.hresult,
        stage: err.stage,
        detail: err.detail,
        fallback_reasons: reasons,
      })
    None =>
      Err({
        hresult: 0,
        stage: EnumerateAdapters,
        detail: "no hardware adapter and WARP fallback disabled",
        fallback_reasons: reasons,
      })
  }
}

///|
priv struct OpenedDevice {
  handle : UInt64
  info : DeviceInfo
}

///|
fn resolve_adapter_index(
  adapters : Array[AdapterInfo],
  adapter : AdapterInfo,
) -> AdapterInfo {
  if adapter.index >= 0 {
    return adapter
  }
  for candidate in adapters {
    if candidate.luid.low == adapter.luid.low &&
      candidate.luid.high == adapter.luid.high {
      return { ..adapter, index: candidate.index, }
    }
  }
  adapter
}

///|
fn open_device(options : DeviceOptions) -> Result[OpenedDevice, GpuError] {
  if options.width <= 0 ||
    options.height <= 0 ||
    options.width > MAX_SWAPCHAIN_DIMENSION ||
    options.height > MAX_SWAPCHAIN_DIMENSION {
    return Err({
      hresult: HRESULT_E_INVALIDARG,
      stage: InvalidArgument,
      detail: "swapchain width/height must be in 1..=16384",
      fallback_reasons: [],
    })
  }
  let adapters = match enumerate_adapters() {
    Err(err) => return Err(err)
    Ok(adapters) => adapters
  }
  let backend : RealBackend = {
    width: options.width,
    height: options.height,
    hwnd: options.hwnd,
  }
  let outcome = match plan_create(backend, adapters, options) {
    Err(err) => return Err(err)
    Ok(outcome) => outcome
  }
  let details = outcome.details
  let selected_adapter = if details.is_warp {
    { ..details.adapter, index: -1, }
  } else {
    resolve_adapter_index(adapters, details.adapter)
  }
  let info : DeviceInfo = {
    adapter: selected_adapter,
    feature_level: details.feature_level,
    feature_level_name: feature_level_name(details.feature_level),
    is_warp: details.is_warp,
    width: details.width,
    height: details.height,
    format: details.format,
    format_name: format_name(details.format),
    swap_effect: details.swap_effect,
    swap_effect_name: swap_effect_name(details.swap_effect),
    buffer_count: details.buffer_count,
    owns_window: details.owns_window,
    fallback_reasons: outcome.fallback_reasons,
    recovery_count: 0,
  }
  Ok({ handle: details.native_handle, info, })
}

///|
/// Create a D3D11 device and flip-model swapchain. Hardware adapters are tried
/// in DXGI order (or preferred LUID first); failures and fallbacks are recorded
/// in `DeviceInfo::fallback_reasons`. Explicit WARP is requested with
/// `DeviceOptions::force_warp` or `DeviceOptions::warp`.
pub fn create_device(options : DeviceOptions) -> Result[Device, GpuError] {
  match open_device(options) {
    Err(err) => Err(err)
    Ok(opened) =>
      Ok({
        native_handle: opened.handle,
        info: opened.info,
        options,
        disposed: false,
      })
  }
}

///|
/// Owns an `ID3D11Device`, its immediate context, and an `IDXGISwapChain1`.
///
/// Borrowed handles:
/// * `borrowed_device_ptr()` returns the borrowed `ID3D11Device*` as UInt64.
/// * `borrowed_swapchain_ptr()` returns the borrowed `IDXGISwapChain1*` as UInt64.
///
/// Both pointers are valid only while this Device is alive and not recovering.
/// The Direct2D renderer and texture pool must call AddRef before retaining them and Release when done; DXGI
/// releases its own references in `dispose()`/`recover()`. Do not Release a
/// borrowed pointer without a matching AddRef.
pub struct Device {
  priv mut native_handle : UInt64
  priv mut info : DeviceInfo
  options : DeviceOptions
  priv mut disposed : Bool
}

///|
pub fn Device::is_disposed(self : Device) -> Bool {
  self.disposed || self.native_handle == 0UL
}

///|
pub fn Device::info(self : Device) -> DeviceInfo {
  {
    ..self.info,
    fallback_reasons: self.info.fallback_reasons.copy(),
    adapter: {
      ..self.info.adapter,
      fallback_reasons: self.info.adapter.fallback_reasons.copy(),
    },
  }
}

///|
pub fn Device::options(self : Device) -> DeviceOptions {
  self.options
}

///|
pub fn Device::width(self : Device) -> Int32 {
  self.info.width
}

///|
pub fn Device::height(self : Device) -> Int32 {
  self.info.height
}

///|
pub fn Device::feature_level(self : Device) -> Int32 {
  self.info.feature_level
}

///|
pub fn Device::feature_level_name(self : Device) -> String {
  self.info.feature_level_name
}

///|
pub fn Device::is_warp(self : Device) -> Bool {
  self.info.is_warp
}

///|
pub fn Device::selected_adapter(self : Device) -> AdapterInfo {
  {
    ..self.info.adapter,
    fallback_reasons: self.info.adapter.fallback_reasons.copy(),
  }
}

///|
pub fn Device::fallback_reasons(self : Device) -> Array[FallbackReason] {
  self.info.fallback_reasons.copy()
}

///|
pub fn Device::borrowed_device_ptr(self : Device) -> UInt64 {
  if self.is_disposed() {
    0UL
  } else {
    cairn_dxgi_device_borrowed_id3d11_device(self.native_handle)
  }
}

///|
pub fn Device::borrowed_swapchain_ptr(self : Device) -> UInt64 {
  if self.is_disposed() {
    0UL
  } else {
    cairn_dxgi_device_borrowed_idxgi_swapchain1(self.native_handle)
  }
}

///|
pub fn Device::dispose(self : Device) -> Unit {
  if self.native_handle != 0UL {
    cairn_dxgi_device_release(self.native_handle)
    self.native_handle = 0UL
  }
  self.disposed = true
}

///|
/// Test-only hook: mark the native device lost so `device_status()` and
/// `recover()` can exercise a controlled rebuild without a real driver reset.
pub fn Device::inject_loss_for_test(self : Device) -> Unit {
  if self.native_handle != 0UL {
    cairn_dxgi_device_test_inject_lost(self.native_handle)
  }
}

///|
fn disposed_error(op : String) -> GpuError {
  {
    hresult: HRESULT_E_HANDLE,
    stage: DeviceDisposed,
    detail: "device is disposed or released; cannot \{op}",
    fallback_reasons: [],
  }
}

///|
fn read_result_error(
  result : UInt64,
  reasons : Array[FallbackReason],
) -> GpuError {
  let hresult = cairn_dxgi_result_hresult(result)
  let stage = GpuStage::from_code(cairn_dxgi_result_stage(result))
  let detail = decode_utf8(cairn_dxgi_result_detail(result))
  { hresult, stage, detail, fallback_reasons: reasons, }
}

///|
/// Resize the flip swapchain. Dimensions must be 1..=16384. On failure the
/// HRESULT and stage are preserved (for example DXGI_ERROR_DEVICE_REMOVED at
/// stage SwapChainResize).
pub fn Device::resize(
  self : Device,
  width : Int32,
  height : Int32,
) -> Result[Unit, GpuError] {
  if self.is_disposed() {
    return Err(disposed_error("resize"))
  }
  if width <= 0 ||
    height <= 0 ||
    width > MAX_SWAPCHAIN_DIMENSION ||
    height > MAX_SWAPCHAIN_DIMENSION {
    return Err({
      hresult: HRESULT_E_INVALIDARG,
      stage: InvalidArgument,
      detail: "swapchain width/height must be in 1..=16384",
      fallback_reasons: self.info.fallback_reasons.copy(),
    })
  }
  let result = cairn_dxgi_device_resize(self.native_handle, width, height)
  if result == 0UL {
    return Err({
      hresult: HRESULT_E_OUTOFMEMORY,
      stage: Allocate,
      detail: "failed to allocate native resize result",
      fallback_reasons: self.info.fallback_reasons.copy(),
    })
  }
  let ok = cairn_dxgi_result_ok(result) != 0
  if ok {
    let actual_width = cairn_dxgi_device_width(self.native_handle)
    let actual_height = cairn_dxgi_device_height(self.native_handle)
    cairn_dxgi_result_release(result)
    self.info = { ..self.info, width: actual_width, height: actual_height, }
    Ok(())
  } else {
    let err = read_result_error(result, self.info.fallback_reasons.copy())
    cairn_dxgi_result_release(result)
    Err(err)
  }
}

///|
/// Present the flip swapchain. `sync_interval` is 0..=4. A device-loss present
/// failure returns the HRESULT at stage Present; call `device_status()` then
/// `recover()`.
pub fn Device::present(
  self : Device,
  sync_interval~ : Int32 = 0,
) -> Result[PresentOutcome, GpuError] {
  if self.is_disposed() {
    return Err(disposed_error("present"))
  }
  if sync_interval < 0 || sync_interval > 4 {
    return Err({
      hresult: HRESULT_E_INVALIDARG,
      stage: InvalidArgument,
      detail: "present sync interval must be in 0..=4",
      fallback_reasons: self.info.fallback_reasons.copy(),
    })
  }
  let result = cairn_dxgi_device_present(self.native_handle, sync_interval)
  if result == 0UL {
    return Err({
      hresult: HRESULT_E_OUTOFMEMORY,
      stage: Allocate,
      detail: "failed to allocate native present result",
      fallback_reasons: self.info.fallback_reasons.copy(),
    })
  }
  let ok = cairn_dxgi_result_ok(result) != 0
  if ok {
    let hresult = cairn_dxgi_result_hresult(result)
    let occluded = cairn_dxgi_result_code(result) != 0
    cairn_dxgi_result_release(result)
    Ok({ hresult, occluded, })
  } else {
    let err = read_result_error(result, self.info.fallback_reasons.copy())
    cairn_dxgi_result_release(result)
    Err(err)
  }
}

///|
/// Query whether the device is healthy, lost (with the preserved
/// `ID3D11Device::GetDeviceRemovedReason` HRESULT), or disposed.
pub fn Device::device_status(self : Device) -> DeviceStatus {
  if self.is_disposed() {
    return Disposed
  }
  let result = cairn_dxgi_device_check_status(self.native_handle)
  if result == 0UL {
    return Lost({
      hresult: HRESULT_E_OUTOFMEMORY,
      stage: Allocate,
      detail: "failed to allocate native status result",
    })
  }
  let ok = cairn_dxgi_result_ok(result) != 0
  let hresult = cairn_dxgi_result_hresult(result)
  let stage = GpuStage::from_code(cairn_dxgi_result_stage(result))
  let detail = decode_utf8(cairn_dxgi_result_detail(result))
  let ready = cairn_dxgi_result_code(result) != 0
  cairn_dxgi_result_release(result)
  if ok && ready {
    Ready
  } else if ok {
    Lost({ hresult, stage, detail, })
  } else {
    Disposed
  }
}

///|
fn recovery_reasons(
  old_reasons : Array[FallbackReason],
  lost : HResultStage,
  retry_reasons : Array[FallbackReason],
) -> Array[FallbackReason] {
  let out = old_reasons.copy()
  out.push(DeviceLost(lost))
  for reason in retry_reasons {
    out.push(reason)
  }
  out
}

///|
/// Recreate a lost device and flip swapchain using the original options. If the
/// device is healthy this is a no-op (`NotNeeded`). The old COM objects and any
/// DXGI-owned hidden window are released before recreating; the new device may
/// itself fall back to WARP and records those reasons after `DeviceLost`.
pub fn Device::recover(self : Device) -> Result[RecoveryOutcome, GpuError] {
  if self.is_disposed() {
    return Err(disposed_error("recover"))
  }
  match self.device_status() {
    Ready => Ok(NotNeeded)
    Disposed => Err(disposed_error("recover"))
    Lost(lost_reason) => {
      cairn_dxgi_device_release(self.native_handle)
      self.native_handle = 0UL
      match open_device(self.options) {
        Err(err) => {
          self.disposed = true
          let reasons = recovery_reasons(
            self.info.fallback_reasons,
            lost_reason,
            err.fallback_reasons,
          )
          Err({
            hresult: err.hresult,
            stage: err.stage,
            detail: err.detail,
            fallback_reasons: reasons,
          })
        }
        Ok(opened) => {
          let reasons = recovery_reasons(
            self.info.fallback_reasons,
            lost_reason,
            opened.info.fallback_reasons,
          )
          let old_count = self.info.recovery_count
          let new_info : DeviceInfo = {
            ..opened.info,
            fallback_reasons: reasons,
            recovery_count: old_count + 1,
          }
          self.native_handle = opened.handle
          self.info = new_info
          Ok(
            Recovered({
              ..new_info,
              fallback_reasons: new_info.fallback_reasons.copy(),
            }),
          )
        }
      }
    }
  }
}
