///|
/// Error raised or recorded by the reactive graph.
///
/// - `Cycle(node)`       : a computed value was re-entered while evaluating.
/// - `Disposed(node)`    : a disposed node without a cached value was read.
/// - `EffectLoop(node)`  : effect flushing exceeded its bounded round budget.
pub suberror ReactiveError {
  Cycle(Int32)
  Disposed(Int32)
  EffectLoop(Int32)
}

///|
priv enum NodeKind {
  SignalKind
  ComputedKind
  EffectKind
}

///|
struct Node {
  kind : NodeKind
  mut version : Int32
  mut stale : Bool
  mut initialized : Bool
  mut evaluating : Bool
  mut disposed : Bool
  mut queued : Bool
  mut running : Bool
  sources : Array[Int32]
  source_versions : Array[Int32]
  observers : Array[Int32]
  mut recompute : (() -> Bool raise ReactiveError)?
  mut effect_run : (() -> Unit raise ReactiveError)?
}

///|
/// Snapshot of the reactive graph, intended for tests and diagnostics.
pub(all) struct ReactiveStats {
  nodes : Int32
  live_nodes : Int32
  subscriptions : Int32
  pending_effects : Int32
}

///|
/// Owner of a reactive graph. All signals, computed values and effects created
/// through the same runtime participate in one dependency graph and one batch
/// scheduler. Use one runtime per UI scope; call `dispose_all` for teardown.
pub struct Runtime {
  nodes : Array[Node]
  mut current : Int32
  pending : Array[Int32]
  mut batching : Int32
  mut flushing : Bool
  mut error : ReactiveError?
}

///|
pub fn Runtime::new() -> Runtime {
  {
    nodes: [],
    current: -1,
    pending: [],
    batching: 0,
    flushing: false,
    error: None,
  }
}

///|
pub fn Runtime::stats(self : Runtime) -> ReactiveStats {
  let nodes = self.nodes
  let mut live = 0
  let mut subscriptions = 0
  let mut i = 0
  while i < nodes.length() {
    let n = nodes[i]
    if !n.disposed {
      live += 1
    }
    subscriptions += n.sources.length()
    i += 1
  }
  let mut pending_live = 0
  let mut j = 0
  while j < self.pending.length() {
    if !nodes[self.pending[j]].disposed {
      pending_live += 1
    }
    j += 1
  }
  {
    nodes: nodes.length(),
    live_nodes: live,
    subscriptions,
    pending_effects: pending_live,
  }
}

///|
pub fn Runtime::last_error(self : Runtime) -> ReactiveError? {
  self.error
}

///|
pub fn Runtime::take_error(self : Runtime) -> ReactiveError? {
  let e = self.error
  self.error = None
  e
}

///|
pub fn Runtime::clear_error(self : Runtime) -> Unit {
  self.error = None
}

///|
/// Run `f` while deferring effect flushing. Nested batches are flattened; the
/// flush happens when the outermost batch exits (even when `f` raises, the
/// error is recorded in `last_error`).
pub fn Runtime::batch(
  self : Runtime,
  f : () -> Unit raise ReactiveError,
) -> Unit {
  self.batching += 1
  let result : Result[Unit, ReactiveError] = try {
    f()
    Ok(())
  } catch {
    e => Err(e)
  }
  self.batching -= 1
  if self.batching == 0 {
    self.flush_internal()
  }
  match result {
    Ok(_) => ()
    Err(e) => self.record_error(e)
  }
}

///|
/// Flush pending effects immediately (only when not inside a batch).
pub fn Runtime::flush(self : Runtime) -> Unit {
  if self.batching == 0 {
    self.flush_internal()
  }
}

///|
/// Dispose every node in this runtime and drop all subscriptions/pending work.
pub fn Runtime::dispose_all(self : Runtime) -> Unit {
  let mut i = 0
  while i < self.nodes.length() {
    if !self.nodes[i].disposed {
      self.dispose_node(i)
    }
    i += 1
  }
  self.pending.clear()
  self.current = -1
}

