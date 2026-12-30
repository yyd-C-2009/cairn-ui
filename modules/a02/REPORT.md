# A02 D3D11 Device Report

Branch: `task/a02` (base `27fb2de956103fc324a2572f29ad4dbb710750cd`)
Scope: only `modules/a02/` was modified/created. No shared contract, mock, other module, or wiring changes were made.

## Status

- Hardware availability on this machine: **available**.
  - DXGI adapter count: 4 total; 3 hardware + 1 software.
  - Hardware: 3 × `Intel(R) Arc(TM) B390 GPU`, LUIDs `(high=0, low=76904)`, `(high=0, low=205932)`, `(high=0, low=125951)`, all probed at feature level `11_1` (probe HRESULT `0`).
  - Software DXGI adapter: `Microsoft Basic Render Driver`, LUID `(high=0, low=77951)`, feature level `11_1`.
  - Real hardware device + `FLIP_DISCARD` `B8G8R8A8_UNORM` 2-buffer swapchain created and presented (`Present` HRESULT `0`, not occluded).
  - Explicit WARP (`D3D_DRIVER_TYPE_WARP`) real device + flip swapchain created and presented; selected adapter reported as `Microsoft Basic Render Driver`, feature level `11_1`, `FLIP_DISCARD`; fallback reason `explicit_warp_requested` recorded.
  - Real hardware resize (640×480 → 800×600) and explicit WARP resize (320×200 → 400×240) passed; borrowed device/swapchain pointers stayed identical across resize.
  - Device-loss recovery validated with an **injected loss signal** on real D3D11 objects: status returned `Lost(DXGI_ERROR_DEVICE_REMOVED)` at stage `DeviceStatus`, `Present` returned the same HRESULT at stage `Present`, `ResizeBuffers` returned the same HRESULT at stage `SwapChainResize`, then `recover()` released the old objects and created a new real hardware device/swapchain (`recovery_count=1`, status `Ready`, subsequent resize/present passed).
- `moon check --target native`: **exit 0, 0 errors, 0 warnings**.
- `moon test --target native modules/a02`: **16 tests, 16 passed, 0 failed**.
  - 10 fixture/mock tests (`policy_wbtest.mbt`): adapter selection, LUID preference, explicit WARP policy, hardware→WARP fallback reason ordering, exact HRESULT/stage preservation, probe failure, FLIP_DISCARD→FLIP_SEQUENTIAL fallback recording, recovery reason composition, validation/disposed behavior, name mappings. These are simulated/fixture validation only.
  - 6 real Windows tests (`hardware_wbtest.mbt`): real DXGI enumeration (LUID/feature level/reasons), real hardware flip swapchain create/resize/present/borrowed COM pointer AddRef+Release/dispose, real explicit WARP flip swapchain, real injected device-loss recovery, real external borrowed HWND lifetime, real invalid-HWND error stage/HRESULT. These are real Windows/D3D11 validation, except that the loss *signal* is injected as noted below.

## Public Interfaces (package `yyd-C-2009/cairn-ui/modules/a02`)

Generated `pkg.generated.mbti` is updated to match.

### Functions
- `enumerate_adapters() -> Result[Array[AdapterInfo], GpuError]` — enumerates every DXGI adapter (hardware + software), records description, vendor/device/subsystem/revision, LUID, memory, hardware/software kind, remote flag, probed D3D feature level, probe HRESULT, and per-adapter fallback reasons.
- `enumerate_hardware_adapters() -> Result[Array[AdapterInfo], GpuError]` — filters `enumerate_adapters()` to hardware adapters only.
- `create_device(options : DeviceOptions) -> Result[Device, GpuError]` — tries hardware adapters (preferred LUID first when supplied), records all failure/fallback reasons, optionally falls back to WARP; `force_warp` requests explicit WARP only.
- `feature_level_name(Int32) -> String`, `swap_effect_name(Int32) -> String`, `format_name(Int32) -> String`, `hresult_is_failure(Int32) -> Bool`.

