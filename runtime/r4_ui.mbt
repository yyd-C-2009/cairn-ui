// R4.2 wiring: theme resolution -> controls, batch containers (Row/Column/
// Stack/Grid) -> layout tree mapping, input dispatcher routing, reactive
// control state and theme_diff driven repaint/relayout invalidation.

///|
pub(all) struct R4LayoutReport {
  recomputed_nodes : Int32
  reused_nodes : Int32
  total_nodes : Int32
  repainted_controls : Int32
  containers_recomputed : Int32
  width : Double
  height : Double
}

///|
pub(all) struct R4ThemeReport {
  invalidation : String
  relayout_required : Bool
  repainted_controls : Int32
  relayout_triggered : Bool
}

///|
#warnings("-pub_struct_all_private")
priv struct R4UiEntry {
  id : Int32
  kind : @controls.ControlKind
  label : String
  min : Double
  max : Double
  step : Double
  value : Double
  checked : Bool
  disabled : Bool
  theme_node : Int32
  panel : Int32
  parent : Int32
  z : Int32
  control : @controls.Control
  bounds : @c.Rect
  pref_w : Double
  pref_h : Double
  resolved : @theme.ResolvedStyle
  snapshot : @c.ThemeSnapshot
  state : @theme.ControlVisualState
  active : Bool
  layout_node : @c.NodeId
}

///|
priv struct R4UiPanel {
  id : Int32
  kind : @containers.ContainerKind
  gap : Double
  padding : Double
  columns : Int32
  children : Array[Int32]
  layout_node : @c.NodeId
  content_w : Double
  content_h : Double
  placed : Map[Int32, @c.Rect]
  overflow_x : Bool
  overflow_y : Bool
}

///|
pub struct R4UiSurface {
  priv theme : @theme.Theme
  priv reactive_rt : @reactive.Runtime
  priv clicks : @reactive.Signal[Int32]
  priv checked_sig : @reactive.Signal[Bool]
  priv slider_sig : @reactive.Signal[Int32]
  priv measure : &@c.Measure
  priv entries : Array[R4UiEntry]
  priv index_of : Map[Int32, Int32]
  priv panels : Array[R4UiPanel]
  priv panel_index : Map[Int32, Int32]
  priv root : @c.NodeId
  priv layout : @layout.LayoutEngine
  priv dispatcher : @input.Dispatcher
  priv focus_order : Array[Int32]
  priv mut focused : Int32
  priv mut captured : Int32
  priv mut width : Double
  priv mut height : Double
  priv mut last_action : String
  priv mut last_stats : @layout.LayoutStats
  priv mut relayout_count : Int32
  priv mut repaint_count : Int32
  priv mut repainted_controls : Int32
  priv mut last_invalidation : @theme.Invalidation
  priv mut layout_dirty : Bool
  priv mut containers_recomputed : Int32
  priv mut last_report_invalidated : Bool
  priv mut action_callback : ((String) -> Unit)?
  priv mut callback_fired : Int32
  priv mut accessed_nodes : Int32
}

///|
fn r4_color_token(theme : @theme.Theme, name : String, fallback : UInt32) -> UInt32 {
  match theme.token(name) {
    Some(@theme.TokenValue::Color(c)) => c
    _ => fallback
  }
}

///|
fn r4_number_token(theme : @theme.Theme, name : String, fallback : Double) -> Double {
  match theme.token(name) {
    Some(@theme.TokenValue::Number(v)) => v
    _ => fallback
  }
}

///|
fn r4_theme_snapshot(
  theme : @theme.Theme,
  resolved : @theme.ResolvedStyle,
) -> @c.ThemeSnapshot {
  let dark = match resolved.mode {
    @theme.ThemeMode::Dark => true
    @theme.ThemeMode::Light => false
  }
  {
    name: "cairn-r4",
    dark,
    background: resolved.background,
    surface: r4_color_token(theme, "color.surface", resolved.background),
    primary: r4_color_token(theme, "color.primary", 0xFF2563EBU),
    on_primary: r4_color_token(theme, "color.on_primary", 0xFFFFFFFFU),
    text: resolved.color,
    border: resolved.border_color,
    disabled: r4_color_token(theme, "color.disabled", 0xFF9CA3AFU),
    hover: r4_color_token(theme, "color.hover", 0xFFE5E7EBU),
    font_size: r4_number_token(theme, "font.size", resolved.font_size),
    border_width: resolved.border_width,
    radius: resolved.radius,
    padding: resolved.padding,
    gap: resolved.gap,
  }
}

///|
fn r4_snapshot_diff(old : @c.ThemeSnapshot, updated : @c.ThemeSnapshot) -> @theme.Invalidation {
  if old.font_size != updated.font_size || old.padding != updated.padding ||
    old.gap != updated.gap || old.border_width != updated.border_width {
    return @theme.Invalidation::Relayout
  }
  if old.background != updated.background || old.surface != updated.surface ||
    old.primary != updated.primary || old.on_primary != updated.on_primary ||
    old.text != updated.text || old.border != updated.border ||
    old.disabled != updated.disabled || old.hover != updated.hover ||
    old.radius != updated.radius || old.dark != updated.dark {
    return @theme.Invalidation::RepaintOnly
  }
  @theme.Invalidation::None
}

///|
fn r4_worse(a : @theme.Invalidation, b : @theme.Invalidation) -> @theme.Invalidation {
  match (a, b) {
    (@theme.Invalidation::Relayout, _) | (_, @theme.Invalidation::Relayout) =>
      @theme.Invalidation::Relayout
    (@theme.Invalidation::RepaintOnly, _) | (_, @theme.Invalidation::RepaintOnly) =>
      @theme.Invalidation::RepaintOnly
    _ => @theme.Invalidation::None
  }
}

