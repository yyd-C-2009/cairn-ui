///|
pub struct MockTexture {
  handle : UInt64
  format_code : Int32
  mut refs : Int32
  mut live : Bool
}

///|
/// Local in-memory device used to validate pool semantics without any hardware
/// or graphics runtime. It models COM-like AddRef/Release reference counts,
/// live/freed texture handles, and injectable texture creation failure.
pub struct MockDevice {
  mut device_refs : Int32
  mut destroyed : Bool
  mut next_handle : UInt64
  mut fail_next_create : Bool
  mut created_textures : Int32
  mut released_textures : Int32
  mut uploads : Int32
  mut bad_ops : Int32
  textures : Array[MockTexture]
}

///|
pub fn MockDevice::new() -> MockDevice {
  let textures : Array[MockTexture] = []
  {
    device_refs: 1,
    destroyed: false,
    next_handle: 0UL,
    fail_next_create: false,
    created_textures: 0,
    released_textures: 0,
    uploads: 0,
    bad_ops: 0,
    textures,
  }
}

///|
fn mock_find_texture(device : MockDevice, handle : UInt64) -> Int32 {
  let n = device.textures.length()
  let mut i = 0
  let mut found = -1
  while i < n && found < 0 {
    if device.textures[i].handle == handle {
      found = i
    }
    i = i + 1
  }
  found
}

///|
fn mock_error(hresult : Int32, stage : String, message : String) -> NativeError {
  { hresult, stage, message, }
}

///|
pub impl TextureDevice for MockDevice with fn device_add_ref(self) {
  if self.destroyed || self.device_refs <= 0 {
    self.bad_ops = self.bad_ops + 1
    return 0
  }
  self.device_refs = self.device_refs + 1
  self.device_refs
}

///|
pub impl TextureDevice for MockDevice with fn device_release(self) {
  if self.destroyed || self.device_refs <= 0 {
    self.bad_ops = self.bad_ops + 1
    return 0
  }
  self.device_refs = self.device_refs - 1
  if self.device_refs == 0 {
    self.destroyed = true
  }
  self.device_refs
}

///|
pub impl TextureDevice for MockDevice with fn device_ref_count(self) {
  if self.destroyed {
    0
  } else {
    self.device_refs
  }
}

///|
pub impl TextureDevice for MockDevice with fn create_texture(self, desc) {
  if self.destroyed {
    return Err(
      mock_error(-2147467259, "mock.create_texture", "device is destroyed"),
    )
  }
  match desc.byte_size() {
    Err(_) =>
      return Err(
        mock_error(
          -2147024809, "mock.create_texture", "invalid texture descriptor",
        ),
      )
    Ok(_) => ()
  }
  if self.fail_next_create {
    self.fail_next_create = false
    return Err(
      mock_error(-2147467259, "mock.create_texture", "injected create failure"),
    )
  }
  self.next_handle = self.next_handle + 1UL
  let handle = self.next_handle
  self.textures.push({
    handle,
    format_code: texture_format_code(desc.format),
    refs: 1,
    live: true,
  })
  self.created_textures = self.created_textures + 1
  Ok(handle)
}

///|
pub impl TextureDevice for MockDevice with fn texture_add_ref(self, handle) {
  let idx = mock_find_texture(self, handle)
  if idx < 0 || !self.textures[idx].live {
    self.bad_ops = self.bad_ops + 1
    return 0
  }
  let next_refs = self.textures[idx].refs + 1
  self.textures[idx].refs = next_refs
  next_refs
}

///|
pub impl TextureDevice for MockDevice with fn texture_release(self, handle) {
  let idx = mock_find_texture(self, handle)
  if idx < 0 || !self.textures[idx].live {
    self.bad_ops = self.bad_ops + 1
    return 0
  }
  let next_refs = self.textures[idx].refs - 1
  if next_refs <= 0 {
    self.textures[idx].refs = 0
    self.textures[idx].live = false
    self.released_textures = self.released_textures + 1
    0
  } else {
    self.textures[idx].refs = next_refs
    next_refs
  }
}

///|
pub impl TextureDevice for MockDevice with fn texture_ref_count(self, handle) {
  let idx = mock_find_texture(self, handle)
  if idx < 0 || !self.textures[idx].live {
    0
  } else {
    self.textures[idx].refs
  }
}

///|
pub impl TextureDevice for MockDevice with fn update_texture(
  self,
  handle,
  desc,
  data,
) {
  if self.destroyed {
    self.bad_ops = self.bad_ops + 1
    return Err(mock_error(-2147467259, "mock.update_texture", "device is destroyed"))
  }
  let idx = mock_find_texture(self, handle)
  if idx < 0 || !self.textures[idx].live {
    self.bad_ops = self.bad_ops + 1
    return Err(mock_error(-2147024890, "mock.update_texture", "invalid texture handle"))
  }
  match desc.byte_size() {
    Err(_) =>
      return Err(
        mock_error(-2147024809, "mock.update_texture", "invalid texture descriptor"),
      )
    Ok(expected) =>
      if data.length().to_int64() != expected {
        self.bad_ops = self.bad_ops + 1
        Err(mock_error(-2147024809, "mock.update_texture", "byte length does not match texture"))
      } else {
        self.uploads = self.uploads + 1
        Ok(())
      }
  }
}

///|
pub fn MockDevice::inject_create_failure(self : MockDevice) -> Unit {
  self.fail_next_create = true
}

///|
pub fn MockDevice::current_device_refs(self : MockDevice) -> Int32 {
  self.device_refs
}

///|
pub fn MockDevice::is_destroyed(self : MockDevice) -> Bool {
  self.destroyed
}

///|
pub fn MockDevice::live_texture_count(self : MockDevice) -> Int32 {
  let mut count = 0
  for i in 0..<self.textures.length() {
    if self.textures[i].live {
      count = count + 1
    }
  }
  count
}

///|
pub fn MockDevice::created_texture_count(self : MockDevice) -> Int32 {
  self.created_textures
}

///|
pub fn MockDevice::released_texture_count(self : MockDevice) -> Int32 {
  self.released_textures
}

///|
pub fn MockDevice::bad_operation_count(self : MockDevice) -> Int32 {
  self.bad_ops
}

///|
pub fn MockDevice::upload_count(self : MockDevice) -> Int32 {
  self.uploads
}

///|
pub fn MockDevice::refs_of_texture(self : MockDevice, handle : UInt64) -> Int32 {
  let idx = mock_find_texture(self, handle)
  if idx < 0 || !self.textures[idx].live {
    0
  } else {
    self.textures[idx].refs
  }
}

///|
pub fn MockDevice::texture_format_tag(
  self : MockDevice,
  handle : UInt64,
) -> Int32 {
  let idx = mock_find_texture(self, handle)
  if idx < 0 {
    -1
  } else {
    self.textures[idx].format_code
  }
}
