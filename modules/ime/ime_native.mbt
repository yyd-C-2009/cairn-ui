// D01 native Win32 IME host wrapper and FFI declarations.
// The C++ stub owns one hidden/visible window per host, selects TSF or IMM32,
// records the actual path, and queues fixed-size events; MoonBit only sees
// opaque UInt64 handles and fixed-width values. Create/release are paired.

///|
#derive(Eq, Debug)
pub(all) enum ImeHostStage {
  None
  Allocate
  RegisterClass
  DecodeTitle
  CreateWindow
  DpiAwareness
  TsfCreate
  TsfActivate
  TsfDocumentMgr
  TsfContext
  TsfAdvise
  ImmContext
  CandidateApply
  CompositionApply
  InvalidHandle
  Pump
  Destroy
  Convert
  InvalidArgument
  MoveWindow
  TsfTextStore
  Unknown
}

///|
pub fn ImeHostStage::from_code(code : Int32) -> ImeHostStage {
  match code {
    0 => None
    1 => Allocate
    2 => RegisterClass
    3 => DecodeTitle
    4 => CreateWindow
    5 => DpiAwareness
    6 => TsfCreate
    7 => TsfActivate
    8 => TsfDocumentMgr
    9 => TsfContext
    10 => TsfAdvise
    11 => ImmContext
    12 => CandidateApply
    13 => CompositionApply
    14 => InvalidHandle
    15 => Pump
    16 => Destroy
    17 => Convert
    18 => InvalidArgument
    19 => MoveWindow
    20 => TsfTextStore
    _ => Unknown
  }
}

///|
pub fn ImeHostStage::code(self : ImeHostStage) -> Int32 {
  match self {
    None => 0
    Allocate => 1
    RegisterClass => 2
    DecodeTitle => 3
    CreateWindow => 4
    DpiAwareness => 5
    TsfCreate => 6
    TsfActivate => 7
    TsfDocumentMgr => 8
    TsfContext => 9
    TsfAdvise => 10
    ImmContext => 11
    CandidateApply => 12
    CompositionApply => 13
    InvalidHandle => 14
    Pump => 15
    Destroy => 16
    Convert => 17
    InvalidArgument => 18
    MoveWindow => 19
    TsfTextStore => 20
    Unknown => 99
  }
}

///|
pub fn ImeHostStage::name(self : ImeHostStage) -> String {
  match self {
    None => "none"
    Allocate => "allocate"
    RegisterClass => "RegisterClassExW"
    DecodeTitle => "decode title"
    CreateWindow => "CreateWindowExW"
    DpiAwareness => "DPI awareness"
    TsfCreate => "TSF thread manager"
    TsfActivate => "TSF Activate"
    TsfDocumentMgr => "TSF CreateDocumentMgr"
    TsfContext => "TSF CreateContext"
    TsfAdvise => "TSF AdviseSink"
    ImmContext => "ImmGetContext/ImmReleaseContext"
    CandidateApply => "ImmSetCandidateWindow"
    CompositionApply => "ImmSetCompositionWindow"
    InvalidHandle => "invalid IME host handle"
    Pump => "message pump"
    Destroy => "DestroyWindow"
    Convert => "ClientToScreen/candidate conversion"
    InvalidArgument => "invalid argument"
    MoveWindow => "SetWindowPos"
    TsfTextStore => "TSF text store/composition (unsupported)"
    Unknown => "unknown"
  }
}

///|
/// Preserves the failing native stage and Win32 error / HRESULT code.
#derive(Eq, Debug)
pub(all) struct ImeHostError {
  stage : ImeHostStage
  code : Int32
}

///|
pub fn ImeHostError::message(self : ImeHostError) -> String {
  self.stage.name() + " failed (code " + self.code.to_string() + ")"
}

///|
pub fn ImeHostError::is_tsf_unavailable(self : ImeHostError) -> Bool {
  match self.stage {
    TsfCreate
    | TsfActivate
    | TsfDocumentMgr
    | TsfContext
    | TsfAdvise
    | TsfTextStore => true
    _ => false
  }
}

///|
/// Code reported when forced TSF has no text pipeline (E_NOTIMPL).
pub fn ime_tsf_text_store_unsupported_code() -> Int32 {
  -2147467263
}

///|
#derive(Eq, Debug)
pub(all) enum ImeWindowEventKind {
  Start
  Update
  Commit
  Cancel
  Char
  Focus
  Blur
  Destroy
  Key
  Unknown
}

///|
fn window_event_kind_from_code(code : Int32) -> ImeWindowEventKind {
  match code {
    0 => Start
    1 => Update
    2 => Commit
    3 => Cancel
    4 => Char
    5 => Focus
    6 => Blur
    7 => Destroy
    8 => Key
    _ => Unknown
  }
}

///|
fn source_from_code(code : Int32) -> ImeSource {
  match code {
    0 => Tsf
    1 => Imm32
    _ => Char
  }
}

///|
fn space_from_code(code : Int32) -> ImeCoordSpace {
  if code == 1 {
    Screen
  } else {
    Client
  }
}

///|
fn space_to_code(space : ImeCoordSpace) -> Int32 {
  match space {
    Client => 0
    Screen => 1
  }
}

///|
fn backend_from_path_code(code : Int32) -> ImeBackend {
  match code {
    1 => Tsf
    2 => Imm32
    _ => None
  }
}

///|
fn force_code(force : ImeBackend) -> Result[Int32, ImeHostError] {
  match force {
    Tsf => Ok(1)
    Imm32 => Ok(2)
    None => Err({ stage: InvalidArgument, code: -2147024809, })
  }
}

///|
/// One native event already fed through `ImeBridge`. `outcome` is the bridge
/// result for that event; `source`, `space`, `text`, `cursor_utf16` and
/// `candidate` are the normalized native values.
pub(all) struct ImeWindowEvent {
  kind : ImeWindowEventKind
  source : ImeSource
  space : ImeCoordSpace
  text : String
  cursor_utf16 : Int32
  code : Int32
  candidate : @c.Rect?
  outcome : ImeOutcome
}

///|
/// Snapshot of native host counters, handles and candidate conversion state.
pub(all) struct ImeHostStats {
  actual_path : ImeBackend
  prefer_tsf : Bool
  force_backend : Int32
  dpi : Int32
  width_px : Int32
  height_px : Int32
  destroyed : Bool
  focused : Bool
  composing : Bool
  preedit_len_utf16 : Int32
  has_candidate : Bool
  candidate_space : ImeCoordSpace?
  queue_count : Int32
  queue_dropped : Int32
  wm_ime_start_count : Int32
  wm_ime_composition_count : Int32
  wm_ime_end_count : Int32
  wm_ime_char_count : Int32
  wm_char_count : Int32
  wm_ime_setcontext_count : Int32
  wm_ime_notify_count : Int32
  wm_keydown_count : Int32
  wm_focus_count : Int32
  wm_blur_count : Int32
  wm_destroy_count : Int32
  imm_get_ok : Int32
  imm_get_fail : Int32
  imm_release_ok : Int32
  imm_release_fail : Int32
  imm_set_candidate_ok : Int32
  imm_set_candidate_fail : Int32
  imm_set_composition_ok : Int32
  imm_set_composition_fail : Int32
  imm_himc_held : Bool
  last_imm_error : Int32
  tsf_create_hr : Int32
  tsf_activate_hr : Int32
  tsf_docmgr_hr : Int32
  tsf_context_hr : Int32
  tsf_advise_ok : Bool
  tsf_context_created : Bool
  tsf_released : Bool
  tsf_sink_focus_events : Int32
  candidate_converted : Bool
  candidate_apply_space : Int32
  candidate_apply_dpi : Int32
  client_origin_valid : Bool
  monitor_count : Int32
  virtual_screen_x : Int32
  virtual_screen_y : Int32
  virtual_screen_w : Int32
  virtual_screen_h : Int32
  system_dpi : Int32
  display_text_len : Int32
  display_preedit_len : Int32
  candidate_dip : @c.Rect?
  candidate_client_px : @c.Rect?
  candidate_screen_px : @c.Rect?
  window_origin_px : (Double, Double)
  conversion_scale : Double
}

