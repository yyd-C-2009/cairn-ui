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
  mut pending_pos : Int32
  // Adjacency arrays use -1 tombstones so insertion order is preserved.
  // `source_observer_pos[i]` is the reverse index of this edge in the
  // source node's `observers` array; `observer_source_pos[j]` is the reverse
  // index in the observer node's `sources` array.
  sources : Array[Int32]
  source_versions : Array[Int32]
  source_observer_pos : Array[Int32]
  source_prev_by : Array[Int32]
  source_prev_serial : Array[Int32]
  source_prev_pos : Array[Int32]
  mut source_dead : Int32
  observers : Array[Int32]
  observer_source_pos : Array[Int32]
  mut observer_dead : Int32
  // Version-stamped dependency dedup during one evaluation.
  mut eval_serial : Int32
  mut seen_by : Int32
  mut seen_serial : Int32
  mut seen_pos : Int32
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
    let srcs = n.sources
    let mut s = 0
    while s < srcs.length() {
      if srcs[s] >= 0 {
        subscriptions += 1
      }
      s += 1
    }
    i += 1
  }
  let mut pending_live = 0
  let mut j = 0
  while j < self.pending.length() {
    let pid = self.pending[j]
    if pid >= 0 && !nodes[pid].disposed {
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
    pending_pos: -1,
    sources: [],
    source_versions: [],
    source_observer_pos: [],
    source_prev_by: [],
    source_prev_serial: [],
    source_prev_pos: [],
    source_dead: 0,
    observers: [],
    observer_source_pos: [],
    observer_dead: 0,
    eval_serial: 0,
    seen_by: -1,
    seen_serial: 0,
    seen_pos: -1,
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
const TOMBSTONE : Int32 = -1

///|
const NO_PREV_STAMP : Int32 = -2

///|
/// Private operation counters used by whitebox scale tests to verify O(E)
/// edge maintenance and O(affected V + E) invalidation with amortized
/// compaction work. They do not affect public behavior.
const P_READS : Int32 = 0

///|
const P_DUPLICATE_READS : Int32 = 1

///|
const P_EDGE_ADDS : Int32 = 2

///|
const P_EDGE_REMOVALS : Int32 = 3

///|
const P_REVERSE_REMOVALS : Int32 = 4

///|
const P_NOTIFY_NODES : Int32 = 5

///|
const P_NOTIFY_SLOTS : Int32 = 6

///|
const P_ENSURE_FRAMES : Int32 = 7

///|
const P_ENSURE_UPSTREAM_SLOTS : Int32 = 8

///|
const P_ENSURE_VERSION_CHECKS : Int32 = 9

///|
const P_EFFECT_SOURCE_CHECKS : Int32 = 10

///|
const P_COMPACTION_CALLS : Int32 = 11

///|
const P_COMPACTION_SLOTS : Int32 = 12

///|
const P_COUNT : Int32 = 13

///|
let probe : Array[Int64] = Array::make(P_COUNT, 0L)

///|
/// Compact dead slots out of a node's `sources` adjacency array while
/// preserving the insertion order of live edges. Reverse positions stored in
/// each source's `observers` array are updated in the same pass.
fn Runtime::compact_sources(self : Runtime, id : Int32) -> Unit {
  let node = self.nodes[id]
  let srcs = node.sources
  let vers = node.source_versions
  let spos = node.source_observer_pos
  let pby = node.source_prev_by
  let pser = node.source_prev_serial
  let ppos = node.source_prev_pos
  let n = srcs.length()
  probe[P_COMPACTION_CALLS] += 1
  probe[P_COMPACTION_SLOTS] += n.to_int64()
  let mut read = 0
  let mut write = 0
  while read < n {
    let sid = srcs[read]
    if sid >= 0 {
      let j = spos[read]
      if write != read {
        srcs[write] = sid
        vers[write] = vers[read]
        spos[write] = j
        pby[write] = pby[read]
        pser[write] = pser[read]
        ppos[write] = ppos[read]
      }
      let source = self.nodes[sid]
      if j >= 0 && j < source.observers.length() && source.observers[j] == id {
        source.observer_source_pos[j] = write
      }
      write += 1
    }
    read += 1
  }
  if write < n {
    srcs.truncate(write)
    vers.truncate(write)
    spos.truncate(write)
    pby.truncate(write)
    pser.truncate(write)
    ppos.truncate(write)
  }
  node.source_dead = 0
}

///|
/// Compact dead slots out of a node's `observers` adjacency array while
/// preserving the insertion order of live observers.
fn Runtime::compact_observers(self : Runtime, id : Int32) -> Unit {
  let node = self.nodes[id]
  let obs = node.observers
  let opos = node.observer_source_pos
  let n = obs.length()
  probe[P_COMPACTION_CALLS] += 1
  probe[P_COMPACTION_SLOTS] += n.to_int64()
  let mut read = 0
  let mut write = 0
  while read < n {
    let oid = obs[read]
    if oid >= 0 {
      let i = opos[read]
      if write != read {
        obs[write] = oid
        opos[write] = i
      }
      let observer = self.nodes[oid]
      if i >= 0 && i < observer.sources.length() && observer.sources[i] == id {
        observer.source_observer_pos[i] = write
      }
      write += 1
    }
    read += 1
  }
  if write < n {
    obs.truncate(write)
    opos.truncate(write)
  }
  node.observer_dead = 0
}

///|
/// Restore per-source dedup stamps saved when this node first read a source
/// during its active evaluation. Nested evaluations restore the outer
/// evaluation's stamps so outer repeated reads still deduplicate in O(1).
fn Runtime::restore_source_stamps(self : Runtime, id : Int32) -> Unit {
  let node = self.nodes[id]
  let srcs = node.sources
  let pby = node.source_prev_by
  let pser = node.source_prev_serial
  let ppos = node.source_prev_pos
  let mut i = 0
  while i < srcs.length() {
    let sid = srcs[i]
    if sid >= 0 && pby[i] != NO_PREV_STAMP {
      let source = self.nodes[sid]
      source.seen_by = pby[i]
      source.seen_serial = pser[i]
      source.seen_pos = ppos[i]
      pby[i] = NO_PREV_STAMP
      pser[i] = 0
      ppos[i] = -1
    }
    i += 1
  }
}

///|
fn Runtime::begin_tracking(self : Runtime, id : Int32) -> Unit {
  self.nodes[id].eval_serial += 1
}

///|
/// Record a dependency edge in expected O(1). Duplicate reads by the same
/// active evaluation are recognized by a version stamp stored on the source
/// instead of linearly scanning `observer.sources`.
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
  probe[P_READS] += 1
  let version = source_node.version
  if source_node.seen_by == cur &&
    source_node.seen_serial == observer.eval_serial {
    let idx = source_node.seen_pos
    if idx >= 0 &&
      idx < observer.sources.length() &&
      observer.sources[idx] == source {
      observer.source_versions[idx] = version
      probe[P_DUPLICATE_READS] += 1
      return
    }
  }
  probe[P_EDGE_ADDS] += 1
  let i = observer.sources.length()
  let j = source_node.observers.length()
  observer.sources.push(source)
  observer.source_versions.push(version)
  observer.source_observer_pos.push(j)
  observer.source_prev_by.push(source_node.seen_by)
  observer.source_prev_serial.push(source_node.seen_serial)
  observer.source_prev_pos.push(source_node.seen_pos)
  source_node.observers.push(cur)
  source_node.observer_source_pos.push(i)
  source_node.seen_by = cur
  source_node.seen_serial = observer.eval_serial
  source_node.seen_pos = i
}

///|
/// Remove every outgoing dependency edge of `id` in O(degree), using reverse
/// position indices on the source side and tombstones plus amortized batch
/// compaction to preserve order.
fn Runtime::detach_sources(self : Runtime, id : Int32) -> Unit {
  let node = self.nodes[id]
  self.restore_source_stamps(id)
  let srcs = node.sources
  let spos = node.source_observer_pos
  let mut i = 0
  while i < srcs.length() {
    let sid = srcs[i]
    if sid >= 0 {
      let j = spos[i]
      let source = self.nodes[sid]
      if j >= 0 && j < source.observers.length() && source.observers[j] == id {
        source.observers[j] = TOMBSTONE
        source.observer_source_pos[j] = TOMBSTONE
        source.observer_dead += 1
        probe[P_EDGE_REMOVALS] += 1
        probe[P_REVERSE_REMOVALS] += 1
        let live = source.observers.length() - source.observer_dead
        if source.observer_dead > live {
          self.compact_observers(sid)
        }
      }
    }
    i += 1
  }
  node.sources.clear()
  node.source_versions.clear()
  node.source_observer_pos.clear()
  node.source_prev_by.clear()
  node.source_prev_serial.clear()
  node.source_prev_pos.clear()
  node.source_dead = 0
}

///|
fn Runtime::dispose_node(self : Runtime, id : Int32) -> Unit {
  let node = self.nodes[id]
  if node.disposed {
    return
  }
  let pending_pos = node.pending_pos
  node.pending_pos = -1
  node.disposed = true
  node.queued = false
  node.stale = false
  node.evaluating = false
  self.detach_sources(id)

  // Remove incoming edges in O(degree) using reverse positions.
  let obs = node.observers
  let opos = node.observer_source_pos
  let mut j = 0
  while j < obs.length() {
    let oid = obs[j]
    if oid >= 0 {
      let observer = self.nodes[oid]
      let i = opos[j]
      if i >= 0 && i < observer.sources.length() && observer.sources[i] == id {
        observer.sources[i] = TOMBSTONE
        observer.source_versions[i] = 0
        observer.source_observer_pos[i] = TOMBSTONE
        observer.source_prev_by[i] = NO_PREV_STAMP
        observer.source_prev_serial[i] = 0
        observer.source_prev_pos[i] = -1
        observer.source_dead += 1
        probe[P_EDGE_REMOVALS] += 1
        probe[P_REVERSE_REMOVALS] += 1
        let live = observer.sources.length() - observer.source_dead
        if observer.source_dead > live {
          self.compact_sources(oid)
        }
      }
    }
    j += 1
  }
  obs.clear()
  opos.clear()
  node.observer_dead = 0

  node.recompute = None
  node.effect_run = None
  if pending_pos >= 0 &&
    pending_pos < self.pending.length() &&
    self.pending[pending_pos] == id {
    self.pending[pending_pos] = TOMBSTONE
  }
}

///|
/// Propagate invalidation with an explicit DFS stack that exactly reproduces
/// the original recursive pre-order: when an unstale computed observer is met,
/// mark it stale and descend into its observers immediately before resuming
/// the parent's remaining observer entries.
fn Runtime::notify_observers(self : Runtime, id : Int32) -> Unit {
  let stack_ids : Array[Int32] = []
  let stack_pos : Array[Int32] = []
  stack_ids.push(id)
  stack_pos.push(0)
  probe[P_NOTIFY_NODES] += 1
  while stack_ids.length() > 0 {
    let top = stack_ids.length() - 1
    let nid = stack_ids[top]
    let node = self.nodes[nid]
    let obs = node.observers
    let mut idx = stack_pos[top]
    let mut descended = false
    while idx < obs.length() {
      probe[P_NOTIFY_SLOTS] += 1
      let oid = obs[idx]
      idx += 1
      if oid < 0 {
        continue
      }
      let ob = self.nodes[oid]
      if ob.disposed {
        continue
      }
      match ob.kind {
        ComputedKind =>
          if !ob.stale {
            ob.stale = true
            stack_pos[top] = idx
            stack_ids.push(oid)
            stack_pos.push(0)
            probe[P_NOTIFY_NODES] += 1
            descended = true
            break
          }
        EffectKind => self.schedule_effect(oid)
        SignalKind => ()
      }
    }
    if !descended {
      ignore(stack_ids.pop())
      ignore(stack_pos.pop())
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
  node.pending_pos = self.pending.length()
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
priv struct EnsureFrame {
  id : Int32
  mut next : Int32
  upstream : Array[Int32]
}

///|
fn Runtime::push_ensure_frame(
  self : Runtime,
  id : Int32,
  stack : Array[EnsureFrame],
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
  let upstream : Array[Int32] = []
  let srcs = node.sources
  let mut i = 0
  while i < srcs.length() {
    probe[P_ENSURE_UPSTREAM_SLOTS] += 1
    let sid = srcs[i]
    if sid >= 0 {
      upstream.push(sid)
    }
    i += 1
  }
  probe[P_ENSURE_FRAMES] += 1
  stack.push({ id, next: 0, upstream, })
}

///|
/// Ensure a computed value is fresh. Upstream computed values are pulled with
/// an explicit frame stack (preserving the original depth-first source order)
/// so a long dependency chain cannot overflow the call stack.
fn Runtime::ensure_computed(
  self : Runtime,
  id : Int32,
) -> Unit raise ReactiveError {
  let stack : Array[EnsureFrame] = []
  self.push_ensure_frame(id, stack)
  while stack.length() > 0 {
    let top = stack.length() - 1
    let frame = stack[top]
    if frame.next < frame.upstream.length() {
      let sid = frame.upstream[frame.next]
      frame.next += 1
      let sn = self.nodes[sid]
      if sn.disposed {
        continue
      }
      match sn.kind {
        ComputedKind => self.push_ensure_frame(sid, stack)
        _ => ()
      }
      continue
    }
    let fid = frame.id
    ignore(stack.pop())
    let node = self.nodes[fid]
    let mut need = !node.initialized
    if !need {
      let srcs = node.sources
      let vers = node.source_versions
      let mut i = 0
      while i < srcs.length() {
        probe[P_ENSURE_VERSION_CHECKS] += 1
        let sid = srcs[i]
        if sid >= 0 {
          if self.nodes[sid].version != vers[i] {
            need = true
            break
          }
        }
        i += 1
      }
    }
    if !need {
      node.stale = false
      continue
    }
    node.evaluating = true
    self.detach_sources(fid)
    self.begin_tracking(fid)
    let prev = self.current
    self.current = fid
    let result : Result[Bool, ReactiveError] = try {
      match node.recompute {
        Some(f) => Ok(f())
        None => Ok(false)
      }
    } catch {
      e => Err(e)
    }
    self.current = prev
    self.restore_source_stamps(fid)
    node.evaluating = false
    match result {
      Ok(changed) => {
        node.initialized = true
        node.stale = false
        if changed {
          node.version += 1
          self.notify_observers(fid)
        }
      }
      Err(e) => {
        self.detach_sources(fid)
        node.stale = true
        self.record_error(e)
        raise e
      }
    }
  }
}

///|
fn Runtime::effect_should_run(self : Runtime, id : Int32) -> Bool {
  let node = self.nodes[id]
  if !node.initialized {
    return true
  }
  let sources : Array[Int32] = []
  let mut k = 0
  while k < node.sources.length() {
    probe[P_EFFECT_SOURCE_CHECKS] += 1
    let sid = node.sources[k]
    if sid >= 0 {
      sources.push(sid)
    }
    k += 1
  }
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
  let srcs = node.sources
  let vers = node.source_versions
  let mut i = 0
  while i < srcs.length() {
    probe[P_EFFECT_SOURCE_CHECKS] += 1
    let sid = srcs[i]
    if sid >= 0 {
      if self.nodes[sid].version != vers[i] {
        return true
      }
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
  self.begin_tracking(id)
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
  self.restore_source_stamps(id)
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
      if eid < 0 {
        continue
      }
      let node = self.nodes[eid]
      if node.disposed {
        node.queued = false
        node.pending_pos = -1
        continue
      }
      node.pending_pos = -1
      let should_run = self.effect_should_run(eid)
      node.queued = false
      if should_run {
        self.run_effect(eid)
      }
    }
  }
  if self.pending.length() > 0 {
    let leftover = self.pending.copy()
    self.pending.clear()
    let mut first = TOMBSTONE
    for eid in leftover {
      if eid >= 0 {
        if first < 0 {
          first = eid
        }
        let node = self.nodes[eid]
        node.queued = false
        node.pending_pos = -1
      }
    }
    if first >= 0 {
      self.record_error(EffectLoop(first))
    }
  }
  self.flushing = false
}
