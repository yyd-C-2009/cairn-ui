// R4.2 production-path regression: F03 clipboard adapter newline contract and
// cut failure safety (isolated mock provider, never touches the OS clipboard).

///|
test "r4.2 clipboard adapter normalizes newlines and failed cut preserves text" {
  let mock = @system_services.MockSystemProvider::new()
  let adapter = R4ClipboardAdapter::new(mock)
  let clip : &@c.Clipboard = adapter
  match clip.set_text("a\nb\r\nc") {
    Ok(_) => ()
    Err(e) => fail("clipboard set failed: " + e)
  }
  if mock.clip_text != "a\r\nb\r\nc" {
    fail("clipboard write did not convert LF to CRLF: \{mock.clip_text}")
  }
  mock.set_clipboard("x\r\ny\rz\n")
  match clip.get_text() {
    Ok(t) => if t != "x\ny\nz\n" {
      fail("clipboard read did not normalize CRLF/CR to LF: \{t}")
    }
    Err(e) => fail("clipboard get failed: " + e)
  }
  mock.set_clipboard_fail(true)
  if clip.set_text("must fail") is Ok(_) {
    fail("clipboard set unexpectedly succeeded with injected failure")
  }
  mock.set_clipboard_fail(false)
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("engine: " + e)
    Ok(e) => e
  }
  let session = match R4EditorSession::new("hello\nworld", engine, clip, 16.0, 120.0, 300.0, 96) {
    Err(e) => fail("session: " + e)
    Ok(s) => s
  }
  defer session.dispose()
  ignore(session.key(65, true, false, 10L)) // Ctrl+A
  let before = session.text()
  mock.set_clipboard_fail(true)
  ignore(session.key(88, true, false, 20L)) // Ctrl+X with failing clipboard
  if session.text() != before || session.selection_text() != before {
    fail("failed cut modified the document or dropped the selection")
  }
  mock.set_clipboard_fail(false)
  ignore(session.key(67, true, false, 30L)) // Ctrl+C
  if mock.clip_text != "hello\r\nworld" {
    fail("copy did not write CRLF clipboard text: \{mock.clip_text}")
  }
  ignore(session.key(35, true, false, 40L)) // Ctrl+End (collapse selection)
  ignore(session.key(86, true, false, 50L)) // Ctrl+V
  let after = session.text()
  if after != "hello\nworldhello\nworld" {
    fail("paste did not round-trip LF text: \{after}")
  }
  if after.contains("\r") {
    fail("pasted text retained CR characters")
  }
}
