// D03 accessibility: MoonBit API and fixed-width FFI for the real Win32/UIA
// provider host plus the independent IUIAutomation client used by native tests.
// Strings cross the FFI as borrowed UTF-8 Bytes with byte lengths; handles are
// opaque UInt64 values; all results preserve the exact HRESULT and stage.

///|
/// Stage codes shared with `uia_stub.cpp` (`kStage*`).

///|
#derive(Eq, Debug)
pub(all) enum UiaStage {
  None
  CoInit
  CreateClient
  ElementFromHandle
  FindByName
  GetName
  GetControlType
  GetBool
  GetRect
  GetRuntimeId
  SetFocus
  Invoke
  CreateWindow
  RegisterClass
  CreateHost
  Thread
  Publish
  Close
  Provider
  UiaCore
  Action
  InvalidHandle
  Argument
  Result
  Unknown
}

///|
fn uia_stage_from_code(code : Int32) -> UiaStage {
  match code {
    0 => None
    1 => CoInit
    2 => CreateClient
    3 => ElementFromHandle
    4 => FindByName
    5 => GetName
    6 => GetControlType
    7 => GetBool
    8 => GetRect
    9 => GetRuntimeId
    10 => SetFocus
    11 => Invoke
    12 => CreateWindow
    13 => RegisterClass
    14 => CreateHost
    15 => Thread
    16 => Publish
    17 => Close
    18 => Provider
    19 => UiaCore
    20 => Action
    21 => InvalidHandle
    22 => Argument
    23 => Result
    _ => Unknown
  }
}

///|
fn uia_stage_name(stage : UiaStage) -> String {
  match stage {
    None => "none"
    CoInit => "CoInitializeEx"
    CreateClient => "CoCreateInstance(CUIAutomation)"
    ElementFromHandle => "IUIAutomation::ElementFromHandle"
    FindByName => "find_by_name"
    GetName => "get_CurrentName"
    GetControlType => "get_CurrentControlType"
    GetBool => "get_CurrentBoolProperty"
    GetRect => "get_CurrentBoundingRectangle"
    GetRuntimeId => "GetRuntimeId"
    SetFocus => "SetFocus"
    Invoke => "Invoke"
    CreateWindow => "CreateWindowExW"
    RegisterClass => "RegisterClassExW"
    CreateHost => "host_create"
    Thread => "UI thread"
    Publish => "publish snapshot"
    Close => "close host"
    Provider => "IRawElementProviderSimple"
    UiaCore => "UIAutomationCore"
    Action => "UI thread action"
    InvalidHandle => "invalid handle"
    Argument => "invalid argument"
    Result => "result handle"
    Unknown => "unknown"
  }
}

///|
pub const UIA_E_ELEMENTNOTAVAILABLE : Int32 = -2147220991

///|
pub const UIA_E_ELEMENTNOTENABLED : Int32 = -2147220992

///|
pub const UIA_E_NOTSUPPORTED : Int32 = -2147220988

///|
pub const UIA_E_TIMEOUT : Int32 = -2146233083

///|
pub const UIA_BUTTON_CONTROL_TYPE : Int32 = 50000

///|
pub const UIA_WINDOW_CONTROL_TYPE : Int32 = 50032

///|
pub const UIA_TEXT_CONTROL_TYPE : Int32 = 50020

///|
/// Preserves both the failing FFI/UIA stage and the exact HRESULT.
pub(all) struct UiaError {
  stage : UiaStage
  hresult : Int32
}

///|
pub fn UiaError::is_element_not_available(self : UiaError) -> Bool {
  self.hresult == UIA_E_ELEMENTNOTAVAILABLE
}

///|
pub fn UiaError::message(self : UiaError) -> String {
  uia_stage_name(self.stage) + " failed: HRESULT " + self.hresult.to_string()
}

///|
/// One action executed by the provider on the UI thread.
#derive(Eq, Debug)
pub(all) enum UiaActionKind {
  InvokeAction
  FocusAction
  OtherAction
}

///|
pub(all) struct UiaActionRecord {
  kind : UiaActionKind
  node_id : Int32
  on_ui_thread : Bool
  success : Bool
  name : String
}