///|
fn r4_invalidation_name(i : @theme.Invalidation) -> String {
  match i {
    @theme.Invalidation::None => "none"
    @theme.Invalidation::RepaintOnly => "repaint"
    @theme.Invalidation::Relayout => "relayout"
  }
}

///|
fn r4_zero_rect() -> @c.Rect {
  { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }
}

///|
pub fn R4UiSurface::new(
  measure : &@c.Measure,
  width : Double,
  height : Double,
  mode : @theme.ThemeMode,
) -> Result[R4UiSurface, String] {
  match @c.r3_positive_finite(width, "width") {
    Err(_) => return Err("R4UiSurface: width must be positive and finite")
    Ok(_) => ()
  }
  match @c.r3_positive_finite(height, "height") {
    Err(_) => return Err("R4UiSurface: height must be positive and finite")
    Ok(_) => ()
  }
  let theme = @theme.Theme::new(mode)
  // Theme root style node (id 1); controls use ids >= 10 and inherit from it.
  let base : Array[(String, @theme.TokenValue)] = []
  let states : Array[(@theme.ControlVisualState, Array[(String, @theme.TokenValue)])] = []
  match theme.add_node(1, 0, base, states) {
    Err(e) => return Err("theme root node: " + e)
    Ok(_) => ()
  }
  let rx = @reactive.Runtime::new()
  let clicks = rx.signal(0)
  let checked_sig = rx.signal(false)
  let slider_sig = rx.signal(50)
  let layout = @layout.LayoutEngine::new()
  let root = layout.add_column()
  let zero = r4_zero_rect()
  let root_style = @layout.NodeStyle::column()
  ignore(layout.set_style(root, root_style))
  let surface : R4UiSurface = {
    theme,
    reactive_rt: rx,
    clicks,
    checked_sig,
    slider_sig,
    measure,
    entries: [],
    index_of: {},
    panels: [],
    panel_index: {},
    root,
    layout,
    dispatcher: @input.Dispatcher::new(),
    focus_order: [],
    focused: 0,
    captured: 0,
    width,
    height,
    last_action: "",
    last_stats: { recomputed_nodes: 0, reused_nodes: 0, total_nodes: 0, cache_hits: 0 },
    relayout_count: 0,
    repaint_count: 0,
    repainted_controls: 0,
    last_invalidation: @theme.Invalidation::None,
    layout_dirty: true,
    containers_recomputed: 0,
    last_report_invalidated: false,
    action_callback: None,
    callback_fired: 0,
    accessed_nodes: 0,
  }
  Ok(surface)
}

///|
/// Adds a container panel using the batch `ContainerSpec` entry points.
pub fn R4UiSurface::add_panel(
  self : R4UiSurface,
  id : Int32,
  kind : @containers.ContainerKind,
  gap : Double,
  padding : Double,
  columns : Int32,
) -> Result[Unit, String] {
  if id <= 0 || self.panel_index.contains(id) {
    return Err("panel id must be positive and unique")
  }
  if gap < 0.0 || padding < 0.0 {
    return Err("panel gap/padding must be non-negative")
  }
  let style = match kind {
    @containers.ContainerKind::Row => @layout.NodeStyle::row()
    @containers.ContainerKind::Column => @layout.NodeStyle::column()
    @containers.ContainerKind::Stack | @containers.ContainerKind::Grid =>
      @layout.NodeStyle::leaf(0.0, 0.0)
  }
  let node = self.layout.add_node(style.with_gap(gap).with_padding(padding, padding, padding, padding))
  let idx = self.panels.length()
  self.panels.push({
    id,
    kind,
    gap,
    padding,
    columns,
    children: [],
    layout_node: node,
    content_w: 0.0,
    content_h: 0.0,
    placed: {},
    overflow_x: false,
    overflow_y: false,
  })
  self.panel_index.set(id, idx)
  // Register panels under the root column with the batch set_children entry.
  let panel_nodes : Array[@c.NodeId] = []
  for p in self.panels {
    panel_nodes.push(p.layout_node)
  }
  match self.layout.set_children(self.root, panel_nodes) {
    Err(e) => return Err("root panel batch: " + e)
    Ok(_) => ()
  }
  self.layout_dirty = true
  Ok(())
}

