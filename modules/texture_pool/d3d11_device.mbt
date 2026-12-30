///|
extern "C" fn cairn_texture_create_hardware() -> UInt64 = "cairn_texture_create_hardware"

///|
extern "C" fn cairn_texture_create_warp() -> UInt64 = "cairn_texture_create_warp"

///|
extern "C" fn cairn_texture_device_add_ref(handle : UInt64) -> Int32 = "cairn_texture_device_add_ref"

///|
extern "C" fn cairn_texture_device_release(handle : UInt64) -> Int32 = "cairn_texture_device_release"

///|
extern "C" fn cairn_texture_device_refcount(handle : UInt64) -> Int32 = "cairn_texture_device_refcount"

///|
extern "C" fn cairn_texture_device_removed_reason(handle : UInt64) -> Int32 = "cairn_texture_device_removed_reason"

///|
extern "C" fn cairn_texture_create_texture(
  device_handle : UInt64,
  width : Int32,
  height : Int32,
  format_code : Int32,
) -> UInt64 = "cairn_texture_create_texture"

///|
extern "C" fn cairn_texture_texture_add_ref(handle : UInt64) -> Int32 = "cairn_texture_texture_add_ref"

///|
extern "C" fn cairn_texture_texture_release(handle : UInt64) -> Int32 = "cairn_texture_texture_release"

///|
extern "C" fn cairn_texture_texture_refcount(handle : UInt64) -> Int32 = "cairn_texture_texture_refcount"

///|
#borrow(data)
extern "C" fn cairn_texture_update_texture(
  texture_handle : UInt64,
  width : Int32,
  height : Int32,
  format_code : Int32,
  data : Bytes,
  data_len : Int32,
) -> Int32 = "cairn_texture_update_texture"

///|
extern "C" fn cairn_texture_last_hresult() -> Int32 = "cairn_texture_last_hresult"

///|
extern "C" fn cairn_texture_last_stage() -> Int32 = "cairn_texture_last_stage"

///|
extern "C" fn cairn_texture_live_texture_count() -> Int32 = "cairn_texture_live_texture_count"

///|
extern "C" fn cairn_texture_created_texture_count() -> Int32 = "cairn_texture_created_texture_count"

///|
extern "C" fn cairn_texture_destroyed_texture_count() -> Int32 = "cairn_texture_destroyed_texture_count"

///|
/// Diagnostic counters of the real D3D11 stub (process-wide, single render
/// thread). They allow tests to verify full COM texture release without
/// dereferencing a destroyed handle.
pub fn d3d11_live_texture_count() -> Int32 {
  cairn_texture_live_texture_count()
}

///|
pub fn d3d11_created_texture_count() -> Int32 {
  cairn_texture_created_texture_count()
}

///|
pub fn d3d11_destroyed_texture_count() -> Int32 {
  cairn_texture_destroyed_texture_count()
}

///|
/// How a D3D11Device wrapper was obtained.
pub(all) enum D3D11DeviceKind {
  Hardware
  Warp
  Borrowed
}

///|
fn d3d11_stage_name(code : Int32) -> String {
  match code {
    1 => "LoadLibraryW(d3d11.dll)"
    2 => "GetProcAddress(D3D11CreateDevice)"
    3 => "D3D11CreateDevice(HARDWARE)"
    4 => "D3D11CreateDevice(WARP)"
    5 => "ID3D11Device::CreateTexture2D"
    6 => "ID3D11Device::AddRef"
    7 => "ID3D11Device::Release"
    8 => "ID3D11Texture2D::AddRef"
    9 => "ID3D11Texture2D::Release"
    10 => "ID3D11Device::GetDeviceRemovedReason"
    11 => "ID3D11DeviceContext::UpdateSubresource"
    _ => "unknown D3D11 stage"
  }
}

///|
fn last_d3d11_error() -> NativeError {
  let hr = cairn_texture_last_hresult()
  let stage_code = cairn_texture_last_stage()
  {
    hresult: hr,
    stage: d3d11_stage_name(stage_code),
    message: "native D3D11 call failed",
  }
}

