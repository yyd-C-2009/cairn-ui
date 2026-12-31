// Cairn-UI event dispatch.
//
// Simulated node rectangles + parent table drive hit testing, capture / target
// / bubble routing, focus management and pointer capture. Coordinates follow
// CONTRACTS.md: origin top-left, +x right, +y down, units are DIP, rectangles
// are left-closed / right-open and top-closed / bottom-open, width and height
// are non-negative, and empty rectangles never hit. Wheel delta is positive
// upwards with 120 units per notch. Timestamps are monotonic microseconds
// supplied by the caller.

///|
/// Rectangle hit test per CONTRACTS.md.
///
/// Returns true when (x, y) lies inside the half-open rectangle
/// [x, x + w) x [y, y + h). Rectangles with `w <= 0` or `h <= 0` are empty and
/// never hit; NaN coordinates or extents never hit.
pub fn rect_hit(rect : @c.Rect, x : Double, y : Double) -> Bool {
  if !(rect.w > 0.0) || !(rect.h > 0.0) {
    return false
  }
  x >= rect.x && x < rect.x + rect.w && y >= rect.y && y < rect.y + rect.h
}

///|
/// Wheel delta converted to notches: 120 units per notch, positive is up.
pub fn wheel_ticks(delta : Double) -> Double {
  delta / 120.0
}

///|
/// Delivery phase. `Capture` runs from the root down to the parent of the
/// target, `Target` runs on the target itself, `Bubble` runs from the parent of
/// the target back up to the root.
#derive(Eq, Debug)
pub(all) enum Phase {
  Capture
  Target
  Bubble
}

///|
fn kind_tag(kind : @c.EventKind) -> Int32 {
  match kind {
    Move => 0
    Down => 1
    Up => 2
    Wheel => 3
    KeyDown => 4
    KeyUp => 5
    Focus => 6
    Blur => 7
  }
}

///|
/// Structural equality for `@c.EventKind`, which carries no `Eq` impl in the
/// shared contract.
pub fn kind_eq(a : @c.EventKind, b : @c.EventKind) -> Bool {
  kind_tag(a) == kind_tag(b)
}

///|
/// Stable name for an `@c.EventKind`, useful for logs and test messages.
pub fn kind_name(kind : @c.EventKind) -> String {
  match kind {
    Move => "Move"
    Down => "Down"
    Up => "Up"
    Wheel => "Wheel"
    KeyDown => "KeyDown"
    KeyUp => "KeyUp"
    Focus => "Focus"
    Blur => "Blur"
  }
}

///|
/// One node on the parent table: the rectangle used for hit testing plus the
/// parent link that defines the ancestor chain (`0` means root / no parent).
/// Opaque storage record; its fields are not part of the public interface.
pub struct NodeEntry {
  priv id : Int32
  priv rect : @c.Rect
  priv parent : Int32
  priv z : Int32
  priv seq : Int32
}

///|
/// A single delivery of an event to a node. Recorded for every node the event
/// reached, whether or not a listener was attached there.
pub(all) struct Delivered {
  node : Int32
  phase : Phase
  kind : @c.EventKind
}

///|
/// Result of one dispatch: the resolved target, every node the event reached
/// in delivery order, and whether propagation was stopped early.
pub(all) struct DispatchReport {
  target : Int32
  delivered : Array[Delivered]
  stopped : Bool
  stopped_at : Int32
}

///|
/// Node ids visited by this dispatch, in delivery order.
pub fn DispatchReport::nodes(self : DispatchReport) -> Array[Int32] {
  let out : Array[Int32] = []
  for i = 0; i < self.delivered.length(); i = i + 1 {
    out.push(self.delivered[i].node)
  }
  out
}

///|
/// Result of a focus transfer: which node lost focus, which gained it, and the
/// deliveries of the synthesized `Blur` and `Focus` events.
pub(all) struct FocusChange {
  focused : Int32
  blur_target : Int32
  focus_target : Int32
  deliveries : Array[Delivered]
}

///|
/// Result of removing a node and its subtree: what was removed, the node that
/// lost focus, the pointer captures that were released, and the deliveries of
/// the `Blur` event fired before detaching.
pub(all) struct RemovalReport {
  removed : Array[Int32]
  blurred : Int32
  released_captures : Array[Int32]
  deliveries : Array[Delivered]
}