///|
/// Global native resource counters. After every host is released all fields
/// must be zero (verified by tests).
pub(all) struct ImeLiveCounters {
  live_hosts : Int32
  live_windows : Int32
  live_himc : Int32
  live_tsf_thread_mgrs : Int32
  live_tsf_doc_mgrs : Int32
  live_tsf_contexts : Int32
  live_tsf_sinks : Int32
  live_com_inits : Int32
}

// --- Raw C FFI declarations -------------------------------------------------

///|
#borrow(title)
extern "C" fn c_ime_host_create(
  title : Bytes,
  title_len : Int32,
  width_dip : Double,
  height_dip : Double,
  visible : Int32,
  prefer_tsf : Int32,
  force_backend : Int32,
  allow_private : Int32,
) -> UInt64 = "cairn_ime_host_create"

///|
extern "C" fn c_ime_host_create_attached(
  hwnd : UInt64,
  prefer_tsf : Int32,
  force_backend : Int32,
  allow_private : Int32,
) -> UInt64 = "cairn_ime_host_create_attached"

///|
extern "C" fn c_ime_host_hwnd(handle : UInt64) -> UInt64 = "cairn_ime_host_hwnd"

///|
extern "C" fn c_ime_host_actual_path(handle : UInt64) -> Int32 = "cairn_ime_host_actual_path"

///|
extern "C" fn c_ime_host_dpi(handle : UInt64) -> Int32 = "cairn_ime_host_dpi"

///|
extern "C" fn c_ime_host_is_destroyed(handle : UInt64) -> Int32 = "cairn_ime_host_is_destroyed"

///|
extern "C" fn c_ime_host_set_candidate(
  handle : UInt64,
  x_dip : Double,
  y_dip : Double,
  w_dip : Double,
  h_dip : Double,
  space : Int32,
  dpi_override : Int32,
) -> Int32 = "cairn_ime_host_set_candidate"

///|
extern "C" fn c_ime_host_test_focus(handle : UInt64) -> Int32 = "cairn_ime_host_test_focus"

///|
extern "C" fn c_ime_host_test_blur(handle : UInt64) -> Int32 = "cairn_ime_host_test_blur"

///|
extern "C" fn c_ime_host_test_start(handle : UInt64) -> Int32 = "cairn_ime_host_test_start"

///|
#borrow(text)
extern "C" fn c_ime_host_test_update(
  handle : UInt64,
  text : Bytes,
  text_len : Int32,
  cursor_utf16 : Int32,
) -> Int32 = "cairn_ime_host_test_update"

///|
#borrow(text)
extern "C" fn c_ime_host_test_commit(
  handle : UInt64,
  text : Bytes,
  text_len : Int32,
) -> Int32 = "cairn_ime_host_test_commit"

///|
extern "C" fn c_ime_host_test_cancel(handle : UInt64) -> Int32 = "cairn_ime_host_test_cancel"

///|
extern "C" fn c_ime_host_test_char(
  handle : UInt64,
  code_utf16 : Int32,
  ime_char : Int32,
) -> Int32 = "cairn_ime_host_test_char"

///|
extern "C" fn c_ime_host_test_key(handle : UInt64, vk : Int32) -> Int32 = "cairn_ime_host_test_key"

///|
extern "C" fn c_ime_host_test_move_window(
  handle : UInt64,
  x_px : Int32,
  y_px : Int32,
) -> Int32 = "cairn_ime_host_test_move_window"

///|
extern "C" fn c_ime_host_test_dpi_change(handle : UInt64, dpi : Int32) -> Int32 = "cairn_ime_host_test_dpi_change"

///|
extern "C" fn c_ime_host_destroy_window(handle : UInt64) -> Int32 = "cairn_ime_host_destroy_window"

///|
extern "C" fn c_ime_host_pump(handle : UInt64) -> Int32 = "cairn_ime_host_pump"

///|
extern "C" fn c_ime_host_wait_message(handle : UInt64) -> Int32 = "cairn_ime_host_wait_message"

///|
extern "C" fn c_ime_host_pop_event(handle : UInt64) -> Int32 = "cairn_ime_host_pop_event"

///|
extern "C" fn c_ime_host_event_kind(handle : UInt64) -> Int32 = "cairn_ime_host_event_kind"

///|
extern "C" fn c_ime_host_event_source(handle : UInt64) -> Int32 = "cairn_ime_host_event_source"

///|
extern "C" fn c_ime_host_event_space(handle : UInt64) -> Int32 = "cairn_ime_host_event_space"

///|
extern "C" fn c_ime_host_event_cursor(handle : UInt64) -> Int32 = "cairn_ime_host_event_cursor"

///|
extern "C" fn c_ime_host_event_anchor(handle : UInt64) -> Int32 = "cairn_ime_host_event_anchor"

///|
extern "C" fn c_ime_host_event_code(handle : UInt64) -> Int32 = "cairn_ime_host_event_code"

///|
extern "C" fn c_ime_host_event_has_candidate(handle : UInt64) -> Int32 = "cairn_ime_host_event_has_candidate"

///|
extern "C" fn c_ime_host_event_cand_x_dip(handle : UInt64) -> Double = "cairn_ime_host_event_cand_x_dip"

///|
extern "C" fn c_ime_host_event_cand_y_dip(handle : UInt64) -> Double = "cairn_ime_host_event_cand_y_dip"

///|
extern "C" fn c_ime_host_event_cand_w_dip(handle : UInt64) -> Double = "cairn_ime_host_event_cand_w_dip"

///|
extern "C" fn c_ime_host_event_cand_h_dip(handle : UInt64) -> Double = "cairn_ime_host_event_cand_h_dip"

///|
extern "C" fn c_ime_host_event_text(handle : UInt64) -> Bytes = "cairn_ime_host_event_text"

///|
#borrow(out_i, out_d)
extern "C" fn c_ime_host_stats(
  handle : UInt64,
  out_i : FixedArray[Int32],
  out_d : FixedArray[Double],
) -> Int32 = "cairn_ime_host_stats"

///|
#borrow(text, preedit)
extern "C" fn c_ime_host_set_display(
  handle : UInt64,
  text : Bytes,
  text_len : Int32,
  preedit : Bytes,
  preedit_len : Int32,
) -> Unit = "cairn_ime_host_set_display"

///|
#borrow(out)
extern "C" fn c_ime_live_counters(out : FixedArray[Int32]) -> Unit = "cairn_ime_live_counters"

///|
extern "C" fn c_ime_host_release(handle : UInt64) -> Unit = "cairn_ime_host_release"

///|
extern "C" fn c_ime_host_last_error_stage() -> Int32 = "cairn_ime_host_last_error_stage"

///|
extern "C" fn c_ime_host_last_error_code() -> Int32 = "cairn_ime_host_last_error_code"

///|
fn last_ime_host_error() -> ImeHostError {
  {
    stage: ImeHostStage::from_code(c_ime_host_last_error_stage()),
    code: c_ime_host_last_error_code(),
  }
}

///|
fn ok_or_ime_error(ok : Int32) -> Result[Unit, ImeHostError] {
  if ok == 1 {
    Ok(())
  } else {
    Err(last_ime_host_error())
  }
}

///|
/// Native Win32 IME host. Owns one HWND plus optional TSF/IMM32 resources and
/// feeds events through its `ImeBridge`. Call `close` exactly once; after
/// `close`, the handle becomes 0 and all queries are safe.
pub struct ImeWindowHost {
  priv mut handle : UInt64
  priv bridge : ImeBridge
  priv actual_path : ImeBackend
  priv mut dpi : Int32
}

///|
fn open_host_impl(
  title : String,
  width_dip : Double,
  height_dip : Double,
  visible : Bool,
  prefer_tsf : Bool,
  force_backend : Int32,
  allow_private : Bool,
) -> Result[ImeWindowHost, ImeHostError] {
  let title_bytes = @utf8.encode(title)
  let h = c_ime_host_create(
    title_bytes,
    title_bytes.length(),
    width_dip,
    height_dip,
    if visible {
      1
    } else {
      0
    },
    if prefer_tsf {
      1
    } else {
      0
    },
    force_backend,
    if allow_private {
      1
    } else {
      0
    },
  )
  if h == 0UL {
    return Err(last_ime_host_error())
  }
  let path = backend_from_path_code(c_ime_host_actual_path(h))
  let raw_dpi = c_ime_host_dpi(h)
  let dpi = if raw_dpi > 0 { raw_dpi } else { 96 }
  Ok({
    handle: h,
    bridge: ImeBridge::new_with_dpi(path, dpi),
    actual_path: path,
    dpi,
  })
}

