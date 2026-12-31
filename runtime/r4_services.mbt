// R4.4 system services + UI Automation wiring: native clipboard/dialog/HDROP
// provider wrapper and semantic model -> UIA native host bridge driven from
// the real control surface.

///|
pub struct R4SystemBridge {
  priv provider : @system_services.NativeSystemProvider
}

///|
pub fn R4SystemBridge::new(owner_hwnd : UInt64) -> Result[R4SystemBridge, String] {
  let provider = if owner_hwnd != 0UL {
    match @system_services.NativeSystemProvider::with_owner(owner_hwnd) {
      Err(e) => return Err("native system provider: " + e)
      Ok(p) => p
    }
  } else {
    match @system_services.NativeSystemProvider::new() {
      Err(e) => return Err("native system provider: " + e)
      Ok(p) => p
    }
  }
  Ok({ provider, })
}

///|
pub fn R4SystemBridge::as_provider(
  self : R4SystemBridge,
) -> &@system_services.SystemProvider {
  let p : &@system_services.SystemProvider = self.provider
  p
}

///|
pub fn R4SystemBridge::clipboard_get(self : R4SystemBridge) -> Result[String, String] {
  let p : &@system_services.SystemProvider = self.provider
  p.clipboard_get()
}

///|
pub fn R4SystemBridge::clipboard_set(self : R4SystemBridge, text : String) -> Result[Unit, String] {
  let p : &@system_services.SystemProvider = self.provider
  p.clipboard_set(text)
}

///|
pub fn R4SystemBridge::open_files(
  self : R4SystemBridge,
  request : @system_services.FileDialogRequest,
) -> Result[@system_services.FileDialogResult, String] {
  let p : &@system_services.SystemProvider = self.provider
  p.open_files(request)
}

///|
pub fn R4SystemBridge::save_file(
  self : R4SystemBridge,
  title : String,
) -> Result[@system_services.FileDialogResult, String] {
  let p : &@system_services.SystemProvider = self.provider
  p.save_file(title)
}

///|
pub fn R4SystemBridge::handle_drop(
  self : R4SystemBridge,
  hdrop : UInt64,
) -> Result[@system_services.DropEvent, String] {
  self.provider.handle_drop(hdrop)
}

///|
pub fn R4SystemBridge::set_owner_hwnd(self : R4SystemBridge, hwnd : UInt64) -> Bool {
  self.provider.set_owner_hwnd(hwnd)
}

///|
pub fn R4SystemBridge::stats_line(self : R4SystemBridge) -> String {
  let s = self.provider.stats()
  "clipboard_sets=\{s.clipboard_sets} clipboard_gets=\{s.clipboard_gets} dialog_creates=\{s.dialog_creates} dialog_shows=\{s.dialog_shows} dialog_live=\{s.dialog_live} drop_received=\{s.drop_received} global_owned_live=\{s.global_owned_live}"
}

///|
pub fn R4SystemBridge::release(self : R4SystemBridge) -> Unit {
  self.provider.release()
}

///|
pub fn R4SystemBridge::is_released(self : R4SystemBridge) -> Bool {
  self.provider.is_released()
}

///|
pub(all) struct R4UiaElementInfo {
  name : String
  control_type : Int32
  focusable : Bool
}

///|
pub struct R4UiaBridge {
  priv model : @accessibility.AccessibilityModel
  priv host : @accessibility.UiaNativeHost
  priv root_node : Int32
  priv semantic_to_control : Map[Int32, Int32]
  priv control_to_semantic : Map[Int32, Int32]
  priv mut consumed_actions : Int32
  priv mut closed : Bool
}

///|
pub fn R4UiaBridge::new(width_px : Int32, height_px : Int32, root_name : String) -> Result[R4UiaBridge, String] {
  let model = @accessibility.AccessibilityModel::new(1L)
  let root = match
    model.add_node(
      @accessibility.AriaRole::Window,
      root_name,
      { x: 0.0, y: 0.0, w: width_px.to_double(), h: height_px.to_double() },
      0,
      [],
    ) {
    Err(e) => return Err("uia root node: " + e)
    Ok(id) => id
  }
  let host = match @accessibility.UiaNativeHost::new(width_px, height_px) {
    Err(e) => return Err("uia host: " + e)
    Ok(h) => h
  }
  Ok({
    model,
    host,
    root_node: root,
    semantic_to_control: {},
    control_to_semantic: {},
    consumed_actions: 0,
    closed: false,
  })
}