///|
/// Event as seen by a listener on a specific node in a specific phase.
///
/// `stop_propagation` has to be reachable from a listener, so the flag lives in
/// a mutable field of the event itself (one event object per delivery).
pub struct RoutedEvent {
  priv mut stopped : Bool
  priv mut immediate : Bool
  priv node : Int32
  priv target : Int32
  priv kind : @c.EventKind
  priv phase : Phase
  priv x : Double
  priv y : Double
  priv delta : Double
  priv code : Int32
  priv time_us : Int64
}

///|
/// Node currently handling the event.
pub fn RoutedEvent::node(self : RoutedEvent) -> Int32 {
  self.node
}

///|
/// Resolved target of the event as a contract `NodeId` (0 means no target).
pub fn RoutedEvent::target_id(self : RoutedEvent) -> @c.NodeId {
  { value: self.target, }
}

///|
/// Resolved target of the event as a raw node id.
pub fn RoutedEvent::target(self : RoutedEvent) -> Int32 {
  self.target
}

///|
/// Event kind from the shared contract.
pub fn RoutedEvent::kind(self : RoutedEvent) -> @c.EventKind {
  self.kind
}

///|
/// Current delivery phase.
pub fn RoutedEvent::phase(self : RoutedEvent) -> Phase {
  self.phase
}

///|
/// Pointer x in DIP, origin left.
pub fn RoutedEvent::x(self : RoutedEvent) -> Double {
  self.x
}

///|
/// Pointer y in DIP, origin top.
pub fn RoutedEvent::y(self : RoutedEvent) -> Double {
  self.y
}

///|
/// Wheel delta of the event (positive is up, 120 units per notch).
pub fn RoutedEvent::delta(self : RoutedEvent) -> Double {
  self.delta
}

///|
/// Backend specific code (button, key, ...).
pub fn RoutedEvent::code(self : RoutedEvent) -> Int32 {
  self.code
}

///|
/// Monotonic microsecond timestamp.
pub fn RoutedEvent::time_us(self : RoutedEvent) -> Int64 {
  self.time_us
}

///|
/// Stop propagation: no further node in the current phase and no later phase
/// will receive this event. Listeners already registered on the same node still
/// run.
pub fn RoutedEvent::stop_propagation(self : RoutedEvent) -> Unit {
  self.stopped = true
}

///|
/// Stop propagation immediately: remaining listeners on the current node are
/// skipped as well.
pub fn RoutedEvent::stop_immediate_propagation(self : RoutedEvent) -> Unit {
  self.stopped = true
  self.immediate = true
}

///|
/// Whether propagation of this event has been stopped.
pub fn RoutedEvent::propagation_stopped(self : RoutedEvent) -> Bool {
  self.stopped
}

///|
/// Event dispatcher over a simulated node table.
///
/// Node ids are positive `Int32` values matching `NodeId.value`; `0` means "no
/// node" everywhere. All state is owned by the dispatcher: dropping the
/// dispatcher releases the rectangle table, parent table, listeners, focus
/// record and pointer captures.
///
/// Index layout (R3.1.1):
/// - `entries` is the registration-ordered node array; it only grows by append
///   and shrinks by one stable filter pass plus one index rebuild,
/// - `index` maps id -> position in `entries`,
/// - `children` maps parent id -> direct children ids in registration order,
/// - `visit` / `visit_gen` are generation stamps that stop ancestor and
///   descendant walks on shared prefixes and on cycles,
/// - `id_lookups`, `walk_steps`, `entry_scans` are monotone work counters for
///   the access-count tests (each adds one constant per step).
pub struct Dispatcher {
  priv mut next_seq : Int32
  priv mut entries : Array[NodeEntry]
  priv index : Map[Int32, Int32]
  priv children : Map[Int32, Array[Int32]]
  priv mut visit : Array[Int32]
  priv mut visit_gen : Int32
  priv listeners : Map[Int32, Array[(RoutedEvent) -> Unit]]
  priv mut focus : Int32
  priv captures : Map[Int32, Int32]
  priv mut id_lookups : Int64
  priv mut walk_steps : Int64
  priv mut entry_scans : Int64
}