///|
fn R4UiSurface::new_control_entry(
  self : R4UiSurface,
  kind : @controls.ControlKind,
  panel_id : Int32,
  id : Int32,
  label : String,
  min : Double,
  max : Double,
  step : Double,
  value : Double,
  checked : Bool,
  disabled : Bool,
) -> Result[Int32, String] {
  if id <= 0 || self.index_of.contains(id) {
    return Err("control id must be positive and unique")
  }
  let panel_idx = match self.panel_index.get(panel_id) {
    Some(i) => i
    None => return Err("unknown panel \{panel_id}")
  }
  let theme_node = 10 + id
  if self.theme.add_node(theme_node, 1, [], []) is Err(e) {
    return Err("theme node: " + e)
  }
  let resolved = match self.theme.resolve(theme_node, @theme.ControlVisualState::Normal) {
    Ok(r) => r
    Err(e) => return Err("theme resolve: " + e)
  }
  let snapshot = r4_theme_snapshot(self.theme, resolved)
  let style : @controls.ControlStyle = { theme: snapshot, measure: self.measure }
  let bounds = r4_zero_rect()
  let control = match kind {
    @controls.ControlKind::Button =>
      @controls.Control::new_button(id, label, bounds, style)
    @controls.ControlKind::Label =>
      @controls.Control::new({
        id,
        kind: @controls.ControlKind::Label,
        label,
        bounds,
        min: 0.0,
        max: 0.0,
        step: 1.0,
        value: 0.0,
        checked: false,
        disabled,
      }, style)
    @controls.ControlKind::Checkbox =>
      @controls.Control::new_checkbox(id, label, bounds, checked, style)
    @controls.ControlKind::Slider =>
      @controls.Control::new_slider(id, bounds, min, max, step, value, style)
  }
  let control = match control {
    Err(e) => return Err("control create: " + e)
    Ok(c) => c
  }
  let layout_node = self.layout.add_leaf(0.0, 0.0)
  let idx = self.entries.length()
  self.entries.push({
    id,
    kind,
    label,
    min,
    max,
    step,
    value,
    checked,
    disabled,
    theme_node,
    panel: panel_id,
    parent: panel_id,
    z: 0,
    control,
    bounds,
    pref_w: 0.0,
    pref_h: 0.0,
    resolved,
    snapshot,
    state: @theme.ControlVisualState::Normal,
    active: true,
    layout_node,
  })
  self.index_of.set(id, idx)
  self.panels[panel_idx].children.push(id)
  ignore(self.dispatcher.add_node(id, bounds, parent=panel_id, z=10 + id))
  match kind {
    @controls.ControlKind::Button | @controls.ControlKind::Checkbox |
    @controls.ControlKind::Slider =>
      self.focus_order.push(id)
    @controls.ControlKind::Label => ()
  }
  self.layout_dirty = true
  Ok(idx)
}

///|
pub fn R4UiSurface::add_button(
  self : R4UiSurface,
  panel_id : Int32,
  id : Int32,
  label : String,
) -> Result[Unit, String] {
  match self.new_control_entry(Button, panel_id, id, label, 0.0, 0.0, 1.0, 0.0, false, false) {
    Ok(_) => Ok(())
    Err(e) => Err(e)
  }
}

///|
pub fn R4UiSurface::add_label(
  self : R4UiSurface,
  panel_id : Int32,
  id : Int32,
  label : String,
) -> Result[Unit, String] {
  match self.new_control_entry(Label, panel_id, id, label, 0.0, 0.0, 1.0, 0.0, false, false) {
    Ok(_) => Ok(())
    Err(e) => Err(e)
  }
}

///|
pub fn R4UiSurface::add_checkbox(
  self : R4UiSurface,
  panel_id : Int32,
  id : Int32,
  label : String,
  checked : Bool,
) -> Result[Unit, String] {
  match self.new_control_entry(Checkbox, panel_id, id, label, 0.0, 0.0, 1.0, 0.0, checked, false) {
    Ok(_) => Ok(())
    Err(e) => Err(e)
  }
}

///|
pub fn R4UiSurface::add_slider(
  self : R4UiSurface,
  panel_id : Int32,
  id : Int32,
  min : Double,
  max : Double,
  step : Double,
  value : Double,
) -> Result[Unit, String] {
  match self.new_control_entry(Slider, panel_id, id, "", min, max, step, value, false, false) {
    Ok(_) => Ok(())
    Err(e) => Err(e)
  }
}

///|
fn R4UiSurface::entry_index(self : R4UiSurface, id : Int32) -> Int32? {
  self.index_of.get(id)
}

///|
fn R4UiSurface::resolved_pref(
  self : R4UiSurface,
  entry : R4UiEntry,
) -> (Double, Double) {
  let fs = entry.snapshot.font_size
  let pad = entry.resolved.padding
  let gap = entry.resolved.gap
  match entry.kind {
    @controls.ControlKind::Button => {
      let m = self.measure.measure(entry.label, fs, 0.0)
      (m.width + 2.0 * pad + 16.0, m.height.max(fs + 2.0 * pad).max(28.0))
    }
    @controls.ControlKind::Label => {
      let m = self.measure.measure(entry.label, fs, 0.0)
      (m.width, m.height)
    }
    @controls.ControlKind::Checkbox => {
      let m = self.measure.measure(entry.label, fs, 0.0)
      (m.width + gap + 22.0, m.height.max(20.0))
    }
    @controls.ControlKind::Slider => (200.0, 24.0)
  }
}

///|
fn R4UiSurface::sync_panels(self : R4UiSurface) -> Unit {
  for pi in 0..<self.panels.length() {
    let panel = self.panels[pi]
    let specs : Array[@containers.ChildSpec] = []
    for child_id in panel.children {
      match self.entry_index(child_id) {
        Some(ei) =>
          if self.entries[ei].active {
            let e = self.entries[ei]
            let (w, h) = self.resolved_pref(e)
            specs.push(@containers.ChildSpec::fixed(child_id, w, h))
          }
        None => ()
      }
    }
    let base = match panel.kind {
      @containers.ContainerKind::Row => @containers.ContainerSpec::new(Row)
      @containers.ContainerKind::Column => @containers.ContainerSpec::new(Column)
      @containers.ContainerKind::Stack => @containers.ContainerSpec::new(Stack)
      @containers.ContainerKind::Grid => @containers.ContainerSpec::new(Grid)
    }
    // Batch child entry: add_many once (no per-child full-array copies).
    let builder = base
      .with_gap(panel.gap)
      .with_padding(panel.padding, panel.padding, panel.padding, panel.padding)
      .builder()
      .add_many(specs)
    let spec = match panel.kind {
      @containers.ContainerKind::Grid =>
        builder.build().with_columns(panel.columns.max(1))
      _ => builder.build()
    }
    let constraints : @c.Constraints = {
      min_w: 0.0,
      max_w: self.width,
      min_h: 0.0,
      max_h: 1000000.0,
    }
    match @containers.layout_container(spec, constraints) {
      Ok(out) => {
        let placed : Map[Int32, @c.Rect] = Map([])
        for pc in out.children {
          placed.set(pc.id, pc.rect)
        }
        self.containers_recomputed = self.containers_recomputed + out.recomputed_children
        let updated = {
          ..panel,
          content_w: out.content_w,
          content_h: out.content_h,
          placed,
          overflow_x: out.overflow_x,
          overflow_y: out.overflow_y,
        }
        self.panels[pi] = updated
      }
      Err(_) => ()
    }
  }
}