///|
pub(all) struct UiaHostStats {
  ui_thread_id : Int32
  wm_getobject_count : Int32
  wm_getobject_on_ui_thread : Bool
  late_calls : Int32
  removed_calls : Int32
  snapshot_publishes : Int32
  cross_thread_actions : Int32
  ui_thread_actions : Int32
  invoke_actions : Int32
  focus_actions : Int32
  action_timeouts : Int32
  action_mismatches : Int32
  events_attempted : Int32
  events_raised : Int32
  last_event_hresult : Int32
  com_creates : Int32
  com_destroys : Int32
  com_addrefs : Int32
  com_release_calls : Int32
  live_provider_objects : Int32
  property_calls : Int32
  pattern_calls : Int32
  closed : Bool
  focused_id : Int32
}

///|
pub(all) struct UiaGlobalStats {
  live_hosts : Int32
  live_windows : Int32
  live_provider_objects : Int32
  live_client_elements : Int32
  live_clients : Int32
  total_com_creates : Int32
  total_com_destroys : Int32
  total_com_addrefs : Int32
  total_com_release_calls : Int32
  total_wm_getobject : Int32
  total_action_timeouts : Int32
  live_root_providers : Int32
  live_child_providers : Int32
  live_event_providers : Int32
  live_hook_providers : Int32
}

///|
fn AriaRole::uia_code(self : AriaRole) -> Int32 {
  match self {
    Window => 0
    Button => 1
    Text => 2
    List => 3
    ListItem => 4
    CheckBox => 5
    Slider => 6
    Group => 7
  }
}

///|
fn uia_pattern_mask(patterns : Array[String]) -> UInt32 {
  let mut mask : UInt32 = 0
  for p in patterns {
    if p == "Invoke" {
      mask = mask | 1U
    } else if p == "Toggle" {
      mask = mask | 2U
    } else if p == "RangeValue" {
      mask = mask | 4U
    }
  }
  mask
}

///|
fn uia_last_error(stage_fallback : UiaStage) -> UiaError {
  let stage = uia_stage_from_code(ffi_uia_last_stage())
  let hr = ffi_uia_last_hresult()
  { stage: if stage == None { stage_fallback } else { stage }, hresult: hr, }
}

// --- Native provider host ---------------------------------------------------

///|
pub struct UiaNativeHost {
  priv mut handle : UInt64
}

///|
pub fn UiaNativeHost::new(
  width_px : Int32,
  height_px : Int32,
) -> Result[UiaNativeHost, String] {
  let h = ffi_uia_host_create(width_px, height_px)
  if h == 0UL {
    let e = uia_last_error(CreateHost)
    return Err("UiaNativeHost::new: " + e.message())
  }
  Ok({ handle: h, })
}

///|
/// Returns the hidden Win32 window owned by the provider UI thread.
pub fn UiaNativeHost::hwnd(self : UiaNativeHost) -> UInt64 {
  if self.handle == 0UL {
    0UL
  } else {
    ffi_uia_host_hwnd(self.handle)
  }
}

///|
/// Replaces the immutable semantic snapshot with a new snapshot built on the
/// provider UI thread. Nodes keep their explicit semantic ids.
pub fn UiaNativeHost::publish(
  self : UiaNativeHost,
  nodes : Array[SemanticNode],
  focused_id : Int32,
) -> Result[Unit, String] {
  if self.handle == 0UL {
    return Err("UiaNativeHost::publish: host is released")
  }
  if ffi_uia_host_begin_snapshot(self.handle) == 0 {
    let e = uia_last_error(Publish)
    return Err("UiaNativeHost::publish(begin): " + e.message())
  }
  for node in nodes {
    let name = @utf8.encode(node.name)
    let value = @utf8.encode(node.value)
    let ok = ffi_uia_host_add_node(
      self.handle,
      node.id,
      node.role.uia_code(),
      name,
      name.length().to_int(),
      value,
      value.length().to_int(),
      node.bounds.x,
      node.bounds.y,
      node.bounds.w,
      node.bounds.h,
      if node.enabled {
        1
      } else {
        0
      },
      if node.focusable {
        1
      } else {
        0
      },
      node.parent,
      uia_pattern_mask(node.patterns),
    )
    if ok == 0 {
      let e = uia_last_error(Publish)
      return Err(
        "UiaNativeHost::publish(node " +
        node.id.to_string() +
        "): " +
        e.message(),
      )
    }
  }
  let hr = ffi_uia_host_commit_snapshot(self.handle, focused_id)
  if hr < 0 {
    let e = uia_last_error(Publish)
    return Err("UiaNativeHost::publish(commit): " + e.message())
  }
  Ok(())
}