///|
/// Create an empty dispatcher.
pub fn Dispatcher::new() -> Dispatcher {
  {
    next_seq: 0,
    entries: [],
    index: Map([]),
    children: Map([]),
    visit: [],
    visit_gen: 0,
    listeners: Map([]),
    focus: 0,
    captures: Map([]),
    id_lookups: 0L,
    walk_steps: 0L,
    entry_scans: 0L,
  }
}

// ---------------------------------------------------------------------------
// Node table
// ---------------------------------------------------------------------------

///|
/// Position of `id` in `entries`, or `-1` when `id` is not registered.
///
/// Expected O(1) hash lookup. Every call is counted in `id_lookups`, which is
/// what the access-count tests use to prove that no path rescans the table.
fn Dispatcher::index_of(self : Dispatcher, id : Int32) -> Int32 {
  self.id_lookups = self.id_lookups + 1L
  match self.index.get(id) {
    Some(i) => i
    None => -1
  }
}

///|
/// Next generation stamp for cycle-safe walks. Wrapping clears the stamp array;
/// a dispatcher would need 2^31 walks to get there.
fn Dispatcher::next_gen(self : Dispatcher) -> Int32 {
  if self.visit_gen >= 2147483647 {
    for i = 0; i < self.visit.length(); i = i + 1 {
      self.visit[i] = 0
    }
    self.visit_gen = 1
  } else {
    self.visit_gen = self.visit_gen + 1
  }
  self.visit_gen
}

///|
/// Append `id` to the children list of `parent`. Only used for a freshly
/// registered node, which is the last entry, so registration order is kept.
fn Dispatcher::child_append(
  self : Dispatcher,
  parent : Int32,
  id : Int32,
) -> Unit {
  match self.children.get(parent) {
    Some(list) => list.push(id)
    None => self.children.set(parent, [id])
  }
}

///|
/// Insert `id` into the children list of `parent`, keeping the list sorted by
/// registration position (`pos` is the entry index of `id`). O(siblings).
fn Dispatcher::child_insert_ordered(
  self : Dispatcher,
  parent : Int32,
  id : Int32,
  pos : Int32,
) -> Unit {
  match self.children.get(parent) {
    Some(list) => {
      let mut k = list.length()
      while k > 0 && self.index_of(list[k - 1]) > pos {
        k = k - 1
      }
      list.insert(k, id)
    }
    None => self.children.set(parent, [id])
  }
}

///|
/// Drop `id` from the children list of `parent` and prune the list when it
/// becomes empty. O(siblings).
fn Dispatcher::child_remove(
  self : Dispatcher,
  parent : Int32,
  id : Int32,
) -> Unit {
  match self.children.get(parent) {
    Some(list) => {
      let n = list.length()
      let mut k = 0
      while k < n && list[k] != id {
        k = k + 1
      }
      if k < n {
        ignore(list.remove(k))
      }
      if list.length() == 0 {
        ignore(self.children.remove_and_get(parent))
      }
    }
    None => ()
  }
}

///|
/// Rebuild `index`, `children`, `visit` and `visit_gen` from `entries` in one
/// O(V + E) pass. `entries` is already in registration order, so the rebuilt
/// adjacency lists keep registration order without sorting.
fn Dispatcher::rebuild_index(self : Dispatcher) -> Unit {
  self.index.clear()
  self.children.clear()
  self.visit = []
  self.visit_gen = 0
  let n = self.entries.length()
  for i = 0; i < n; i = i + 1 {
    self.entry_scans = self.entry_scans + 1L
    let e = self.entries[i]
    self.index.set(e.id, i)
    self.visit.push(0)
    self.child_append(e.parent, e.id)
  }
}