///|
fn open_attached_impl(
  hwnd : UInt64,
  prefer_tsf : Bool,
  force_backend : Int32,
  allow_private : Bool,
) -> Result[ImeWindowHost, ImeHostError] {
  let h = c_ime_host_create_attached(
    hwnd,
    if prefer_tsf { 1 } else { 0 },
    force_backend,
    if allow_private { 1 } else { 0 },
  )
  if h == 0UL {
    return Err(last_ime_host_error())
  }
  let path = backend_from_path_code(c_ime_host_actual_path(h))
  let raw_dpi = c_ime_host_dpi(h)
  let dpi = if raw_dpi > 0 { raw_dpi } else { 96 }
  Ok({
    handle: h,
    bridge: ImeBridge::new_with_dpi(path, dpi),
    actual_path: path,
    dpi,
  })
}

///|
/// Attaches an IME host to an existing application window (for example the
/// worksheet HWND). The host subclasses the window for WM_IME_* messages and
/// never creates a second unrelated window.
pub fn ImeWindowHost::open_attached(
  hwnd : UInt64,
  prefer_tsf : Bool,
  force : ImeBackend?,
) -> Result[ImeWindowHost, ImeHostError] {
  match force {
    Some(backend) =>
      match force_code(backend) {
        Err(e) => Err(e)
        Ok(code) => open_attached_impl(hwnd, prefer_tsf, code, true)
      }
    None => open_attached_impl(hwnd, prefer_tsf, 0, true)
  }
}

///|
/// Notifies the host that its bound editing surface gained focus: updates the
/// bridge immediately and sends WM_SETFOCUS through the window chain so the
/// platform input context is acquired and queued as a Focus event.
pub fn ImeWindowHost::notify_focus(self : ImeWindowHost) -> Unit {
  self.bridge.focus()
  if self.handle != 0UL {
    ignore(c_ime_host_test_focus(self.handle))
  }
}

///|
/// Notifies the host that its bound editing surface lost focus.
pub fn ImeWindowHost::notify_blur(self : ImeWindowHost) -> Unit {
  self.bridge.blur()
  if self.handle != 0UL {
    ignore(c_ime_host_test_blur(self.handle))
  }
}

///|
/// Feeds an external WM_CHAR text chunk through the bridge (echo suppression
/// against the last IME commit still applies).
pub fn ImeWindowHost::handle_external_char(self : ImeWindowHost, text : String) -> ImeOutcome {
  self.bridge.handle_char(text)
}

///|
/// Opens a hidden window preferring TSF and falling back to IMM32 when TSF
/// cannot be initialized. The actual path is recorded in `actual_path`.
pub fn ImeWindowHost::open_hidden(
  title : String,
  width_dip : Double,
  height_dip : Double,
) -> Result[ImeWindowHost, ImeHostError] {
  open_host_impl(title, width_dip, height_dip, false, true, 0, true)
}

///|
pub fn ImeWindowHost::open_hidden_auto(
  title : String,
  width_dip : Double,
  height_dip : Double,
  prefer_tsf : Bool,
) -> Result[ImeWindowHost, ImeHostError] {
  open_host_impl(title, width_dip, height_dip, false, prefer_tsf, 0, true)
}

///|
pub fn ImeWindowHost::open_hidden_forced(
  title : String,
  width_dip : Double,
  height_dip : Double,
  force : ImeBackend,
) -> Result[ImeWindowHost, ImeHostError] {
  match force_code(force) {
    Err(e) => Err(e)
    Ok(code) => open_host_impl(title, width_dip, height_dip, false, false, code, true)
  }
}

///|
/// Opens a hidden forced-backend host with the private-context policy fixed
/// before window creation. Use this instead of mutating the policy after create
/// when asserting lifetime private-context attempts.
pub fn ImeWindowHost::open_hidden_forced_with_private_policy(
  title : String,
  width_dip : Double,
  height_dip : Double,
  force : ImeBackend,
  allow_private : Bool,
) -> Result[ImeWindowHost, ImeHostError] {
  match force_code(force) {
    Err(e) => Err(e)
    Ok(code) =>
      open_host_impl(
        title, width_dip, height_dip, false, false, code, allow_private,
      )
  }
}

///|
pub fn ImeWindowHost::open_visible_auto(
  title : String,
  width_dip : Double,
  height_dip : Double,
  prefer_tsf : Bool,
) -> Result[ImeWindowHost, ImeHostError] {
  open_host_impl(title, width_dip, height_dip, true, prefer_tsf, 0, true)
}

///|
pub fn ImeWindowHost::open_visible_forced(
  title : String,
  width_dip : Double,
  height_dip : Double,
  force : ImeBackend,
) -> Result[ImeWindowHost, ImeHostError] {
  match force_code(force) {
    Err(e) => Err(e)
    Ok(code) => open_host_impl(title, width_dip, height_dip, true, false, code, true)
  }
}

///|
pub fn ImeWindowHost::hwnd(self : ImeWindowHost) -> UInt64 {
  if self.handle == 0UL {
    0UL
  } else {
    c_ime_host_hwnd(self.handle)
  }
}

///|
pub fn ImeWindowHost::actual_path(self : ImeWindowHost) -> ImeBackend {
  self.actual_path
}

///|
pub fn ImeWindowHost::dpi(self : ImeWindowHost) -> Int32 {
  self.dpi
}

///|
pub fn ImeWindowHost::is_destroyed(self : ImeWindowHost) -> Bool {
  if self.handle == 0UL {
    true
  } else {
    c_ime_host_is_destroyed(self.handle) != 0
  }
}

///|
pub fn ImeWindowHost::bridge_dpi(self : ImeWindowHost) -> Int32 {
  self.bridge.dpi()
}

///|
pub fn ImeWindowHost::set_bridge_dpi(self : ImeWindowHost, dpi : Int32) -> Unit {
  self.bridge.set_dpi(dpi)
}

///|
pub fn ImeWindowHost::backend(self : ImeWindowHost) -> ImeBackend {
  self.bridge.backend()
}

///|
pub fn ImeWindowHost::is_composing(self : ImeWindowHost) -> Bool {
  self.bridge.is_composing()
}

///|
pub fn ImeWindowHost::is_bridge_destroyed(self : ImeWindowHost) -> Bool {
  self.bridge.is_destroyed()
}

///|
pub fn ImeWindowHost::preedit(self : ImeWindowHost) -> String {
  self.bridge.preedit()
}

///|
pub fn ImeWindowHost::preedit_cursor(self : ImeWindowHost) -> Int32 {
  self.bridge.preedit_cursor()
}

///|
pub fn ImeWindowHost::commit_count(self : ImeWindowHost) -> Int32 {
  self.bridge.commit_count()
}

///|
pub fn ImeWindowHost::duplicate_commits(self : ImeWindowHost) -> Int32 {
  self.bridge.duplicate_commits()
}

///|
pub fn ImeWindowHost::source_conflicts(self : ImeWindowHost) -> Int32 {
  self.bridge.source_conflicts()
}

///|
pub fn ImeWindowHost::suppressed_chars(self : ImeWindowHost) -> Int32 {
  self.bridge.suppressed_chars()
}

///|
pub fn ImeWindowHost::char_commit_count(self : ImeWindowHost) -> Int32 {
  self.bridge.char_commit_count()
}

///|
pub fn ImeWindowHost::composition_seq(self : ImeWindowHost) -> Int64 {
  self.bridge.composition_seq()
}

///|
pub fn ImeWindowHost::awaiting_char_echo(self : ImeWindowHost) -> Bool {
  self.bridge.awaiting_char_echo()
}

///|
pub fn ImeWindowHost::last_commit_source(self : ImeWindowHost) -> ImeSource? {
  self.bridge.last_commit_source()
}

