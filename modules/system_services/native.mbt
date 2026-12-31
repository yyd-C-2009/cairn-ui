// D02 native Win32 provider behind the SystemProvider trait.
//
// NativeWin32 owns one opaque C++ provider context. Clipboard, COM file
// dialog and HDROP operations are implemented in system_services_stub.cpp and
// all return a paired result handle that this wrapper consumes and releases
// immediately. Default tests use the provider's test-only clipboard backend
// and dialog result injection (configured through whitebox test hooks), never
// the user's clipboard, user files, or a visible dialog.

///|
const STAT_CLIP_OPENS : Int32 = 0

///|
const STAT_CLIP_OPEN_FAILURES : Int32 = 1

///|
const STAT_CLIP_CLOSES : Int32 = 2

///|
const STAT_CLIP_CLOSE_FAILURES : Int32 = 3

///|
const STAT_CLIP_EMPTIES : Int32 = 4

///|
const STAT_CLIP_EMPTY_FAILURES : Int32 = 5

///|
const STAT_CLIP_SETS : Int32 = 6

///|
const STAT_CLIP_SET_FAILURES : Int32 = 7

///|
const STAT_CLIP_SET_TRANSFERS : Int32 = 8

///|
const STAT_CLIP_GETS : Int32 = 9

///|
const STAT_CLIP_GET_FAILURES : Int32 = 10

///|
const STAT_GLOBAL_ALLOCS : Int32 = 11

///|
const STAT_GLOBAL_ALLOC_FAILURES : Int32 = 12

///|
const STAT_GLOBAL_FREES : Int32 = 13

///|
const STAT_GLOBAL_TRANSFERS : Int32 = 14

///|
const STAT_GLOBAL_OWNED_LIVE : Int32 = 15

///|
const STAT_DIALOG_CREATES : Int32 = 18

///|
const STAT_DIALOG_CREATE_FAILURES : Int32 = 19

///|
const STAT_DIALOG_LIVE : Int32 = 20

///|
const STAT_DIALOG_RELEASES : Int32 = 21

///|
const STAT_DIALOG_CONFIGURES : Int32 = 22

///|
const STAT_DIALOG_CONFIGURE_FAILURES : Int32 = 23

///|
const STAT_DIALOG_SHOWS : Int32 = 24

///|
const STAT_DIALOG_CANCELS : Int32 = 25

///|
const STAT_DIALOG_ERRORS : Int32 = 26

///|
const STAT_DIALOG_SUCCESSES : Int32 = 27

///|
const STAT_DIALOG_PATHS : Int32 = 28

///|
const STAT_COM_PATH_ALLOCS : Int32 = 29

///|
const STAT_COM_PATH_FREES : Int32 = 30

///|
const STAT_SHELL_ARRAY_RELEASES : Int32 = 31

///|
const STAT_SHELL_ITEM_RELEASES : Int32 = 32

///|
const STAT_DROP_RECEIVED : Int32 = 39

///|
const STAT_DROP_QUERY_CALLS : Int32 = 40

///|
const STAT_DROP_FINISHES : Int32 = 41

///|
const STAT_DROP_SUCCESSES : Int32 = 42

///|
const STAT_DROP_CANCELS : Int32 = 43

///|
const STAT_DROP_ERRORS : Int32 = 44

///|
const STAT_COUNT : Int32 = 53

///|
extern "C" fn c_provider_create() -> UInt64 = "cairn_sys_provider_create"

///|
extern "C" fn c_provider_destroy(handle : UInt64) -> Unit = "cairn_sys_provider_destroy"

///|
extern "C" fn c_provider_set_owner(handle : UInt64, hwnd : UInt64) -> Int32 = "cairn_sys_provider_set_owner"

///|
extern "C" fn c_provider_stat(handle : UInt64, index : Int32) -> Int64 = "cairn_sys_provider_stat"

///|
#borrow(text)
extern "C" fn c_clipboard_set(
  handle : UInt64,
  text : Bytes,
  len : Int32,
) -> UInt64 = "cairn_sys_clipboard_set"

///|
extern "C" fn c_clipboard_get(handle : UInt64) -> UInt64 = "cairn_sys_clipboard_get"

///|
#borrow(title, filters)
extern "C" fn c_open_files(
  handle : UInt64,
  title : Bytes,
  title_len : Int32,
  filters : Bytes,
  filters_len : Int32,
  multiple : Int32,
) -> UInt64 = "cairn_sys_open_files"