///|
/// Register a node. `id` must be positive and not already present. `parent`
/// links the node into the ancestor chain (`0` = root). `z` is the stacking
/// order: a larger `z` is on top, and equal `z` falls back to "added later is
/// on top".
pub fn Dispatcher::add_node(
  self : Dispatcher,
  id : Int32,
  rect : @c.Rect,
  parent~ : Int32 = 0,
  z~ : Int32 = 0,
) -> Bool {
  if id <= 0 || self.has_node(id) {
    return false
  }
  if parent < 0 || parent == id {
    return false
  }
  self.next_seq = self.next_seq + 1
  let pos = self.entries.length()
  self.entries.push({ id, rect, parent, z, seq: self.next_seq, })
  self.index.set(id, pos)
  self.visit.push(0)
  self.child_append(parent, id)
  true
}

///|
/// Whether `id` is currently registered.
pub fn Dispatcher::has_node(self : Dispatcher, id : Int32) -> Bool {
  self.index_of(id) >= 0
}

///|
/// Number of registered nodes.
pub fn Dispatcher::node_count(self : Dispatcher) -> Int32 {
  self.entries.length()
}

///|
/// Current rectangle of `id`.
pub fn Dispatcher::rect_of(self : Dispatcher, id : Int32) -> @c.Rect? {
  let i = self.index_of(id)
  if i < 0 {
    None
  } else {
    Some(self.entries[i].rect)
  }
}

///|
/// Current parent of `id` (`0` for a root).
pub fn Dispatcher::parent_of(self : Dispatcher, id : Int32) -> Int32? {
  let i = self.index_of(id)
  if i < 0 {
    None
  } else {
    Some(self.entries[i].parent)
  }
}

///|
/// Current stacking order of `id`.
pub fn Dispatcher::z_of(self : Dispatcher, id : Int32) -> Int32? {
  let i = self.index_of(id)
  if i < 0 {
    None
  } else {
    Some(self.entries[i].z)
  }
}

///|
/// Direct children of `parent` in registration order.
pub fn Dispatcher::children_of(
  self : Dispatcher,
  parent : Int32,
) -> Array[Int32] {
  let out : Array[Int32] = []
  match self.children.get(parent) {
    Some(list) => {
      self.entry_scans = self.entry_scans + list.length().to_int64()
      for i = 0; i < list.length(); i = i + 1 {
        out.push(list[i])
      }
    }
    None => ()
  }
  out
}

///|
/// Update a node rectangle. Returns false when the node does not exist.
pub fn Dispatcher::set_rect(
  self : Dispatcher,
  id : Int32,
  rect : @c.Rect,
) -> Bool {
  let i = self.index_of(id)
  if i < 0 {
    return false
  }
  self.entries[i] = { ..self.entries[i], rect, }
  true
}

///|
/// Update a node stacking order.
pub fn Dispatcher::set_z(self : Dispatcher, id : Int32, z : Int32) -> Bool {
  let i = self.index_of(id)
  if i < 0 {
    return false
  }
  self.entries[i] = { ..self.entries[i], z, }
  true
}

///|
/// Re-parent a node. Rejects unknown nodes, negative parents, self parenting
/// and any parent that would create a cycle (including parenting under one of
/// the node's own descendants). The ancestor walk is O(h) and marks nodes with
/// a generation stamp instead of allocating a set. The children lists of the
/// old and new parent are updated in place, which costs O(siblings) because the
/// lists are kept in registration order.
pub fn Dispatcher::set_parent(
  self : Dispatcher,
  id : Int32,
  parent : Int32,
) -> Bool {
  let i = self.index_of(id)
  if i < 0 || parent < 0 || parent == id {
    return false
  }
  if parent != 0 {
    let gen = self.next_gen()
    let mut cur = parent
    while cur != 0 {
      let ci = self.index_of(cur)
      if ci < 0 || self.visit[ci] == gen {
        break
      }
      if cur == id {
        return false
      }
      self.visit[ci] = gen
      self.walk_steps = self.walk_steps + 1L
      cur = self.entries[ci].parent
    }
  }
  let old = self.entries[i].parent
  if old != parent {
    self.child_remove(old, id)
    self.child_insert_ordered(parent, id, i)
    self.entries[i] = { ..self.entries[i], parent, }
  }
  true
}