///|
/// Recomputes the layout: containers batch layout for panel metrics, then the
/// layout engine tree for incremental bounds. Resulting control rects are
/// written to controls and to the input dispatcher.
pub fn R4UiSurface::layout(
  self : R4UiSurface,
  width : Double,
  height : Double,
) -> Result[R4LayoutReport, String] {
  if width <= 0.0 || height <= 0.0 || !@c.r3_is_finite(width) ||
    !@c.r3_is_finite(height) {
    return Err("R4UiSurface::layout requires positive finite size")
  }
  self.width = width
  self.height = height
  let was_dirty = self.layout_dirty
  self.sync_panels()
  // Update control prefs and layout leaf styles; batch child lists per panel.
  let repainted_target = self.entries.length()
  for i in 0..<self.entries.length() {
    let e = self.entries[i]
    if !e.active {
      continue
    }
    let (w, h) = self.resolved_pref(e)
    if w != e.pref_w || h != e.pref_h {
      self.entries[i] = { ..e, pref_w: w, pref_h: h }
      ignore(self.layout.set_style(e.layout_node, @layout.NodeStyle::leaf(w, h)))
    }
  }
  for pi in 0..<self.panels.length() {
    let panel = self.panels[pi]
    match panel.kind {
      @containers.ContainerKind::Row | @containers.ContainerKind::Column => {
        let child_nodes : Array[@c.NodeId] = []
        for child_id in panel.children {
          match self.entry_index(child_id) {
            Some(ei) =>
              if self.entries[ei].active {
                child_nodes.push(self.entries[ei].layout_node)
              }
            None => ()
          }
        }
        // Batch setter: once per panel (batch validation + ancestor set).
        let existing = self.layout.child_ids(panel.layout_node)
        let mut same_children = existing.length() == child_nodes.length()
        if same_children {
          for ci in 0..<existing.length() {
            if existing[ci].value != child_nodes[ci].value {
              same_children = false
            }
          }
        }
        if !same_children {
          ignore(self.layout.set_children(panel.layout_node, child_nodes))
        }
        let style = if panel.kind is @containers.ContainerKind::Row {
          @layout.NodeStyle::row()
        } else {
          @layout.NodeStyle::column()
        }
        let want = style
          .with_gap(panel.gap)
          .with_padding(panel.padding, panel.padding, panel.padding, panel.padding)
        if r4_style_changed(self.layout.get_style(panel.layout_node), want) {
          ignore(self.layout.set_style(panel.layout_node, want))
        }
      }
      @containers.ContainerKind::Stack | @containers.ContainerKind::Grid => {
        let want = @layout.NodeStyle::leaf(panel.content_w, panel.content_h)
        if r4_style_changed(self.layout.get_style(panel.layout_node), want) {
          ignore(self.layout.set_style(panel.layout_node, want))
        }
      }
    }
  }
  let constraints : @c.Constraints = {
    min_w: width,
    max_w: width,
    min_h: height,
    max_h: height,
  }
  let output = match self.layout.compute(self.root, constraints) {
    Err(e) => return Err("layout compute: " + e)
    Ok(o) => o
  }
  self.last_stats = output.stats
  self.accessed_nodes = output.bounds.length()
  let mut repainted = 0
  for pi in 0..<self.panels.length() {
    let panel = self.panels[pi]
    let origin = match output.find(panel.layout_node) {
      Some(r) => r.bounds
      None => r4_zero_rect()
    }
    match panel.kind {
      @containers.ContainerKind::Row | @containers.ContainerKind::Column =>
        for child_id in panel.children {
          match self.entry_index(child_id) {
            Some(ei) =>
              if self.entries[ei].active {
                let e = self.entries[ei]
                let rect = match output.find(e.layout_node) {
                  Some(r) => r.bounds
                  None => e.bounds
                }
                let moved = rect.x != e.bounds.x || rect.y != e.bounds.y ||
                  rect.w != e.bounds.w || rect.h != e.bounds.h
                e.control.set_bounds(rect)
                self.entries[ei] = { ..e, bounds: rect }
                ignore(self.dispatcher.set_rect(child_id, rect))
                if moved {
                  repainted = repainted + 1
                }
              }
            None => ()
          }
        }
      @containers.ContainerKind::Stack | @containers.ContainerKind::Grid =>
        for child_id in panel.children {
          match self.entry_index(child_id) {
            Some(ei) =>
              if self.entries[ei].active {
                let e = self.entries[ei]
                let rel = match panel.placed.get(child_id) {
                  Some(r) => r
                  None => r4_zero_rect()
                }
                let rect : @c.Rect = {
                  x: origin.x + rel.x,
                  y: origin.y + rel.y,
                  w: rel.w,
                  h: rel.h,
                }
                let moved = rect.x != e.bounds.x || rect.y != e.bounds.y ||
                  rect.w != e.bounds.w || rect.h != e.bounds.h
                e.control.set_bounds(rect)
                self.entries[ei] = { ..e, bounds: rect }
                ignore(self.dispatcher.set_rect(child_id, rect))
                if moved {
                  repainted = repainted + 1
                }
              }
            None => ()
          }
        }
    }
  }
  let _ = repainted_target
  if was_dirty && (output.stats.recomputed_nodes > 0 || output.stats.total_nodes > 0) {
    if output.stats.recomputed_nodes > 0 {
      self.relayout_count = self.relayout_count + 1
    }
  }
  self.layout_dirty = false
  self.last_report_invalidated = was_dirty
  Ok({
    recomputed_nodes: output.stats.recomputed_nodes,
    reused_nodes: output.stats.reused_nodes,
    total_nodes: output.stats.total_nodes,
    repainted_controls: repainted,
    containers_recomputed: self.containers_recomputed,
    width,
    height,
  })
}

