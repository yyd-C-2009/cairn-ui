///|
/// A tracked side-effect. It runs once when created, then reruns once per
/// flush only if one of its currently tracked sources changed version.
pub struct Effect {
  rt : Runtime
  node : Int32
}

///|
pub fn Runtime::effect(
  self : Runtime,
  run : () -> Unit raise ReactiveError,
) -> Effect {
  let id = self.allocate(EffectKind)
  self.nodes[id].effect_run = Some(run)
  self.run_effect(id)
  self.maybe_flush()
  { rt: self, node: id, }
}

///|
pub fn Effect::dispose(self : Effect) -> Unit {
  self.rt.dispose_node(self.node)
}

///|
pub fn Effect::is_disposed(self : Effect) -> Bool {
  self.rt.node_disposed(self.node)
}
