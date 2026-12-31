// C07 theme system: token tables, style inheritance, control-state overrides,
// local overrides, missing-token fallbacks, cycle detection, light/dark modes
// and repaint vs relayout invalidation classification.

///|
#derive(Eq, Debug)
pub(all) enum ThemeMode {
  Light
  Dark
}

///|
#derive(Eq, Debug)
pub(all) enum ControlVisualState {
  Normal
  Hover
  Pressed
  Focused
  Disabled
  Checked
}

///|
#derive(Eq, Debug)
pub(all) enum TokenValue {
  Color(UInt32)
  Number(Double)
  Text(String)
  Bool(Bool)
}

///|
#derive(Eq, Debug)
pub(all) enum Invalidation {
  None
  RepaintOnly
  Relayout
}

///|
pub(all) struct ResolvedStyle {
  node_id : Int32
  state : ControlVisualState
  mode : ThemeMode
  color : UInt32
  background : UInt32
  border_color : UInt32
  border_width : Double
  radius : Double
  font_size : Double
  padding : Double
  gap : Double
  missing_tokens : Array[String]
  fallback_tokens : Array[String]
}

///|
priv struct StyleNode {
  mut parent : Int32
  base : Array[(String, TokenValue)]
  states : Array[(ControlVisualState, Array[(String, TokenValue)])]
}

///|
pub struct Theme {
  mut mode : ThemeMode
  priv nodes : Array[StyleNode]
  priv index : Map[Int32, Int32]
  priv visit_marks : Array[Int32]
  priv mut visit_stamp : Int32
  priv mut tokens : Map[String, TokenValue]
  priv mut revision : Int32
  priv mut cache_revision : Int32
  priv cache : Map[(Int32, Int32), Array[TokenValue?]]
  priv mut chain_visits : Int32
  priv mut cache_hits : Int32
  priv mut cache_misses : Int32
}

///|
fn theme_defaults(dark : Bool) -> Map[String, TokenValue] {
  let m : Map[String, TokenValue] = Map([])
  if dark {
    m.set("color.background", Color(0xFF101418U))
    m.set("color.surface", Color(0xFF1A2028U))
    m.set("color.primary", Color(0xFF5B9DFFU))
    m.set("color.text", Color(0xFFE6EDF3U))
    m.set("color.border", Color(0xFF30363DU))
    m.set("color.disabled", Color(0xFF6E7681U))
    m.set("color.hover", Color(0xFF222B36U))
  } else {
    m.set("color.background", Color(0xFFFFFFFFU))
    m.set("color.surface", Color(0xFFF4F6F8U))
    m.set("color.primary", Color(0xFF2563EBU))
    m.set("color.text", Color(0xFF1F2937U))
    m.set("color.border", Color(0xFFD1D5DBU))
    m.set("color.disabled", Color(0xFF9CA3AFU))
    m.set("color.hover", Color(0xFFE5E7EBU))
  }
  m.set("color.on_primary", Color(0xFFFFFFFFU))
  m.set("font.size", Number(16.0))
  m.set("border.width", Number(1.0))
  m.set("radius", Number(4.0))
  m.set("padding", Number(8.0))
  m.set("gap", Number(8.0))
  m
}

///|
pub fn Theme::new(mode : ThemeMode) -> Theme {
  let dark = match mode {
    Dark => true
    Light => false
  }
  {
    mode,
    nodes: [],
    index: Map([]),
    visit_marks: [],
    visit_stamp: 0,
    tokens: theme_defaults(dark),
    revision: 0,
    cache_revision: 0,
    cache: Map([]),
    chain_visits: 0,
    cache_hits: 0,
    cache_misses: 0,
  }
}

///|
pub fn Theme::set_mode(self : Theme, mode : ThemeMode) -> Unit {
  self.mode = mode
  let dark = match mode {
    Dark => true
    Light => false
  }
  self.tokens = theme_defaults(dark)
  self.bump_revision()
}

///|
pub fn Theme::mode(self : Theme) -> ThemeMode {
  self.mode
}

///|
pub fn Theme::set_token(
  self : Theme,
  name : String,
  value : TokenValue,
) -> Unit {
  self.tokens.set(name, value)
  self.bump_revision()
}

///|
pub fn Theme::token(self : Theme, name : String) -> TokenValue? {
  self.tokens.get(name)
}

///|
fn Theme::node_index(self : Theme, id : Int32) -> Int32? {
  self.index.get(id)
}

///|
fn Theme::bump_revision(self : Theme) -> Unit {
  if self.revision == 2147483647 {
    self.revision = 0
    self.cache.clear()
    self.cache_revision = 0
  } else {
    self.revision = self.revision + 1
  }
}