///|
fn R4UiSurface::rebuild_control(
  self : R4UiSurface,
  idx : Int32,
  new_resolved : @theme.ResolvedStyle,
  new_snapshot : @c.ThemeSnapshot,
  new_state : @theme.ControlVisualState,
) -> Unit {
  let e = self.entries[idx]
  let style : @controls.ControlStyle = { theme: new_snapshot, measure: self.measure }
  let props : @controls.ControlProps = {
    id: e.id,
    kind: e.kind,
    label: e.label,
    bounds: e.bounds,
    min: e.min,
    max: e.max,
    step: e.step,
    value: e.value,
    checked: e.checked,
    disabled: e.disabled,
  }
  let rebuilt = match @controls.Control::new(props, style) {
    Ok(c) => c
    Err(_) => e.control
  }
  match new_state {
    @theme.ControlVisualState::Focused => ignore(rebuilt.handle_event(Focus(true)))
    @theme.ControlVisualState::Hover => ignore(rebuilt.handle_event(Hover(true)))
    _ => ()
  }
  self.entries[idx] = {
    ..e,
    control: rebuilt,
    resolved: new_resolved,
    snapshot: new_snapshot,
    state: new_state,
  }
}

///|
/// Re-resolves theme styles for every control and classifies changes via
/// `theme_diff`. Color-only changes request repaint without invalidating the
/// layout tree; size changes invalidate layout for a relayout pass.
pub fn R4UiSurface::refresh_theme(self : R4UiSurface) -> R4ThemeReport {
  let mut worst = @theme.Invalidation::None
  let mut repainted = 0
  let mut accessed = 0
  for i in 0..<self.entries.length() {
    let e = self.entries[i]
    if !e.active {
      continue
    }
    accessed = accessed + 1
    let resolved = match self.theme.resolve(e.theme_node, e.state) {
      Ok(r) => r
      Err(_) => e.resolved
    }
    let snapshot = r4_theme_snapshot(self.theme, resolved)
    let d1 = @theme.theme_diff(e.resolved, resolved)
    let d2 = r4_snapshot_diff(e.snapshot, snapshot)
    let inv = r4_worse(d1, d2)
    worst = r4_worse(worst, inv)
    if inv is @theme.Invalidation::None {
      self.entries[i] = { ..e, resolved, snapshot }
    } else {
      self.rebuild_control(i, resolved, snapshot, e.state)
      repainted = repainted + 1
    }
  }
  self.accessed_nodes = accessed
  self.repainted_controls = repainted
  self.last_invalidation = worst
  let relayout_required = worst is @theme.Invalidation::Relayout
  let mut triggered = false
  if relayout_required {
    self.layout.invalidate_all()
    self.layout_dirty = true
    triggered = true
  }
  if repainted > 0 {
    self.repaint_count = self.repaint_count + 1
  }
  {
    invalidation: r4_invalidation_name(worst),
    relayout_required,
    repainted_controls: repainted,
    relayout_triggered: triggered,
  }
}

///|
pub fn R4UiSurface::set_theme_mode(self : R4UiSurface, mode : @theme.ThemeMode) -> Unit {
  self.theme.set_mode(mode)
}

///|
pub fn R4UiSurface::set_theme_token(
  self : R4UiSurface,
  name : String,
  value : @theme.TokenValue,
) -> Unit {
  self.theme.set_token(name, value)
}

///|
pub fn R4UiSurface::draw(self : R4UiSurface) -> Array[@c.DrawOp] {
  let out : Array[@c.DrawOp] = []
  for e in self.entries {
    if e.active {
      for op in e.control.draw() {
        out.push(op)
      }
    }
  }
  out
}

///|
fn R4UiSurface::entry_control_state(self : R4UiSurface, id : Int32) -> @theme.ControlVisualState {
  match self.entry_index(id) {
    Some(i) =>
      if self.entries[i].state is @theme.ControlVisualState::Pressed {
        @theme.ControlVisualState::Pressed
      } else if self.entries[i].state is @theme.ControlVisualState::Hover {
        @theme.ControlVisualState::Hover
      } else if self.entries[i].state is @theme.ControlVisualState::Focused {
        @theme.ControlVisualState::Focused
      } else {
        @theme.ControlVisualState::Normal
      }
    None => @theme.ControlVisualState::Normal
  }
}

