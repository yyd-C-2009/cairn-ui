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
  id : Int32
  mut parent : Int32
  base : Array[(String, TokenValue)]
  states : Array[(ControlVisualState, Array[(String, TokenValue)])]
}

///|
pub struct Theme {
  mut mode : ThemeMode
  priv nodes : Array[StyleNode]
  priv mut tokens : Map[String, TokenValue]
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
  { mode, nodes: [], tokens: theme_defaults(dark), }
}

///|
pub fn Theme::set_mode(self : Theme, mode : ThemeMode) -> Unit {
  self.mode = mode
  let dark = match mode {
    Dark => true
    Light => false
  }
  self.tokens = theme_defaults(dark)
}

///|
pub fn Theme::mode(self : Theme) -> ThemeMode {
  self.mode
}

///|
pub fn Theme::set_token(self : Theme, name : String, value : TokenValue) -> Unit {
  self.tokens.set(name, value)
}

///|
pub fn Theme::token(self : Theme, name : String) -> TokenValue? {
  self.tokens.get(name)
}

///|
fn Theme::find_node(self : Theme, id : Int32) -> StyleNode? {
  for n in self.nodes {
    if n.id == id {
      return Some(n)
    }
  }
  None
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
  if self.find_node(id) is Some(_) {
    return Err("duplicate style node id \{id}")
  }
  if parent != 0 && self.find_node(parent) is None {
    return Err("parent style node \{parent} does not exist")
  }
  self.nodes.push({
    id,
    parent,
    base: base.copy(),
    states: states.copy(),
  })
  Ok(())
}

///|
fn Theme::is_ancestor(self : Theme, candidate : Int32, node : Int32) -> Bool {
  let mut cur = node
  let mut steps = 0
  while cur != 0 && steps <= self.nodes.length() {
    if cur == candidate {
      return true
    }
    cur = match self.find_node(cur) {
      Some(n) => n.parent
      None => 0
    }
    steps = steps + 1
  }
  false
}

///|
pub fn Theme::set_parent(self : Theme, id : Int32, parent : Int32) -> Result[Unit, String] {
  let target = match self.find_node(id) {
    None => return Err("unknown style node \{id}")
    Some(n) => n
  }
  if parent != 0 {
    if self.find_node(parent) is None {
      return Err("unknown parent style node \{parent}")
    }
    if parent == id || self.is_ancestor(id, parent) {
      return Err("cycle detected: cannot parent \{id} under \{parent}")
    }
  }
  target.parent = parent
  Ok(())
}

///|
fn Theme::chain(self : Theme, id : Int32) -> Result[Array[StyleNode], String] {
  let chain : Array[StyleNode] = []
  let mut cur = id
  let mut steps = 0
  while cur != 0 {
    steps = steps + 1
    if steps > self.nodes.length() + 1 {
      return Err("cycle detected while resolving style \{id}")
    }
    match self.find_node(cur) {
      None => return Err("unknown style node \{cur}")
      Some(n) => {
        chain.push(n)
        cur = n.parent
      }
    }
  }
  let ordered : Array[StyleNode] = []
  let mut i = chain.length() - 1
  while i >= 0 {
    ordered.push(chain[i])
    i = i - 1
  }
  Ok(ordered)
}

///|
fn theme_get_color(map : Map[String, TokenValue], key : String, fallback : UInt32) -> (UInt32, Bool) {
  match map.get(key) {
    Some(Color(c)) => (c, false)
    Some(_) | None => (fallback, true)
  }
}

///|
fn theme_get_number(map : Map[String, TokenValue], key : String, fallback : Double) -> (Double, Bool) {
  match map.get(key) {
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
pub fn Theme::resolve(
  self : Theme,
  node_id : Int32,
  state : ControlVisualState,
) -> Result[ResolvedStyle, String] {
  let chain = match self.chain(node_id) {
    Err(e) => return Err(e)
    Ok(c) => c
  }
  let effective : Map[String, TokenValue] = Map([])
  let names = [
    "color.background", "color.surface", "color.primary", "color.text",
    "color.border", "color.disabled", "color.hover", "font.size",
    "border.width", "radius", "padding", "gap",
  ]
  for name in names {
    match self.tokens.get(name) {
      Some(v) => effective.set(name, v)
      None => ()
    }
  }
  for node in chain {
    for (name, value) in node.base {
      effective.set(name, value)
    }
    for (st, overrides) in node.states {
      if st == state {
        for (name, value) in overrides {
          effective.set(name, value)
        }
      }
    }
  }
  let missing : Array[String] = []
  let fallbacks : Array[String] = []
  let (color, miss_color) = theme_get_color(effective, "color.text", 0xFF000000U)
  if miss_color {
    missing.push("color.text")
    fallbacks.push("color.text")
  }
  let (background, miss_bg) = theme_get_color(effective, "color.background", 0xFFFFFFFFU)
  if miss_bg {
    missing.push("color.background")
    fallbacks.push("color.background")
  }
  let (border_color, miss_border) = theme_get_color(effective, "color.border", 0xFF808080U)
  if miss_border {
    missing.push("color.border")
    fallbacks.push("color.border")
  }
  let (font_size, miss_font) = theme_get_number(effective, "font.size", 16.0)
  if miss_font {
    missing.push("font.size")
    fallbacks.push("font.size")
  }
  let (border_width, miss_bw) = theme_get_number(effective, "border.width", 1.0)
  if miss_bw {
    missing.push("border.width")
    fallbacks.push("border.width")
  }
  let (radius, miss_radius) = theme_get_number(effective, "radius", 0.0)
  if miss_radius {
    missing.push("radius")
    fallbacks.push("radius")
  }
  let (padding, miss_pad) = theme_get_number(effective, "padding", 0.0)
  if miss_pad {
    missing.push("padding")
    fallbacks.push("padding")
  }
  let (gap, miss_gap) = theme_get_number(effective, "gap", 0.0)
  if miss_gap {
    missing.push("gap")
    fallbacks.push("gap")
  }
  Ok({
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
  })
}

///|
pub fn theme_diff(old : ResolvedStyle, updated : ResolvedStyle) -> Invalidation {
  if old.font_size != updated.font_size || old.padding != updated.padding ||
    old.gap != updated.gap || old.border_width != updated.border_width {
    return Relayout
  }
  if old.color != updated.color || old.background != updated.background ||
    old.border_color != updated.border_color || old.radius != updated.radius {
    return RepaintOnly
  }
  None
}
