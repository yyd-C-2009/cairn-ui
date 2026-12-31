// Native Win32 provider whitebox tests.
//
// These tests exercise the real native ownership, GlobalAlloc/GlobalFree,
// HDROP/DragQueryFileW/DragFinish, COM dialog object creation/configuration/
// release and path extraction paths without touching the user's clipboard,
// user files, or showing a visible dialog. Clipboard uses the provider's
// test-only fake clipboard backend; dialogs use the real COM
// IFileOpenDialog/IFileSaveDialog objects with injected Show results and
// test-only IShellItem/IShellItemArray vtable doubles. The real interactive
// Show path and the opt-in real clipboard test are gated/skipped separately.

///|
// Internal raw-stat indices shared with the C stub's CairnSysStat order.
const STAT_FAKE_CLIP_RELEASES : Int32 = 16

///|
const STAT_FAKE_CLIP_LIVE_HANDLES : Int32 = 17

///|
const STAT_FAKE_ITEM_LIVE : Int32 = 33

///|
const STAT_FAKE_ARRAY_LIVE : Int32 = 36

///|
const STAT_DROP_CREATED : Int32 = 45

///|
const STAT_RESULT_LIVE : Int32 = 48

///|
const STAT_REAL_CLIP_SNAPSHOT_FORMATS : Int32 = 49

///|
const STAT_REAL_CLIP_RESTORE_FORMATS : Int32 = 50

///|
const STAT_REAL_CLIP_ROUNDTRIPS : Int32 = 51

///|
extern "C" fn test_provider_set_clipboard_fake(
  handle : UInt64,
  enable : Int32,
) -> Int32 = "cairn_sys_test_provider_set_clipboard_fake"

///|
extern "C" fn test_provider_clipboard_config(
  handle : UInt64,
  fail_open : Int32,
  fail_empty : Int32,
  fail_set : Int32,
  fail_close : Int32,
  fail_get : Int32,
  available_mode : Int32,
) -> Int32 = "cairn_sys_test_provider_clipboard_config"

///|
extern "C" fn test_provider_clipboard_release(handle : UInt64) -> Int32 = "cairn_sys_test_provider_clipboard_release"

///|
#borrow(paths)
extern "C" fn test_provider_dialog_inject(
  handle : UInt64,
  enable : Int32,
  show_hr : Int32,
  paths : Bytes,
  paths_len : Int32,
) -> Int32 = "cairn_sys_test_provider_dialog_inject"

///|
#borrow(title, filters, suggested)
extern "C" fn test_provider_configure_probe(
  handle : UInt64,
  save_kind : Int32,
  title : Bytes,
  title_len : Int32,
  filters : Bytes,
  filters_len : Int32,
  multiple : Int32,
  suggested : Bytes,
  suggested_len : Int32,
) -> UInt64 = "cairn_sys_test_provider_configure_probe"

///|
#borrow(paths)
extern "C" fn test_make_hdrop(
  handle : UInt64,
  paths : Bytes,
  paths_len : Int32,
) -> UInt64 = "cairn_sys_test_make_hdrop"

///|
extern "C" fn test_real_clipboard_enabled() -> Int32 = "cairn_sys_test_real_clipboard_enabled"

///|
#borrow(text)
extern "C" fn test_real_clipboard_roundtrip(
  handle : UInt64,
  text : Bytes,
  text_len : Int32,
) -> UInt64 = "cairn_sys_test_real_clipboard_roundtrip"

///|
extern "C" fn test_provider_stat(handle : UInt64, index : Int32) -> Int64 = "cairn_sys_provider_stat"

///|
extern "C" fn test_result_ok(handle : UInt64) -> Int32 = "cairn_sys_result_ok"

///|
extern "C" fn test_result_text(handle : UInt64) -> Bytes = "cairn_sys_result_text"

///|
extern "C" fn test_result_release(handle : UInt64) -> Unit = "cairn_sys_result_release"