///|
/// Ancestor chain of `id` from the node itself up to the root: `[id, parent,
/// ..., root]`. Only registered nodes appear in the chain, so `0`, an
/// unregistered id, an unregistered parent, or a cycle all end it (an unknown
/// id therefore yields an empty chain).
///
/// One id lookup and one stamped step per node, so the cost is O(h) where `h`
/// is the number of registered nodes in the chain.
pub fn Dispatcher::path_to_root(self : Dispatcher, id : Int32) -> Array[Int32] {
  let out : Array[Int32] = []
  if id <= 0 {
    return out
  }
  let gen = self.next_gen()
  let mut cur = id
  while cur > 0 {
    let i = self.index_of(cur)
    if i < 0 || self.visit[i] == gen {
      break
    }
    out.push(cur)
    self.visit[i] = gen
    self.walk_steps = self.walk_steps + 1L
    cur = self.entries[i].parent
  }
  out
}

///|
/// Chain from the root down to `id` (the capture order ending on the target).
pub fn Dispatcher::capture_path(self : Dispatcher, id : Int32) -> Array[Int32] {
  let out = self.path_to_root(id)
  let reversed : Array[Int32] = []
  for i = out.length() - 1; i >= 0; i = i - 1 {
    reversed.push(out[i])
  }
  reversed
}

// ---------------------------------------------------------------------------
// Hit testing
// ---------------------------------------------------------------------------

///|
/// Topmost node containing the point, or `0` when nothing is hit.
///
/// Overlap rule: the hit with the greatest `z` wins; when `z` is equal, the
/// node added later (larger registration sequence) wins. Empty rectangles never
/// hit.
pub fn Dispatcher::hit_test(self : Dispatcher, x : Double, y : Double) -> Int32 {
  let mut found = false
  let mut best_id = 0
  let mut best_z = 0
  let mut best_seq = 0
  for i = 0; i < self.entries.length(); i = i + 1 {
    self.entry_scans = self.entry_scans + 1L
    let e = self.entries[i]
    if rect_hit(e.rect, x, y) {
      if !found || e.z > best_z || (e.z == best_z && e.seq > best_seq) {
        found = true
        best_id = e.id
        best_z = e.z
        best_seq = e.seq
      }
    }
  }
  best_id
}

///|
/// Hit test returning the contract `NodeId` (0 value when nothing is hit).
pub fn Dispatcher::hit_test_node(
  self : Dispatcher,
  x : Double,
  y : Double,
) -> @c.NodeId {
  { value: self.hit_test(x, y), }
}

// ---------------------------------------------------------------------------
// Listeners
// ---------------------------------------------------------------------------

///|
/// Attach a listener to a node. Returns false when the node is not registered.
/// Several listeners on the same node run in registration order.
pub fn Dispatcher::on(
  self : Dispatcher,
  node : Int32,
  handler : (RoutedEvent) -> Unit,
) -> Bool {
  if !self.has_node(node) {
    return false
  }
  match self.listeners.get(node) {
    Some(list) => list.push(handler)
    None => self.listeners.set(node, [handler])
  }
  true
}

///|
/// Drop every listener of a node; returns whether the node had listeners.
pub fn Dispatcher::off(self : Dispatcher, node : Int32) -> Bool {
  match self.listeners.remove_and_get(node) {
    Some(_) => true
    None => false
  }
}

///|
/// Number of listeners currently attached to a node.
pub fn Dispatcher::listener_count(self : Dispatcher, node : Int32) -> Int32 {
  match self.listeners.get(node) {
    Some(list) => list.length()
    None => 0
  }
}

///|
/// Release all state: node table, parent table, listeners, focus and pointer
/// captures. The dispatcher stays usable afterwards.
pub fn Dispatcher::clear(self : Dispatcher) -> Unit {
  self.entries = []
  self.index.clear()
  self.children.clear()
  self.visit = []
  self.visit_gen = 0
  self.listeners.clear()
  self.captures.clear()
  self.focus = 0
  self.next_seq = 0
}

// ---------------------------------------------------------------------------
// Dispatch
// ---------------------------------------------------------------------------