### Constants
- `FEATURE_LEVEL_9_1/9_2/9_3/10_0/10_1/11_0/11_1`
- `SWAP_EFFECT_FLIP_SEQUENTIAL = 3`, `SWAP_EFFECT_FLIP_DISCARD = 4`
- `DXGI_FORMAT_B8G8R8A8_UNORM = 87`, `MAX_SWAPCHAIN_DIMENSION = 16384`
- `HRESULT_E_INVALIDARG = -2147024809`, `HRESULT_E_HANDLE = -2147024890`, `HRESULT_E_OUTOFMEMORY = -2147024882`, `HRESULT_DXGI_ERROR_DEVICE_REMOVED = -2005270523`, `HRESULT_DXGI_ERROR_DEVICE_RESET = -2005270521`

### Types
- `Luid { low : UInt32; high : Int32 }` with `to_string()`.
- `AdapterKind { Hardware; Software }`.
- `GpuStage` enum with `from_code`, `code`, `to_string` (DxgiFactory, EnumerateAdapters, AdapterProbe, D3d11CreateDevice, GetDxgiDevice, GetAdapter, GetFactory2, WindowCreate, SwapChainCreate, SwapChainResize, Present, DeviceStatus, Allocate, InvalidArgument, DeviceDisposed, None).
- `HResultStage { hresult : Int32; stage : GpuStage; detail : String }` with `to_string()`.
- `FallbackReason` enum: `ExplicitWarpRequested`, `NoHardwareAdapter`, `HardwareUnavailable`, `SoftwareAdapter`, `PreferredAdapterNotFound(Luid)`, `AdapterProbeFailed(HResultStage)`, `HardwareAttemptFailed(HResultStage)`, `FlipDiscardUnsupported(HResultStage)`, `FallbackToWarp`, `WarpAttemptFailed(HResultStage)`, `DeviceLost(HResultStage)`; with `to_string()`.
- `AdapterInfo` (all enumeration fields plus `feature_level`, `feature_level_name`, `probe_hresult`, `fallback_reasons`) with `is_hardware()`.
- `GpuError { hresult : Int32; stage : GpuStage; detail : String; fallback_reasons : Array[FallbackReason] }` with `to_string()`; exact HRESULT bit pattern and stage are preserved.
- `DeviceOptions { width; height; hwnd : UInt64; force_warp; allow_warp_fallback; preferred_luid : Luid? }` with `DeviceOptions::new(width, height)` and `DeviceOptions::warp(width, height)`.
- `DeviceInfo` (selected adapter, feature level/name, `is_warp`, width/height, format/name, swap effect/name, buffer count, `owns_window`, fallback reasons, `recovery_count`) with `adapter_luid()`.
- `PresentOutcome { hresult : Int32; occluded : Bool }`.
- `DeviceStatus { Ready; Lost(HResultStage); Disposed }`.
- `RecoveryOutcome { NotNeeded; Recovered(DeviceInfo) }`.
- `Device` public struct (one public read-only field `options`; other state private):
  - `info()`, `options()`, `width()`, `height()`, `feature_level()`, `feature_level_name()`, `is_warp()`, `selected_adapter()`, `fallback_reasons()`, `is_disposed()`
  - `borrowed_device_ptr() -> UInt64` (borrowed `ID3D11Device*`), `borrowed_swapchain_ptr() -> UInt64` (borrowed `IDXGISwapChain1*`)
  - `resize(width, height) -> Result[Unit, GpuError]`
  - `present(sync_interval? : Int32 = 0) -> Result[PresentOutcome, GpuError]`
  - `device_status() -> DeviceStatus`
  - `recover() -> Result[RecoveryOutcome, GpuError]`
  - `dispose() -> Unit` (idempotent)

## Commands and Real Results