///|
pub fn ImeWindowHost::key_consumed(self : ImeWindowHost, code : Int32) -> Bool {
  self.bridge.key_consumed(code)
}

///|
pub fn ImeWindowHost::candidate_dip(self : ImeWindowHost) -> @c.Rect? {
  self.bridge.candidate_dip()
}

///|
pub fn ImeWindowHost::candidate_space(self : ImeWindowHost) -> ImeCoordSpace? {
  self.bridge.candidate_space()
}

///|
pub fn ImeWindowHost::candidate_px(
  self : ImeWindowHost,
  dpi : Int32,
) -> @c.Rect? {
  self.bridge.candidate_px(dpi)
}

///|
pub fn ImeWindowHost::candidate_px_for(
  self : ImeWindowHost,
  space : ImeCoordSpace,
  dpi : Int32,
) -> @c.Rect? {
  self.bridge.candidate_px_for(space, dpi)
}

///|
fn ImeWindowHost::require_handle(
  self : ImeWindowHost,
) -> Result[Unit, ImeHostError] {
  if self.handle == 0UL {
    Err({ stage: InvalidHandle, code: 6, })
  } else {
    Ok(())
  }
}

///|
/// Sets the candidate rectangle in DIP and its coordinate space. The native
/// host converts DIP to pixels once, applies IMM32 candidate/composition forms
/// (client `CFS_POINT` or screen `CFS_CANDIDATEPOS`) and verifies every handle
/// return. `dpi_override <= 0` uses the window DPI.
pub fn ImeWindowHost::set_candidate(
  self : ImeWindowHost,
  rect_dip : @c.Rect,
  space : ImeCoordSpace,
  dpi_override : Int32,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => {
      let ok = c_ime_host_set_candidate(
        self.handle,
        rect_dip.x,
        rect_dip.y,
        rect_dip.w,
        rect_dip.h,
        space_to_code(space),
        dpi_override,
      )
      match ok_or_ime_error(ok) {
        Err(e) => Err(e)
        Ok(_) => {
          self.bridge.set_candidate(rect_dip, space)
          Ok(())
        }
      }
    }
  }
}

///|
pub fn ImeWindowHost::set_candidate_window_dpi(
  self : ImeWindowHost,
  rect_dip : @c.Rect,
  space : ImeCoordSpace,
) -> Result[Unit, ImeHostError] {
  self.set_candidate(rect_dip, space, 0)
}

///|
pub fn ImeWindowHost::set_display(
  self : ImeWindowHost,
  text : String,
  preedit : String,
) -> Unit {
  if self.handle != 0UL {
    let text_bytes = @utf8.encode(text)
    let preedit_bytes = @utf8.encode(preedit)
    c_ime_host_set_display(
      self.handle,
      text_bytes,
      text_bytes.length(),
      preedit_bytes,
      preedit_bytes.length(),
    )
  }
}

///|
pub fn ImeWindowHost::test_focus(
  self : ImeWindowHost,
) -> Result[Unit, ImeHostError] {
  guard_handle_result(self, c_ime_host_test_focus)
}

///|
pub fn ImeWindowHost::test_blur(
  self : ImeWindowHost,
) -> Result[Unit, ImeHostError] {
  guard_handle_result(self, c_ime_host_test_blur)
}

///|
pub fn ImeWindowHost::test_start(
  self : ImeWindowHost,
) -> Result[Unit, ImeHostError] {
  guard_handle_result(self, c_ime_host_test_start)
}

///|
pub fn ImeWindowHost::test_update(
  self : ImeWindowHost,
  text : String,
  cursor_utf16 : Int32,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => {
      let bytes = @utf8.encode(text)
      let ok = c_ime_host_test_update(
        self.handle,
        bytes,
        bytes.length(),
        cursor_utf16,
      )
      ok_or_ime_error(ok)
    }
  }
}

///|
pub fn ImeWindowHost::test_commit(
  self : ImeWindowHost,
  text : String,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => {
      let bytes = @utf8.encode(text)
      let ok = c_ime_host_test_commit(self.handle, bytes, bytes.length())
      ok_or_ime_error(ok)
    }
  }
}

///|
pub fn ImeWindowHost::test_cancel(
  self : ImeWindowHost,
) -> Result[Unit, ImeHostError] {
  guard_handle_result(self, c_ime_host_test_cancel)
}

///|
pub fn ImeWindowHost::test_char_code(
  self : ImeWindowHost,
  code_utf16 : Int32,
  ime_char : Bool,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => {
      let ok = c_ime_host_test_char(
        self.handle,
        code_utf16,
        if ime_char {
          1
        } else {
          0
        },
      )
      ok_or_ime_error(ok)
    }
  }
}

///|
pub fn ImeWindowHost::test_key(
  self : ImeWindowHost,
  vk : Int32,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => guard_handle_result_ok(c_ime_host_test_key(self.handle, vk))
  }
}

///|
pub fn ImeWindowHost::test_move_window(
  self : ImeWindowHost,
  x_px : Int32,
  y_px : Int32,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => {
      let ok = c_ime_host_test_move_window(self.handle, x_px, y_px)
      ok_or_ime_error(ok)
    }
  }
}

///|
pub fn ImeWindowHost::test_dpi_change(
  self : ImeWindowHost,
  dpi : Int32,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => {
      let ok = c_ime_host_test_dpi_change(self.handle, dpi)
      match ok_or_ime_error(ok) {
        Err(e) => Err(e)
        Ok(_) => {
          self.dpi = dpi
          self.bridge.set_dpi(dpi)
          Ok(())
        }
      }
    }
  }
}

///|
fn guard_handle_result(
  host : ImeWindowHost,
  f : (UInt64) -> Int32,
) -> Result[Unit, ImeHostError] {
  match host.require_handle() {
    Err(e) => Err(e)
    Ok(_) => guard_handle_result_ok(f(host.handle))
  }
}

///|
fn guard_handle_result_ok(ok : Int32) -> Result[Unit, ImeHostError] {
  if ok == 1 {
    Ok(())
  } else {
    Err(last_ime_host_error())
  }
}

///|
/// Destroys the native window while keeping the host allocation alive so
/// tests can inspect the Destroy event, cleared staged state and released
/// handles/counters before calling `close`.
pub fn ImeWindowHost::destroy_window(
  self : ImeWindowHost,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => {
      let ok = c_ime_host_destroy_window(self.handle)
      match ok_or_ime_error(ok) {
        Err(e) => Err(e)
        Ok(_) => {
          self.bridge.destroy()
          Ok(())
        }
      }
    }
  }
}

///|
pub fn ImeWindowHost::pump(self : ImeWindowHost) -> Int32 {
  if self.handle == 0UL {
    0
  } else {
    let n = c_ime_host_pump(self.handle)
    if n < 0 {
      0
    } else {
      n
    }
  }
}

///|
pub fn ImeWindowHost::wait_for_message(self : ImeWindowHost) -> Unit {
  if self.handle != 0UL {
    ignore(c_ime_host_wait_message(self.handle))
  }
}

