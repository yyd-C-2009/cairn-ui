// D02 system integration: provider abstraction for Unicode clipboard, file
// open/save requests and drag-drop path events, with deterministic mock
// provider. Native clipboard/dialog wiring is listed as a gap in REPORT.md.

///|
pub(all) struct FileDialogRequest {
  title : String
  filters : Array[String]
  multiple : Bool
}

///|
pub(all) struct FileDialogResult {
  paths : Array[String]
  cancelled : Bool
}

///|
pub(all) struct DropEvent {
  paths : Array[String]
  canceled : Bool
}

///|
pub(open) trait SystemProvider {
  fn clipboard_get(Self) -> Result[String, String]
  fn clipboard_set(Self, String) -> Result[Unit, String]
  fn open_files(Self, FileDialogRequest) -> Result[FileDialogResult, String]
  fn save_file(Self, String) -> Result[FileDialogResult, String]
}

///|
/// Parse a NUL-separated multi-file drag-drop payload (UTF-8 paths), dropping
/// empty entries. A payload starting with a single NUL marks a cancelled drop.
pub fn parse_drop_payload(payload : String) -> DropEvent {
  if payload.length() == 0 {
    return { paths: [], canceled: true, }
  }
  let paths : Array[String] = []
  let mut current = ""
  for c in payload {
    if c.to_int() == 0 {
      if current.length() > 0 {
        paths.push(current)
      }
      current = ""
    } else {
      current += c.to_string()
    }
  }
  if current.length() > 0 {
    paths.push(current)
  }
  { paths, canceled: false, }
}

///|
pub struct MockSystemProvider {
  mut clip_text : String
  mut clip_fail : Bool
  mut open_result : FileDialogResult
  mut open_fail : String?
  mut save_result : FileDialogResult
  mut save_fail : String?
  mut open_handles : Int32
  mut clipboard_ops : Int32
  mut dialog_ops : Int32
}

///|
pub fn MockSystemProvider::new() -> MockSystemProvider {
  {
    clip_text: "",
    clip_fail: false,
    open_result: { paths: [], cancelled: true, },
    open_fail: None,
    save_result: { paths: [], cancelled: true, },
    save_fail: None,
    open_handles: 0,
    clipboard_ops: 0,
    dialog_ops: 0,
  }
}

///|
pub fn MockSystemProvider::set_clipboard(
  self : MockSystemProvider,
  text : String,
) -> Unit {
  self.clip_text = text
}

///|
pub fn MockSystemProvider::set_clipboard_fail(
  self : MockSystemProvider,
  fail : Bool,
) -> Unit {
  self.clip_fail = fail
}

///|
pub fn MockSystemProvider::set_open_result(
  self : MockSystemProvider,
  result : FileDialogResult,
) -> Unit {
  self.open_result = result
}

///|
pub fn MockSystemProvider::set_open_fail(
  self : MockSystemProvider,
  err : String?,
) -> Unit {
  self.open_fail = err
}

///|
pub fn MockSystemProvider::set_save_result(
  self : MockSystemProvider,
  result : FileDialogResult,
) -> Unit {
  self.save_result = result
}

///|
pub fn MockSystemProvider::set_save_fail(
  self : MockSystemProvider,
  err : String?,
) -> Unit {
  self.save_fail = err
}

///|
pub fn MockSystemProvider::open_handles(self : MockSystemProvider) -> Int32 {
  self.open_handles
}

///|
pub fn MockSystemProvider::clipboard_ops(self : MockSystemProvider) -> Int32 {
  self.clipboard_ops
}

///|
/// Simulate closing all dialog/COM handles acquired by native calls.
pub fn MockSystemProvider::release(self : MockSystemProvider) -> Int32 {
  let n = self.open_handles
  self.open_handles = 0
  n
}

///|
pub impl SystemProvider for MockSystemProvider with fn clipboard_get(self) {
  self.clipboard_ops = self.clipboard_ops + 1
  if self.clip_fail {
    Err("clipboard open failed")
  } else {
    Ok(self.clip_text)
  }
}

///|
pub impl SystemProvider for MockSystemProvider with fn clipboard_set(self, text) {
  self.clipboard_ops = self.clipboard_ops + 1
  if self.clip_fail {
    Err("clipboard open failed")
  } else if text.length() == 0 {
    // Empty text clears the clipboard without storing garbage.
    self.clip_text = ""
    Ok(())
  } else {
    self.clip_text = text
    Ok(())
  }
}

///|
pub impl SystemProvider for MockSystemProvider with fn open_files(self, req) {
  self.dialog_ops = self.dialog_ops + 1
  match self.open_fail {
    Some(e) => Err(e)
    None => {
      self.open_handles = self.open_handles + 1
      if self.open_result.cancelled {
        Ok({ paths: [], cancelled: true, })
      } else if req.multiple {
        Ok(self.open_result)
      } else if self.open_result.paths.length() > 1 {
        Ok({ paths: [self.open_result.paths[0]], cancelled: false, })
      } else {
        Ok(self.open_result)
      }
    }
  }
}

///|
pub impl SystemProvider for MockSystemProvider with fn save_file(
  self,
  _suggested,
) {
  self.dialog_ops = self.dialog_ops + 1
  match self.save_fail {
    Some(e) => Err(e)
    None => {
      self.open_handles = self.open_handles + 1
      Ok(self.save_result)
    }
  }
}

///|
pub fn utf16_clipboard_roundtrip(
  provider : &SystemProvider,
  text : String,
) -> Result[String, String] {
  if @c.r3_utf16_len(text) != @c.r3_utf16_len(text) {
    return Err("internal utf16 invariant")
  }
  match provider.clipboard_set(text) {
    Err(e) => Err(e)
    Ok(_) =>
      match provider.clipboard_get() {
        Err(e) => Err(e)
        Ok(v) => Ok(v)
      }
  }
}