///|
fn Runtime::allocate(self : Runtime, kind : NodeKind) -> Int32 {
  let id = self.nodes.length()
  let initial_stale = match kind {
    ComputedKind => true
    _ => false
  }
  self.nodes.push({
    kind,
    version: 0,
    stale: initial_stale,
    initialized: false,
    evaluating: false,
    disposed: false,
    queued: false,
    running: false,
    sources: [],
    source_versions: [],
    observers: [],
    recompute: None,
    effect_run: None,
  })
  id
}

///|
fn Runtime::node_disposed(self : Runtime, id : Int32) -> Bool {
  self.nodes[id].disposed
}

///|
fn Runtime::record_error(self : Runtime, err : ReactiveError) -> Unit {
  self.error = Some(err)
}

///|
fn find_index(arr : Array[Int32], value : Int32) -> Int32 {
  let mut i = 0
  while i < arr.length() {
    if arr[i] == value {
      return i
    }
    i += 1
  }
  -1
}

///|
fn Runtime::track_read(self : Runtime, source : Int32) -> Unit {
  let cur = self.current
  if cur < 0 {
    return
  }
  let observer = self.nodes[cur]
  let source_node = self.nodes[source]
  if observer.disposed || source_node.disposed {
    return
  }
  let version = source_node.version
  let idx = find_index(observer.sources, source)
  if idx >= 0 {
    observer.source_versions[idx] = version
  } else {
    observer.sources.push(source)
    observer.source_versions.push(version)
    source_node.observers.push(cur)
  }
}

///|
fn Runtime::detach_sources(self : Runtime, id : Int32) -> Unit {
  let node = self.nodes[id]
  let srcs = node.sources.copy()
  for sid in srcs {
    let source = self.nodes[sid]
    match source.observers.search(id) {
      Some(idx) => ignore(source.observers.remove(idx))
      None => ()
    }
  }
  node.sources.clear()
  node.source_versions.clear()
}

///|
fn remove_source(node : Node, source : Int32) -> Unit {
  match node.sources.search(source) {
    Some(idx) => {
      ignore(node.sources.remove(idx))
      ignore(node.source_versions.remove(idx))
    }
    None => ()
  }
}

///|
fn Runtime::dispose_node(self : Runtime, id : Int32) -> Unit {
  let node = self.nodes[id]
  if node.disposed {
    return
  }
  node.disposed = true
  node.queued = false
  node.stale = false
  node.evaluating = false
  self.detach_sources(id)
  let obs = node.observers.copy()
  node.observers.clear()
  for oid in obs {
    remove_source(self.nodes[oid], id)
  }
  node.recompute = None
  node.effect_run = None
  match self.pending.search(id) {
    Some(idx) => ignore(self.pending.remove(idx))
    None => ()
  }
}

///|
fn Runtime::notify_observers(self : Runtime, id : Int32) -> Unit {
  let observers = self.nodes[id].observers.copy()
  for oid in observers {
    let obs = self.nodes[oid]
    if obs.disposed {
      continue
    }
    match obs.kind {
      ComputedKind =>
        if !obs.stale {
          obs.stale = true
          self.notify_observers(oid)
        }
      EffectKind => self.schedule_effect(oid)
      SignalKind => ()
    }
  }
}

///|
fn Runtime::schedule_effect(self : Runtime, id : Int32) -> Unit {
  let node = self.nodes[id]
  if node.disposed || node.queued {
    return
  }
  node.queued = true
  self.pending.push(id)
}

///|
fn Runtime::maybe_flush(self : Runtime) -> Unit {
  if self.batching == 0 &&
    !self.flushing &&
    self.current < 0 &&
    self.pending.length() > 0 {
    self.flush_internal()
  }
}

///|
fn Runtime::signal_changed(self : Runtime, id : Int32) -> Unit {
  self.nodes[id].version += 1
  self.notify_observers(id)
  self.maybe_flush()
}