///|
/// Publishes the current semantic tree snapshot and focus from the existing
/// lifetime model (R4 integration point).
pub fn UiaNativeHost::publish_model(
  self : UiaNativeHost,
  model : AccessibilityModel,
) -> Result[Unit, String] {
  self.publish(model.snapshot(), model.focused_id())
}

///|
pub fn UiaNativeHost::stats(self : UiaNativeHost) -> UiaHostStats {
  if self.handle == 0UL {
    return {
      ui_thread_id: 0,
      wm_getobject_count: 0,
      wm_getobject_on_ui_thread: false,
      late_calls: 0,
      removed_calls: 0,
      snapshot_publishes: 0,
      cross_thread_actions: 0,
      ui_thread_actions: 0,
      invoke_actions: 0,
      focus_actions: 0,
      action_timeouts: 0,
      action_mismatches: 0,
      events_attempted: 0,
      events_raised: 0,
      last_event_hresult: 0,
      com_creates: 0,
      com_destroys: 0,
      com_addrefs: 0,
      com_release_calls: 0,
      live_provider_objects: 0,
      property_calls: 0,
      pattern_calls: 0,
      closed: true,
      focused_id: 0,
    }
  }
  let stat = fn(which : Int32) { ffi_uia_host_stat(self.handle, which) }
  {
    ui_thread_id: stat(0),
    wm_getobject_count: stat(1),
    wm_getobject_on_ui_thread: stat(2) != 0,
    late_calls: stat(3),
    removed_calls: stat(4),
    snapshot_publishes: stat(5),
    cross_thread_actions: stat(6),
    ui_thread_actions: stat(7),
    invoke_actions: stat(8),
    focus_actions: stat(9),
    action_timeouts: stat(10),
    action_mismatches: stat(11),
    events_attempted: stat(12),
    events_raised: stat(13),
    last_event_hresult: stat(14),
    com_creates: stat(15),
    com_destroys: stat(16),
    com_addrefs: stat(17),
    com_release_calls: stat(18),
    live_provider_objects: stat(19),
    property_calls: stat(20),
    pattern_calls: stat(21),
    closed: stat(22) != 0,
    focused_id: stat(23),
  }
}

///|
/// Actions executed by the provider UI thread, in order.
pub fn UiaNativeHost::actions(self : UiaNativeHost) -> Array[UiaActionRecord] {
  let out : Array[UiaActionRecord] = []
  if self.handle == 0UL {
    return out
  }
  let count = ffi_uia_host_action_count(self.handle)
  for i in 0..<count {
    let kind = match ffi_uia_host_action_kind(self.handle, i) {
      1 => InvokeAction
      2 => FocusAction
      _ => OtherAction
    }
    let name = @utf8.decode_lossy(ffi_uia_host_action_name(self.handle, i))
    out.push({
      kind,
      node_id: ffi_uia_host_action_node_id(self.handle, i),
      on_ui_thread: ffi_uia_host_action_on_ui_thread(self.handle, i) != 0,
      success: ffi_uia_host_action_success(self.handle, i) != 0,
      name,
    })
  }
  out
}

///|
/// Invalidates the provider tree, disconnects it from UIA, and destroys the
/// hidden window. Late provider calls return UIA_E_ELEMENTNOTAVAILABLE.
/// Idempotent; call `destroy` to release the native handle.
pub fn UiaNativeHost::close(self : UiaNativeHost) -> Unit {
  if self.handle != 0UL {
    ffi_uia_host_close(self.handle)
  }
}

///|
/// Releases the native provider host handle. Must be called after all client
/// references have been released; `close` is performed if not already done.
pub fn UiaNativeHost::destroy(self : UiaNativeHost) -> Unit {
  if self.handle != 0UL {
    ffi_uia_host_destroy(self.handle)
    self.handle = 0UL
  }
}

