///|
/// D3D feature level code values (`D3D_FEATURE_LEVEL`).
pub const FEATURE_LEVEL_9_1 : Int32 = 0x9100

///|
pub const FEATURE_LEVEL_9_2 : Int32 = 0x9200

///|
pub const FEATURE_LEVEL_9_3 : Int32 = 0x9300

///|
pub const FEATURE_LEVEL_10_0 : Int32 = 0xA000

///|
pub const FEATURE_LEVEL_10_1 : Int32 = 0xA100

///|
pub const FEATURE_LEVEL_11_0 : Int32 = 0xB000

///|
pub const FEATURE_LEVEL_11_1 : Int32 = 0xB100

///|
/// DXGI flip swap effect values.
pub const SWAP_EFFECT_FLIP_SEQUENTIAL : Int32 = 3

///|
pub const SWAP_EFFECT_FLIP_DISCARD : Int32 = 4

///|
/// DXGI_FORMAT_B8G8R8A8_UNORM (premultiplied BGRA is the crate-wide swapchain format).
pub const DXGI_FORMAT_B8G8R8A8_UNORM : Int32 = 87

///|
/// Maximum width/height accepted by D3D11 swapchains.
pub const MAX_SWAPCHAIN_DIMENSION : Int32 = 16384

///|
/// A Windows adapter LUID (`LUID.LowPart` / `LUID.HighPart`).
pub(all) struct Luid {
  low : UInt32
  high : Int32
}

///|
pub fn Luid::to_string(self : Luid) -> String {
  "LUID(high=\{self.high},low=\{self.low})"
}

///|
/// Adapter classification (hardware adapters are enumerated from DXGI; software
/// adapters include the Basic Render Driver exposed by DXGI, while WARP is
/// requested explicitly through the D3D11 driver type).
pub(all) enum AdapterKind {
  Hardware
  Software
}

///|
/// Stage at which an HRESULT or validation error happened. Kept alongside the
/// numeric HRESULT so callers can diagnose failures without losing the code.
pub(all) enum GpuStage {
  None
  DxgiFactory
  EnumerateAdapters
  AdapterProbe
  D3d11CreateDevice
  GetDxgiDevice
  GetAdapter
  GetFactory2
  WindowCreate
  SwapChainCreate
  SwapChainResize
  Present
  DeviceStatus
  Allocate
  InvalidArgument
  DeviceDisposed
}

///|
pub fn GpuStage::from_code(code : Int32) -> GpuStage {
  match code {
    1 => DxgiFactory
    2 => EnumerateAdapters
    3 => AdapterProbe
    4 => D3d11CreateDevice
    5 => GetDxgiDevice
    6 => GetAdapter
    7 => GetFactory2
    8 => WindowCreate
    9 => SwapChainCreate
    10 => SwapChainResize
    11 => Present
    12 => DeviceStatus
    13 => Allocate
    14 => InvalidArgument
    15 => DeviceDisposed
    _ => None
  }
}

///|
pub fn GpuStage::code(self : GpuStage) -> Int32 {
  match self {
    None => 0
    DxgiFactory => 1
    EnumerateAdapters => 2
    AdapterProbe => 3
    D3d11CreateDevice => 4
    GetDxgiDevice => 5
    GetAdapter => 6
    GetFactory2 => 7
    WindowCreate => 8
    SwapChainCreate => 9
    SwapChainResize => 10
    Present => 11
    DeviceStatus => 12
    Allocate => 13
    InvalidArgument => 14
    DeviceDisposed => 15
  }
}

///|
pub fn GpuStage::to_string(self : GpuStage) -> String {
  match self {
    None => "none"
    DxgiFactory => "dxgi_factory"
    EnumerateAdapters => "enumerate_adapters"
    AdapterProbe => "adapter_probe"
    D3d11CreateDevice => "d3d11_create_device"
    GetDxgiDevice => "get_dxgi_device"
    GetAdapter => "get_adapter"
    GetFactory2 => "get_factory2"
    WindowCreate => "window_create"
    SwapChainCreate => "swap_chain_create"
    SwapChainResize => "swap_chain_resize"
    Present => "present"
    DeviceStatus => "device_status"
    Allocate => "allocate"
    InvalidArgument => "invalid_argument"
    DeviceDisposed => "device_disposed"
  }
}

///|
/// A preserved HRESULT together with the stage and a UTF-8 detail message.
pub(all) struct HResultStage {
  hresult : Int32
  stage : GpuStage
  detail : String
}

///|
pub fn HResultStage::to_string(self : HResultStage) -> String {
  "\{self.stage.to_string()} HRESULT=\{self.hresult} (\{self.detail})"
}

///|
/// Reasons recorded while choosing an adapter/device or while recovering.
/// Every fallback from hardware to WARP, flip-discard to flip-sequential, or
/// explicit WARP request is represented here.
pub(all) enum FallbackReason {
  ExplicitWarpRequested
  NoHardwareAdapter
  HardwareUnavailable
  SoftwareAdapter
  PreferredAdapterNotFound(Luid)
  AdapterProbeFailed(HResultStage)
  HardwareAttemptFailed(HResultStage)
  FlipDiscardUnsupported(HResultStage)
  FallbackToWarp
  WarpAttemptFailed(HResultStage)
  DeviceLost(HResultStage)
}