///|
fn require_provider() -> NativeSystemProvider raise {
  match NativeSystemProvider::new() {
    Ok(p) => p
    Err(e) => fail("NativeSystemProvider::new failed: " + e)
  }
}

///|
fn raw_stats(provider : NativeSystemProvider) -> FixedArray[Int64] {
  let out = FixedArray::make(STAT_COUNT, 0L)
  for i in 0..<STAT_COUNT {
    out[i] = test_provider_stat(provider.raw_handle(), i)
  }
  out
}

///|
fn set_fake_clipboard(provider : NativeSystemProvider) -> Unit raise {
  if test_provider_set_clipboard_fake(provider.raw_handle(), 1) != 1 {
    fail("failed to enable fake clipboard backend")
  }
}

///|
fn clip_config(
  provider : NativeSystemProvider,
  fail_open : Int32,
  fail_empty : Int32,
  fail_set : Int32,
  fail_close : Int32,
  fail_get : Int32,
  available_mode : Int32,
) -> Unit raise {
  if test_provider_clipboard_config(
      provider.raw_handle(),
      fail_open,
      fail_empty,
      fail_set,
      fail_close,
      fail_get,
      available_mode,
    ) !=
    1 {
    fail("failed to configure fake clipboard backend")
  }
}

///|
fn inject_dialog(
  provider : NativeSystemProvider,
  show_hr : Int32,
  paths : String,
) -> Unit raise {
  let bytes = @utf8.encode(paths)
  if test_provider_dialog_inject(
      provider.raw_handle(),
      1,
      show_hr,
      bytes,
      bytes.length().to_int(),
    ) !=
    1 {
    fail("failed to configure dialog injection")
  }
}

///|
fn expect_clip_err(
  res : Result[Unit, String],
  stage : String,
  context : String,
) -> Unit raise {
  match res {
    Ok(_) => fail(context + ": expected clipboard error")
    Err(e) =>
      if !e.contains(stage) || !e.contains("HRESULT 0x") {
        fail(context + ": error lost stage/HRESULT: " + e)
      }
  }
}

///|
fn assert_clip_invariants(
  provider : NativeSystemProvider,
  context : String,
) -> Unit raise {
  let s = provider.stats()
  let raw = raw_stats(provider)
  if s.global_owned_live != 0L {
    fail(context + ": global_owned_live=" + s.global_owned_live.to_string())
  }
  if s.global_allocs != s.global_frees + s.global_transfers {
    fail(
      context +
      ": global alloc/free/transfer mismatch allocs=" +
      s.global_allocs.to_string() +
      " frees=" +
      s.global_frees.to_string() +
      " transfers=" +
      s.global_transfers.to_string(),
    )
  }
  if s.clipboard_opens != s.clipboard_closes + s.clipboard_open_failures {
    fail(
      context +
      ": clipboard open/close mismatch opens=" +
      s.clipboard_opens.to_string() +
      " closes=" +
      s.clipboard_closes.to_string() +
      " open_fail=" +
      s.clipboard_open_failures.to_string(),
    )
  }
  if raw[STAT_RESULT_LIVE] != 0L {
    fail(
      context +
      ": result handle leak count=" +
      raw[STAT_RESULT_LIVE].to_string(),
    )
  }
  if s.dialog_live != 0L {
    fail(context + ": dialog COM live count=" + s.dialog_live.to_string())
  }
}

