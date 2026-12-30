///|
/// Fixed-width C ABI for the Windows DXGI/D3D11 stub. All native handles are
/// opaque C pointers carried as UInt64; strings are UTF-8 bytes allocated by
/// the C stub with moonbit_make_bytes and decoded on the MoonBit side.

///|
extern "C" fn a02_adapters_enumerate() -> UInt64 = "a02_adapters_enumerate"

///|
extern "C" fn a02_adapters_count(list : UInt64) -> Int32 = "a02_adapters_count"

///|
extern "C" fn a02_adapters_hresult(list : UInt64) -> Int32 = "a02_adapters_hresult"

///|
extern "C" fn a02_adapters_stage(list : UInt64) -> Int32 = "a02_adapters_stage"

///|
extern "C" fn a02_adapters_release(list : UInt64) = "a02_adapters_release"

///|
extern "C" fn a02_adapter_luid_low(list : UInt64, index : Int32) -> UInt32 = "a02_adapter_luid_low"

///|
extern "C" fn a02_adapter_luid_high(list : UInt64, index : Int32) -> Int32 = "a02_adapter_luid_high"

///|
extern "C" fn a02_adapter_is_software(list : UInt64, index : Int32) -> Int32 = "a02_adapter_is_software"

///|
extern "C" fn a02_adapter_flags(list : UInt64, index : Int32) -> UInt32 = "a02_adapter_flags"

///|
extern "C" fn a02_adapter_vendor_id(list : UInt64, index : Int32) -> UInt32 = "a02_adapter_vendor_id"

///|
extern "C" fn a02_adapter_device_id(list : UInt64, index : Int32) -> UInt32 = "a02_adapter_device_id"

///|
extern "C" fn a02_adapter_subsystem_id(list : UInt64, index : Int32) -> UInt32 = "a02_adapter_subsystem_id"

///|
extern "C" fn a02_adapter_revision(list : UInt64, index : Int32) -> UInt32 = "a02_adapter_revision"

///|
extern "C" fn a02_adapter_dedicated_video_memory(
  list : UInt64,
  index : Int32,
) -> UInt64 = "a02_adapter_dedicated_video_memory"

///|
extern "C" fn a02_adapter_dedicated_system_memory(
  list : UInt64,
  index : Int32,
) -> UInt64 = "a02_adapter_dedicated_system_memory"

///|
extern "C" fn a02_adapter_shared_system_memory(
  list : UInt64,
  index : Int32,
) -> UInt64 = "a02_adapter_shared_system_memory"

///|
extern "C" fn a02_adapter_feature_level(list : UInt64, index : Int32) -> Int32 = "a02_adapter_feature_level"

///|
extern "C" fn a02_adapter_probe_hresult(list : UInt64, index : Int32) -> Int32 = "a02_adapter_probe_hresult"

///|
extern "C" fn a02_adapter_description(list : UInt64, index : Int32) -> Bytes = "a02_adapter_description"

///|
extern "C" fn a02_device_attempt_create(
  force_warp : Int32,
  luid_low : UInt32,
  luid_high : Int32,
  width : Int32,
  height : Int32,
  external_hwnd : UInt64,
) -> UInt64 = "a02_device_attempt_create"

///|
extern "C" fn a02_result_ok(result : UInt64) -> Int32 = "a02_result_ok"

///|
extern "C" fn a02_result_hresult(result : UInt64) -> Int32 = "a02_result_hresult"

///|
extern "C" fn a02_result_stage(result : UInt64) -> Int32 = "a02_result_stage"

///|
extern "C" fn a02_result_code(result : UInt64) -> Int32 = "a02_result_code"

///|
extern "C" fn a02_result_detail(result : UInt64) -> Bytes = "a02_result_detail"

///|
extern "C" fn a02_result_flip_discard_hresult(result : UInt64) -> Int32 = "a02_result_flip_discard_hresult"

///|
extern "C" fn a02_result_flip_fallback_used(result : UInt64) -> Int32 = "a02_result_flip_fallback_used"

///|
extern "C" fn a02_result_take_device(result : UInt64) -> UInt64 = "a02_result_take_device"

///|
extern "C" fn a02_result_release(result : UInt64) = "a02_result_release"

///|
extern "C" fn a02_device_width(handle : UInt64) -> Int32 = "a02_device_width"

///|
extern "C" fn a02_device_height(handle : UInt64) -> Int32 = "a02_device_height"

///|
extern "C" fn a02_device_feature_level(handle : UInt64) -> Int32 = "a02_device_feature_level"

///|
extern "C" fn a02_device_is_warp(handle : UInt64) -> Int32 = "a02_device_is_warp"

///|
extern "C" fn a02_device_format(handle : UInt64) -> Int32 = "a02_device_format"

///|
extern "C" fn a02_device_buffer_count(handle : UInt64) -> Int32 = "a02_device_buffer_count"

///|
extern "C" fn a02_device_swap_effect(handle : UInt64) -> Int32 = "a02_device_swap_effect"

///|
extern "C" fn a02_device_owns_window(handle : UInt64) -> Int32 = "a02_device_owns_window"

///|
extern "C" fn a02_device_adapter_flags(handle : UInt64) -> UInt32 = "a02_device_adapter_flags"

///|
extern "C" fn a02_device_luid_low(handle : UInt64) -> UInt32 = "a02_device_luid_low"

///|
extern "C" fn a02_device_luid_high(handle : UInt64) -> Int32 = "a02_device_luid_high"

///|
extern "C" fn a02_device_vendor_id(handle : UInt64) -> UInt32 = "a02_device_vendor_id"

///|
extern "C" fn a02_device_device_id(handle : UInt64) -> UInt32 = "a02_device_device_id"

///|
extern "C" fn a02_device_subsystem_id(handle : UInt64) -> UInt32 = "a02_device_subsystem_id"

///|
extern "C" fn a02_device_revision(handle : UInt64) -> UInt32 = "a02_device_revision"

///|
extern "C" fn a02_device_dedicated_video_memory(handle : UInt64) -> UInt64 = "a02_device_dedicated_video_memory"

///|
extern "C" fn a02_device_dedicated_system_memory(handle : UInt64) -> UInt64 = "a02_device_dedicated_system_memory"

///|
extern "C" fn a02_device_shared_system_memory(handle : UInt64) -> UInt64 = "a02_device_shared_system_memory"

///|
extern "C" fn a02_device_adapter_description(handle : UInt64) -> Bytes = "a02_device_adapter_description"

///|
/// Borrowed COM pointers. Valid while the owning A02 Device has not been
/// disposed/recovered; consumers that retain them must AddRef/Release.
extern "C" fn a02_device_borrowed_id3d11_device(handle : UInt64) -> UInt64 = "a02_device_borrowed_id3d11_device"

///|
extern "C" fn a02_device_borrowed_idxgi_swapchain1(handle : UInt64) -> UInt64 = "a02_device_borrowed_idxgi_swapchain1"

///|
extern "C" fn a02_device_resize(
  handle : UInt64,
  width : Int32,
  height : Int32,
) -> UInt64 = "a02_device_resize"

///|
extern "C" fn a02_device_present(
  handle : UInt64,
  sync_interval : Int32,
) -> UInt64 = "a02_device_present"

///|
extern "C" fn a02_device_check_status(handle : UInt64) -> UInt64 = "a02_device_check_status"

///|
extern "C" fn a02_device_release(handle : UInt64) = "a02_device_release"

///|
fn decode_utf8(bytes : Bytes) -> String {
  @utf8.decode_lossy(bytes)
}