///|
fn Dispatcher::resolve_target(
  self : Dispatcher,
  pointer_id : Int32,
  ev : @c.InputEvent,
) -> Int32 {
  if ev.target.value != 0 {
    // Explicit target wins over hit testing and pointer capture; used by
    // focus/keyboard routing and by synthetic tests.
    return ev.target.value
  }
  match ev.kind {
    KeyDown | KeyUp | Focus | Blur => self.focus
    Move | Down | Up | Wheel =>
      match self.captures.get(pointer_id) {
        Some(node) =>
          if self.has_node(node) {
            node
          } else {
            self.hit_test(ev.x, ev.y)
          }
        None => self.hit_test(ev.x, ev.y)
      }
  }
}

///|
fn Dispatcher::emit(self : Dispatcher, ev : RoutedEvent) -> Bool {
  match self.listeners.get(ev.node) {
    Some(list) => {
      // Snapshot so a listener may add or remove listeners while dispatching.
      let snapshot : Array[(RoutedEvent) -> Unit] = []
      for i = 0; i < list.length(); i = i + 1 {
        snapshot.push(list[i])
      }
      for i = 0; i < snapshot.length(); i = i + 1 {
        let handler = snapshot[i]
        handler(ev)
        if ev.immediate {
          break
        }
      }
    }
    None => ()
  }
  !ev.stopped
}

///|
fn RoutedEvent::make(
  node : Int32,
  target : Int32,
  kind : @c.EventKind,
  phase : Phase,
  ev : @c.InputEvent,
) -> RoutedEvent {
  {
    stopped: false,
    immediate: false,
    node,
    target,
    kind,
    phase,
    x: ev.x,
    y: ev.y,
    delta: ev.delta,
    code: ev.code,
    time_us: ev.time_us,
  }
}

///|
/// Route a single event to `target` through capture, target and bubble.
///
/// The chain comes from the parent table: capture runs root -> parent(target),
/// then the target, then bubble parent(target) -> root. Every node on that
/// chain is recorded in `DispatchReport.delivered`, whether or not it has
/// listeners. `stop_propagation` from any listener ends delivery immediately:
/// no later node and no later phase sees the event. An unknown or `0` target
/// produces an empty report: unregistered nodes never receive events.
pub fn Dispatcher::dispatch_to(
  self : Dispatcher,
  target : Int32,
  ev : @c.InputEvent,
) -> DispatchReport {
  let delivered : Array[Delivered] = []
  if target <= 0 {
    return { target: 0, delivered, stopped: false, stopped_at: 0, }
  }
  let chain = self.path_to_root(target)
  let n = chain.length()
  let mut stopped = false
  let mut stopped_at = 0
  // Capture: root down to the parent of the target (n-1 .. 1).
  for i = n - 1; i >= 1; i = i - 1 {
    let node = chain[i]
    delivered.push({ node, phase: Capture, kind: ev.kind, })
    let routed = RoutedEvent::make(node, target, ev.kind, Capture, ev)
    if !self.emit(routed) {
      stopped = true
      stopped_at = node
      break
    }
  }
  // Target phase.
  if !stopped {
    let node = chain[0]
    delivered.push({ node, phase: Target, kind: ev.kind, })
    let routed = RoutedEvent::make(node, target, ev.kind, Target, ev)
    if !self.emit(routed) {
      stopped = true
      stopped_at = node
    }
  }
  // Bubble: parent of the target up to the root.
  if !stopped {
    for i = 1; i < n; i = i + 1 {
      let node = chain[i]
      delivered.push({ node, phase: Bubble, kind: ev.kind, })
      let routed = RoutedEvent::make(node, target, ev.kind, Bubble, ev)
      if !self.emit(routed) {
        stopped = true
        stopped_at = node
        break
      }
    }
  }
  { target, delivered, stopped, stopped_at, }
}

///|
/// Dispatch an event as pointer id 0: resolve the target and route it.
///
/// Target resolution: a non-zero `ev.target` is used as is; `KeyDown`/`KeyUp`/
/// `Focus`/`Blur` without an explicit target go to the focused node; pointer
/// events use the capture of the pointer when one is active, otherwise the
/// hit test result at `(ev.x, ev.y)`. Events that resolve to no target are not
/// routed at all.
pub fn Dispatcher::dispatch(
  self : Dispatcher,
  ev : @c.InputEvent,
) -> DispatchReport {
  self.dispatch_pointer(0, ev)
}