///|
/// Pops one native event and feeds it through the bridge. Returns None when
/// the native queue is empty or the host is closed.
pub fn ImeWindowHost::poll_event(self : ImeWindowHost) -> ImeWindowEvent? {
  if self.handle == 0UL {
    return None
  }
  let popped = c_ime_host_pop_event(self.handle)
  if popped != 1 {
    return None
  }
  let kind = window_event_kind_from_code(c_ime_host_event_kind(self.handle))
  let source = source_from_code(c_ime_host_event_source(self.handle))
  let space = space_from_code(c_ime_host_event_space(self.handle))
  let cursor = c_ime_host_event_cursor(self.handle)
  let anchor = c_ime_host_event_anchor(self.handle)
  let code = c_ime_host_event_code(self.handle)
  let text = @utf8.decode_lossy(c_ime_host_event_text(self.handle))
  let candidate : @c.Rect? = if c_ime_host_event_has_candidate(self.handle) != 0 {
    Some({
      x: c_ime_host_event_cand_x_dip(self.handle),
      y: c_ime_host_event_cand_y_dip(self.handle),
      w: c_ime_host_event_cand_w_dip(self.handle),
      h: c_ime_host_event_cand_h_dip(self.handle),
    })
  } else {
    None
  }
  let outcome : ImeOutcome = match kind {
    Start =>
      self.bridge.handle_from(source, space, {
        phase: @c.ImePhase::Start,
        text,
        cursor_utf16: cursor,
        anchor_utf16: anchor,
        candidate,
      })
    Update =>
      self.bridge.handle_from(source, space, {
        phase: @c.ImePhase::Update,
        text,
        cursor_utf16: cursor,
        anchor_utf16: anchor,
        candidate,
      })
    Commit =>
      self.bridge.handle_from(source, space, {
        phase: @c.ImePhase::Commit,
        text,
        cursor_utf16: cursor,
        anchor_utf16: anchor,
        candidate: None,
      })
    Cancel =>
      self.bridge.handle_from(source, space, {
        phase: @c.ImePhase::Cancel,
        text,
        cursor_utf16: 0,
        anchor_utf16: 0,
        candidate: None,
      })
    Char => self.bridge.handle_char(text)
    Focus => {
      self.bridge.focus()
      { action: None, consumed: true, candidate_px: None, }
    }
    Blur => {
      self.bridge.blur()
      { action: None, consumed: true, candidate_px: None, }
    }
    Destroy => {
      self.bridge.destroy()
      { action: None, consumed: true, candidate_px: None, }
    }
    Key => self.bridge.handle_key(code)
    Unknown => { action: None, consumed: false, candidate_px: None, }
  }
  Some({
    kind,
    source,
    space,
    text,
    cursor_utf16: cursor,
    code,
    candidate,
    outcome,
  })
}

///|
pub fn ImeWindowHost::poll_events(
  self : ImeWindowHost,
) -> Array[ImeWindowEvent] {
  let out : Array[ImeWindowEvent] = []
  let mut next = self.poll_event()
  while next is Some(ev) {
    out.push(ev)
    next = self.poll_event()
  }
  out
}

///|
pub fn ImeWindowHost::stats(
  self : ImeWindowHost,
) -> Result[ImeHostStats, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => {
      let out_i : FixedArray[Int32] = FixedArray::make(64, 0)
      let out_d : FixedArray[Double] = FixedArray::make(16, 0.0)
      let ok = c_ime_host_stats(self.handle, out_i, out_d)
      if ok != 1 {
        return Err(last_ime_host_error())
      }
      let has_candidate = out_i[10] != 0
      let converted = out_i[43] != 0
      Ok({
        actual_path: backend_from_path_code(out_i[0]),
        prefer_tsf: out_i[1] != 0,
        force_backend: out_i[2],
        dpi: out_i[3],
        width_px: out_i[4],
        height_px: out_i[5],
        destroyed: out_i[6] != 0,
        focused: out_i[7] != 0,
        composing: out_i[8] != 0,
        preedit_len_utf16: out_i[9],
        has_candidate,
        candidate_space: if has_candidate {
          Some(space_from_code(out_i[11]))
        } else {
          None
        },
        queue_count: out_i[12],
        queue_dropped: out_i[13],
        wm_ime_start_count: out_i[14],
        wm_ime_composition_count: out_i[15],
        wm_ime_end_count: out_i[16],
        wm_ime_char_count: out_i[17],
        wm_char_count: out_i[18],
        wm_ime_setcontext_count: out_i[19],
        wm_ime_notify_count: out_i[20],
        wm_keydown_count: out_i[21],
        wm_focus_count: out_i[22],
        wm_blur_count: out_i[23],
        wm_destroy_count: out_i[24],
        imm_get_ok: out_i[25],
        imm_get_fail: out_i[26],
        imm_release_ok: out_i[27],
        imm_release_fail: out_i[28],
        imm_set_candidate_ok: out_i[29],
        imm_set_candidate_fail: out_i[30],
        imm_set_composition_ok: out_i[31],
        imm_set_composition_fail: out_i[32],
        imm_himc_held: out_i[33] != 0,
        last_imm_error: out_i[34],
        tsf_create_hr: out_i[35],
        tsf_activate_hr: out_i[36],
        tsf_docmgr_hr: out_i[37],
        tsf_context_hr: out_i[38],
        tsf_advise_ok: out_i[39] != 0,
        tsf_context_created: out_i[40] != 0,
        tsf_released: out_i[41] != 0,
        tsf_sink_focus_events: out_i[42],
        candidate_converted: converted,
        candidate_apply_space: out_i[44],
        candidate_apply_dpi: out_i[45],
        client_origin_valid: out_i[46] != 0,
        monitor_count: out_i[47],
        virtual_screen_x: out_i[48],
        virtual_screen_y: out_i[49],
        virtual_screen_w: out_i[50],
        virtual_screen_h: out_i[51],
        system_dpi: out_i[52],
        display_text_len: out_i[53],
        display_preedit_len: out_i[54],
        candidate_dip: if has_candidate {
          Some({ x: out_d[0], y: out_d[1], w: out_d[2], h: out_d[3], })
        } else {
          None
        },
        candidate_client_px: if converted {
          Some({ x: out_d[4], y: out_d[5], w: out_d[6], h: out_d[7], })
        } else {
          None
        },
        candidate_screen_px: if converted {
          Some({ x: out_d[8], y: out_d[9], w: out_d[10], h: out_d[11], })
        } else {
          None
        },
        window_origin_px: (out_d[12], out_d[13]),
        conversion_scale: out_d[14],
      })
    }
  }
}

///|
pub fn ImeWindowHost::close(self : ImeWindowHost) -> Unit {
  if self.handle != 0UL {
    let handle = self.handle
    self.handle = 0UL
    c_ime_host_release(handle)
  }
  self.bridge.destroy()
}

///|
/// Global native resource counters (hosts, windows, HIMC, TSF objects, COM
/// initializations). All must return to zero after hosts are closed.
pub fn ime_live_counters() -> ImeLiveCounters {
  let out : FixedArray[Int32] = FixedArray::make(8, 0)
  c_ime_live_counters(out)
  {
    live_hosts: out[0],
    live_windows: out[1],
    live_himc: out[2],
    live_tsf_thread_mgrs: out[3],
    live_tsf_doc_mgrs: out[4],
    live_tsf_contexts: out[5],
    live_tsf_sinks: out[6],
    live_com_inits: out[7],
  }
}

///|
pub fn ImeLiveCounters::all_zero(self : ImeLiveCounters) -> Bool {
  self.live_hosts == 0 &&
  self.live_windows == 0 &&
  self.live_himc == 0 &&
  self.live_tsf_thread_mgrs == 0 &&
  self.live_tsf_doc_mgrs == 0 &&
  self.live_tsf_contexts == 0 &&
  self.live_tsf_sinks == 0 &&
  self.live_com_inits == 0
}

///|
pub fn ImeLiveCounters::to_string(self : ImeLiveCounters) -> String {
  "hosts=\{self.live_hosts} windows=\{self.live_windows} himc=\{self.live_himc} tsf_tm=\{self.live_tsf_thread_mgrs} tsf_dm=\{self.live_tsf_doc_mgrs} tsf_ctx=\{self.live_tsf_contexts} tsf_sink=\{self.live_tsf_sinks} com=\{self.live_com_inits}"
}

// --- Creating-thread diagnostics, control-window probe, form capture --------

///|
#borrow(out)
extern "C" fn c_ime_host_diagnostics(
  handle : UInt64,
  out : FixedArray[Int32],
  n : Int32,
) -> Int32 = "cairn_ime_host_diagnostics"

///|
#borrow(out)
extern "C" fn c_ime_probe_control_window(out : FixedArray[Int32]) -> Int32 = "cairn_ime_probe_control_window"

///|
extern "C" fn c_ime_host_set_private_context_allowed(
  handle : UInt64,
  allow : Int32,
) -> Int32 = "cairn_ime_host_set_private_context_allowed"

///|
extern "C" fn c_ime_host_set_inject_borrow_unavailable(
  handle : UInt64,
  inject : Int32,
) -> Int32 = "cairn_ime_host_set_inject_borrow_unavailable"