///|
#borrow(suggested)
extern "C" fn c_save_file(
  handle : UInt64,
  suggested : Bytes,
  suggested_len : Int32,
) -> UInt64 = "cairn_sys_save_file"

///|
extern "C" fn c_handle_drop(handle : UInt64, hdrop : UInt64) -> UInt64 = "cairn_sys_handle_drop"

///|
extern "C" fn c_result_ok(handle : UInt64) -> Int32 = "cairn_sys_result_ok"

///|
extern "C" fn c_result_cancelled(handle : UInt64) -> Int32 = "cairn_sys_result_cancelled"

///|
extern "C" fn c_result_stage(handle : UInt64) -> Int32 = "cairn_sys_result_stage"

///|
extern "C" fn c_result_hresult(handle : UInt64) -> Int32 = "cairn_sys_result_hresult"

///|
extern "C" fn c_result_text(handle : UInt64) -> Bytes = "cairn_sys_result_text"

///|
extern "C" fn c_result_path_count(handle : UInt64) -> Int32 = "cairn_sys_result_path_count"

///|
extern "C" fn c_result_path(handle : UInt64, index : Int32) -> Bytes = "cairn_sys_result_path"

///|
extern "C" fn c_result_release(handle : UInt64) -> Unit = "cairn_sys_result_release"

///|
/// Native operation/resource counters for one `NativeSystemProvider`.
/// `global_owned_live` must always be 0 after an operation returns (every
/// HGLOBAL is either freed on failure or transferred to the clipboard/system
/// on SetClipboardData success). `dialog_live` must return to 0 after each
/// dialog call. `com_path_allocs == com_path_frees` after each extraction.
pub(all) struct NativeSystemStats {
  clipboard_opens : Int64
  clipboard_open_failures : Int64
  clipboard_closes : Int64
  clipboard_close_failures : Int64
  clipboard_empties : Int64
  clipboard_empty_failures : Int64
  clipboard_sets : Int64
  clipboard_set_failures : Int64
  clipboard_set_transfers : Int64
  clipboard_gets : Int64
  clipboard_get_failures : Int64
  global_allocs : Int64
  global_alloc_failures : Int64
  global_frees : Int64
  global_transfers : Int64
  global_owned_live : Int64
  dialog_creates : Int64
  dialog_create_failures : Int64
  dialog_live : Int64
  dialog_releases : Int64
  dialog_configures : Int64
  dialog_configure_failures : Int64
  dialog_shows : Int64
  dialog_cancels : Int64
  dialog_errors : Int64
  dialog_successes : Int64
  dialog_paths : Int64
  com_path_allocs : Int64
  com_path_frees : Int64
  shell_array_releases : Int64
  shell_item_releases : Int64
  drop_received : Int64
  drop_query_calls : Int64
  drop_finishes : Int64
  drop_successes : Int64
  drop_cancels : Int64
  drop_errors : Int64
}

///|
/// Win32-backed `SystemProvider`. Owns one native context; call `release`
/// exactly once when finished (idempotent). Clipboard and file-dialog methods
/// touch the real OS clipboard / show a real COM dialog only when called; the
/// file dialog runs on the calling STA thread and uses `owner_hwnd` when set.
pub struct NativeSystemProvider {
  mut raw : UInt64
}

///|
pub fn NativeSystemProvider::new() -> Result[NativeSystemProvider, String] {
  NativeSystemProvider::with_owner(0UL)
}

///|
pub fn NativeSystemProvider::with_owner(
  owner_hwnd : UInt64,
) -> Result[NativeSystemProvider, String] {
  let raw = c_provider_create()
  if raw == 0UL {
    return Err("NativeSystemProvider context allocation failed")
  }
  if owner_hwnd != 0UL {
    let set_owner_ok = c_provider_set_owner(raw, owner_hwnd)
    if set_owner_ok == 0 {
      c_provider_destroy(raw)
      return Err("NativeSystemProvider owner HWND is not a valid window")
    }
  }
  Ok({ raw, })
}

///|
pub fn NativeSystemProvider::is_released(self : NativeSystemProvider) -> Bool {
  self.raw_handle() == 0UL
}

///|
/// Sets the borrowed owner HWND used for modal dialog parenting. The HWND is
/// borrowed only for the duration of future dialog calls; the provider never
/// destroys it. Returns false for a released provider or invalid window.
pub fn NativeSystemProvider::set_owner_hwnd(
  self : NativeSystemProvider,
  owner_hwnd : UInt64,
) -> Bool {
  if self.raw == 0UL {
    return false
  }
  c_provider_set_owner(self.raw, owner_hwnd) != 0
}