Run from worktree root `C:\workspace\Projects\cairnui\cairn-ui-tasks\A02`:

1. `moon check --target native`
   - exit 0, `Finished. moon: ran 4 tasks, now up to date`, 0 errors / 0 warnings.
2. `moon test --target native modules/a02`
   - exit 0, `Total tests: 16, passed: 16, failed: 0.`
   - Key test stdout:
     - `A02 adapter count=4`
     - `A02 hardware adapters=3 probed_ok=3`
     - `A02_HARDWARE_AVAILABLE: 3 hardware adapter(s) probed`
     - `A02 device: is_warp=false adapter=[Intel(R) Arc(TM) B390 GPU] luid=(high=0,low=76904) feature_level=11_1 swap_effect=FLIP_DISCARD format=B8G8R8A8_UNORM buffers=2 owns_window=true`
     - `A02 present hresult=0 occluded=false`
     - `A02 warp device: is_warp=true adapter=[Microsoft Basic Render Driver] feature_level=11_1 swap_effect=FLIP_DISCARD` + `fallback: explicit_warp_requested`
     - `A02 recovered: recovery_count=1 is_warp=false adapter=[Intel(R) Arc(TM) B390 GPU]`
     - `A02 invalid hwnd error: window_create HRESULT=-2147023496: external HWND is not a valid window`
3. `moon fmt` — exit 0; formatting left only `modules/a02/` changes.

Native build uses the package's `native-stub` C++ file `d3d11_stub.cpp`; MSVC links `d3d11.lib` and `dxgi.lib` via `#pragma comment(lib, ...)` (Windows SDK, no third-party libraries).

## Untested / Limits (not claimed as hardware acceptance)

- **Actual OS/driver-driven device loss or reset** (`DXGI_ERROR_DEVICE_REMOVED`/`RESET` triggered by the OS/driver, e.g. TDR) is not forced. Real release/recreation was exercised using a test-only injected loss flag on real D3D11 objects; the loss *signal* is simulated and must not be read as a real driver-removal test.
- **Hardware-unavailable machine** behavior was not observed on this machine because hardware is present. It is covered by fixture/mock policy tests (no hardware adapter / probe failure / WARP fallback failure) and by explicit `A02_HARDWARE_UNAVAILABLE: ...` reporting in the real enumeration test.
- `FLIP_SEQUENTIAL` fallback creation path was not triggered on this Windows machine (`FLIP_DISCARD` succeeded for hardware and WARP); policy/reason recording for `FlipDiscardUnsupported` is fixture-tested, but the actual fallback `CreateSwapChainForHwnd(FLIP_SEQUENTIAL)` call is not executed by these tests.
- No A01/A03/A04/A05 wiring or integration test (per task rules); no `@c.Renderer`/`@c.Window` implementation in A02.
- Not tested: multi-threaded device use/thread affinity, remote adapters, non-BGRA formats, DPI/scale conversion, multi-window/multi-swapchain sharing, and debug-layer validation (debug layer not enabled).
- Test hook `a02_device_test_inject_lost` and live counters exist only in the native stub for verification; they are not part of the public MoonBit API.

## Resource Release / Lifetime