///|
test "native provider lifecycle exposes zeroed counters and safe release" {
  let provider = require_provider()
  let s0 = provider.stats()
  if s0.clipboard_opens != 0L ||
    s0.global_allocs != 0L ||
    s0.global_owned_live != 0L ||
    s0.dialog_creates != 0L ||
    s0.dialog_live != 0L ||
    s0.drop_received != 0L {
    fail("new provider counters are not zero")
  }
  if provider.is_released() {
    fail("new provider reports released")
  }
  if !provider.set_owner_hwnd(0UL) {
    fail("clearing owner HWND failed")
  }
  let p : &SystemProvider = provider
  provider.release()
  if !provider.is_released() {
    fail("provider not released")
  }
  match p.clipboard_get() {
    Ok(_) => fail("released clipboard_get succeeded")
    Err(e) =>
      if !e.contains("released") {
        fail("released clipboard_get error lost cause: " + e)
      }
  }
  match p.clipboard_set("x") {
    Ok(_) => fail("released clipboard_set succeeded")
    Err(e) =>
      if !e.contains("released") {
        fail("released clipboard_set error lost cause: " + e)
      }
  }
  let req : FileDialogRequest = {
    title: "Open",
    filters: ["Text|*.txt"],
    multiple: false,
  }
  match p.open_files(req) {
    Ok(_) => fail("released open_files succeeded")
    Err(e) =>
      if !e.contains("released") {
        fail("released open_files error lost cause: " + e)
      }
  }
  match p.save_file("x.txt") {
    Ok(_) => fail("released save_file succeeded")
    Err(e) =>
      if !e.contains("released") {
        fail("released save_file error lost cause: " + e)
      }
  }
  match provider.handle_drop(0UL) {
    Ok(_) => fail("released handle_drop succeeded")
    Err(e) =>
      if !e.contains("released") {
        fail("released handle_drop error lost cause: " + e)
      }
  }
  provider.release()
  let after = provider.stats()
  if after.clipboard_gets != 0L ||
    after.clipboard_sets != 0L ||
    after.dialog_creates != 0L {
    fail("released provider stats not zero")
  }
}