///|
/// Test hook: adds a delay inside the UI-thread action handler (while holding
/// the short host mutex) to verify cross-thread callers never hold the mutex
/// while waiting for the UI thread.
pub fn UiaNativeHost::test_set_action_delay_ms(
  self : UiaNativeHost,
  milliseconds : Int32,
) -> Unit {
  if self.handle != 0UL {
    ffi_uia_test_set_action_delay(self.handle, milliseconds)
  }
}

///|
/// Test hook: calls IInvokeProvider::Invoke directly from the calling thread
/// (not the provider UI thread), exercising the provider's cross-thread action
/// marshaling path independently of IUIAutomation.
pub fn UiaNativeHost::test_provider_invoke(
  self : UiaNativeHost,
  node_id : Int32,
) -> Result[Unit, UiaError] {
  if self.handle == 0UL {
    return Err({ stage: InvalidHandle, hresult: -2147024809, })
  }
  let res = ffi_uia_test_provider_invoke(self.handle, node_id)
  uia_finish_unit(res)
}

///|
/// Test hook: calls IRawElementProviderSimple::GetPropertyValue(UIA_NamePropertyId)
/// directly on a new provider element, bypassing the UIA client, to verify the
/// provider's stale-request HRESULT.
pub fn UiaNativeHost::test_provider_get_name(
  self : UiaNativeHost,
  node_id : Int32,
) -> Result[String, UiaError] {
  if self.handle == 0UL {
    return Err({ stage: InvalidHandle, hresult: -2147024809, })
  }
  let res = ffi_uia_test_provider_get_name(self.handle, node_id)
  uia_finish_string(res)
}

///|
/// Test hook: waits up to `timeout_ms` for asynchronous UIA event delivery to
/// release any remaining provider references. Returns elapsed milliseconds, or
/// -1 on timeout.
pub fn uia_test_wait_live_zero(timeout_ms : Int32) -> Int32 {
  ffi_uia_test_wait_live_zero(timeout_ms)
}

///|
/// Global live object/COM counters across hosts and clients in this process.
pub fn uia_global_stats() -> UiaGlobalStats {
  {
    live_hosts: ffi_uia_global_stat(0),
    live_windows: ffi_uia_global_stat(1),
    live_provider_objects: ffi_uia_global_stat(2),
    live_client_elements: ffi_uia_global_stat(3),
    live_clients: ffi_uia_global_stat(10),
    total_com_creates: ffi_uia_global_stat(4),
    total_com_destroys: ffi_uia_global_stat(5),
    total_com_addrefs: ffi_uia_global_stat(6),
    total_com_release_calls: ffi_uia_global_stat(7),
    total_wm_getobject: ffi_uia_global_stat(8),
    total_action_timeouts: ffi_uia_global_stat(9),
    live_root_providers: ffi_uia_global_stat(11),
    live_child_providers: ffi_uia_global_stat(12),
    live_event_providers: ffi_uia_global_stat(13),
    live_hook_providers: ffi_uia_global_stat(14),
  }
}

// --- Independent IUIAutomation client --------------------------------------

///|
pub struct UiaClient {
  priv mut handle : UInt64
}

///|
pub fn UiaClient::new() -> Result[UiaClient, String] {
  let h = ffi_uia_client_create()
  if h == 0UL {
    let e = uia_last_error(CreateClient)
    return Err("UiaClient::new: " + e.message())
  }
  Ok({ handle: h, })
}

///|
pub fn UiaClient::element_from_handle(
  self : UiaClient,
  hwnd : UInt64,
) -> Result[UiaElement, UiaError] {
  if self.handle == 0UL {
    return Err({ stage: InvalidHandle, hresult: -2147024809, })
  }
  let res = ffi_uia_client_element_from_handle(self.handle, hwnd)
  let hr = ffi_uia_result_hresult(res)
  if hr < 0 {
    let err = uia_result_error(res)
    ffi_uia_result_release(res)
    return Err(err)
  }
  let eh = ffi_uia_result_take_element(res)
  ffi_uia_result_release(res)
  if eh == 0UL {
    return Err({ stage: ElementFromHandle, hresult: -2147467259, })
  }
  Ok({ handle: eh, })
}