///|
pub fn R4UiaBridge::hwnd(self : R4UiaBridge) -> UInt64 {
  self.host.hwnd()
}

///|
fn r4_role_for_kind(kind : @controls.ControlKind) -> @accessibility.AriaRole {
  match kind {
    @controls.ControlKind::Button => @accessibility.AriaRole::Button
    @controls.ControlKind::Label => @accessibility.AriaRole::Text
    @controls.ControlKind::Checkbox => @accessibility.AriaRole::CheckBox
    @controls.ControlKind::Slider => @accessibility.AriaRole::Slider
  }
}

///|
/// Adds a semantic node for one real control surface entry (name, role,
/// bounds, value for sliders/checkboxes) and publishes the snapshot.
pub fn R4UiaBridge::add_control_node(
  self : R4UiaBridge,
  surface : R4UiSurface,
  control_id : Int32,
) -> Result[Int32, String] {
  let name = surface.control_label(control_id)
  let bounds = match surface.widget_bounds(control_id) {
    Some(b) => b
    None => return Err("control bounds missing")
  }
  let kind = match surface.control_kind(control_id) {
    Some(k) => k
    None => return Err("unknown control id")
  }
  let patterns = match kind {
    @controls.ControlKind::Button => ["Invoke"]
    @controls.ControlKind::Checkbox => ["Toggle"]
    @controls.ControlKind::Slider => ["RangeValue"]
    @controls.ControlKind::Label => []
  }
  let node_id = match
    self.model.add_node(r4_role_for_kind(kind), name, bounds, self.root_node, patterns) {
    Err(e) => return Err("uia add node: " + e)
    Ok(id) => id
  }
  self.semantic_to_control.set(node_id, control_id)
  self.control_to_semantic.set(control_id, node_id)
  Ok(node_id)
}

///|
/// Adds a semantic node backed by a worksheet-level action id rather than an
/// R4UiSurface control. Used for the default worksheet's real toolbar and
/// editor entries so UIA is not only proven on a separate smoke surface.
pub fn R4UiaBridge::add_action_node(
  self : R4UiaBridge,
  name : String,
  role : @accessibility.AriaRole,
  bounds : @c.Rect,
  patterns : Array[String],
  action_id : Int32,
) -> Result[Int32, String] {
  let node_id = match
    self.model.add_node(role, name, bounds, self.root_node, patterns) {
    Err(e) => return Err("uia add action node: " + e)
    Ok(id) => id
  }
  self.semantic_to_control.set(node_id, action_id)
  Ok(node_id)
}

///|
/// Returns worksheet action ids recorded by the UIA provider since the last
/// poll (called on the UI thread from the runtime pump).
pub fn R4UiaBridge::poll_invoked_actions(self : R4UiaBridge) -> Array[Int32] {
  let out : Array[Int32] = []
  if self.closed {
    return out
  }
  let acts = self.host.actions()
  for i in self.consumed_actions..<acts.length() {
    let a = acts[i]
    if a.kind is @accessibility.UiaActionKind::InvokeAction {
      match self.semantic_to_control.get(a.node_id) {
        Some(action_id) => out.push(action_id)
        None => ()
      }
    }
  }
  if self.consumed_actions < acts.length() {
    self.consumed_actions = acts.length()
  }
  out
}

///|
/// Independent IUIAutomation client invoke by accessible name for action
/// nodes; returns the newly recorded worksheet action ids.
pub fn R4UiaBridge::invoke_action_by_name(
  self : R4UiaBridge,
  name : String,
) -> Result[Array[Int32], String] {
  if self.closed {
    return Err("uia bridge closed")
  }
  let client = match @accessibility.UiaClient::new() {
    Err(e) => return Err("uia client: " + e)
    Ok(c) => c
  }
  let root = match client.element_from_handle(self.host.hwnd()) {
    Err(e) => {
      client.release()
      return Err("uia element_from_handle: " + e.message())
    }
    Ok(r) => r
  }
  let target = match root.find_by_name(name) {
    Err(e) => {
      root.release()
      client.release()
      return Err("uia find_by_name: " + e.message())
    }
    Ok(None) => {
      root.release()
      client.release()
      return Err("uia element not found: " + name)
    }
    Ok(Some(el)) => el
  }
  let inv = target.invoke()
  target.release()
  root.release()
  client.release()
  match inv {
    Err(e) => Err("uia invoke: " + e.message())
    Ok(_) => Ok(self.poll_invoked_actions())
  }
}