///|
pub fn FallbackReason::to_string(self : FallbackReason) -> String {
  match self {
    ExplicitWarpRequested => "explicit_warp_requested"
    NoHardwareAdapter => "no_hardware_adapter"
    HardwareUnavailable => "hardware_unavailable"
    SoftwareAdapter => "software_adapter"
    PreferredAdapterNotFound(luid) =>
      "preferred_adapter_not_found:\{luid.to_string()}"
    AdapterProbeFailed(err) => "adapter_probe_failed:\{err.to_string()}"
    HardwareAttemptFailed(err) => "hardware_attempt_failed:\{err.to_string()}"
    FlipDiscardUnsupported(err) => "flip_discard_unsupported:\{err.to_string()}"
    FallbackToWarp => "fallback_to_warp"
    WarpAttemptFailed(err) => "warp_attempt_failed:\{err.to_string()}"
    DeviceLost(err) => "device_lost:\{err.to_string()}"
  }
}

///|
/// One enumerated DXGI adapter. `feature_level` is probed with a temporary
/// D3D11 device; `probe_hresult` preserves the probe failure code (S_OK when
/// the probe succeeded). `fallback_reasons` records probe/software notes.
pub(all) struct AdapterInfo {
  index : Int32
  description : String
  vendor_id : UInt32
  device_id : UInt32
  subsystem_id : UInt32
  revision : UInt32
  luid : Luid
  dedicated_video_memory : UInt64
  dedicated_system_memory : UInt64
  shared_system_memory : UInt64
  kind : AdapterKind
  is_remote : Bool
  feature_level : Int32
  feature_level_name : String
  probe_hresult : Int32
  fallback_reasons : Array[FallbackReason]
}

///|
pub fn AdapterInfo::is_hardware(self : AdapterInfo) -> Bool {
  match self.kind {
    Hardware => true
    Software => false
  }
}

///|
/// Error returned by DXGI APIs. `hresult` is the exact Windows HRESULT bit
/// pattern (0 when no HRESULT applies, e.g. "no hardware adapter" with WARP
/// fallback disabled), and `stage` names the failing step.
pub(all) struct GpuError {
  hresult : Int32
  stage : GpuStage
  detail : String
  fallback_reasons : Array[FallbackReason]
}

///|
pub fn GpuError::to_string(self : GpuError) -> String {
  "\{self.stage.to_string()} HRESULT=\{self.hresult}: \{self.detail}"
}

///|
/// Options for creating a D3D11 device and flip swapchain.
///
/// * `width` / `height`: swapchain size in physical pixels (1..=16384).
/// * `hwnd`: borrowed Win32 HWND as UInt64. 0 asks DXGI to create and own a
///   hidden helper window (for independent tests / headless setup). A non-zero
///   HWND is borrowed and never destroyed by DXGI.
/// * `force_warp`: explicit WARP request; hardware is not attempted.
/// * `allow_warp_fallback`: fall back to WARP when no hardware device can be
///   created.
/// * `preferred_luid`: optional preferred hardware adapter LUID. If absent or
///   probed unsuccessfully, the reason is recorded in `fallback_reasons`.
pub(all) struct DeviceOptions {
  width : Int32
  height : Int32
  hwnd : UInt64
  force_warp : Bool
  allow_warp_fallback : Bool
  preferred_luid : Luid?
}

///|
pub fn DeviceOptions::new(width : Int32, height : Int32) -> DeviceOptions {
  {
    width,
    height,
    hwnd: 0UL,
    force_warp: false,
    allow_warp_fallback: true,
    preferred_luid: None,
  }
}

///|
pub fn DeviceOptions::warp(width : Int32, height : Int32) -> DeviceOptions {
  {
    width,
    height,
    hwnd: 0UL,
    force_warp: true,
    allow_warp_fallback: false,
    preferred_luid: None,
  }
}

///|
/// Metadata for a created device and flip swapchain.
pub(all) struct DeviceInfo {
  adapter : AdapterInfo
  feature_level : Int32
  feature_level_name : String
  is_warp : Bool
  width : Int32
  height : Int32
  format : Int32
  format_name : String
  swap_effect : Int32
  swap_effect_name : String
  buffer_count : Int32
  owns_window : Bool
  fallback_reasons : Array[FallbackReason]
  recovery_count : Int32
}

///|
pub fn DeviceInfo::adapter_luid(self : DeviceInfo) -> Luid {
  self.adapter.luid
}

///|
/// Result of a successful Present call.
pub(all) struct PresentOutcome {
  hresult : Int32
  occluded : Bool
}

///|
/// Device health snapshot. `Lost` carries the HRESULT returned by
/// `ID3D11Device::GetDeviceRemovedReason` (or the injected test loss code).
pub(all) enum DeviceStatus {
  Ready
  Lost(HResultStage)
  Disposed
}

///|
/// Result of `Device::recover`. `NotNeeded` means the device was healthy and no
/// resource was recreated.
pub(all) enum RecoveryOutcome {
  NotNeeded
  Recovered(DeviceInfo)
}

///|
pub fn feature_level_name(level : Int32) -> String {
  match level {
    0x9100 => "9_1"
    0x9200 => "9_2"
    0x9300 => "9_3"
    0xA000 => "10_0"
    0xA100 => "10_1"
    0xB000 => "11_0"
    0xB100 => "11_1"
    0 => "unavailable"
    _ => "unknown"
  }
}

///|
pub fn swap_effect_name(effect : Int32) -> String {
  match effect {
    3 => "FLIP_SEQUENTIAL"
    4 => "FLIP_DISCARD"
    _ => "unknown"
  }
}

///|
pub fn format_name(format : Int32) -> String {
  match format {
    87 => "B8G8R8A8_UNORM"
    _ => "unknown"
  }
}

///|
pub fn hresult_is_failure(hresult : Int32) -> Bool {
  hresult < 0
}
