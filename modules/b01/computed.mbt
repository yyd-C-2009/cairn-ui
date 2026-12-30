///|
/// A lazily evaluated, cached derived value. It recomputes only when read
/// while stale and a tracked source version actually changed; equality of the
/// previous and next values suppresses downstream notifications.
pub struct Computed[A] {
  rt : Runtime
  node : Int32
  mut compute : (() -> A raise ReactiveError)?
  mut value : A?
}

///|
pub fn[A : Eq] Runtime::computed(
  self : Runtime,
  compute : () -> A raise ReactiveError,
) -> Computed[A] {
  let id = self.allocate(ComputedKind)
  let c : Computed[A] = {
    rt: self,
    node: id,
    compute: Some(compute),
    value: None,
  }
  let recompute : () -> Bool raise ReactiveError = () => {
    let old = c.value
    let next = match c.compute {
      Some(f) => f()
      None => raise Disposed(id)
    }
    let changed = match old {
      None => true
      Some(prev) => prev != next
    }
    c.value = Some(next)
    changed
  }
  self.nodes[id].recompute = Some(recompute)
  c
}

///|
pub fn[A] Computed::get(self : Computed[A]) -> A raise ReactiveError {
  let rt = self.rt
  let id = self.node
  if rt.node_disposed(id) {
    match self.value {
      Some(v) => return v
      None => raise Disposed(id)
    }
  }
  rt.ensure_computed(id)
  rt.track_read(id)
  rt.maybe_flush()
  match self.value {
    Some(v) => v
    None => raise Disposed(id)
  }
}

///|
pub fn[A] Computed::dispose(self : Computed[A]) -> Unit {
  self.compute = None
  self.rt.dispose_node(self.node)
}

///|
pub fn[A] Computed::is_disposed(self : Computed[A]) -> Bool {
  self.rt.node_disposed(self.node)
}
