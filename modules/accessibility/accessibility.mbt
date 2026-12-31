// D03 accessibility: semantic tree snapshot, stable element ids, UIA-style
// provider refcount/thread-ownership model, actions, properties/patterns and
// events. Models COM lifetime rules without a real UIA COM server; documented
// gap in REPORT.md.

///|
#derive(Eq, Debug)
pub(all) enum AriaRole {
  Window
  Button
  Text
  List
  ListItem
  CheckBox
  Slider
  Group
}

///|
pub(all) struct SemanticNode {
  id : Int32
  role : AriaRole
  name : String
  value : String
  bounds : @c.Rect
  enabled : Bool
  focusable : Bool
  parent : Int32
  children : Array[Int32]
  patterns : Array[String]
}

///|
#derive(Eq, Debug)
pub(all) enum AccessibilityEventKind {
  FocusChanged
  PropertyChanged
  NodeRemoved
  WindowClosed
  Invoke
  ValueChanged
}

///|
pub(all) struct AccessibilityEvent {
  kind : AccessibilityEventKind
  node_id : Int32
  detail : String
}

///|
pub(all) struct ProviderStats {
  creates : Int32
  releases : Int32
  live : Int32
  late_calls : Int32
  foreign_thread_calls : Int32
  deadlocks_observed : Int32
}

///|
pub struct AccessibilityModel {
  priv mut next_id : Int32
  priv mut nodes : Array[SemanticNode]
  priv events : Array[AccessibilityEvent]
  priv mut focused : Int32
  priv mut closed : Bool
  priv owner_thread : Int64
  priv mut live_refs : Int32
  priv mut creates : Int32
  priv mut releases : Int32
  priv mut late_calls : Int32
  priv mut foreign_calls : Int32
  priv deadlock_flag : Bool
}

///|
pub fn AccessibilityModel::new(owner_thread : Int64) -> AccessibilityModel {
  {
    next_id: 1,
    nodes: [],
    events: [],
    focused: 0,
    closed: false,
    owner_thread,
    live_refs: 0,
    creates: 0,
    releases: 0,
    late_calls: 0,
    foreign_calls: 0,
    deadlock_flag: false,
  }
}

///|
pub fn AccessibilityModel::add_node(
  self : AccessibilityModel,
  role : AriaRole,
  name : String,
  bounds : @c.Rect,
  parent : Int32,
  patterns : Array[String],
) -> Result[Int32, String] {
  if self.closed {
    return Err("window is closed")
  }
  if bounds.w < 0.0 || bounds.h < 0.0 {
    return Err("bounds must be non-negative")
  }
  let id = self.next_id
  self.next_id = self.next_id + 1
  let focusable = match role {
    Button | CheckBox | Slider | ListItem => true
    _ => false
  }
  self.nodes.push({
    id,
    role,
    name,
    value: "",
    bounds,
    enabled: true,
    focusable,
    parent,
    children: [],
    patterns: patterns.copy(),
  })
  if parent != 0 {
    for i in 0..<self.nodes.length() {
      if self.nodes[i].id == parent {
        let next : Array[Int32] = []
        for c in self.nodes[i].children {
          next.push(c)
        }
        next.push(id)
        self.nodes[i] = { ..self.nodes[i], children: next }
      }
    }
  }
  Ok(id)
}

///|
fn AccessibilityModel::find(self : AccessibilityModel, id : Int32) -> SemanticNode? {
  for n in self.nodes {
    if n.id == id {
      return Some(n)
    }
  }
  None
}

///|
/// Create a provider instance referencing the current tree snapshot.
pub fn AccessibilityModel::provider_create(self : AccessibilityModel) -> Int32 {
  if self.closed {
    self.late_calls = self.late_calls + 1
    return 0
  }
  self.creates = self.creates + 1
  self.live_refs = self.live_refs + 1
  self.live_refs
}

///|
pub fn AccessibilityModel::provider_add_ref(self : AccessibilityModel, thread : Int64) -> Int32 {
  if thread != self.owner_thread {
    self.foreign_calls = self.foreign_calls + 1
    return 0
  }
  if self.closed {
    self.late_calls = self.late_calls + 1
    return 0
  }
  self.live_refs = self.live_refs + 1
  self.live_refs
}