///|
pub fn UiaClient::release(self : UiaClient) -> Unit {
  if self.handle != 0UL {
    ffi_uia_client_release(self.handle)
    self.handle = 0UL
  }
}

///|
pub struct UiaElement {
  priv mut handle : UInt64
}

///|
pub fn UiaElement::name(self : UiaElement) -> Result[String, UiaError] {
  let res = ffi_uia_element_get_name(self.handle)
  uia_finish_string(res)
}

///|
pub fn UiaElement::control_type(self : UiaElement) -> Result[Int32, UiaError] {
  let res = ffi_uia_element_get_control_type(self.handle)
  uia_finish_int(res)
}

///|
pub fn UiaElement::has_keyboard_focus(
  self : UiaElement,
) -> Result[Bool, UiaError] {
  let res = ffi_uia_element_get_bool(self.handle, 0)
  uia_finish_bool(res)
}

///|
pub fn UiaElement::is_keyboard_focusable(
  self : UiaElement,
) -> Result[Bool, UiaError] {
  let res = ffi_uia_element_get_bool(self.handle, 1)
  uia_finish_bool(res)
}

///|
pub fn UiaElement::is_enabled(self : UiaElement) -> Result[Bool, UiaError] {
  let res = ffi_uia_element_get_bool(self.handle, 2)
  uia_finish_bool(res)
}

///|
pub fn UiaElement::bounding_rect(
  self : UiaElement,
) -> Result[@c.Rect, UiaError] {
  let res = ffi_uia_element_get_rect(self.handle)
  let hr = ffi_uia_result_hresult(res)
  if hr < 0 {
    let err = uia_result_error(res)
    ffi_uia_result_release(res)
    return Err(err)
  }
  let r : @c.Rect = {
    x: ffi_uia_result_rect(res, 0),
    y: ffi_uia_result_rect(res, 1),
    w: ffi_uia_result_rect(res, 2),
    h: ffi_uia_result_rect(res, 3),
  }
  ffi_uia_result_release(res)
  Ok(r)
}

///|
pub fn UiaElement::runtime_id(
  self : UiaElement,
) -> Result[Array[Int32], UiaError] {
  let res = ffi_uia_element_get_runtime_id(self.handle)
  let hr = ffi_uia_result_hresult(res)
  if hr < 0 {
    let err = uia_result_error(res)
    ffi_uia_result_release(res)
    return Err(err)
  }
  let n = ffi_uia_result_runtime_id_len(res)
  let out : Array[Int32] = []
  for i in 0..<n {
    out.push(ffi_uia_result_runtime_id_at(res, i))
  }
  ffi_uia_result_release(res)
  Ok(out)
}

///|
pub fn UiaElement::set_focus(self : UiaElement) -> Result[Unit, UiaError] {
  let res = ffi_uia_element_set_focus(self.handle)
  uia_finish_unit(res)
}

///|
pub fn UiaElement::invoke(self : UiaElement) -> Result[Unit, UiaError] {
  let res = ffi_uia_element_invoke(self.handle)
  uia_finish_unit(res)
}

///|
/// Searches the element's raw-view descendant subtree for an element with the
/// requested current name. Ok(None) means the subtree was searched and no
/// matching element exists.
pub fn UiaElement::find_by_name(
  self : UiaElement,
  name : String,
) -> Result[UiaElement?, UiaError] {
  let bytes = @utf8.encode(name)
  let res = ffi_uia_element_find_by_name(
    self.handle,
    bytes,
    bytes.length().to_int(),
  )
  let hr = ffi_uia_result_hresult(res)
  if hr < 0 {
    let err = uia_result_error(res)
    ffi_uia_result_release(res)
    return Err(err)
  }
  let eh = ffi_uia_result_take_element(res)
  ffi_uia_result_release(res)
  if eh == 0UL {
    Ok(None)
  } else {
    Ok(Some({ handle: eh, }))
  }
}

///|
pub fn UiaElement::release(self : UiaElement) -> Unit {
  if self.handle != 0UL {
    ffi_uia_element_release(self.handle)
    self.handle = 0UL
  }
}