///|
fn Runtime::ensure_computed(
  self : Runtime,
  id : Int32,
) -> Unit raise ReactiveError {
  let node = self.nodes[id]
  if node.disposed {
    raise Disposed(id)
  }
  if node.evaluating {
    self.record_error(Cycle(id))
    raise Cycle(id)
  }
  if node.initialized && !node.stale {
    return
  }
  // Pull upstream computed values first so version checks see current data.
  let upstream = node.sources.copy()
  for sid in upstream {
    let sn = self.nodes[sid]
    if sn.disposed {
      continue
    }
    match sn.kind {
      ComputedKind => self.ensure_computed(sid)
      _ => ()
    }
  }
  let mut need = !node.initialized
  if !need {
    let mut i = 0
    while i < node.sources.length() {
      let sid = node.sources[i]
      if self.nodes[sid].version != node.source_versions[i] {
        need = true
        break
      }
      i += 1
    }
  }
  if !need {
    node.stale = false
    return
  }
  node.evaluating = true
  self.detach_sources(id)
  let prev = self.current
  self.current = id
  let result : Result[Bool, ReactiveError] = try {
    match node.recompute {
      Some(f) => Ok(f())
      None => Ok(false)
    }
  } catch {
    e => Err(e)
  }
  self.current = prev
  node.evaluating = false
  match result {
    Ok(changed) => {
      node.initialized = true
      node.stale = false
      if changed {
        node.version += 1
        self.notify_observers(id)
      }
    }
    Err(e) => {
      self.detach_sources(id)
      node.stale = true
      self.record_error(e)
      raise e
    }
  }
}

///|
fn Runtime::effect_should_run(self : Runtime, id : Int32) -> Bool {
  let node = self.nodes[id]
  if !node.initialized {
    return true
  }
  let sources = node.sources.copy()
  for sid in sources {
    let sn = self.nodes[sid]
    if sn.disposed {
      continue
    }
    match sn.kind {
      ComputedKind => {
        let result : Result[Unit, ReactiveError] = try {
          self.ensure_computed(sid)
          Ok(())
        } catch {
          e => Err(e)
        }
        match result {
          Ok(_) => ()
          Err(e) => {
            self.record_error(e)
            return false
          }
        }
      }
      _ => ()
    }
  }
  let mut i = 0
  while i < node.sources.length() {
    let sid = node.sources[i]
    if self.nodes[sid].version != node.source_versions[i] {
      return true
    }
    i += 1
  }
  false
}

///|
fn Runtime::run_effect(self : Runtime, id : Int32) -> Unit {
  let node = self.nodes[id]
  if node.disposed || node.running {
    return
  }
  node.running = true
  self.detach_sources(id)
  let prev = self.current
  self.current = id
  let result : Result[Unit, ReactiveError] = try {
    match node.effect_run {
      Some(f) => {
        f()
        Ok(())
      }
      None => Ok(())
    }
  } catch {
    e => Err(e)
  }
  self.current = prev
  node.running = false
  match result {
    Ok(_) => {
      node.initialized = true
      if node.disposed {
        self.detach_sources(id)
      }
    }
    Err(e) => {
      self.detach_sources(id)
      node.initialized = true
      self.record_error(e)
    }
  }
}

///|
fn Runtime::flush_internal(self : Runtime) -> Unit {
  if self.flushing {
    return
  }
  self.flushing = true
  let max_rounds = 256
  let mut rounds = 0
  while self.pending.length() > 0 && rounds < max_rounds {
    rounds += 1
    let wave = self.pending.copy()
    self.pending.clear()
    for eid in wave {
      let node = self.nodes[eid]
      if node.disposed {
        node.queued = false
        continue
      }
      let should_run = self.effect_should_run(eid)
      node.queued = false
      if should_run {
        self.run_effect(eid)
      }
    }
  }
  if self.pending.length() > 0 {
    let first = self.pending[0]
    let leftover = self.pending.copy()
    self.pending.clear()
    for eid in leftover {
      self.nodes[eid].queued = false
    }
    self.record_error(EffectLoop(first))
  }
  self.flushing = false
}