///|
pub fn R4UiaBridge::publish(self : R4UiaBridge) -> Result[Unit, String] {
  if self.closed {
    return Err("uia bridge closed")
  }
  match self.host.publish_model(self.model) {
    Err(e) => Err("uia publish: " + e)
    Ok(_) => Ok(())
  }
}

///|
pub fn R4UiaBridge::control_node(self : R4UiaBridge, control_id : Int32) -> Int32? {
  self.control_to_semantic.get(control_id)
}

///|
/// Invokes a UIA element by accessible name through an independent
/// IUIAutomation client, then maps recorded provider Invoke actions to the
/// real controls on the surface (UI-thread action path).
pub fn R4UiaBridge::invoke_by_name(
  self : R4UiaBridge,
  surface : R4UiSurface,
  name : String,
) -> Result[Int32, String] {
  if self.closed {
    return Err("uia bridge closed")
  }
  let client = match @accessibility.UiaClient::new() {
    Err(e) => return Err("uia client: " + e)
    Ok(c) => c
  }
  let root = match client.element_from_handle(self.host.hwnd()) {
    Err(e) => {
      client.release()
      return Err("uia element_from_handle: " + e.message())
    }
    Ok(r) => r
  }
  let target = match root.find_by_name(name) {
    Err(e) => {
      root.release()
      client.release()
      return Err("uia find_by_name: " + e.message())
    }
    Ok(None) => {
      root.release()
      client.release()
      return Err("uia element not found: " + name)
    }
    Ok(Some(el)) => el
  }
  match target.invoke() {
    Err(e) => {
      target.release()
      root.release()
      client.release()
      return Err("uia invoke: " + e.message())
    }
    Ok(_) => ()
  }
  target.release()
  root.release()
  client.release()
  let acts = self.host.actions()
  let mut applied = 0
  for i in self.consumed_actions..<acts.length() {
    let a = acts[i]
    if a.kind is @accessibility.UiaActionKind::InvokeAction {
      match self.semantic_to_control.get(a.node_id) {
        Some(cid) => {
          ignore(surface.activate_control(cid))
          applied = applied + 1
        }
        None => ()
      }
    }
  }
  if self.consumed_actions < acts.length() {
    self.consumed_actions = acts.length()
  }
  Ok(applied)
}

///|
pub fn R4UiaBridge::query_element(
  self : R4UiaBridge,
  name : String,
) -> Result[R4UiaElementInfo, String] {
  let client = match @accessibility.UiaClient::new() {
    Err(e) => return Err("uia client: " + e)
    Ok(c) => c
  }
  let root = match client.element_from_handle(self.host.hwnd()) {
    Err(e) => {
      client.release()
      return Err("uia element_from_handle: " + e.message())
    }
    Ok(r) => r
  }
  let target = match root.find_by_name(name) {
    Err(e) => {
      root.release()
      client.release()
      return Err("uia find_by_name: " + e.message())
    }
    Ok(None) => {
      root.release()
      client.release()
      return Err("uia element not found: " + name)
    }
    Ok(Some(el)) => el
  }
  let n = target.name()
  let t = target.control_type()
  let f = target.is_keyboard_focusable()
  target.release()
  root.release()
  client.release()
  match (n, t, f) {
    (Ok(name_v), Ok(type_v), Ok(focus_v)) =>
      Ok({ name: name_v, control_type: type_v, focusable: focus_v })
    _ => Err("uia property query failed")
  }
}

///|
pub fn R4UiaBridge::remove_control_node(
  self : R4UiaBridge,
  control_id : Int32,
) -> Result[Bool, String] {
  let node_id = match self.control_to_semantic.get(control_id) {
    None => return Ok(false)
    Some(id) => id
  }
  let removed = self.model.remove_node(node_id)
  if removed {
    self.control_to_semantic.remove(control_id)
    self.semantic_to_control.remove(node_id)
    match self.host.publish_model(self.model) {
      Err(e) => return Err("uia republish: " + e)
      Ok(_) => ()
    }
  }
  Ok(removed)
}

///|
pub fn R4UiaBridge::close(self : R4UiaBridge) -> Unit {
  if !self.closed {
    self.closed = true
    self.host.close()
  }
}

///|
pub fn R4UiaBridge::stats_line(self : R4UiaBridge) -> String {
  let st = self.host.stats()
  "wm_getobject=\{st.wm_getobject_count} invoke=\{st.invoke_actions} focus=\{st.focus_actions} ui_thread_actions=\{st.ui_thread_actions} cross_thread=\{st.cross_thread_actions} closed=\{st.closed} com_creates=\{st.com_creates} com_destroys=\{st.com_destroys}"
}