///|
test "native fake clipboard Unicode, empty, long text, ownership and failures" {
  let provider = require_provider()
  set_fake_clipboard(provider)
  let p : &SystemProvider = provider
  let h = provider.raw_handle()

  // Empty clipboard read: no CF_UNICODETEXT and no allocation.
  match p.clipboard_get() {
    Ok(t) => if t != "" { fail("new fake clipboard must read empty") }
    Err(e) => fail("empty clipboard_get failed: " + e)
  }
  let s = provider.stats()
  if s.clipboard_gets != 1L ||
    s.clipboard_opens != 1L ||
    s.clipboard_closes != 1L ||
    s.global_allocs != 0L ||
    s.global_owned_live != 0L {
    fail("empty clipboard_get counters wrong")
  }

  let unicode = "中文😀 e\u{0301} Z"
  match p.clipboard_set(unicode) {
    Ok(_) => ()
    Err(e) => fail("unicode clipboard_set failed: " + e)
  }
  let s = provider.stats()
  if s.clipboard_sets != 1L ||
    s.clipboard_set_failures != 0L ||
    s.clipboard_set_transfers != 1L ||
    s.global_allocs != 1L ||
    s.global_frees != 0L ||
    s.global_transfers != 1L ||
    s.global_owned_live != 0L ||
    s.clipboard_empties != 1L {
    fail("unicode clipboard_set ownership counters wrong")
  }
  let raw = raw_stats(provider)
  if raw[STAT_FAKE_CLIP_LIVE_HANDLES] != 1L ||
    raw[STAT_FAKE_CLIP_RELEASES] != 0L ||
    raw[STAT_RESULT_LIVE] != 0L {
    fail("unicode clipboard_set transferred handle state wrong")
  }
  match p.clipboard_get() {
    Ok(t) =>
      if t != unicode {
        fail("unicode clipboard roundtrip mismatch: " + t)
      }
    Err(e) => fail("unicode clipboard_get failed: " + e)
  }
  let s = provider.stats()
  if s.clipboard_gets != 2L ||
    s.clipboard_get_failures != 0L ||
    s.global_frees != 0L {
    fail("unicode clipboard_get counters wrong")
  }
  assert_clip_invariants(provider, "unicode roundtrip")

  // Long Unicode text (well over 260 characters / buffer size corners).
  let long = "长文本😀" + "abcdef".repeat(800) + "尾巴"
  match p.clipboard_set(long) {
    Ok(_) => ()
    Err(e) => fail("long clipboard_set failed: " + e)
  }
  match p.clipboard_get() {
    Ok(t) => if t != long { fail("long clipboard roundtrip mismatch") }
    Err(e) => fail("long clipboard_get failed: " + e)
  }
  let raw_after_long = raw_stats(provider)
  if raw_after_long[STAT_FAKE_CLIP_LIVE_HANDLES] != 1L ||
    raw_after_long[STAT_FAKE_CLIP_RELEASES] != 1L {
    fail("long clipboard_set did not replace prior fake clipboard handle")
  }
  assert_clip_invariants(provider, "long roundtrip")

  // Empty text clears the clipboard through EmptyClipboard and releases the
  // fake clipboard's prior transferred handle.
  match p.clipboard_set("") {
    Ok(_) => ()
    Err(e) => fail("empty clipboard_set failed: " + e)
  }
  let raw_after_empty = raw_stats(provider)
  if raw_after_empty[STAT_FAKE_CLIP_LIVE_HANDLES] != 0L ||
    raw_after_empty[STAT_FAKE_CLIP_RELEASES] != 2L {
    fail("empty clipboard_set did not clear fake clipboard handle")
  }
  match p.clipboard_get() {
    Ok(t) => if t != "" { fail("clipboard_get after clear was not empty") }
    Err(e) => fail("clipboard_get after clear failed: " + e)
  }

  // Failure path: OpenClipboard fails -> allocated HGLOBAL is GlobalFree'd,
  // no transfer and no CloseClipboard (clipboard was never opened).
  clip_config(provider, 1, 0, 0, 0, 0, -1)
  expect_clip_err(p.clipboard_set("abc"), "clipboard open", "fail_open")
  let s = provider.stats()
  if s.clipboard_open_failures != 1L ||
    s.global_owned_live != 0L ||
    raw_stats(provider)[STAT_FAKE_CLIP_LIVE_HANDLES] != 0L {
    fail("fail_open cleanup counters wrong")
  }
  assert_clip_invariants(provider, "fail_open")

  // EmptyClipboard fails -> GlobalFree, CloseClipboard still called.
  clip_config(provider, 0, 1, 0, 0, 0, -1)
  expect_clip_err(p.clipboard_set("abc"), "clipboard empty", "fail_empty")
  let s = provider.stats()
  if s.clipboard_empty_failures != 1L ||
    s.global_owned_live != 0L ||
    raw_stats(provider)[STAT_FAKE_CLIP_LIVE_HANDLES] != 0L {
    fail("fail_empty cleanup counters wrong")
  }
  assert_clip_invariants(provider, "fail_empty")

  // SetClipboardData fails -> GlobalFree and CloseClipboard; no ownership
  // transfer and no fake clipboard handle stored.
  clip_config(provider, 0, 0, 1, 0, 0, -1)
  let transfers_before = provider.stats().clipboard_set_transfers
  let frees_before = provider.stats().global_frees
  expect_clip_err(p.clipboard_set("abc"), "clipboard set", "fail_set")
  let s = provider.stats()
  if s.clipboard_set_transfers != transfers_before ||
    s.global_frees != frees_before + 1L ||
    s.global_owned_live != 0L ||
    raw_stats(provider)[STAT_FAKE_CLIP_LIVE_HANDLES] != 0L {
    fail("fail_set ownership/free counters wrong")
  }
  assert_clip_invariants(provider, "fail_set")

  // CloseClipboard fails after SetClipboardData succeeded: ownership has
  // transferred, so the handle must NOT be GlobalFree'd; the fake clipboard
  // owns it until the simulated clipboard drops it.
  clip_config(provider, 0, 0, 0, 1, 0, -1)
  let frees_before_close = provider.stats().global_frees
  let transfers_before_close = provider.stats().clipboard_set_transfers
  expect_clip_err(p.clipboard_set("close"), "clipboard close", "fail_close")
  let s = provider.stats()
  if s.clipboard_set_transfers != transfers_before_close + 1L ||
    s.global_frees != frees_before_close ||
    s.global_owned_live != 0L ||
    raw_stats(provider)[STAT_FAKE_CLIP_LIVE_HANDLES] != 1L {
    fail(
      "fail_close freed a transferred clipboard handle or lost ownership count",
    )
  }
  clip_config(provider, 0, 0, 0, 0, 0, -1)
  if test_provider_clipboard_release(h) != 1 {
    fail("expected fake clipboard handle release")
  }
  if raw_stats(provider)[STAT_FAKE_CLIP_LIVE_HANDLES] != 0L {
    fail("fake clipboard handle not released")
  }

  // GetClipboardData failure preserves the clipboard handle (still owned by
  // the clipboard/system) and surfaces stage + HRESULT.
  match p.clipboard_set("get-fail") {
    Ok(_) => ()
    Err(e) => fail("seed set failed: " + e)
  }
  clip_config(provider, 0, 0, 0, 0, 1, -1)
  match p.clipboard_get() {
    Err(e) =>
      if !e.contains("clipboard get") || !e.contains("HRESULT 0x") {
        fail("get failure lost stage/HRESULT: " + e)
      }
    Ok(_) => fail("fail_get succeeded")
  }
  let raw_after_fail_get = raw_stats(provider)
  if raw_after_fail_get[STAT_FAKE_CLIP_LIVE_HANDLES] != 1L {
    fail("failed GET released clipboard-owned handle")
  }
  clip_config(provider, 0, 0, 0, 0, 0, -1)
  match p.clipboard_get() {
    Ok(t) =>
      if t != "get-fail" {
        fail("clipboard_get after fail_get recovery mismatch")
      }
    Err(e) => fail("clipboard_get after fail_get recovery failed: " + e)
  }
  if test_provider_clipboard_release(h) != 1 {
    fail("final fake clipboard release failed")
  }
  assert_clip_invariants(provider, "clipboard final")
  let final_s = provider.stats()
  if final_s.clipboard_set_failures < 4L || final_s.clipboard_get_failures < 1L {
    fail("clipboard failure counters not recorded")
  }
  let final_raw = raw_stats(provider)
  if final_raw[STAT_FAKE_CLIP_LIVE_HANDLES] != 0L {
    fail("fake clipboard handle leaked at end")
  }
  provider.release()
}