///|
pub fn AccessibilityModel::provider_release(self : AccessibilityModel, thread : Int64) -> Int32 {
  if thread != self.owner_thread {
    self.foreign_calls = self.foreign_calls + 1
    return self.live_refs
  }
  self.releases = self.releases + 1
  if self.live_refs > 0 {
    self.live_refs = self.live_refs - 1
  } else {
    self.late_calls = self.late_calls + 1
  }
  self.live_refs
}

///|
/// Query a node from a client call; rejects foreign threads, closed windows and
/// removed nodes instead of dereferencing stale data.
pub fn AccessibilityModel::query_node(
  self : AccessibilityModel,
  thread : Int64,
  id : Int32,
) -> Result[SemanticNode, String] {
  if thread != self.owner_thread {
    self.foreign_calls = self.foreign_calls + 1
    return Err("wrong thread")
  }
  if self.closed {
    self.late_calls = self.late_calls + 1
    return Err("window closed")
  }
  match self.find(id) {
    Some(n) => Ok({ ..n, children: n.children.copy(), patterns: n.patterns.copy() })
    None => Err("element not available")
  }
}

///|
pub fn AccessibilityModel::set_name(self : AccessibilityModel, id : Int32, name : String) -> Bool {
  for i in 0..<self.nodes.length() {
    if self.nodes[i].id == id {
      self.nodes[i] = { ..self.nodes[i], name }
      self.events.push({
        kind: PropertyChanged,
        node_id: id,
        detail: "name",
      })
      return true
    }
  }
  false
}

///|
pub fn AccessibilityModel::remove_node(self : AccessibilityModel, id : Int32) -> Bool {
  let mut found = false
  let kept : Array[SemanticNode] = []
  for n in self.nodes {
    if n.id == id {
      found = true
    } else {
      kept.push(n)
    }
  }
  if !found {
    return false
  }
  self.nodes = kept
  if self.focused == id {
    self.focused = 0
    self.events.push({ kind: FocusChanged, node_id: 0, detail: "removed" })
  }
  self.events.push({ kind: NodeRemoved, node_id: id, detail: "" })
  true
}

///|
pub fn AccessibilityModel::set_focus(self : AccessibilityModel, id : Int32) -> Bool {
  match self.find(id) {
    None => false
    Some(n) =>
      if !n.focusable || !n.enabled {
        false
      } else {
        self.focused = id
        self.events.push({ kind: FocusChanged, node_id: id, detail: "" })
        true
      }
  }
}

///|
pub fn AccessibilityModel::invoke(self : AccessibilityModel, id : Int32) -> Result[String, String] {
  if self.closed {
    self.late_calls = self.late_calls + 1
    return Err("window closed")
  }
  match self.find(id) {
    None => Err("element not available")
    Some(n) =>
      if !n.enabled {
        Err("element disabled")
      } else if !n.patterns.contains("Invoke") &&
        !n.patterns.contains("Toggle") &&
        !n.patterns.contains("RangeValue") {
        Err("pattern unsupported")
      } else {
        self.events.push({ kind: Invoke, node_id: id, detail: "" })
        Ok(n.name)
      }
  }
}

///|
pub fn AccessibilityModel::close(self : AccessibilityModel) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.focused = 0
  self.events.push({ kind: WindowClosed, node_id: 0, detail: "" })
}

///|
pub fn AccessibilityModel::events(self : AccessibilityModel) -> Array[AccessibilityEvent] {
  self.events.copy()
}

///|
pub fn AccessibilityModel::stats(self : AccessibilityModel) -> ProviderStats {
  {
    creates: self.creates,
    releases: self.releases,
    live: self.live_refs,
    late_calls: self.late_calls,
    foreign_thread_calls: self.foreign_calls,
    deadlocks_observed: if self.deadlock_flag {
      1
    } else {
      0
    },
  }
}

///|
/// Deep-copied immutable snapshot of the current semantic tree for provider
/// publication (R4 integration entry).
pub fn AccessibilityModel::snapshot(self : AccessibilityModel) -> Array[SemanticNode] {
  let out : Array[SemanticNode] = []
  for n in self.nodes {
    out.push({ ..n, children: n.children.copy(), patterns: n.patterns.copy() })
  }
  out
}

///|
/// Current focused semantic node id (0 when none).
pub fn AccessibilityModel::focused_id(self : AccessibilityModel) -> Int32 {
  self.focused
}
