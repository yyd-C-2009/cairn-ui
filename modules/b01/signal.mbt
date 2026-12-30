///|
/// A writable reactive cell. Reads inside a computed or effect are tracked as
/// dependencies; writes that compare equal are ignored and do not notify.
pub struct Signal[A] {
  rt : Runtime
  node : Int32
  mut value : A
}

///|
pub fn[A] Runtime::signal(self : Runtime, value : A) -> Signal[A] {
  let node = self.allocate(SignalKind)
  { rt: self, node, value, }
}

///|
pub fn[A] Signal::get(self : Signal[A]) -> A {
  self.rt.track_read(self.node)
  self.value
}

///|
pub fn[A : Eq] Signal::set(self : Signal[A], value : A) -> Unit {
  let rt = self.rt
  if rt.node_disposed(self.node) {
    return
  }
  if self.value == value {
    return
  }
  self.value = value
  rt.signal_changed(self.node)
}

///|
pub fn[A] Signal::dispose(self : Signal[A]) -> Unit {
  self.rt.dispose_node(self.node)
}

///|
pub fn[A] Signal::is_disposed(self : Signal[A]) -> Bool {
  self.rt.node_disposed(self.node)
}