///|
test "native HDROP preserves multi-file order and releases DragFinish" {
  let provider = require_provider()
  let h = provider.raw_handle()
  let long = "C:/" + "长路径/".repeat(48) + "终.txt"
  let p1 = "C:/中文/a.txt"
  let p2 = "C:/with space/b.txt"
  let payload = p1 + "\u{0000}" + p2 + "\u{0000}" + long
  let payload_bytes = @utf8.encode(payload)
  let hdrop = test_make_hdrop(h, payload_bytes, payload_bytes.length().to_int())
  if hdrop == 0UL {
    fail("test_make_hdrop failed")
  }
  let raw = raw_stats(provider)
  if raw[STAT_DROP_CREATED] != 1L {
    fail("drop created counter not incremented")
  }
  match provider.handle_drop(hdrop) {
    Ok(ev) => {
      if ev.canceled {
        fail("multi drop marked canceled")
      }
      if ev.paths.length() != 3 ||
        ev.paths[0] != p1 ||
        ev.paths[1] != p2 ||
        ev.paths[2] != long {
        fail("HDROP paths did not preserve exact multi-file order")
      }
    }
    Err(e) => fail("multi HDROP drop failed: " + e)
  }
  let s = provider.stats()
  if s.drop_received != 1L ||
    s.drop_finishes != 1L ||
    s.drop_successes != 1L ||
    s.drop_cancels != 0L ||
    s.drop_errors != 0L ||
    s.drop_query_calls < 3L {
    fail("multi HDROP counters wrong")
  }
  let raw = raw_stats(provider)
  if raw[STAT_DROP_CREATED] - s.drop_finishes != 0L ||
    raw[STAT_RESULT_LIVE] != 0L {
    fail("HDROP handle or result handle leaked")
  }

  // Empty HDROP path list is reported as canceled with no paths and freed.
  let empty_bytes = @utf8.encode("")
  let empty_hdrop = test_make_hdrop(h, empty_bytes, 0)
  if empty_hdrop == 0UL {
    fail("test_make_hdrop empty failed")
  }
  match provider.handle_drop(empty_hdrop) {
    Ok(ev) =>
      if !ev.canceled || ev.paths.length() != 0 {
        fail("empty HDROP should cancel with no paths")
      }
    Err(e) => fail("empty HDROP errored: " + e)
  }
  let s = provider.stats()
  if s.drop_finishes != 2L || s.drop_cancels != 1L {
    fail("empty HDROP counters wrong")
  }

  // Invalid null HDROP: error, no DragFinish, no path leak.
  match provider.handle_drop(0UL) {
    Err(e) =>
      if !e.contains("drop invalid") || !e.contains("HRESULT 0x") {
        fail("null HDROP error lost stage/HRESULT: " + e)
      }
    Ok(_) => fail("null HDROP succeeded")
  }
  let s = provider.stats()
  let raw = raw_stats(provider)
  if s.drop_errors != 1L ||
    s.drop_finishes != 2L ||
    raw[STAT_DROP_CREATED] - s.drop_finishes != 0L ||
    raw[STAT_RESULT_LIVE] != 0L {
    fail("null HDROP cleanup counters wrong")
  }
  provider.release()
}