///|
/// Result of the independent, minimal, same-thread Win32 control window probe.
/// It records whether this desktop session hands out a default HIMC at all, so
/// a host failure can be compared against a control window that shares the
/// thread, the desktop and the input locale settings.
pub(all) struct ImeControlProbe {
  created : Bool
  create_error : Int32
  is_window : Bool
  same_thread : Bool
  himc_nonnull : Bool
  himc_error : Int32
  release_ok : Bool
  private_attempted : Bool
  private_ok : Bool
  private_error : Int32
  destroyed : Bool
}

///|
pub fn ImeControlProbe::to_string(self : ImeControlProbe) -> String {
  "created=\{self.created} create_error=\{self.create_error} is_window=\{self.is_window} same_thread=\{self.same_thread} himc_nonnull=\{self.himc_nonnull} himc_error=\{self.himc_error} release_ok=\{self.release_ok} private_attempted=\{self.private_attempted} private_ok=\{self.private_ok} private_error=\{self.private_error} destroyed=\{self.destroyed}"
}

///|
#borrow(out)
extern "C" fn c_ime_environment_probe(out : FixedArray[Int32]) -> Int32 = "cairn_ime_environment_probe"

///|
/// Environment capability probe. It records whether the current session has a
/// visible window station / input desktop and whether an independent same-thread
/// control window received a default HIMC from the OS (and, when not, whether a
/// private context could be created). Integration tests use this recorded fact
/// to report BLOCKED instead of guessing when IMM32 contexts are unavailable.
pub(all) struct ImeEnvironmentCapability {
  interactive_desktop : Bool
  winsta_visible : Int32
  desktop_visible : Int32
  input_desktop_ok : Bool
  input_desktop_error : Int32
  session_id : Int32
  remote_session : Bool
  control_created : Bool
  control_himc_available : Bool
  control_himc_error : Int32
  control_release_ok : Bool
  control_private_attempted : Bool
  control_private_ok : Bool
  control_private_error : Int32
  control_destroyed : Bool
}

///|
pub fn ImeEnvironmentCapability::himc_supported(self : ImeEnvironmentCapability) -> Bool {
  self.control_himc_available || self.control_private_ok
}

///|
pub fn ImeEnvironmentCapability::to_string(self : ImeEnvironmentCapability) -> String {
  "interactive_desktop=\{self.interactive_desktop} winsta_visible=\{self.winsta_visible} desktop_visible=\{self.desktop_visible} input_desktop_ok=\{self.input_desktop_ok} input_desktop_error=\{self.input_desktop_error} session=\{self.session_id} remote=\{self.remote_session} control_created=\{self.control_created} control_himc=\{self.control_himc_available} control_himc_error=\{self.control_himc_error} control_release_ok=\{self.control_release_ok} control_private_attempted=\{self.control_private_attempted} control_private_ok=\{self.control_private_ok} control_private_error=\{self.control_private_error} control_destroyed=\{self.control_destroyed}"
}

///|
/// Probes the current desktop session and an independent control window.
pub fn ime_environment_capability() -> ImeEnvironmentCapability {
  let out : FixedArray[Int32] = FixedArray::make(16, 0)
  ignore(c_ime_environment_probe(out))
  {
    interactive_desktop: out[0] != 0,
    winsta_visible: out[1],
    desktop_visible: out[2],
    input_desktop_ok: out[3] != 0,
    input_desktop_error: out[4],
    session_id: out[5],
    remote_session: out[6] != 0,
    control_created: out[7] != 0,
    control_himc_available: out[8] != 0,
    control_himc_error: out[9],
    control_release_ok: out[10] != 0,
    control_private_attempted: out[11] != 0,
    control_private_ok: out[12] != 0,
    control_private_error: out[13],
    control_destroyed: out[14] != 0,
  }
}

///|
/// Runs the control-window probe on its own (independent of any host).
pub fn ime_probe_control_window() -> ImeControlProbe {
  let out : FixedArray[Int32] = FixedArray::make(12, 0)
  ignore(c_ime_probe_control_window(out))
  {
    created: out[0] != 0,
    create_error: out[1],
    is_window: out[2] != 0,
    same_thread: out[3] != 0,
    himc_nonnull: out[4] != 0,
    himc_error: out[5],
    release_ok: out[6] != 0,
    private_attempted: out[7] != 0,
    private_ok: out[8] != 0,
    private_error: out[9],
    destroyed: out[10] != 0,
  }
}

///|
/// Everything a host recorded on its creating thread: identity and threads,
/// input locale, desktop/session, default-IME window, separate reports for TSF
/// activation / text store / composition events / candidate positioning /
/// IMM32 fallback, the HIMC borrow-or-create-once/verify/restore trail, the
/// control-window probe and the exact COMPOSITIONFORM/CANDIDATEFORM contents
/// handed to `ImmSetCompositionWindow` / `ImmSetCandidateWindow`.
pub(all) struct ImeHostDiagnostics {
  hwnd_value : Int32
  actual_path : ImeBackend
  window_thread_id : Int32
  calling_thread_id : Int32
  same_thread : Bool
  class_name_ok : Bool
  is_window : Bool
  dpi_awareness_result : Int32
  class_registered : Bool
  desktop_visible : Int32
  winsta_visible : Int32
  input_desktop_ok : Bool
  session_id : Int32
  remote_session : Bool
  user_lcid : Int32
  system_lcid : Int32
  user_uilang : Int32
  keyboard_layout : Int32
  layout_langid : Int32
  layout_primary_lang : Int32
  imm_is_ime : Bool
  imm_is_ime_error : Int32
  default_ime_wnd : Int32
  default_ime_wnd_is_window : Bool
  default_ime_wnd_error : Int32
  host_himc_before_tsf : Bool
  host_himc_before_tsf_error : Int32
  host_himc_before_tsf_release_ok : Bool
  host_himc_after_tsf : Bool
  host_himc_after_tsf_error : Int32
  host_himc_after_tsf_release_ok : Bool
  host_himc_after_tsf_probed : Bool
  host_himc_changed_by_tsf : Bool
  tsf_attempted : Bool
  tsf_activated : Bool
  tsf_text_store_available : Bool
  tsf_composition_events : Int32
  tsf_candidate_positioning : Bool
  imm32_fallback_used : Bool
  auto_select_reason : Int32
  imm32_composable : Bool
  himc_borrow_attempts : Int32
  himc_borrow_ok : Int32
  himc_borrow_last_error : Int32
  himc_private_attempts : Int32
  himc_private_ok : Int32
  himc_private_last_error : Int32
  himc_private_created_count : Int32
  himc_private_create_error : Int32
  himc_associate_calls : Int32
  himc_associate_ok : Int32
  himc_associate_prev_nonnull : Bool
  himc_reget_ok : Bool
  himc_reget_matched : Bool
  himc_reentrant_blocked : Int32
  himc_source : Int32
  himc_private_allowed : Bool
  himc_private_destroy_calls : Int32
  himc_private_destroy_ok : Int32
  himc_private_destroy_error : Int32
  himc_restore_calls : Int32
  himc_restore_ok : Bool
  himc_restore_prev_nonnull : Bool
  imm_get_last_error : Int32
  imm_release_last_error : Int32
  imm_set_candidate_last_error : Int32
  imm_set_composition_last_error : Int32
  himc_held : Bool
  himc_borrow_injected : Int32
  borrow_injection_enabled : Bool
  himc_acquire_calls : Int32
  himc_last_acquire_ok : Bool
  init_order_mask : Int32
  ctrl : ImeControlProbe
  comp_form_called : Bool
  comp_form_style : Int32
  comp_form_x : Int32
  comp_form_y : Int32
  comp_form_ret : Bool
  cand_form_called : Bool
  cand_form_style : Int32
  cand_form_x : Int32
  cand_form_y : Int32
  cand_form_index : Int32
  cand_form_ret : Bool
  hwnd_is_window : Bool
  himc_owns_private : Bool
  himc_private_associated : Bool
  destroyed : Bool
  last_imm_error : Int32
}

///|
/// True when the creating thread is on a visible window station and the input
/// desktop could be opened - the "interactive desktop" condition under which
/// an input method can actually deliver text.
pub fn ImeHostDiagnostics::interactive_desktop(
  self : ImeHostDiagnostics,
) -> Bool {
  self.winsta_visible == 1 && self.input_desktop_ok
}