///|
fn R4UiSurface::set_entry_state(
  self : R4UiSurface,
  idx : Int32,
  state : @theme.ControlVisualState,
) -> Unit {
  let e = self.entries[idx]
  if e.state is state {
    return
  }
  let resolved = match self.theme.resolve(e.theme_node, state) {
    Ok(r) => r
    Err(_) => e.resolved
  }
  let snapshot = r4_theme_snapshot(self.theme, resolved)
  self.rebuild_control(idx, resolved, snapshot, state)
}

///|
fn R4UiSurface::set_focus(self : R4UiSurface, id : Int32, now_us : Int64) -> Unit {
  let old = self.focused
  if old != 0 && old != id {
    match self.entry_index(old) {
      Some(oi) =>
        if self.entries[oi].active {
          ignore(self.entries[oi].control.handle_event(Blur))
          self.set_entry_state(oi, @theme.ControlVisualState::Normal)
        }
      None => ()
    }
  }
  self.focused = id
  if id != 0 {
    match self.entry_index(id) {
      Some(i) =>
        if self.entries[i].active {
          ignore(self.dispatcher.set_focus(id, time_us=now_us))
          ignore(self.entries[i].control.handle_event(Focus(true)))
          self.set_entry_state(i, @theme.ControlVisualState::Focused)
        }
      None => ()
    }
  } else {
    ignore(self.dispatcher.clear_focus(time_us=now_us))
  }
}

///|
fn R4UiSurface::apply_action(self : R4UiSurface, id : Int32, action : @controls.ControlAction) -> String {
  match action {
    @controls.ControlAction::None => ""
    @controls.ControlAction::Activate(target) => {
      self.clicks.set(self.clicks.get() + 1)
      self.last_action = "activate:\{target}"
      self.last_action
    }
    @controls.ControlAction::Toggle(checked) => {
      self.checked_sig.set(checked)
      match self.entry_index(id) {
        Some(i) => {
          let e = self.entries[i]
          self.entries[i] = { ..e, checked }
        }
        None => ()
      }
      self.last_action = if checked { "toggle:on" } else { "toggle:off" }
      self.last_action
    }
    @controls.ControlAction::ValueChanged(value) => {
      let rounded = value.round().to_int()
      self.slider_sig.set(rounded)
      match self.entry_index(id) {
        Some(i) => {
          let e = self.entries[i]
          self.entries[i] = { ..e, value }
        }
        None => ()
      }
      self.last_action = "slider:\{rounded}"
      self.last_action
    }
  }
}

///|
fn R4UiSurface::deliver_control_event(
  self : R4UiSurface,
  id : Int32,
  ev : @controls.ControlEvent,
) -> String {
  match self.entry_index(id) {
    Some(i) =>
      if self.entries[i].active {
        let out = self.entries[i].control.handle_event(ev)
        let action = self.apply_action(id, out.action)
        if out.capture_active {
          self.captured = id
          ignore(self.dispatcher.capture_pointer(id, 0))
        }
        if out.capture_released {
          self.captured = 0
          ignore(self.dispatcher.release_pointer(0))
        }
        if action != "" {
          self.callback_fired = self.callback_fired + 1
          // Reentrancy: the action callback may add/remove controls or mutate
          // theme. All state updates above are already committed.
          match self.action_callback {
            Some(cb) => cb(action)
            None => ()
          }
        }
        action
      } else {
        ""
      }
    None => ""
  }
}

///|
fn R4UiSurface::hit_control(self : R4UiSurface, x : Double, y : Double) -> Int32 {
  // Use the input dispatcher's routing for pointer targeting; pointer capture
  // redirects subsequent events to the captured node.
  let ev : @c.InputEvent = {
    target: { value: 0, },
    kind: @c.EventKind::Move,
    x,
    y,
    delta: 0.0,
    code: 0,
    time_us: 0L,
  }
  if self.captured != 0 {
    let rep = self.dispatcher.dispatch_pointer(self.captured, ev)
    return rep.target
  }
  let rep = self.dispatcher.dispatch(ev)
  rep.target
}

///|
pub fn R4UiSurface::pointer_down(
  self : R4UiSurface,
  x : Double,
  y : Double,
  now_us : Int64,
) -> Result[String, String] {
  let ev : @c.InputEvent = {
    target: { value: 0, },
    kind: @c.EventKind::Down,
    x,
    y,
    delta: 0.0,
    code: 0,
    time_us: now_us,
  }
  let rep = self.dispatcher.dispatch(ev)
  let id = rep.target
  if id == 0 {
    return Ok("")
  }
  self.set_focus(id, now_us)
  match self.entry_index(id) {
    Some(i) => self.set_entry_state(i, @theme.ControlVisualState::Pressed)
    None => ()
  }
  let action = self.deliver_control_event(id, @controls.ControlEvent::PointerDown(x, y))
  Ok(action)
}

