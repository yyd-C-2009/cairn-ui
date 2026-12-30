// Independent tests for D02 system services via deterministic mock provider.

///|
test "unicode clipboard roundtrip, empty and failure" {
  let mock = MockSystemProvider::new()
  let p : &SystemProvider = mock
  mock.set_clipboard("中文😀 e\u{0301}")
  match p.clipboard_get() {
    Ok(t) =>
      if t != "中文😀 e\u{0301}" {
        fail("unicode clipboard mismatch")
      }
    Err(e) => fail("clipboard get failed: " + e)
  }
  // Empty text clears without error.
  match p.clipboard_set("") {
    Ok(_) => ()
    Err(_) => fail("empty clipboard set failed")
  }
  match p.clipboard_get() {
    Ok(t) =>
      if t != "" {
        fail("empty clipboard did not clear")
      }
    Err(_) => fail("empty clipboard get failed")
  }
  // Failure propagates and does not mutate text.
  mock.set_clipboard("keep")
  mock.set_clipboard_fail(true)
  match p.clipboard_set("new") {
    Err(_) => ()
    Ok(_) => fail("clipboard failure not surfaced")
  }
  mock.set_clipboard_fail(false)
  match p.clipboard_get() {
    Ok(t) =>
      if t != "keep" {
        fail("failed set mutated clipboard")
      }
    Err(_) => fail("clipboard get after failure failed")
  }
}

///|
test "file dialogs cancel, denial, long path, multiple and handle release" {
  let mock = MockSystemProvider::new()
  let p : &SystemProvider = mock
  let req : FileDialogRequest = {
    title: "Open",
    filters: ["Text|*.txt", "All|*.*"],
    multiple: true,
  }
  // Cancel keeps paths empty and still releases handle later.
  match p.open_files(req) {
    Ok(res) =>
      if !res.cancelled || res.paths.length() != 0 {
        fail("cancel result wrong")
      }
    Err(_) => fail("cancel errored")
  }
  if mock.open_handles() != 1 {
    fail("handle count not tracked")
  }
  // Denied/error surfaces and does not acquire handle.
  mock.set_open_fail(Some("access denied"))
  match p.open_files(req) {
    Err(e) =>
      if !e.contains("denied") {
        fail("denial message lost")
      }
    Ok(_) => fail("denied open succeeded")
  }
  // Long path + multiple files preserved.
  let long_path = "C:/very/" + "segment/".repeat(60) + "file.txt"
  mock.set_open_fail(None)
  mock.set_open_result({ paths: [long_path, "C:/b.txt"], cancelled: false })
  match p.open_files(req) {
    Ok(res) =>
      if res.cancelled || res.paths.length() != 2 || res.paths[0] != long_path {
        fail("multi long path result wrong")
      }
    Err(_) => fail("multi open failed")
  }
  // Single-select request returns at most one path.
  let single_req : FileDialogRequest = { ..req, multiple: false }
  match p.open_files(single_req) {
    Ok(res) =>
      if res.paths.length() != 1 {
        fail("single-select returned multiple paths")
      }
    Err(_) => fail("single open failed")
  }
  // Save cancel/error.
  mock.set_save_result({ paths: [], cancelled: true })
  match p.save_file("out.txt") {
    Ok(res) =>
      if !res.cancelled {
        fail("save cancel wrong")
      }
    Err(_) => fail("save cancel errored")
  }
  mock.set_save_fail(Some("disk full"))
  match p.save_file("out.txt") {
    Err(e) =>
      if !e.contains("disk") {
        fail("save error lost")
      }
    Ok(_) => fail("save failure succeeded")
  }
  // Release returns and zeroes outstanding handles.
  let released = mock.release()
  if released < 2 || mock.open_handles() != 0 || mock.release() != 0 {
    fail("handle release tracking wrong")
  }
}

///|
test "drag-drop payload parsing handles empty, multiple and cancellation" {
  let cancelled = parse_drop_payload("")
  if !cancelled.canceled || cancelled.paths.length() != 0 {
    fail("empty drop should be canceled")
  }
  let multi = parse_drop_payload("C:/a.txt\u{0000}C:/b c.txt\u{0000}")
  if multi.canceled || multi.paths.length() != 2 || multi.paths[1] != "C:/b c.txt" {
    fail("multi path drop parse wrong")
  }
  let long = "C:/" + "x".repeat(1000) + ".txt"
  let parsed = parse_drop_payload(long + "\u{0000}")
  if parsed.paths.length() != 1 || parsed.paths[0] != long {
    fail("long path drop truncated")
  }
}