///|
fn uia_result_error(res : UInt64) -> UiaError {
  {
    stage: uia_stage_from_code(ffi_uia_result_stage(res)),
    hresult: ffi_uia_result_hresult(res),
  }
}

///|
fn uia_finish_string(res : UInt64) -> Result[String, UiaError] {
  let hr = ffi_uia_result_hresult(res)
  if hr < 0 {
    let err = uia_result_error(res)
    ffi_uia_result_release(res)
    return Err(err)
  }
  let text = @utf8.decode_lossy(ffi_uia_result_text(res))
  ffi_uia_result_release(res)
  Ok(text)
}

///|
fn uia_finish_int(res : UInt64) -> Result[Int32, UiaError] {
  let hr = ffi_uia_result_hresult(res)
  if hr < 0 {
    let err = uia_result_error(res)
    ffi_uia_result_release(res)
    return Err(err)
  }
  let value = ffi_uia_result_int(res)
  ffi_uia_result_release(res)
  Ok(value)
}

///|
fn uia_finish_bool(res : UInt64) -> Result[Bool, UiaError] {
  let hr = ffi_uia_result_hresult(res)
  if hr < 0 {
    let err = uia_result_error(res)
    ffi_uia_result_release(res)
    return Err(err)
  }
  let value = ffi_uia_result_bool(res) != 0
  ffi_uia_result_release(res)
  Ok(value)
}

///|
fn uia_finish_unit(res : UInt64) -> Result[Unit, UiaError] {
  let hr = ffi_uia_result_hresult(res)
  if hr < 0 {
    let err = uia_result_error(res)
    ffi_uia_result_release(res)
    return Err(err)
  }
  ffi_uia_result_release(res)
  Ok(())
}

// --- Raw C FFI declarations -------------------------------------------------

///|
extern "C" fn ffi_uia_last_stage() -> Int32 = "cairn_uia_last_stage"

///|
extern "C" fn ffi_uia_last_hresult() -> Int32 = "cairn_uia_last_hresult"

///|
extern "C" fn ffi_uia_host_create(
  width_px : Int32,
  height_px : Int32,
) -> UInt64 = "cairn_uia_host_create"

///|
extern "C" fn ffi_uia_host_destroy(handle : UInt64) = "cairn_uia_host_destroy"

///|
extern "C" fn ffi_uia_host_close(handle : UInt64) = "cairn_uia_host_close"

///|
extern "C" fn ffi_uia_host_hwnd(handle : UInt64) -> UInt64 = "cairn_uia_host_hwnd"

///|
extern "C" fn ffi_uia_host_stat(handle : UInt64, which : Int32) -> Int32 = "cairn_uia_host_stat"

///|
extern "C" fn ffi_uia_global_stat(which : Int32) -> Int32 = "cairn_uia_global_stat"

///|
extern "C" fn ffi_uia_host_begin_snapshot(handle : UInt64) -> Int32 = "cairn_uia_host_begin_snapshot"

///|
#borrow(name, value)
extern "C" fn ffi_uia_host_add_node(
  handle : UInt64,
  id : Int32,
  role : Int32,
  name : Bytes,
  name_len : Int32,
  value : Bytes,
  value_len : Int32,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  enabled : Int32,
  focusable : Int32,
  parent : Int32,
  patterns : UInt32,
) -> Int32 = "cairn_uia_host_add_node"

///|
extern "C" fn ffi_uia_host_commit_snapshot(
  handle : UInt64,
  focused_id : Int32,
) -> Int32 = "cairn_uia_host_commit_snapshot"

///|
extern "C" fn ffi_uia_host_action_count(handle : UInt64) -> Int32 = "cairn_uia_host_action_count"

///|
extern "C" fn ffi_uia_host_action_kind(handle : UInt64, index : Int32) -> Int32 = "cairn_uia_host_action_kind"

///|
extern "C" fn ffi_uia_host_action_node_id(
  handle : UInt64,
  index : Int32,
) -> Int32 = "cairn_uia_host_action_node_id"

///|
extern "C" fn ffi_uia_host_action_on_ui_thread(
  handle : UInt64,
  index : Int32,
) -> Int32 = "cairn_uia_host_action_on_ui_thread"