- **MoonBit side**: `Device` owns the native handle. `Device::dispose()` is idempotent, calls `a02_device_release` once, sets the handle to 0 and marks disposed. Calls after dispose return `GpuError { hresult = HRESULT_E_HANDLE, stage = DeviceDisposed }` (except `device_status()` → `Disposed`), and `borrowed_*_ptr()` return `0`.
- **Native side (`A02Device`)**: owns one reference each to `ID3D11Device`, `ID3D11DeviceContext`, and `IDXGISwapChain1`. Release order is swapchain → context → device, then destroys the hidden helper window if A02 created it (`owns_window=true`). A non-zero external HWND is borrowed and never destroyed by A02.
- **Adapter enumeration**: `A02AdapterList` releases the factory and every adapter reference; per-adapter feature-level probing releases its temporary device/context immediately. MoonBit releases the list wrapper before returning.
- **Create/operation result wrappers**: `A02Result` releases any untaken device on `a02_result_release`; a successful create transfers the device with `take_device`. Resize/present/status wrappers are released on every code path.
- **Recovery**: `Device::recover()` first checks status; `Ready` returns `NotNeeded`. On `Lost`, it releases the old native device (including any A02-owned window) before recreating. Success replaces the handle/info and increments `recovery_count`; failure marks the MoonBit device disposed and returns `Err` with old reasons + `DeviceLost` + retry reasons.
- **Verification**: real tests assert native live-device and live-window counters return to their pre-test baselines after dispose, after recovery replacement, and after external-HWND use; the external HWND survives A02 disposal until the test destroys it. One process-wide window class registration remains until process exit (not a per-device leak).
- **Borrowed COM pointers validation**: real test calls AddRef then Release on both the borrowed `ID3D11Device*` and `IDXGISwapChain1*` (via test hook) and verifies both are valid COM interfaces; reference counts stay owned by A02.

## Wiring Requirements and Contract Expectations

- **Package independence**: A02 exposes its own API entry points (per CONTRACTS: other interfaces are module-local adapters until R2); it imports only `moonbitlang/core/encoding/utf8` and does not depend on other task modules.
- **A01 → A02 HWND**: pass A01's borrowed HWND as `UInt64` in `DeviceOptions.hwnd`. A02 does not AddRef/own/destroy a non-zero external HWND; the caller must keep it valid for the Device/swapchain lifetime and until the swapchain is released (A02 `dispose()`/`recover()` releases the swapchain). `hwnd = 0` makes A02 create and own a hidden helper window for independent tests/headless setup; `DeviceInfo.owns_window` reports which mode is active.
- **A02 → A03/A05 borrowed COM handles**:
  - `Device::borrowed_device_ptr()` returns the borrowed `ID3D11Device*` address as `UInt64`; `Device::borrowed_swapchain_ptr()` returns the borrowed `IDXGISwapChain1*` address as `UInt64`.
  - A03/A05 **must call `AddRef` before retaining** either pointer beyond the immediate call/borrow window, and **must call `Release` when finished**.
  - A02 retains its own references and releases them in `dispose()`/`recover()`; callers must never call `Release` on a borrowed pointer without a matching `AddRef` (would drop A02's reference).
  - Borrowed pointers are valid only while the `Device` is alive and not recovering. `resize()` keeps the same device/swapchain objects (verified pointers unchanged); `recover()` replaces both objects, so retained references from the old pointers must be released and both pointers re-queried from the Device.
  - After `dispose()`, both borrowed getters return `0`.
- **FFI rules**: all native handles are fixed-width `UInt64`; strings cross as UTF-8 `moonbit_bytes_t` with byte length (MoonBit side decodes with `@utf8.decode_lossy`); no MoonBit GC pointer is stored across calls or passed to threads. HRESULT values are preserved as exact `Int32` bit patterns with `GpuStage` in `GpuError`, `HResultStage`, and `FallbackReason` payloads.
- **Swapchain contract**: format is `DXGI_FORMAT_B8G8R8A8_UNORM` (premultiplied BGRA is expected from the renderer per CONTRACTS), buffer count 2, flip model `FLIP_DISCARD` with `FLIP_SEQUENTIAL` fallback; A02 does not create/bind render target views or draw — A03 owns those and must release backbuffer views before calling `Device::resize()` if it holds any (ResizeBuffers requires backbuffer references released; A02 itself holds no backbuffer view).

## Blockers

None. Shared contracts/mocks were not modified, and no contract blocker was found. The only unverified hardware behavior is actual OS/driver-induced device loss (reported above; recovery logic was verified via injected loss on real D3D11 objects and via fixture policy tests).