///|
fn expect_dialog_err(
  res : Result[FileDialogResult, String],
  needle : String,
  context : String,
) -> Unit raise {
  match res {
    Ok(_) => fail(context + ": expected dialog error")
    Err(e) =>
      if !e.contains(needle) || !e.contains("HRESULT 0x") {
        fail(context + ": error lost stage/HRESULT: " + e)
      }
  }
}

///|
fn check_dialog_clean(
  provider : NativeSystemProvider,
  context : String,
) -> Unit raise {
  let s = provider.stats()
  if s.dialog_live != 0L {
    fail(context + ": dialog COM live count=" + s.dialog_live.to_string())
  }
  if s.dialog_creates != s.dialog_releases {
    fail(
      context +
      ": dialog COM create/release mismatch creates=" +
      s.dialog_creates.to_string() +
      " releases=" +
      s.dialog_releases.to_string(),
    )
  }
  if s.com_path_allocs != s.com_path_frees {
    fail(
      context +
      ": CoTaskMem path alloc/free mismatch allocs=" +
      s.com_path_allocs.to_string() +
      " frees=" +
      s.com_path_frees.to_string(),
    )
  }
  let raw = raw_stats(provider)
  if raw[STAT_FAKE_ITEM_LIVE] != 0L ||
    raw[STAT_FAKE_ARRAY_LIVE] != 0L ||
    raw[STAT_RESULT_LIVE] != 0L {
    fail(
      context +
      ": fake shell/result object leak item=" +
      raw[STAT_FAKE_ITEM_LIVE].to_string() +
      " array=" +
      raw[STAT_FAKE_ARRAY_LIVE].to_string() +
      " result=" +
      raw[STAT_RESULT_LIVE].to_string(),
    )
  }
  if s.global_owned_live != 0L {
    fail(context + ": global_owned_live=" + s.global_owned_live.to_string())
  }
}