///|
/// Dispatch an event for a specific pointer id (pointer capture is per pointer
/// id). See `dispatch` for target resolution.
pub fn Dispatcher::dispatch_pointer(
  self : Dispatcher,
  pointer_id : Int32,
  ev : @c.InputEvent,
) -> DispatchReport {
  let target = self.resolve_target(pointer_id, ev)
  self.dispatch_to(target, ev)
}

// ---------------------------------------------------------------------------
// Focus
// ---------------------------------------------------------------------------

///|
/// Currently focused node id, or `0` when nothing is focused.
pub fn Dispatcher::focused(self : Dispatcher) -> Int32 {
  self.focus
}

///|
/// Currently focused node as a contract `NodeId` (0 value when unfocused).
pub fn Dispatcher::focused_id(self : Dispatcher) -> @c.NodeId {
  { value: self.focus, }
}

///|
/// Move focus to `node` (`0` clears focus).
///
/// When another node was focused, a `Blur` event targeting the old node is
/// delivered first; then a `Focus` event targeting the new node. Both events
/// use the normal capture/target/bubble route. The focus record is updated
/// before each event so listeners observe the transition. Returns `None` when
/// `node` is negative or not registered (focus is left untouched). Focusing the
/// already focused node is a no-op with empty deliveries.
pub fn Dispatcher::set_focus(
  self : Dispatcher,
  node : Int32,
  time_us~ : Int64 = 0L,
) -> FocusChange? {
  if node < 0 || (node != 0 && !self.has_node(node)) {
    return None
  }
  let old = self.focus
  let deliveries : Array[Delivered] = []
  if old == node {
    return Some({ focused: node, blur_target: 0, focus_target: 0, deliveries, })
  }
  let mut blur_target = 0
  let mut focus_target = 0
  if old != 0 {
    self.focus = 0
    blur_target = old
    let blur_ev : @c.InputEvent = {
      target: { value: old, },
      kind: @c.Blur,
      x: 0.0,
      y: 0.0,
      delta: 0.0,
      code: 0,
      time_us,
    }
    let report = self.dispatch_to(old, blur_ev)
    for i = 0; i < report.delivered.length(); i = i + 1 {
      deliveries.push(report.delivered[i])
    }
  }
  if node != 0 {
    self.focus = node
    focus_target = node
    let focus_ev : @c.InputEvent = {
      target: { value: node, },
      kind: @c.Focus,
      x: 0.0,
      y: 0.0,
      delta: 0.0,
      code: 0,
      time_us,
    }
    let report = self.dispatch_to(node, focus_ev)
    for i = 0; i < report.delivered.length(); i = i + 1 {
      deliveries.push(report.delivered[i])
    }
  }
  Some({ focused: node, blur_target, focus_target, deliveries, })
}

///|
/// Blur the focused node (if any) and leave nothing focused.
pub fn Dispatcher::clear_focus(
  self : Dispatcher,
  time_us~ : Int64 = 0L,
) -> FocusChange {
  match self.set_focus(0, time_us~) {
    Some(change) => change
    None => { focused: 0, blur_target: 0, focus_target: 0, deliveries: [], }
  }
}

// ---------------------------------------------------------------------------
// Pointer capture
// ---------------------------------------------------------------------------

///|
/// Capture `pointer_id` on `node`: later pointer events for that pointer route
/// to `node` instead of the hit test result. Fails when the node is not
/// registered (including `0`). Replaces any previous capture of that pointer.
pub fn Dispatcher::capture_pointer(
  self : Dispatcher,
  pointer_id : Int32,
  node : Int32,
) -> Bool {
  if node <= 0 || !self.has_node(node) {
    return false
  }
  self.captures.set(pointer_id, node)
  true
}

///|
/// Release the capture of `pointer_id`; the pointer returns to hit testing.
pub fn Dispatcher::release_pointer(
  self : Dispatcher,
  pointer_id : Int32,
) -> Bool {
  match self.captures.remove_and_get(pointer_id) {
    Some(_) => true
    None => false
  }
}

///|
/// Node currently capturing `pointer_id`, or `0` when the pointer is free.
pub fn Dispatcher::captured_node(
  self : Dispatcher,
  pointer_id : Int32,
) -> Int32 {
  match self.captures.get(pointer_id) {
    Some(node) => node
    None => 0
  }
}