///|
extern "C" fn ffi_uia_host_action_success(
  handle : UInt64,
  index : Int32,
) -> Int32 = "cairn_uia_host_action_success"

///|
extern "C" fn ffi_uia_host_action_name(handle : UInt64, index : Int32) -> Bytes = "cairn_uia_host_action_name"

///|
extern "C" fn ffi_uia_test_set_action_delay(
  handle : UInt64,
  milliseconds : Int32,
) = "cairn_uia_test_set_action_delay"

///|
extern "C" fn ffi_uia_test_wait_live_zero(timeout_ms : Int32) -> Int32 = "cairn_uia_test_wait_live_zero"

///|
extern "C" fn ffi_uia_test_provider_invoke(
  handle : UInt64,
  node_id : Int32,
) -> UInt64 = "cairn_uia_test_provider_invoke"

///|
extern "C" fn ffi_uia_test_provider_get_name(
  handle : UInt64,
  node_id : Int32,
) -> UInt64 = "cairn_uia_test_provider_get_name"

///|
extern "C" fn ffi_uia_result_hresult(handle : UInt64) -> Int32 = "cairn_uia_result_hresult"

///|
extern "C" fn ffi_uia_result_stage(handle : UInt64) -> Int32 = "cairn_uia_result_stage"

///|
extern "C" fn ffi_uia_result_text(handle : UInt64) -> Bytes = "cairn_uia_result_text"

///|
extern "C" fn ffi_uia_result_int(handle : UInt64) -> Int32 = "cairn_uia_result_int"

///|
extern "C" fn ffi_uia_result_bool(handle : UInt64) -> Int32 = "cairn_uia_result_bool"

///|
extern "C" fn ffi_uia_result_rect(handle : UInt64, index : Int32) -> Double = "cairn_uia_result_rect"

///|
extern "C" fn ffi_uia_result_runtime_id_len(handle : UInt64) -> Int32 = "cairn_uia_result_runtime_id_len"

///|
extern "C" fn ffi_uia_result_runtime_id_at(
  handle : UInt64,
  index : Int32,
) -> Int32 = "cairn_uia_result_runtime_id_at"

///|
extern "C" fn ffi_uia_result_take_element(handle : UInt64) -> UInt64 = "cairn_uia_result_take_element"

///|
extern "C" fn ffi_uia_result_release(handle : UInt64) = "cairn_uia_result_release"

///|
extern "C" fn ffi_uia_client_create() -> UInt64 = "cairn_uia_client_create"

///|
extern "C" fn ffi_uia_client_release(handle : UInt64) = "cairn_uia_client_release"

///|
extern "C" fn ffi_uia_client_element_from_handle(
  client_handle : UInt64,
  hwnd : UInt64,
) -> UInt64 = "cairn_uia_client_element_from_handle"

///|
#borrow(name)
extern "C" fn ffi_uia_element_find_by_name(
  element_handle : UInt64,
  name : Bytes,
  name_len : Int32,
) -> UInt64 = "cairn_uia_element_find_by_name"

///|
extern "C" fn ffi_uia_element_get_name(element_handle : UInt64) -> UInt64 = "cairn_uia_element_get_name"

///|
extern "C" fn ffi_uia_element_get_control_type(
  element_handle : UInt64,
) -> UInt64 = "cairn_uia_element_get_control_type"

///|
extern "C" fn ffi_uia_element_get_bool(
  element_handle : UInt64,
  which : Int32,
) -> UInt64 = "cairn_uia_element_get_bool"

///|
extern "C" fn ffi_uia_element_get_rect(element_handle : UInt64) -> UInt64 = "cairn_uia_element_get_rect"

///|
extern "C" fn ffi_uia_element_get_runtime_id(element_handle : UInt64) -> UInt64 = "cairn_uia_element_get_runtime_id"

///|
extern "C" fn ffi_uia_element_set_focus(element_handle : UInt64) -> UInt64 = "cairn_uia_element_set_focus"

///|
extern "C" fn ffi_uia_element_invoke(element_handle : UInt64) -> UInt64 = "cairn_uia_element_invoke"

///|
extern "C" fn ffi_uia_element_release(element_handle : UInt64) = "cairn_uia_element_release"