///|
/// Destroys the native provider context. Pair with `new`; repeated calls are
/// no-ops. Must be called only after all borrowed result handles produced by
/// its trait calls have been consumed (the wrappers always consume them).
pub fn NativeSystemProvider::release(self : NativeSystemProvider) -> Unit {
  if self.raw != 0UL {
    let handle = self.raw
    self.raw = 0UL
    c_provider_destroy(handle)
  }
}

///|
/// Snapshot of all native resource counters owned by this provider. A released
/// provider reports zeroed counters.
pub fn NativeSystemProvider::stats(
  self : NativeSystemProvider,
) -> NativeSystemStats {
  let out = FixedArray::make(STAT_COUNT, 0L)
  if self.raw != 0UL {
    for i in 0..<STAT_COUNT {
      out[i] = c_provider_stat(self.raw, i)
    }
  }
  {
    clipboard_opens: out[STAT_CLIP_OPENS],
    clipboard_open_failures: out[STAT_CLIP_OPEN_FAILURES],
    clipboard_closes: out[STAT_CLIP_CLOSES],
    clipboard_close_failures: out[STAT_CLIP_CLOSE_FAILURES],
    clipboard_empties: out[STAT_CLIP_EMPTIES],
    clipboard_empty_failures: out[STAT_CLIP_EMPTY_FAILURES],
    clipboard_sets: out[STAT_CLIP_SETS],
    clipboard_set_failures: out[STAT_CLIP_SET_FAILURES],
    clipboard_set_transfers: out[STAT_CLIP_SET_TRANSFERS],
    clipboard_gets: out[STAT_CLIP_GETS],
    clipboard_get_failures: out[STAT_CLIP_GET_FAILURES],
    global_allocs: out[STAT_GLOBAL_ALLOCS],
    global_alloc_failures: out[STAT_GLOBAL_ALLOC_FAILURES],
    global_frees: out[STAT_GLOBAL_FREES],
    global_transfers: out[STAT_GLOBAL_TRANSFERS],
    global_owned_live: out[STAT_GLOBAL_OWNED_LIVE],
    dialog_creates: out[STAT_DIALOG_CREATES],
    dialog_create_failures: out[STAT_DIALOG_CREATE_FAILURES],
    dialog_live: out[STAT_DIALOG_LIVE],
    dialog_releases: out[STAT_DIALOG_RELEASES],
    dialog_configures: out[STAT_DIALOG_CONFIGURES],
    dialog_configure_failures: out[STAT_DIALOG_CONFIGURE_FAILURES],
    dialog_shows: out[STAT_DIALOG_SHOWS],
    dialog_cancels: out[STAT_DIALOG_CANCELS],
    dialog_errors: out[STAT_DIALOG_ERRORS],
    dialog_successes: out[STAT_DIALOG_SUCCESSES],
    dialog_paths: out[STAT_DIALOG_PATHS],
    com_path_allocs: out[STAT_COM_PATH_ALLOCS],
    com_path_frees: out[STAT_COM_PATH_FREES],
    shell_array_releases: out[STAT_SHELL_ARRAY_RELEASES],
    shell_item_releases: out[STAT_SHELL_ITEM_RELEASES],
    drop_received: out[STAT_DROP_RECEIVED],
    drop_query_calls: out[STAT_DROP_QUERY_CALLS],
    drop_finishes: out[STAT_DROP_FINISHES],
    drop_successes: out[STAT_DROP_SUCCESSES],
    drop_cancels: out[STAT_DROP_CANCELS],
    drop_errors: out[STAT_DROP_ERRORS],
  }
}

///|
/// Handles the HDROP carried by WM_DROPFILES (`wParam`). Takes ownership of
/// the HDROP and releases it with DragFinish on both success and failure;
/// duplicates are not freed. Multiple paths keep shell order.
pub fn NativeSystemProvider::handle_drop(
  self : NativeSystemProvider,
  hdrop : UInt64,
) -> Result[DropEvent, String] {
  if self.raw == 0UL {
    return Err("native provider released")
  }
  let result = c_handle_drop(self.raw, hdrop)
  if result == 0UL {
    return Err("native result allocation failed")
  }
  if c_result_ok(result) != 0 {
    let canceled = c_result_cancelled(result) != 0
    let paths = result_paths(result)
    c_result_release(result)
    Ok({ paths, canceled, })
  } else {
    let err = result_error_message(result)
    c_result_release(result)
    Err(err)
  }
}