///|
test "native COM dialogs cancel, error, multi-select, long path and release" {
  let provider = require_provider()
  let p : &SystemProvider = provider
  let h = provider.raw_handle()
  let hresult_cancelled : Int32 = 0x800704C7U.reinterpret_as_int()
  let hresult_access_denied : Int32 = 0x80070005U.reinterpret_as_int()
  let hresult_fail : Int32 = 0x80004005U.reinterpret_as_int()
  let filters = "文本文件|*.txt;*.md\u{0000}All Files|*.*"
  let filters_bytes = @utf8.encode(filters)
  let long_path = "C:/" + "长路径目录/".repeat(36) + "文件😀.txt"
  let second_path = "C:/b c/二.txt"

  // Open dialog cancel: real COM dialog object is created, configured, and
  // released; Show result is injected as ERROR_CANCELLED.
  inject_dialog(provider, hresult_cancelled, "")
  let req : FileDialogRequest = {
    title: "Open",
    filters: ["文本文件|*.txt;*.md", "All Files|*.*"],
    multiple: true,
  }
  match p.open_files(req) {
    Ok(res) =>
      if !res.cancelled || res.paths.length() != 0 {
        fail("open cancel result wrong")
      }
    Err(e) => fail("open cancel errored: " + e)
  }
  let s = provider.stats()
  if s.dialog_creates != 1L ||
    s.dialog_releases != 1L ||
    s.dialog_shows != 1L ||
    s.dialog_cancels != 1L ||
    s.dialog_errors != 0L ||
    s.dialog_configures != 1L {
    fail("open cancel COM counters wrong")
  }
  check_dialog_clean(provider, "open cancel")

  // Open dialog denial/error: HRESULT is preserved with dialog show stage.
  inject_dialog(provider, hresult_access_denied, "")
  expect_dialog_err(p.open_files(req), "dialog show", "open denial")
  let s = provider.stats()
  if s.dialog_errors != 1L || s.dialog_live != 0L {
    fail("open denial counters wrong")
  }
  check_dialog_clean(provider, "open denial")

  // Open dialog multi-select success with Unicode/long paths and spaces.
  inject_dialog(provider, 0, long_path + "\u{0000}" + second_path)
  match p.open_files(req) {
    Ok(res) => {
      if res.cancelled {
        fail("multi-select marked cancelled")
      }
      if res.paths.length() != 2 ||
        res.paths[0] != long_path ||
        res.paths[1] != second_path {
        fail("multi-select paths or order wrong")
      }
    }
    Err(e) => fail("multi-select open failed: " + e)
  }
  let s = provider.stats()
  if s.dialog_successes != 1L ||
    s.dialog_paths != 2L ||
    s.dialog_live != 0L ||
    s.com_path_allocs != s.com_path_frees ||
    s.shell_array_releases < 1L ||
    s.shell_item_releases < 2L {
    fail("multi-select COM/path counters wrong")
  }
  let raw = raw_stats(provider)
  if raw[STAT_FAKE_ARRAY_LIVE] != 0L || raw[STAT_FAKE_ITEM_LIVE] != 0L {
    fail("multi-select fake COM objects leaked")
  }
  check_dialog_clean(provider, "multi-select")

  // Single-select request returns only the first path (rest extracted then
  // truncated; every CoTaskMem path still freed).
  inject_dialog(provider, 0, long_path + "\u{0000}" + second_path)
  let single_req : FileDialogRequest = { ..req, multiple: false, }
  match p.open_files(single_req) {
    Ok(res) =>
      if res.paths.length() != 1 || res.paths[0] != long_path {
        fail("single-select result wrong")
      }
    Err(e) => fail("single-select open failed: " + e)
  }
  let s = provider.stats()
  if s.dialog_paths != 3L || s.com_path_allocs != s.com_path_frees {
    fail("single-select path accounting wrong")
  }
  check_dialog_clean(provider, "single-select")

  // Save dialog success with suggested Unicode name and long returned path.
  inject_dialog(provider, 0, long_path)
  match p.save_file("建议保存名.txt") {
    Ok(res) =>
      if res.cancelled || res.paths.length() != 1 || res.paths[0] != long_path {
        fail("save success result wrong")
      }
    Err(e) => fail("save success failed: " + e)
  }
  let s = provider.stats()
  if s.dialog_successes != 3L || s.dialog_paths != 4L || s.dialog_live != 0L {
    fail("save success counters wrong")
  }
  check_dialog_clean(provider, "save success")

  // Save cancel and error paths.
  inject_dialog(provider, hresult_cancelled, "")
  match p.save_file("x.txt") {
    Ok(res) =>
      if !res.cancelled || res.paths.length() != 0 {
        fail("save cancel result wrong")
      }
    Err(e) => fail("save cancel errored: " + e)
  }
  inject_dialog(provider, hresult_fail, "")
  expect_dialog_err(p.save_file("x.txt"), "dialog show", "save error")
  let s = provider.stats()
  if s.dialog_cancels != 2L || s.dialog_errors != 2L || s.dialog_live != 0L {
    fail("save cancel/error counters wrong")
  }
  check_dialog_clean(provider, "save cancel/error")

  // Real COM configuration probe: creates actual FileOpenDialog and
  // FileSaveDialog objects, applies title/filters/options/suggested name, and
  // verifies the applied options/file type index before releasing them.
  let title_bytes = @utf8.encode("选择文件")
  let probe_open = test_provider_configure_probe(
    h,
    0,
    title_bytes,
    title_bytes.length().to_int(),
    filters_bytes,
    filters_bytes.length().to_int(),
    1,
    @utf8.encode(""),
    0,
  )
  if probe_open == 0UL {
    fail("configure probe open allocation failed")
  }
  let probe_ok = test_result_ok(probe_open)
  let probe_text = @utf8.decode_lossy(test_result_text(probe_open))
  test_result_release(probe_open)
  if probe_ok == 0 {
    fail("real COM open configure probe failed: " + probe_text)
  }
  let save_title = @utf8.encode("Save As")
  let suggested = @utf8.encode("建议.txt")
  let probe_save = test_provider_configure_probe(
    h,
    1,
    save_title,
    save_title.length().to_int(),
    @utf8.encode(""),
    0,
    0,
    suggested,
    suggested.length().to_int(),
  )
  if probe_save == 0UL {
    fail("configure probe save allocation failed")
  }
  let save_ok = test_result_ok(probe_save)
  let save_text = @utf8.decode_lossy(test_result_text(probe_save))
  test_result_release(probe_save)
  if save_ok == 0 {
    fail("real COM save configure probe failed: " + save_text)
  }
  let s = provider.stats()
  if s.dialog_configures < 8L || s.dialog_live != 0L {
    fail("configure probe counters wrong")
  }
  check_dialog_clean(provider, "configure probe")
  provider.release()
}