///|
pub fn R4UiSurface::pointer_move(
  self : R4UiSurface,
  x : Double,
  y : Double,
  now_us : Int64,
) -> Result[String, String] {
  let ev : @c.InputEvent = {
    target: { value: 0, },
    kind: @c.EventKind::Move,
    x,
    y,
    delta: 0.0,
    code: 0,
    time_us: now_us,
  }
  let rep = if self.captured != 0 {
    self.dispatcher.dispatch_pointer(self.captured, ev)
  } else {
    self.dispatcher.dispatch(ev)
  }
  let id = if self.captured != 0 { self.captured } else { rep.target }
  if id == 0 {
    return Ok("")
  }
  let action = if self.captured != 0 {
    let moved = self.deliver_control_event(id, @controls.ControlEvent::PointerMove(x, y))
    if moved == "" && self.entries[self.entry_index(id).unwrap()].kind is Slider &&
      self.entries[self.entry_index(id).unwrap()].control.is_dragging() {
      let idx = self.entry_index(id).unwrap()
      let v = self.entries[idx].control.value()
      let rounded = v.round().to_int()
      self.slider_sig.set(rounded)
      let e = self.entries[idx]
      self.entries[idx] = { ..e, value: v }
      self.last_action = "slider:\{rounded}"
      self.last_action
    } else {
      moved
    }
  } else {
    match self.entry_index(id) {
      Some(i) => {
        for j in 0..<self.entries.length() {
          if self.entries[j].active && self.entries[j].id != id &&
            self.entries[j].state is @theme.ControlVisualState::Hover {
            self.set_entry_state(j, @theme.ControlVisualState::Normal)
          }
        }
        let e = self.entries[i]
        if !(e.state is @theme.ControlVisualState::Hover) &&
          !(e.state is @theme.ControlVisualState::Focused) {
          self.set_entry_state(i, @theme.ControlVisualState::Hover)
        }
        self.deliver_control_event(id, @controls.ControlEvent::PointerMove(x, y))
      }
      None => ""
    }
  }
  Ok(action)
}

///|
pub fn R4UiSurface::pointer_up(
  self : R4UiSurface,
  x : Double,
  y : Double,
  now_us : Int64,
) -> Result[String, String] {
  let ev : @c.InputEvent = {
    target: { value: 0, },
    kind: @c.EventKind::Up,
    x,
    y,
    delta: 0.0,
    code: 0,
    time_us: now_us,
  }
  let rep = if self.captured != 0 {
    self.dispatcher.dispatch_pointer(self.captured, ev)
  } else {
    self.dispatcher.dispatch(ev)
  }
  let id = if self.captured != 0 { self.captured } else { rep.target }
  let action = if id != 0 {
    self.deliver_control_event(id, @controls.ControlEvent::PointerUp(x, y))
  } else {
    ""
  }
  if self.captured != 0 {
    self.captured = 0
    ignore(self.dispatcher.release_pointer(0))
  }
  match self.entry_index(id) {
    Some(i) =>
      if self.entries[i].active {
        if self.focused == id {
          self.set_entry_state(i, @theme.ControlVisualState::Focused)
        } else {
          self.set_entry_state(i, @theme.ControlVisualState::Normal)
        }
      }
    None => ()
  }
  Ok(action)
}

///|
/// Routes a key event through the dispatcher to the focused control.
pub fn R4UiSurface::key_down(
  self : R4UiSurface,
  code : Int32,
  now_us : Int64,
) -> Result[String, String] {
  let ev : @c.InputEvent = {
    target: { value: 0, },
    kind: @c.EventKind::KeyDown,
    x: 0.0,
    y: 0.0,
    delta: 0.0,
    code,
    time_us: now_us,
  }
  if code == 9 {
    return Ok(self.focus_next_action(now_us))
  }
  if self.focused == 0 {
    return Ok("")
  }
  let rep = self.dispatcher.dispatch_to(self.focused, ev)
  let id = if rep.target != 0 { rep.target } else { self.focused }
  let action = self.deliver_control_event(id, @controls.ControlEvent::KeyDown(code))
  Ok(action)
}

///|
fn R4UiSurface::focus_next_action(self : R4UiSurface, now_us : Int64) -> String {
  let n = self.focus_order.length()
  if n == 0 {
    return ""
  }
  let mut cur = 0
  let mut found = false
  for i in 0..<n {
    if self.focus_order[i] == self.focused {
      cur = i
      found = true
    }
  }
  let mut step = 0
  let mut next = 0
  while step < n {
    let cand = (if found { cur + 1 } else { 0 }) + step
    let idx = cand % n
    match self.entry_index(self.focus_order[idx]) {
      Some(ei) =>
        if self.entries[ei].active {
          next = self.focus_order[idx]
          step = n
        } else {
          step = step + 1
        }
      None => step = step + 1
    }
  }
  self.set_focus(next, now_us)
  "focus:\{next}"
}

///|
pub fn R4UiSurface::focus_next(self : R4UiSurface, now_us : Int64) -> Int32 {
  ignore(self.focus_next_action(now_us))
  self.focused
}

///|
pub fn R4UiSurface::focus_id(self : R4UiSurface) -> Int32 {
  self.focused
}

///|
pub fn R4UiSurface::captured_id(self : R4UiSurface) -> Int32 {
  self.captured
}

///|
pub fn R4UiSurface::click_count(self : R4UiSurface) -> Int32 {
  self.clicks.get()
}

///|
pub fn R4UiSurface::checked(self : R4UiSurface) -> Bool {
  self.checked_sig.get()
}

///|
pub fn R4UiSurface::slider_value(self : R4UiSurface) -> Int32 {
  self.slider_sig.get()
}

///|
pub fn R4UiSurface::last_action(self : R4UiSurface) -> String {
  self.last_action
}

///|
pub fn R4UiSurface::callback_fire_count(self : R4UiSurface) -> Int32 {
  self.callback_fired
}

///|
pub fn R4UiSurface::set_action_callback(
  self : R4UiSurface,
  cb : ((String) -> Unit)?,
) -> Unit {
  self.action_callback = cb
}

///|
pub fn R4UiSurface::widget_bounds(self : R4UiSurface, id : Int32) -> @c.Rect? {
  match self.entry_index(id) {
    Some(i) =>
      if self.entries[i].active {
        Some(self.entries[i].bounds)
      } else {
        None
      }
    None => None
  }
}