///|
/// Opaque native context handle (borrowed; only for whitebox native tests and
/// diagnostics, never an OS handle). Valid only until `release`.
fn NativeSystemProvider::raw_handle(self : NativeSystemProvider) -> UInt64 {
  self.raw
}

///|
fn native_stage_name(stage : Int32) -> String {
  match stage {
    1 => "allocate"
    2 => "clipboard open"
    3 => "clipboard empty"
    4 => "clipboard global alloc"
    5 => "clipboard lock"
    6 => "clipboard set"
    7 => "clipboard close"
    8 => "clipboard get"
    9 => "clipboard decode"
    10 => "COM initialize"
    11 => "dialog create"
    12 => "dialog configure"
    13 => "dialog show"
    14 => "dialog results"
    15 => "dialog path"
    16 => "drop invalid handle"
    17 => "drop query"
    18 => "drop decode"
    19 => "drop finish"
    20 => "real clipboard snapshot"
    21 => "real clipboard restore"
    22 => "real clipboard opt-in"
    23 => "invalid provider handle"
    24 => "invalid argument"
    25 => "result allocate"
    _ => "unknown"
  }
}

///|
fn result_error_message(handle : UInt64) -> String {
  let stage = c_result_stage(handle)
  let hr = c_result_hresult(handle)
  let detail = @utf8.decode_lossy(c_result_text(handle))
  let base = native_stage_name(stage) +
    " failed (HRESULT 0x" +
    hr.reinterpret_as_uint().to_string(radix=16) +
    ")"
  if detail.length() > 0 {
    base + ": " + detail
  } else {
    base
  }
}

///|
fn result_paths(handle : UInt64) -> Array[String] {
  let paths : Array[String] = []
  let n = c_result_path_count(handle)
  for i in 0..<n {
    paths.push(@utf8.decode_lossy(c_result_path(handle, i)))
  }
  paths
}

///|
fn consume_dialog_result(handle : UInt64) -> Result[FileDialogResult, String] {
  if handle == 0UL {
    return Err("native result allocation failed")
  }
  if c_result_ok(handle) != 0 {
    let cancelled = c_result_cancelled(handle) != 0
    let paths = result_paths(handle)
    c_result_release(handle)
    Ok({ paths, cancelled, })
  } else {
    let err = result_error_message(handle)
    c_result_release(handle)
    Err(err)
  }
}

///|
fn encode_filters(filters : Array[String]) -> Bytes {
  let mut joined = ""
  for filter in filters {
    joined += filter
    joined += "\u{0000}"
  }
  @utf8.encode(joined)
}

///|
pub impl SystemProvider for NativeSystemProvider with fn clipboard_get(self) {
  if self.raw == 0UL {
    return Err("native provider released")
  }
  let result = c_clipboard_get(self.raw)
  if result == 0UL {
    return Err("native result allocation failed")
  }
  if c_result_ok(result) != 0 {
    let text = @utf8.decode_lossy(c_result_text(result))
    c_result_release(result)
    Ok(text)
  } else {
    let err = result_error_message(result)
    c_result_release(result)
    Err(err)
  }
}

///|
pub impl SystemProvider for NativeSystemProvider with fn clipboard_set(
  self,
  text,
) {
  if self.raw == 0UL {
    return Err("native provider released")
  }
  let bytes = @utf8.encode(text)
  let result = c_clipboard_set(self.raw, bytes, bytes.length().to_int())
  if result == 0UL {
    return Err("native result allocation failed")
  }
  if c_result_ok(result) != 0 {
    c_result_release(result)
    Ok(())
  } else {
    let err = result_error_message(result)
    c_result_release(result)
    Err(err)
  }
}

///|
pub impl SystemProvider for NativeSystemProvider with fn open_files(self, req) {
  if self.raw == 0UL {
    return Err("native provider released")
  }
  let title = @utf8.encode(req.title)
  let filters = encode_filters(req.filters)
  let result = c_open_files(
    self.raw,
    title,
    title.length().to_int(),
    filters,
    filters.length().to_int(),
    if req.multiple {
      1
    } else {
      0
    },
  )
  consume_dialog_result(result)
}

///|
pub impl SystemProvider for NativeSystemProvider with fn save_file(
  self,
  suggested,
) {
  if self.raw == 0UL {
    return Err("native provider released")
  }
  let suggested_bytes = @utf8.encode(suggested)
  let result = c_save_file(
    self.raw,
    suggested_bytes,
    suggested_bytes.length().to_int(),
  )
  consume_dialog_result(result)
}