///|
test "real clipboard isolated opt-in is skipped unless explicitly enabled" {
  if test_real_clipboard_enabled() == 0 {
    println(
      "REAL_CLIPBOARD_SKIPPED: set CAIRN_SYSTEM_SERVICES_REAL_CLIPBOARD=1 in an isolated session to run snapshot/restore roundtrip",
    )
    return
  }
  let provider = require_provider()
  let text = "剪贴板😀 e\u{0301} roundtrip"
  let bytes = @utf8.encode(text)
  let res = test_real_clipboard_roundtrip(
    provider.raw_handle(),
    bytes,
    bytes.length().to_int(),
  )
  if res == 0UL {
    fail("real clipboard test result allocation failed")
  }
  let ok = test_result_ok(res)
  let detail = @utf8.decode_lossy(test_result_text(res))
  test_result_release(res)
  let s = provider.stats()
  let raw = raw_stats(provider)
  println(
    "REAL_CLIPBOARD_RESULT: ok=\{ok} detail=[\{detail}] snapshot_formats=\{raw[STAT_REAL_CLIP_SNAPSHOT_FORMATS]} restored_formats=\{raw[STAT_REAL_CLIP_RESTORE_FORMATS]} roundtrips=\{raw[STAT_REAL_CLIP_ROUNDTRIPS]}",
  )
  if ok == 0 {
    fail("opt-in real clipboard roundtrip failed: " + detail)
  }
  if raw[STAT_REAL_CLIP_ROUNDTRIPS] != 2L {
    fail("opt-in real clipboard roundtrip count wrong")
  }
  if s.global_owned_live != 0L ||
    s.global_allocs != s.global_frees + s.global_transfers ||
    raw[STAT_RESULT_LIVE] != 0L {
    fail("opt-in real clipboard leaked global memory or result handle")
  }
  provider.release()
}