///|
fn Theme::ensure_cache_epoch(self : Theme) -> Unit {
  if self.cache_revision != self.revision {
    self.cache.clear()
    self.cache_revision = self.revision
  }
}

///|
fn Theme::new_visit_stamp(self : Theme) -> Int32 {
  if self.visit_stamp == 2147483647 {
    let mut i = 0
    while i < self.visit_marks.length() {
      self.visit_marks[i] = 0
      i = i + 1
    }
    self.visit_stamp = 1
  } else {
    self.visit_stamp = self.visit_stamp + 1
  }
  self.visit_stamp
}

///|
pub fn Theme::add_node(
  self : Theme,
  id : Int32,
  parent : Int32,
  base : Array[(String, TokenValue)],
  states : Array[(ControlVisualState, Array[(String, TokenValue)])],
) -> Result[Unit, String] {
  if id <= 0 {
    return Err("style node id must be positive")
  }
  if self.index.contains(id) {
    return Err("duplicate style node id \{id}")
  }
  if parent != 0 && !self.index.contains(parent) {
    return Err("parent style node \{parent} does not exist")
  }
  let index = self.nodes.length()
  self.nodes.push({ parent, base: base.copy(), states: states.copy(), })
  self.index.set(id, index)
  self.visit_marks.push(0)
  self.bump_revision()
  Ok(())
}

///|
fn Theme::is_ancestor(self : Theme, candidate : Int32, node : Int32) -> Bool {
  let stamp = self.new_visit_stamp()
  let mut cur = node
  while cur != 0 {
    if cur == candidate {
      return true
    }
    match self.node_index(cur) {
      None => return false
      Some(idx) => {
        if self.visit_marks[idx] == stamp {
          return false
        }
        self.visit_marks[idx] = stamp
        self.chain_visits = self.chain_visits + 1
        cur = self.nodes[idx].parent
      }
    }
  }
  false
}

///|
pub fn Theme::set_parent(
  self : Theme,
  id : Int32,
  parent : Int32,
) -> Result[Unit, String] {
  let target_idx = match self.node_index(id) {
    None => return Err("unknown style node \{id}")
    Some(i) => i
  }
  if parent != 0 {
    if self.node_index(parent) is None {
      return Err("unknown parent style node \{parent}")
    }
    if parent == id || self.is_ancestor(id, parent) {
      return Err("cycle detected: cannot parent \{id} under \{parent}")
    }
  }
  let target = self.nodes[target_idx]
  target.parent = parent
  self.bump_revision()
  Ok(())
}

///|
fn theme_state_code(state : ControlVisualState) -> Int32 {
  match state {
    Normal => 0
    Hover => 1
    Pressed => 2
    Focused => 3
    Disabled => 4
    Checked => 5
  }
}

///|
fn theme_token_names() -> Array[String] {
  [
    "color.background", "color.surface", "color.primary", "color.text", "color.border",
    "color.disabled", "color.hover", "font.size", "border.width", "radius", "padding",
    "gap",
  ]
}

///|
fn theme_token_slot(name : String) -> Int32 {
  match name {
    "color.background" => 0
    "color.surface" => 1
    "color.primary" => 2
    "color.text" => 3
    "color.border" => 4
    "color.disabled" => 5
    "color.hover" => 6
    "font.size" => 7
    "border.width" => 8
    "radius" => 9
    "padding" => 10
    "gap" => 11
    _ => -1
  }
}

///|
fn theme_apply_token(
  effective : Array[TokenValue?],
  name : String,
  value : TokenValue,
) -> Unit {
  let slot = theme_token_slot(name)
  if slot >= 0 {
    effective[slot] = Some(value)
  }
}

///|
fn Theme::token_snapshot(self : Theme) -> Array[TokenValue?] {
  let values : Array[TokenValue?] = []
  for name in theme_token_names() {
    values.push(self.tokens.get(name))
  }
  values
}

///|
fn theme_get_color(
  effective : Array[TokenValue?],
  slot : Int32,
  fallback : UInt32,
) -> (UInt32, Bool) {
  match effective[slot] {
    Some(Color(c)) => (c, false)
    Some(_) | None => (fallback, true)
  }
}

///|
fn theme_get_number(
  effective : Array[TokenValue?],
  slot : Int32,
  fallback : Double,
) -> (Double, Bool) {
  match effective[slot] {
    Some(Number(v)) =>
      if @c.r3_is_finite(v) {
        (v, false)
      } else {
        (fallback, true)
      }
    Some(_) | None => (fallback, true)
  }
}