///|
pub fn ImeHostDiagnostics::himc_source_name(
  self : ImeHostDiagnostics,
) -> String {
  match self.himc_source {
    1 => "borrowed"
    2 => "private"
    _ => "none"
  }
}

///|
/// Full creating-thread diagnostic record of this host.
pub fn ImeWindowHost::diagnostics(
  self : ImeWindowHost,
) -> Result[ImeHostDiagnostics, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) => {
      let out : FixedArray[Int32] = FixedArray::make(104, 0)
      let ok = c_ime_host_diagnostics(self.handle, out, 104)
      if ok != 1 {
        return Err(last_ime_host_error())
      }
      let ctrl : ImeControlProbe = {
        created: out[68] != 0,
        create_error: out[69],
        is_window: out[70] != 0,
        same_thread: out[71] != 0,
        himc_nonnull: out[72] != 0,
        himc_error: out[73],
        release_ok: out[74] != 0,
        private_attempted: out[75] != 0,
        private_ok: out[76] != 0,
        private_error: out[77],
        destroyed: out[78] != 0,
      }
      let actual_path : ImeBackend = backend_from_path_code(out[0])
      Ok({
        hwnd_value: out[95],
        actual_path,
        window_thread_id: out[1],
        calling_thread_id: out[2],
        same_thread: out[3] != 0,
        class_name_ok: out[4] != 0,
        is_window: out[5] != 0,
        dpi_awareness_result: out[6],
        class_registered: out[7] != 0,
        desktop_visible: out[8],
        winsta_visible: out[9],
        input_desktop_ok: out[10] != 0,
        session_id: out[11],
        remote_session: out[12] != 0,
        user_lcid: out[13],
        system_lcid: out[14],
        user_uilang: out[15],
        keyboard_layout: out[16],
        layout_langid: out[17],
        layout_primary_lang: out[18],
        imm_is_ime: out[19] != 0,
        imm_is_ime_error: out[20],
        default_ime_wnd: out[21],
        default_ime_wnd_is_window: out[22] != 0,
        default_ime_wnd_error: out[23],
        host_himc_before_tsf: out[24] != 0,
        host_himc_before_tsf_error: out[25],
        host_himc_before_tsf_release_ok: out[26] != 0,
        host_himc_after_tsf: out[27] != 0,
        host_himc_after_tsf_error: out[28],
        host_himc_after_tsf_release_ok: out[29] != 0,
        host_himc_after_tsf_probed: out[30] != 0,
        host_himc_changed_by_tsf: out[31] != 0,
        tsf_attempted: out[32] != 0,
        tsf_activated: out[33] != 0,
        tsf_text_store_available: out[34] != 0,
        tsf_composition_events: out[35],
        tsf_candidate_positioning: out[36] != 0,
        imm32_fallback_used: out[37] != 0,
        auto_select_reason: out[38],
        imm32_composable: out[39] != 0,
        himc_borrow_attempts: out[40],
        himc_borrow_ok: out[41],
        himc_borrow_last_error: out[42],
        himc_private_attempts: out[43],
        himc_private_ok: out[44],
        himc_private_last_error: out[45],
        himc_private_created_count: out[46],
        himc_private_create_error: out[47],
        himc_associate_calls: out[48],
        himc_associate_ok: out[49],
        himc_associate_prev_nonnull: out[50] != 0,
        himc_reget_ok: out[51] != 0,
        himc_reget_matched: out[52] != 0,
        himc_reentrant_blocked: out[53],
        himc_source: out[54],
        himc_private_allowed: out[55] != 0,
        himc_private_destroy_calls: out[56],
        himc_private_destroy_ok: out[57],
        himc_private_destroy_error: out[58],
        himc_restore_calls: out[59],
        himc_restore_ok: out[60] != 0,
        himc_restore_prev_nonnull: out[61] != 0,
        imm_get_last_error: out[62],
        imm_release_last_error: out[63],
        imm_set_candidate_last_error: out[64],
        imm_set_composition_last_error: out[65],
        himc_held: out[66] != 0,
        himc_borrow_injected: out[96],
        borrow_injection_enabled: out[97] != 0,
        himc_acquire_calls: out[98],
        himc_last_acquire_ok: out[99] != 0,
        init_order_mask: out[100],
        ctrl,
        comp_form_called: out[79] != 0,
        comp_form_style: out[80],
        comp_form_x: out[81],
        comp_form_y: out[82],
        comp_form_ret: out[83] != 0,
        cand_form_called: out[84] != 0,
        cand_form_style: out[85],
        cand_form_x: out[86],
        cand_form_y: out[87],
        cand_form_index: out[88],
        cand_form_ret: out[89] != 0,
        hwnd_is_window: out[90] != 0,
        himc_owns_private: out[91] != 0,
        himc_private_associated: out[92] != 0,
        destroyed: out[93] != 0,
        last_imm_error: out[94],
      })
    }
  }
}

///|
/// Allows or forbids creating a private input context when the window has no
/// default HIMC. Only used to exercise the "session provides no context" path
/// deterministically; the default is allowed for this standalone host.
pub fn ImeWindowHost::set_private_context_allowed(
  self : ImeWindowHost,
  allow : Bool,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) =>
      ok_or_ime_error(
        c_ime_host_set_private_context_allowed(
          self.handle,
          if allow {
            1
          } else {
            0
          },
        ),
      )
  }
}

///|
pub fn ImeControlProbe::summary(self : ImeControlProbe) -> String {
  "D01_IME_CONTROL " + self.to_string()
}

///|
pub fn ImeHostDiagnostics::path_name(self : ImeHostDiagnostics) -> String {
  match self.actual_path {
    Tsf => "Tsf"
    Imm32 => "Imm32"
    None => "None"
  }
}

