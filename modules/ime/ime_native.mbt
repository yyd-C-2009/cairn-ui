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
    TsfCreate | TsfActivate | TsfDocumentMgr | TsfContext | TsfAdvise => true
    _ => false
  }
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
) -> UInt64 = "cairn_ime_host_create"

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
/// Opens a hidden window preferring TSF and falling back to IMM32 when TSF
/// cannot be initialized. The actual path is recorded in `actual_path`.
pub fn ImeWindowHost::open_hidden(
  title : String,
  width_dip : Double,
  height_dip : Double,
) -> Result[ImeWindowHost, ImeHostError] {
  open_host_impl(title, width_dip, height_dip, false, true, 0)
}

///|
pub fn ImeWindowHost::open_hidden_auto(
  title : String,
  width_dip : Double,
  height_dip : Double,
  prefer_tsf : Bool,
) -> Result[ImeWindowHost, ImeHostError] {
  open_host_impl(title, width_dip, height_dip, false, prefer_tsf, 0)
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
    Ok(code) => open_host_impl(title, width_dip, height_dip, false, false, code)
  }
}

///|
pub fn ImeWindowHost::open_visible_auto(
  title : String,
  width_dip : Double,
  height_dip : Double,
  prefer_tsf : Bool,
) -> Result[ImeWindowHost, ImeHostError] {
  open_host_impl(title, width_dip, height_dip, true, prefer_tsf, 0)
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
    Ok(code) => open_host_impl(title, width_dip, height_dip, true, false, code)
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