///|
fn Theme::build_resolved(
  self : Theme,
  node_id : Int32,
  state : ControlVisualState,
  effective : Array[TokenValue?],
) -> ResolvedStyle {
  let missing : Array[String] = []
  let fallbacks : Array[String] = []
  let (color, miss_color) = theme_get_color(effective, 3, 0xFF000000U)
  if miss_color {
    missing.push("color.text")
    fallbacks.push("color.text")
  }
  let (background, miss_bg) = theme_get_color(effective, 0, 0xFFFFFFFFU)
  if miss_bg {
    missing.push("color.background")
    fallbacks.push("color.background")
  }
  let (border_color, miss_border) = theme_get_color(effective, 4, 0xFF808080U)
  if miss_border {
    missing.push("color.border")
    fallbacks.push("color.border")
  }
  let (font_size, miss_font) = theme_get_number(effective, 7, 16.0)
  if miss_font {
    missing.push("font.size")
    fallbacks.push("font.size")
  }
  let (border_width, miss_bw) = theme_get_number(effective, 8, 1.0)
  if miss_bw {
    missing.push("border.width")
    fallbacks.push("border.width")
  }
  let (radius, miss_radius) = theme_get_number(effective, 9, 0.0)
  if miss_radius {
    missing.push("radius")
    fallbacks.push("radius")
  }
  let (padding, miss_pad) = theme_get_number(effective, 10, 0.0)
  if miss_pad {
    missing.push("padding")
    fallbacks.push("padding")
  }
  let (gap, miss_gap) = theme_get_number(effective, 11, 0.0)
  if miss_gap {
    missing.push("gap")
    fallbacks.push("gap")
  }
  {
    node_id,
    state,
    mode: self.mode,
    color,
    background,
    border_color,
    border_width,
    radius,
    font_size,
    padding,
    gap,
    missing_tokens: missing,
    fallback_tokens: fallbacks,
  }
}

///|
pub fn Theme::resolve(
  self : Theme,
  node_id : Int32,
  state : ControlVisualState,
) -> Result[ResolvedStyle, String] {
  self.ensure_cache_epoch()
  let state_code = theme_state_code(state)
  let target_idx = match self.node_index(node_id) {
    None => return Err("unknown style node \{node_id}")
    Some(i) => i
  }
  if self.cache.get((target_idx, state_code)) is Some(effective) {
    self.cache_hits = self.cache_hits + 1
    return Ok(self.build_resolved(node_id, state, effective))
  }
  self.cache_misses = self.cache_misses + 1
  let stamp = self.new_visit_stamp()
  let pending : Array[Int32] = []
  let mut parent_effective : Array[TokenValue?]? = None
  let mut cur_idx = target_idx
  let mut first = true
  while true {
    if self.visit_marks[cur_idx] == stamp {
      return Err("cycle detected while resolving style \{node_id}")
    }
    self.visit_marks[cur_idx] = stamp
    self.chain_visits = self.chain_visits + 1
    if !first {
      match self.cache.get((cur_idx, state_code)) {
        Some(effective) => {
          self.cache_hits = self.cache_hits + 1
          parent_effective = Some(effective)
          break
        }
        None => self.cache_misses = self.cache_misses + 1
      }
    }
    pending.push(cur_idx)
    let parent_id = self.nodes[cur_idx].parent
    if parent_id == 0 {
      break
    }
    let pidx = match self.node_index(parent_id) {
      Some(i) => i
      None => return Err("unknown style node \{parent_id}")
    }
    cur_idx = pidx
    first = false
  }
  let working : Array[TokenValue?] = match parent_effective {
    Some(effective) => effective.copy()
    None => self.token_snapshot()
  }
  let mut pos = pending.length() - 1
  while pos >= 0 {
    let nidx = pending[pos]
    let node = self.nodes[nidx]
    for (name, value) in node.base {
      theme_apply_token(working, name, value)
    }
    for (st, overrides) in node.states {
      if st == state {
        for (name, value) in overrides {
          theme_apply_token(working, name, value)
        }
      }
    }
    self.cache.set((nidx, state_code), working.copy())
    pos = pos - 1
  }
  Ok(self.build_resolved(node_id, state, working))
}

///|
pub fn theme_diff(old : ResolvedStyle, updated : ResolvedStyle) -> Invalidation {
  if old.font_size != updated.font_size ||
    old.padding != updated.padding ||
    old.gap != updated.gap ||
    old.border_width != updated.border_width {
    return Relayout
  }
  if old.color != updated.color ||
    old.background != updated.background ||
    old.border_color != updated.border_color ||
    old.radius != updated.radius {
    return RepaintOnly
  }
  None
}