///|
/// Wrapper around a borrowed-or-owned ID3D11Device* held as an opaque 64-bit
/// handle. A D3D11Device value owns one COM reference: `create_hardware` /
/// `create_warp` return the reference from D3D11CreateDevice, while
/// `from_borrowed` immediately AddRefs the borrowed pointer so the wrapper can
/// outlive the call in which the pointer was borrowed.
pub struct D3D11Device {
  raw : UInt64
  kind : D3D11DeviceKind
}

///|
pub fn D3D11Device::create_hardware() -> Result[D3D11Device, NativeError] {
  let raw = cairn_texture_create_hardware()
  if raw == 0UL {
    Err(last_d3d11_error())
  } else {
    Ok({ raw, kind: Hardware, })
  }
}

///|
pub fn D3D11Device::create_warp() -> Result[D3D11Device, NativeError] {
  let raw = cairn_texture_create_warp()
  if raw == 0UL {
    Err(last_d3d11_error())
  } else {
    Ok({ raw, kind: Warp, })
  }
}

///|
pub fn D3D11Device::from_borrowed(
  raw : UInt64,
) -> Result[D3D11Device, NativeError] {
  if raw == 0UL {
    return Err({
      hresult: -2147024809,
      stage: "D3D11Device::from_borrowed",
      message: "null raw device handle",
    })
  }
  let count = cairn_texture_device_add_ref(raw)
  if count <= 0 {
    return Err(last_d3d11_error())
  }
  Ok({ raw, kind: Borrowed, })
}

///|
pub fn D3D11Device::raw_handle(self : D3D11Device) -> UInt64 {
  self.raw
}

///|
pub fn D3D11Device::kind(self : D3D11Device) -> D3D11DeviceKind {
  self.kind
}

///|
/// Query the COM reference count without permanently changing it.
pub fn D3D11Device::com_ref_count(self : D3D11Device) -> Int32 {
  cairn_texture_device_refcount(self.raw)
}

///|
/// Release the reference owned by this wrapper and return the remaining count.
pub fn D3D11Device::release_owned(self : D3D11Device) -> Int32 {
  cairn_texture_device_release(self.raw)
}

///|
/// HRESULT returned by ID3D11Device::GetDeviceRemovedReason (S_OK = 0).
pub fn D3D11Device::device_removed_reason(self : D3D11Device) -> Int32 {
  cairn_texture_device_removed_reason(self.raw)
}

///|
pub impl TextureDevice for D3D11Device with fn device_add_ref(self) {
  cairn_texture_device_add_ref(self.raw)
}

///|
pub impl TextureDevice for D3D11Device with fn device_release(self) {
  cairn_texture_device_release(self.raw)
}

///|
pub impl TextureDevice for D3D11Device with fn device_ref_count(self) {
  cairn_texture_device_refcount(self.raw)
}

///|
pub impl TextureDevice for D3D11Device with fn create_texture(self, desc) {
  match desc.byte_size() {
    Err(_) =>
      return Err({
        hresult: -2147024809,
        stage: "ID3D11Device::CreateTexture2D",
        message: "invalid texture descriptor",
      })
    Ok(_) => ()
  }
  let code = texture_format_code(desc.format)
  let handle = cairn_texture_create_texture(self.raw, desc.width, desc.height, code)
  if handle == 0UL {
    Err(last_d3d11_error())
  } else {
    Ok(handle)
  }
}

///|
pub impl TextureDevice for D3D11Device with fn texture_add_ref(_, handle) {
  cairn_texture_texture_add_ref(handle)
}

///|
pub impl TextureDevice for D3D11Device with fn texture_release(_, handle) {
  cairn_texture_texture_release(handle)
}

///|
pub impl TextureDevice for D3D11Device with fn texture_ref_count(_, handle) {
  cairn_texture_texture_refcount(handle)
}

///|
pub impl TextureDevice for D3D11Device with fn update_texture(
  _,
  handle,
  desc,
  data,
) {
  match desc.byte_size() {
    Err(_) =>
      return Err({
        hresult: -2147024809,
        stage: "ID3D11DeviceContext::UpdateSubresource",
        message: "invalid texture descriptor",
      })
    Ok(_) => ()
  }
  let ok = cairn_texture_update_texture(
    handle,
    desc.width,
    desc.height,
    texture_format_code(desc.format),
    data,
    data.length().to_int(),
  )
  if ok == 0 {
    Err(last_d3d11_error())
  } else {
    Ok(())
  }
}