///|
/// One-line diagnostic record for reports: identity/threads, input locale,
/// desktop, default-IME window, the before/after-TSF HIMC probes, the
/// control-window probe, per-path reports, the HIMC acquisition/restore trail
/// and the exact IMM structures that were passed.
pub fn ImeHostDiagnostics::to_string(self : ImeHostDiagnostics) -> String {
  let sb = StringBuilder::new()
  sb.write_string("D01_IME_DIAG hwnd=")
  sb.write_string(self.hwnd_value.to_string())
  sb.write_string(" is_window=")
  sb.write_string(self.is_window.to_string())
  sb.write_string(" window_thread=")
  sb.write_string(self.window_thread_id.to_string())
  sb.write_string(" calling_thread=")
  sb.write_string(self.calling_thread_id.to_string())
  sb.write_string(" same_thread=")
  sb.write_string(self.same_thread.to_string())
  sb.write_string(" class_ok=")
  sb.write_string(self.class_name_ok.to_string())
  sb.write_string(" class_registered=")
  sb.write_string(self.class_registered.to_string())
  sb.write_string(" dpi_awareness=")
  sb.write_string(self.dpi_awareness_result.to_string())
  sb.write_string(" path=")
  sb.write_string(self.path_name())
  sb.write_string(" | desktop_visible=")
  sb.write_string(self.desktop_visible.to_string())
  sb.write_string(" winsta_visible=")
  sb.write_string(self.winsta_visible.to_string())
  sb.write_string(" input_desktop=")
  sb.write_string(self.input_desktop_ok.to_string())
  sb.write_string(" session=")
  sb.write_string(self.session_id.to_string())
  sb.write_string(" remote=")
  sb.write_string(self.remote_session.to_string())
  sb.write_string(" user_lcid=")
  sb.write_string(self.user_lcid.to_string())
  sb.write_string(" system_lcid=")
  sb.write_string(self.system_lcid.to_string())
  sb.write_string(" uilang=")
  sb.write_string(self.user_uilang.to_string())
  sb.write_string(" hkl=")
  sb.write_string(self.keyboard_layout.to_string())
  sb.write_string(" langid=")
  sb.write_string(self.layout_langid.to_string())
  sb.write_string(" primary_lang=")
  sb.write_string(self.layout_primary_lang.to_string())
  sb.write_string(" imm_is_ime=")
  sb.write_string(self.imm_is_ime.to_string())
  sb.write_string(" imm_is_ime_err=")
  sb.write_string(self.imm_is_ime_error.to_string())
  sb.write_string(" default_ime_wnd=")
  sb.write_string(self.default_ime_wnd.to_string())
  sb.write_string(" default_ime_wnd_is_window=")
  sb.write_string(self.default_ime_wnd_is_window.to_string())
  sb.write_string(" default_ime_wnd_err=")
  sb.write_string(self.default_ime_wnd_error.to_string())
  sb.write_string(" | himc_probe before_tsf=")
  sb.write_string(self.host_himc_before_tsf.to_string())
  sb.write_string("(err=")
  sb.write_string(self.host_himc_before_tsf_error.to_string())
  sb.write_string(",rel=")
  sb.write_string(self.host_himc_before_tsf_release_ok.to_string())
  sb.write_string(") after_tsf=")
  sb.write_string(self.host_himc_after_tsf.to_string())
  sb.write_string("(probed=")
  sb.write_string(self.host_himc_after_tsf_probed.to_string())
  sb.write_string(",err=")
  sb.write_string(self.host_himc_after_tsf_error.to_string())
  sb.write_string(",rel=")
  sb.write_string(self.host_himc_after_tsf_release_ok.to_string())
  sb.write_string(") changed_by_tsf=")
  sb.write_string(self.host_himc_changed_by_tsf.to_string())
  sb.write_string(" | control ")
  sb.write_string(self.ctrl.to_string())
  sb.write_string(" | paths tsf_attempted=")
  sb.write_string(self.tsf_attempted.to_string())
  sb.write_string(" tsf_activated=")
  sb.write_string(self.tsf_activated.to_string())
  sb.write_string(" tsf_text_store=")
  sb.write_string(self.tsf_text_store_available.to_string())
  sb.write_string(" tsf_composition_events=")
  sb.write_string(self.tsf_composition_events.to_string())
  sb.write_string(" tsf_candidate_positioning=")
  sb.write_string(self.tsf_candidate_positioning.to_string())
  sb.write_string(" imm32_fallback=")
  sb.write_string(self.imm32_fallback_used.to_string())
  sb.write_string(" auto_reason=")
  sb.write_string(self.auto_select_reason.to_string())
  sb.write_string(" imm32_composable=")
  sb.write_string(self.imm32_composable.to_string())
  sb.write_string(" | himc borrow=")
  sb.write_string(self.himc_borrow_ok.to_string())
  sb.write_string("/")
  sb.write_string(self.himc_borrow_attempts.to_string())
  sb.write_string(" borrow_injected=")
  sb.write_string(self.himc_borrow_injected.to_string())
  sb.write_string(" injection_enabled=")
  sb.write_string(self.borrow_injection_enabled.to_string())
  sb.write_string(" acquire_calls=")
  sb.write_string(self.himc_acquire_calls.to_string())
  sb.write_string(" last_acquire_ok=")
  sb.write_string(self.himc_last_acquire_ok.to_string())
  sb.write_string(" init_order=")
  sb.write_string(self.init_order_mask.to_string())
  sb.write_string(" interactive_desktop=")
  sb.write_string(self.interactive_desktop().to_string())
  sb.write_string(" borrow_err=")
  sb.write_string(self.himc_borrow_last_error.to_string())
  sb.write_string(" private=")
  sb.write_string(self.himc_private_ok.to_string())
  sb.write_string("/")
  sb.write_string(self.himc_private_attempts.to_string())
  sb.write_string(" created=")
  sb.write_string(self.himc_private_created_count.to_string())
  sb.write_string(" private_err=")
  sb.write_string(self.himc_private_last_error.to_string())
  sb.write_string(" create_err=")
  sb.write_string(self.himc_private_create_error.to_string())
  sb.write_string(" associate=")
  sb.write_string(self.himc_associate_ok.to_string())
  sb.write_string("/")
  sb.write_string(self.himc_associate_calls.to_string())
  sb.write_string(" prev_nonnull=")
  sb.write_string(self.himc_associate_prev_nonnull.to_string())
  sb.write_string(" reget_ok=")
  sb.write_string(self.himc_reget_ok.to_string())
  sb.write_string(" reget_matched=")
  sb.write_string(self.himc_reget_matched.to_string())
  sb.write_string(" reentrant_blocked=")
  sb.write_string(self.himc_reentrant_blocked.to_string())
  sb.write_string(" source=")
  sb.write_string(self.himc_source_name())
  sb.write_string(" private_allowed=")
  sb.write_string(self.himc_private_allowed.to_string())
  sb.write_string(" restore=")
  sb.write_string(self.himc_restore_ok.to_string())
  sb.write_string("/")
  sb.write_string(self.himc_restore_calls.to_string())
  sb.write_string(" restore_prev_nonnull=")
  sb.write_string(self.himc_restore_prev_nonnull.to_string())
  sb.write_string(" destroy=")
  sb.write_string(self.himc_private_destroy_ok.to_string())
  sb.write_string("/")
  sb.write_string(self.himc_private_destroy_calls.to_string())
  sb.write_string(" destroy_err=")
  sb.write_string(self.himc_private_destroy_error.to_string())
  sb.write_string(" held=")
  sb.write_string(self.himc_held.to_string())
  sb.write_string(" owns_private=")
  sb.write_string(self.himc_owns_private.to_string())
  sb.write_string(" associated=")
  sb.write_string(self.himc_private_associated.to_string())
  sb.write_string(" | forms comp(called=")
  sb.write_string(self.comp_form_called.to_string())
  sb.write_string(",style=")
  sb.write_string(self.comp_form_style.to_string())
  sb.write_string(",x=")
  sb.write_string(self.comp_form_x.to_string())
  sb.write_string(",y=")
  sb.write_string(self.comp_form_y.to_string())
  sb.write_string(",ret=")
  sb.write_string(self.comp_form_ret.to_string())
  sb.write_string(") cand(called=")
  sb.write_string(self.cand_form_called.to_string())
  sb.write_string(",style=")
  sb.write_string(self.cand_form_style.to_string())
  sb.write_string(",x=")
  sb.write_string(self.cand_form_x.to_string())
  sb.write_string(",y=")
  sb.write_string(self.cand_form_y.to_string())
  sb.write_string(",index=")
  sb.write_string(self.cand_form_index.to_string())
  sb.write_string(",ret=")
  sb.write_string(self.cand_form_ret.to_string())
  sb.write_string(") last_err(imm_get=")
  sb.write_string(self.imm_get_last_error.to_string())
  sb.write_string(",imm_rel=")
  sb.write_string(self.imm_release_last_error.to_string())
  sb.write_string(",set_comp=")
  sb.write_string(self.imm_set_composition_last_error.to_string())
  sb.write_string(",set_cand=")
  sb.write_string(self.imm_set_candidate_last_error.to_string())
  sb.write_string(",any=")
  sb.write_string(self.last_imm_error.to_string())
  sb.write_string(")")
  sb.to_string()
}

///|
/// Test hook: makes the borrow step report "no default context" so the private
/// `ImmCreateContext`/`ImmAssociateContext` branch can be exercised with real
/// API calls (it never fabricates a handle and never changes system settings).
pub fn ImeWindowHost::set_inject_borrow_unavailable(
  self : ImeWindowHost,
  inject : Bool,
) -> Result[Unit, ImeHostError] {
  match self.require_handle() {
    Err(e) => Err(e)
    Ok(_) =>
      ok_or_ime_error(
        c_ime_host_set_inject_borrow_unavailable(
          self.handle,
          if inject {
            1
          } else {
            0
          },
        ),
      )
  }
}
///|
/// Last native operation failure recorded on this thread as
/// (stage API name, HRESULT/Win32 code).
pub fn ImeWindowHost::last_error_info(self : ImeWindowHost) -> (String, Int32) {
  let e = last_ime_host_error()
  (e.stage.name(), e.code)
}

///|
/// Last native operation failure recorded on this thread as
/// (stage code, HRESULT/Win32 code), without error text.
pub fn ImeWindowHost::last_error_codes(self : ImeWindowHost) -> (Int32, Int32) {
  (c_ime_host_last_error_stage(), c_ime_host_last_error_code())
}