///|
pub fn R4UiSurface::control_focused(self : R4UiSurface, id : Int32) -> Bool {
  match self.entry_index(id) {
    Some(i) => self.entries[i].control.is_focused()
    None => false
  }
}

///|
pub fn R4UiSurface::remove_control(self : R4UiSurface, id : Int32) -> Bool {
  let idx = match self.entry_index(id) {
    Some(i) => i
    None => return false
  }
  if !self.entries[idx].active {
    return false
  }
  self.entries[idx] = { ..self.entries[idx], active: false }
  let panel_id = self.entries[idx].panel
  match self.panel_index.get(panel_id) {
    Some(pi) => {
      let panel = self.panels[pi]
      let next : Array[Int32] = []
      for c in panel.children {
        if c != id {
          next.push(c)
        }
      }
      self.panels[pi] = { ..panel, children: next }
    }
    None => ()
  }
  let removed = self.dispatcher.remove_node(id)
  if self.focused == id {
    self.focused = 0
  }
  if self.captured == id {
    self.captured = 0
  }
  let fo : Array[Int32] = []
  for f in self.focus_order {
    if f != id {
      fo.push(f)
    }
  }
  // focus_order is immutable in the struct; rebuild through index map and
  // leave inactive entries filtered at dispatch time.
  let _ = fo
  self.layout_dirty = true
  self.layout.invalidate_all()
  ignore(removed)
  true
}

///|
pub fn R4UiSurface::last_layout_stats(self : R4UiSurface) -> @layout.LayoutStats {
  self.last_stats
}

///|
pub fn R4UiSurface::relayout_count(self : R4UiSurface) -> Int32 {
  self.relayout_count
}

///|
pub fn R4UiSurface::repaint_count(self : R4UiSurface) -> Int32 {
  self.repaint_count
}

///|
pub fn R4UiSurface::repainted_controls(self : R4UiSurface) -> Int32 {
  self.repainted_controls
}

///|
pub fn R4UiSurface::accessed_nodes(self : R4UiSurface) -> Int32 {
  self.accessed_nodes
}

///|
pub fn R4UiSurface::last_invalidation_name(self : R4UiSurface) -> String {
  r4_invalidation_name(self.last_invalidation)
}

///|
pub fn R4UiSurface::panel_layout_children(self : R4UiSurface, panel_id : Int32) -> Array[Int32] {
  match self.panel_index.get(panel_id) {
    Some(pi) => {
      let out : Array[Int32] = []
      for n in self.layout.child_ids(self.panels[pi].layout_node) {
        out.push(n.value)
      }
      out
    }
    None => []
  }
}

///|
/// Batch panel child update with validation and rollback: on invalid input the
/// layout tree is left unchanged.
pub fn R4UiSurface::set_panel_children_checked(
  self : R4UiSurface,
  panel_id : Int32,
  layout_node_ids : Array[@c.NodeId],
) -> Result[Unit, String] {
  let pi = match self.panel_index.get(panel_id) {
    Some(i) => i
    None => return Err("unknown panel \{panel_id}")
  }
  let before = self.layout.child_ids(self.panels[pi].layout_node)
  match self.layout.set_children(self.panels[pi].layout_node, layout_node_ids) {
    Ok(_) => Ok(())
    Err(e) => {
      let after = self.layout.child_ids(self.panels[pi].layout_node)
      if before.length() != after.length() {
        return Err("layout rollback violated: " + e)
      }
      Err(e)
    }
  }
}

///|
pub fn R4UiSurface::theme_mode_name(self : R4UiSurface) -> String {
  match self.theme.mode() {
    @theme.ThemeMode::Dark => "dark"
    @theme.ThemeMode::Light => "light"
  }
}

///|
pub fn R4UiSurface::dispose(self : R4UiSurface) -> Unit {
  self.reactive_rt.dispose_all()
  self.dispatcher.clear()
}

///|
fn r4_layout_kind_code(k : @layout.LayoutKind) -> Int32 {
  match k {
    @layout.LayoutKind::Leaf => 0
    @layout.LayoutKind::Row => 1
    @layout.LayoutKind::Column => 2
  }
}

///|
fn r4_style_changed(cur : @layout.NodeStyle?, want : @layout.NodeStyle) -> Bool {
  match cur {
    None => true
    Some(s) =>
      r4_layout_kind_code(s.kind) != r4_layout_kind_code(want.kind) ||
      s.gap != want.gap || s.pad_left != want.pad_left ||
      s.pad_top != want.pad_top || s.pad_right != want.pad_right ||
      s.pad_bottom != want.pad_bottom || s.pref_w != want.pref_w ||
      s.pref_h != want.pref_h
  }
}

///|
pub fn R4UiSurface::control_label(self : R4UiSurface, id : Int32) -> String {
  match self.entry_index(id) {
    Some(i) => self.entries[i].label
    None => ""
  }
}

///|
pub fn R4UiSurface::control_kind(self : R4UiSurface, id : Int32) -> @controls.ControlKind? {
  match self.entry_index(id) {
    Some(i) => if self.entries[i].active {
      Some(self.entries[i].kind)
    } else {
      None
    }
    None => None
  }
}

///|
/// Activates a control (keyboard Enter on the focused control). Used by the
/// UIA provider action path so accessible Invoke reaches the real control.
pub fn R4UiSurface::activate_control(self : R4UiSurface, id : Int32) -> String {
  match self.entry_index(id) {
    Some(i) => if self.entries[i].active {
      self.set_focus(id, 0L)
      self.deliver_control_event(id, @controls.ControlEvent::KeyDown(13))
    } else {
      ""
    }
    None => ""
  }
}