// ---------------------------------------------------------------------------
// Node removal
// ---------------------------------------------------------------------------

///|
/// Collect `node` and every registered descendant into a set, using an explicit
/// stack over the children adjacency table: no recursion and no per-node
/// ancestor walk. Each node is stamped once, so a cycle created through
/// `add_node` cannot loop the traversal. Cost O(V_sub + E_sub).
fn Dispatcher::collect_subtree(
  self : Dispatcher,
  node : Int32,
) -> Map[Int32, Bool] {
  let doomed : Map[Int32, Bool] = Map([])
  let stack : Array[Int32] = [node]
  let gen = self.next_gen()
  while stack.length() > 0 {
    match stack.pop() {
      Some(cur) => {
        let i = self.index_of(cur)
        if i >= 0 && self.visit[i] != gen {
          self.visit[i] = gen
          self.walk_steps = self.walk_steps + 1L
          doomed.set(cur, true)
          match self.children.get(cur) {
            Some(kids) => {
              self.entry_scans = self.entry_scans + kids.length().to_int64()
              for k = 0; k < kids.length(); k = k + 1 {
                stack.push(kids[k])
              }
            }
            None => ()
          }
        }
      }
      None => ()
    }
  }
  doomed
}

///|
/// Remove a node together with its subtree.
///
/// If the focused node is inside the removed subtree, a `Blur` event is
/// delivered to it while the tree is still intact, then focus is cleared.
/// Pointer captures held on removed nodes are released. Listeners attached to
/// removed nodes are dropped so their closures can be collected.
///
/// The subtree set is snapshotted before the `Blur` is dispatched, so a
/// listener that mutates the tree during that delivery cannot change what the
/// outer call removes. Afterwards the registration array is filtered once
/// against that snapshot (doomed entries dropped, the rest keep their order)
/// and the id index, children adjacency and stamps are rebuilt in one pass.
/// Total cost O(V + E + listeners + captures); the traversal uses an explicit
/// stack, so a chain of any length cannot overflow the call stack.
pub fn Dispatcher::remove_node(
  self : Dispatcher,
  node : Int32,
  time_us~ : Int64 = 0L,
) -> RemovalReport {
  let removed : Array[Int32] = []
  let released : Array[Int32] = []
  let deliveries : Array[Delivered] = []
  if node <= 0 || !self.has_node(node) {
    return { removed, blurred: 0, released_captures: released, deliveries, }
  }
  let doomed = self.collect_subtree(node)
  let mut blurred = 0
  if self.focus != 0 && doomed.contains(self.focus) {
    blurred = self.focus
    self.focus = 0
    let blur_ev : @c.InputEvent = {
      target: { value: blurred, },
      kind: @c.Blur,
      x: 0.0,
      y: 0.0,
      delta: 0.0,
      code: 0,
      time_us,
    }
    let report = self.dispatch_to(blurred, blur_ev)
    for i = 0; i < report.delivered.length(); i = i + 1 {
      deliveries.push(report.delivered[i])
    }
  }
  // Release captures pointing into the removed subtree.
  let freed : Array[Int32] = []
  self.captures.each(fn(pointer_id, target) {
    if doomed.contains(target) {
      freed.push(pointer_id)
    }
  })
  for i = 0; i < freed.length(); i = i + 1 {
    self.captures.remove(freed[i])
    released.push(freed[i])
  }
  // One stable pass over the registration array: doomed entries are dropped
  // with one listener-table removal each, the rest keep their registration
  // order; the side tables are rebuilt once at the end.
  let kept_entries : Array[NodeEntry] = []
  for i = 0; i < self.entries.length(); i = i + 1 {
    self.entry_scans = self.entry_scans + 1L
    let e = self.entries[i]
    if doomed.contains(e.id) {
      removed.push(e.id)
      ignore(self.listeners.remove_and_get(e.id))
    } else {
      kept_entries.push(e)
    }
  }
  self.entries = kept_entries
  self.rebuild_index()
  { removed, blurred, released_captures: released, deliveries, }
}
