// Interactive demo scene: reactive state (reactive), incremental layout
// (layout), keyed component tree (widget_tree), input dispatch (input),
// display list/snapshot (display_list), animation timeline (animation),
// spatial index + damage (spatial_index) and DirectWrite measure.

///|
fn draw_error_to_string(e : @display_list.DrawError) -> String {
  match e {
    @display_list.DrawError::InvalidRect(op, x, y, w, h) =>
      "invalid rect in \{op}: (\{x},\{y},\{w},\{h})"
    @display_list.DrawError::InvalidLine(x1, y1, x2, y2, w) =>
      "invalid line: (\{x1},\{y1})->(\{x2},\{y2}) width=\{w}"
    @display_list.DrawError::InvalidTextSize(s) => "invalid text size \{s}"
    @display_list.DrawError::InvalidOffset(dx, dy) =>
      "invalid offset (\{dx},\{dy})"
    @display_list.DrawError::PopClipUnderflow => "PopClip underflow"
    @display_list.DrawError::PopClipTypeMismatch => "PopClip type mismatch"
    @display_list.DrawError::PopOffsetUnderflow => "PopOffset underflow"
    @display_list.DrawError::PopOffsetTypeMismatch => "PopOffset type mismatch"
    @display_list.DrawError::UnclosedStacks(n) => "unclosed stacks: \{n}"
  }
}

///|
priv enum WidgetKind {
  Root
  Header
  Button
  Viewport
  Content
  Row
  ImagePanel
  Footer
  Removable
}

///|
priv struct WidgetInfo {
  id : Int32
  key : String
  parent : Int32
  kind : WidgetKind
  text : String
  font_size : Double
  color : UInt32
  row_index : Int32
  style : @layout.NodeStyle
  layout_id : @c.NodeId
}

///|
priv struct WidgetStore {
  tree : @widget_tree.ComponentTree
  layout : @layout.LayoutEngine
  dispatcher : @input.Dispatcher
  spatial : @spatial_index.SpatialIndex
  nodes : Map[Int32, WidgetInfo]
  node_ids : Array[Int32]
  layout_of : Map[Int32, @c.NodeId]
  bounds : Map[Int32, @c.Rect]
  active : Map[Int32, Bool]
  registered : Map[Int32, Bool]
}

///|
fn WidgetStore::new() -> WidgetStore {
  {
    tree: @widget_tree.ComponentTree::new(),
    layout: @layout.LayoutEngine::new(),
    dispatcher: @input.Dispatcher::new(),
    spatial: @spatial_index.SpatialIndex::new(),
    nodes: {},
    node_ids: [],
    layout_of: {},
    bounds: {},
    active: {},
    registered: {},
  }
}

///|
fn node_id(value : Int32) -> @c.NodeId {
  { value, }
}

///|
fn WidgetStore::is_registered(self : WidgetStore, id : Int32) -> Bool {
  match self.registered.get(id) {
    Some(true) => true
    _ => false
  }
}

///|
fn WidgetStore::is_active(self : WidgetStore, id : Int32) -> Bool {
  match self.active.get(id) {
    Some(true) => true
    _ => false
  }
}

///|
fn WidgetStore::add_root(self : WidgetStore, style : @layout.NodeStyle) -> Int32 {
  let tree_nid = self.tree.root_id()
  let id = tree_nid.value
  let layout_id = self.layout.add_node(style)
  let info : WidgetInfo = {
    id,
    key: "root",
    parent: 0,
    kind: Root,
    text: "",
    font_size: 0.0,
    color: 0xFF141821U,
    row_index: 0,
    style,
    layout_id,
  }
  self.nodes.set(id, info)
  self.node_ids.push(id)
  self.layout_of.set(id, layout_id)
  self.active.set(id, true)
  let zero : @c.Rect = { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }
  ignore(self.dispatcher.add_node(id, zero, parent=0, z=0))
  self.registered.set(id, true)
  id
}

///|
fn WidgetStore::add_child(
  self : WidgetStore,
  parent : Int32,
  key : String,
  kind : WidgetKind,
  text : String,
  font_size : Double,
  color : UInt32,
  row_index : Int32,
  style : @layout.NodeStyle,
  z : Int32,
  register : Bool,
) -> Int32 {
  let parent_nid = node_id(parent)
  let child_nid = self.tree.create_child(parent_nid, key).unwrap()
  let parent_layout = self.layout_of.get(parent).unwrap()
  let layout_id = self.layout.add_node(style)
  self.layout.add_child(parent_layout, layout_id).unwrap()
  let id = child_nid.value
  let info : WidgetInfo = {
    id,
    key,
    parent,
    kind,
    text,
    font_size,
    color,
    row_index,
    style,
    layout_id,
  }
  self.nodes.set(id, info)
  self.node_ids.push(id)
  self.layout_of.set(id, layout_id)
  self.active.set(id, true)
  if register {
    let zero : @c.Rect = { x: 0.0, y: 0.0, w: 0.0, h: 0.0 }
    ignore(self.dispatcher.add_node(id, zero, parent=parent, z=z))
    self.registered.set(id, true)
  } else {
    self.registered.set(id, false)
  }
  id
}

///|
fn WidgetStore::set_style(
  self : WidgetStore,
  id : Int32,
  style : @layout.NodeStyle,
  text : String,
) -> Bool {
  match self.nodes.get(id) {
    None => false
    Some(info) => {
      let updated : WidgetInfo = { ..info, style, text, }
      self.nodes.set(id, updated)
      match self.layout_of.get(id) {
        None => false
        Some(layout_id) =>
          match self.layout.set_style(layout_id, style) {
            Ok(_) => true
            Err(_) => false
          }
      }
    }
  }
}

///|
fn WidgetStore::deactivate(
  self : WidgetStore,
  id : Int32,
  now_us : Int64,
) -> Unit {
  self.active.set(id, false)
  if self.is_registered(id) {
    ignore(self.dispatcher.remove_node(id, time_us=now_us))
  }
  ignore(self.spatial.remove(id))
}

///|
priv struct ScrollState {
  mut max_scroll : Double
}

///|
priv struct SceneFlags {
  mut layout_dirty : Bool
  mut render_dirty : Bool
  mut pending_remove : Bool
  mut animation_requested : Bool
  mut pending_anim_us : Int64
  mut removed : Bool
  mut effect_runs : Int64
  mut scroll_events : Int32
  mut input_events : Int64
}

///|
/// Demo scene state. Constructed on the UI main thread; owns the reactive
/// runtime, component tree, layout engine, input dispatcher, display list
/// builder inputs, timeline and spatial index.
#warnings("-pub_struct_all_private")
pub struct Scene {
  priv rt : @reactive.Runtime
  priv clicks : @reactive.Signal[Int32]
  priv button_color : @reactive.Signal[UInt32]
  priv scroll_y : @reactive.Signal[Double]
  priv anim_progress : @reactive.Signal[Double]
  priv button_label : @reactive.Computed[String]
  priv layout_effect : @reactive.Effect
  priv render_effect : @reactive.Effect
  priv flags : SceneFlags
  priv scroll_state : ScrollState
  priv store : WidgetStore
  priv timeline : @animation.Timeline
  priv mut anim_track : @animation.TrackId?
  priv measure : &@c.Measure
  priv mut width_dip : Double
  priv mut height_dip : Double
  priv mut damage : @c.DamageRegion
  priv mut last_layout_us : Int64
  priv mut last_build_us : Int64
  priv mut last_layout_stats : @layout.LayoutStats
  priv mut last_update : @animation.FrameUpdate?
  priv mut button_text : String
  priv mut image_resource : @c.ResourceId?
  priv root_id : Int32
  priv header_id : Int32
  priv button_id : Int32
  priv viewport_id : Int32
  priv content_id : Int32
  priv image_panel_id : Int32
  priv footer_id : Int32
  priv removable_id : Int32
  priv row_ids : Array[Int32]
  priv wheel_step_dip : Double
}

///|
fn Scene::create_with_step(
  measure : &@c.Measure,
  width_dip : Double,
  height_dip : Double,
  wheel_step_dip : Double,
) -> Scene {
  let rt = @reactive.Runtime::new()
  let clicks : @reactive.Signal[Int32] = rt.signal(0)
  let button_color : @reactive.Signal[UInt32] = rt.signal(0xFF3366CCU)
  let scroll_y : @reactive.Signal[Double] = rt.signal(0.0)
  let anim_progress : @reactive.Signal[Double] = rt.signal(0.0)
  let button_label : @reactive.Computed[String] = rt.computed(
    fn() -> String raise @reactive.ReactiveError {
      "Clicks: " + clicks.get().to_string()
    },
  )
  let flags : SceneFlags = {
    layout_dirty: true,
    render_dirty: true,
    pending_remove: false,
    animation_requested: false,
    pending_anim_us: 0L,
    removed: false,
    effect_runs: 0L,
    scroll_events: 0,
    input_events: 0L,
  }
  let layout_effect = rt.effect(fn() -> Unit raise @reactive.ReactiveError {
    ignore(button_label.get())
    ignore(button_color.get())
    flags.layout_dirty = true
    flags.render_dirty = true
    flags.effect_runs = flags.effect_runs + 1L
  })
  let render_effect = rt.effect(fn() -> Unit raise @reactive.ReactiveError {
    ignore(scroll_y.get())
    ignore(anim_progress.get())
    flags.render_dirty = true
    flags.effect_runs = flags.effect_runs + 1L
  })
  let scroll_state : ScrollState = { max_scroll: 0.0 }
  let store = WidgetStore::new()
  let root_style = @layout.NodeStyle::column()
    .with_padding(18.0, 18.0, 18.0, 18.0)
    .with_gap(12.0)
  let root_id = store.add_root(root_style)

  let header_text = "Cairn UI Desktop Runtime"
  let header_metrics = measure.measure(header_text, 22.0, 0.0)
  let header_style = @layout.NodeStyle::leaf(
    header_metrics.width + 4.0,
    header_metrics.height,
  )
    .with_shrink(0.0)
  let header_id = store.add_child(
    root_id,
    "header",
    Header,
    header_text,
    22.0,
    0xFFE6EEF8U,
    0,
    header_style,
    0,
    true,
  )

  let button_text = "Clicks: 0"
  let button_metrics = measure.measure(button_text, 16.0, 0.0)
  let button_style = @layout.NodeStyle::leaf(
    button_metrics.width + 30.0,
    button_metrics.height + 16.0,
  )
    .with_shrink(0.0)
  let button_id = store.add_child(
    root_id,
    "button",
    Button,
    button_text,
    16.0,
    0xFF3366CCU,
    0,
    button_style,
    10,
    true,
  )

  let viewport_style = @layout.NodeStyle::column()
    .with_pref(Some(340.0), Some(184.0))
    .with_shrink(0.0)
  let viewport_id = store.add_child(
    root_id,
    "scroll_viewport",
    Viewport,
    "",
    0.0,
    0xFF0D1118U,
    0,
    viewport_style,
    2,
    true,
  )
  let content_style = @layout.NodeStyle::column().with_gap(4.0).with_shrink(0.0)
  let content_id = store.add_child(
    viewport_id,
    "scroll_content",
    Content,
    "",
    0.0,
    0xFF0D1118U,
    0,
    content_style,
    0,
    false,
  )
  let row_ids : Array[Int32] = []
  for i in 0..<24 {
    let row_text = "Row " + i.to_string()
    let row_metrics = measure.measure(row_text, 14.0, 0.0)
    let row_w = if row_metrics.width + 20.0 > 300.0 {
      row_metrics.width + 20.0
    } else {
      300.0
    }
    let row_style = @layout.NodeStyle::leaf(row_w, 22.0)
    let row_color = if i % 2 == 0 { 0xFF1B2433U } else { 0xFF222D3FU }
    let rid = store.add_child(
      content_id,
      "row-" + i.to_string(),
      Row,
      row_text,
      14.0,
      row_color,
      i,
      row_style,
      0,
      false,
    )
    row_ids.push(rid)
  }

  let image_style = @layout.NodeStyle::leaf(96.0, 96.0).with_shrink(0.0)
  let image_panel_id = store.add_child(
    root_id,
    "image_panel",
    ImagePanel,
    "",
    0.0,
    0xFF1A2330U,
    0,
    image_style,
    3,
    true,
  )

  let footer_text = "Wheel: scroll | Click: toggle | Space: remove"
  let footer_metrics = measure.measure(footer_text, 14.0, 0.0)
  let footer_style = @layout.NodeStyle::leaf(
    footer_metrics.width + 4.0,
    footer_metrics.height,
  )
    .with_shrink(0.0)
  let footer_id = store.add_child(
    root_id,
    "footer",
    Footer,
    footer_text,
    14.0,
    0xFF9FB0C8U,
    0,
    footer_style,
    0,
    true,
  )

  let removable_text = "Removable item"
  let removable_metrics = measure.measure(removable_text, 14.0, 0.0)
  let removable_style = @layout.NodeStyle::leaf(
    removable_metrics.width + 24.0,
    removable_metrics.height + 12.0,
  )
    .with_shrink(0.0)
  let removable_id = store.add_child(
    root_id,
    "removable",
    Removable,
    removable_text,
    14.0,
    0xFFB45309U,
    0,
    removable_style,
    5,
    true,
  )

  // Input listeners update reactive state and shared flags without capturing
  // the Scene object itself.
  let dispatcher = store.dispatcher
  ignore(
    dispatcher.on(button_id, fn(ev : @input.RoutedEvent) -> Unit {
      let is_down = @input.kind_eq(ev.kind(), @c.EventKind::Down)
      let is_space = @input.kind_eq(ev.kind(), @c.EventKind::KeyDown) &&
        ev.code() == 32
      if is_down || is_space {
        rt.batch(fn() -> Unit raise @reactive.ReactiveError {
          let next = clicks.get() + 1
          clicks.set(next)
          button_color.set(
            if next % 2 == 0 { 0xFF3366CCU } else { 0xFFCC6633U },
          )
        })
        flags.animation_requested = true
        flags.pending_anim_us = ev.time_us()
      }
    }),
  )
  ignore(
    dispatcher.on(removable_id, fn(ev : @input.RoutedEvent) -> Unit {
      let is_down = @input.kind_eq(ev.kind(), @c.EventKind::Down)
      let is_space = @input.kind_eq(ev.kind(), @c.EventKind::KeyDown) &&
        ev.code() == 32
      if is_down || is_space {
        flags.pending_remove = true
        flags.render_dirty = true
      }
    }),
  )
  ignore(
    dispatcher.on(viewport_id, fn(ev : @input.RoutedEvent) -> Unit {
      if @input.kind_eq(ev.kind(), @c.EventKind::Wheel) {
        let next = (scroll_y.get() - ev.delta() * wheel_step_dip)
          .max(0.0)
          .min(scroll_state.max_scroll)
        scroll_y.set(next)
        flags.scroll_events = flags.scroll_events + 1
      }
    }),
  )
  ignore(dispatcher.set_focus(button_id, time_us=0L))

  let timeline = @animation.Timeline::new()
  let empty_stats : @layout.LayoutStats = {
    recomputed_nodes: 0,
    reused_nodes: 0,
    total_nodes: 0,
    cache_hits: 0,
  }
  {
    rt,
    clicks,
    button_color,
    scroll_y,
    anim_progress,
    button_label,
    layout_effect,
    render_effect,
    flags,
    scroll_state,
    store,
    timeline,
    anim_track: None,
    measure,
    width_dip,
    height_dip,
    damage: { rects: [] },
    last_layout_us: 0L,
    last_build_us: 0L,
    last_layout_stats: empty_stats,
    last_update: None,
    button_text,
    image_resource: None,
    root_id,
    header_id,
    button_id,
    viewport_id,
    content_id,
    image_panel_id,
    footer_id,
    removable_id,
    row_ids,
    wheel_step_dip,
  }
}

///|
pub fn Scene::root_id(self : Scene) -> Int32 {
  self.root_id
}

///|
pub fn Scene::header_id(self : Scene) -> Int32 {
  self.header_id
}

///|
pub fn Scene::button_id(self : Scene) -> Int32 {
  self.button_id
}

///|
pub fn Scene::viewport_id(self : Scene) -> Int32 {
  self.viewport_id
}

///|
pub fn Scene::removable_id(self : Scene) -> Int32 {
  self.removable_id
}

///|
pub fn Scene::image_panel_id(self : Scene) -> Int32 {
  self.image_panel_id
}

///|
pub fn Scene::row_ids(self : Scene) -> Array[Int32] {
  self.row_ids.copy()
}

///|
pub fn Scene::widget_bounds(self : Scene, id : Int32) -> @c.Rect? {
  self.store.bounds.get(id)
}

///|
pub fn Scene::button_bounds(self : Scene) -> @c.Rect? {
  self.store.bounds.get(self.button_id)
}

///|
pub fn Scene::viewport_bounds(self : Scene) -> @c.Rect? {
  self.store.bounds.get(self.viewport_id)
}

///|
pub fn Scene::removable_bounds(self : Scene) -> @c.Rect? {
  self.store.bounds.get(self.removable_id)
}

///|
pub fn Scene::click_count(self : Scene) -> Int32 {
  self.clicks.get()
}

///|
pub fn Scene::button_color(self : Scene) -> UInt32 {
  self.button_color.get()
}

///|
pub fn Scene::button_label_text(self : Scene) -> String {
  self.button_text
}

///|
pub fn Scene::scroll_y(self : Scene) -> Double {
  self.scroll_y.get()
}

///|
pub fn Scene::max_scroll(self : Scene) -> Double {
  self.scroll_state.max_scroll
}

///|
pub fn Scene::animation_progress(self : Scene) -> Double {
  self.anim_progress.get()
}

///|
pub fn Scene::is_removed(self : Scene) -> Bool {
  self.flags.removed
}

///|
pub fn Scene::focus_id(self : Scene) -> Int32 {
  self.store.dispatcher.focused()
}

///|
fn WidgetKind::name(self : WidgetKind) -> String {
  match self {
    Root => "root"
    Header => "header"
    Button => "button"
    Viewport => "viewport"
    Content => "content"
    Row => "row"
    ImagePanel => "image_panel"
    Footer => "footer"
    Removable => "removable"
  }
}

///|
pub fn Scene::widget_kind_name(self : Scene, id : Int32) -> String {
  match self.store.nodes.get(id) {
    Some(info) => info.kind.name()
    None => "unknown"
  }
}

///|
pub fn Scene::input_event_count(self : Scene) -> Int64 {
  self.flags.input_events
}

///|
pub fn Scene::scroll_event_count(self : Scene) -> Int32 {
  self.flags.scroll_events
}

///|
pub fn Scene::effect_run_count(self : Scene) -> Int64 {
  self.flags.effect_runs
}

///|
pub fn Scene::last_layout_us(self : Scene) -> Int64 {
  self.last_layout_us
}

///|
pub fn Scene::last_build_us(self : Scene) -> Int64 {
  self.last_build_us
}

///|
pub fn Scene::last_layout_stats(self : Scene) -> @layout.LayoutStats {
  self.last_layout_stats
}

///|
pub fn Scene::last_update(self : Scene) -> @animation.FrameUpdate? {
  self.last_update
}

///|
pub fn Scene::tree_stats(self : Scene) -> @widget_tree.TreeStats {
  self.store.tree.stats()
}

///|
pub fn Scene::tree_has_node(self : Scene, id : Int32) -> Bool {
  self.store.tree.contains(node_id(id))
}

///|
pub fn Scene::dispatcher_has_node(self : Scene, id : Int32) -> Bool {
  self.store.dispatcher.has_node(id)
}

///|
pub fn Scene::dispatcher_hit_test(self : Scene, x : Double, y : Double) -> Int32 {
  self.store.dispatcher.hit_test(x, y)
}

///|
pub fn Scene::is_dirty(self : Scene) -> Bool {
  self.flags.layout_dirty || self.flags.render_dirty
}

///|
pub fn Scene::has_active_animation(self : Scene) -> Bool {
  self.timeline.has_pending_work()
}

///|
pub fn Scene::request_frame(self : Scene) -> Bool {
  self.timeline.request_frame()
}

///|
pub fn Scene::set_image_resource(
  self : Scene,
  id : @c.ResourceId?,
) -> Unit {
  self.image_resource = id
  self.flags.render_dirty = true
  self.mark_all_dirty()
}

///|
fn Scene::mark_damage(self : Scene, rect : @c.Rect) -> Unit {
  self.damage = @spatial_index.damage_add(self.damage, rect)
}

///|
fn Scene::damage_widget(self : Scene, id : Int32) -> Unit {
  match self.store.bounds.get(id) {
    Some(rect) => self.mark_damage(rect)
    None => ()
  }
}

///|
pub fn Scene::mark_all_dirty(self : Scene) -> Unit {
  self.flags.layout_dirty = true
  self.flags.render_dirty = true
  let full : @c.Rect = {
    x: 0.0,
    y: 0.0,
    w: self.width_dip,
    h: self.height_dip,
  }
  self.mark_damage(full)
}

///|
pub fn Scene::set_viewport_size(
  self : Scene,
  width_dip : Double,
  height_dip : Double,
) -> Unit {
  if width_dip != self.width_dip || height_dip != self.height_dip {
    self.width_dip = width_dip
    self.height_dip = height_dip
    self.mark_all_dirty()
  }
}

///|
pub fn Scene::width_dip(self : Scene) -> Double {
  self.width_dip
}

///|
pub fn Scene::height_dip(self : Scene) -> Double {
  self.height_dip
}

///|
fn Scene::sync_button_style(self : Scene) -> Unit {
  let label = try {
    self.button_label.get()
  } catch {
    _ => self.button_text
  }
  if label != self.button_text {
    self.button_text = label
    let metrics = self.measure.measure(label, 16.0, 0.0)
    let style = @layout.NodeStyle::leaf(metrics.width + 30.0, metrics.height + 16.0)
      .with_shrink(0.0)
    if self.store.set_style(self.button_id, style, label) {
      ignore(self.store.tree.mark_dirty(node_id(self.button_id)))
      self.flags.layout_dirty = true
    }
    self.damage_widget(self.button_id)
  }
  match self.store.nodes.get(self.button_id) {
    Some(info) =>
      if info.color != self.button_color.get() {
        self.store.nodes.set(
          self.button_id,
          { ..info, color: self.button_color.get() },
        )
        self.damage_widget(self.button_id)
      }
    None => ()
  }
}

///|
fn Scene::recompute_layout(self : Scene) -> Result[Unit, String] {
  let root_layout = self.store.layout_of.get(self.root_id).unwrap()
  let constraints : @c.Constraints = {
    min_w: self.width_dip,
    max_w: self.width_dip,
    min_h: self.height_dip,
    max_h: self.height_dip,
  }
  let layout_start = @task_queue.monotonic_time_us()
  let output = match self.store.layout.compute(root_layout, constraints) {
    Err(e) => return Err("layout compute failed: " + e)
    Ok(out) => out
  }
  let layout_end = @task_queue.monotonic_time_us()
  self.last_layout_us = if layout_end >= layout_start {
    layout_end - layout_start
  } else {
    0L
  }
  self.last_layout_stats = output.stats
  for id in self.store.node_ids {
    if self.store.is_active(id) {
      let layout_id = self.store.layout_of.get(id).unwrap()
      match output.find(layout_id) {
        Some(res) => {
          let rect = res.bounds
          self.store.bounds.set(id, rect)
          if self.store.is_registered(id) {
            ignore(self.store.dispatcher.set_rect(id, rect))
          }
          ignore(self.store.spatial.insert(id, rect))
        }
        None => ()
      }
    }
  }
  match self.store.bounds.get(self.viewport_id) {
    Some(vb) =>
      match self.store.bounds.get(self.content_id) {
        Some(cb) => {
          let max_scroll = (cb.h - vb.h).max(0.0)
          self.scroll_state.max_scroll = max_scroll
          if self.scroll_y.get() > max_scroll {
            self.scroll_y.set(max_scroll)
          }
        }
        None => ()
      }
    None => ()
  }
  ignore(self.store.tree.clear_all_dirty())
  Ok(())
}

///|
fn Scene::push_fill(
  _self : Scene,
  builder : @display_list.DisplayListBuilder,
  rect : @c.Rect,
  color : UInt32,
) -> Result[Unit, String] {
  match builder.fill(rect, color) {
    Err(e) => Err(draw_error_to_string(e))
    Ok(_) => Ok(())
  }
}

///|
fn Scene::push_line(
  _self : Scene,
  builder : @display_list.DisplayListBuilder,
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  width : Double,
  color : UInt32,
) -> Result[Unit, String] {
  match builder.line(x1, y1, x2, y2, width, color) {
    Err(e) => Err(draw_error_to_string(e))
    Ok(_) => Ok(())
  }
}

///|
fn Scene::push_text(
  _self : Scene,
  builder : @display_list.DisplayListBuilder,
  text : String,
  rect : @c.Rect,
  font_size : Double,
  color : UInt32,
) -> Result[Unit, String] {
  match builder.text(text, rect, font_size, color) {
    Err(e) => Err(draw_error_to_string(e))
    Ok(_) => Ok(())
  }
}

///|
fn Scene::draw_widgets(
  self : Scene,
  builder : @display_list.DisplayListBuilder,
) -> Result[Unit, String] {
  match self.store.nodes.get(self.header_id) {
    Some(info) =>
      match self.store.bounds.get(self.header_id) {
        Some(b) => {
          match
            self.push_text(builder, info.text, b, info.font_size, 0xFFE6EEF8U) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
          let progress = self.anim_progress.get().max(0.0).min(1.0)
          let track : @c.Rect = { x: b.x, y: b.y + b.h + 2.0, w: b.w, h: 4.0 }
          match self.push_fill(builder, track, 0xFF263244U) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
          if progress > 0.0 {
            let bar : @c.Rect = { x: track.x, y: track.y, w: track.w * progress, h: track.h }
            match self.push_fill(builder, bar, 0xFF5BD6A6U) {
              Err(e) => return Err(e)
              Ok(_) => ()
            }
          }
        }
        None => ()
      }
    None => ()
  }
  match self.store.nodes.get(self.button_id) {
    Some(info) =>
      match self.store.bounds.get(self.button_id) {
        Some(b) => {
          let color = self.button_color.get()
          match self.push_fill(builder, b, color) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
          match
            self.push_line(builder, b.x, b.y, b.x + b.w, b.y, 1.0, 0xFFB8C4D9U) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
          match
            self.push_line(
              builder,
              b.x,
              b.y + b.h,
              b.x + b.w,
              b.y + b.h,
              1.0,
              0xFFB8C4D9U,
            ) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
          if b.w > 24.0 && b.h > 16.0 {
            let label_rect : @c.Rect = {
              x: b.x + 12.0,
              y: b.y + 8.0,
              w: b.w - 24.0,
              h: b.h - 16.0,
            }
            match
              self.push_text(
                builder,
                self.button_text,
                label_rect,
                16.0,
                0xFFFFFFFFU,
              ) {
              Err(e) => return Err(e)
              Ok(_) => ()
            }
          }
        }
        None => ()
      }
    None => ()
  }
  match self.store.bounds.get(self.viewport_id) {
    Some(vb) => {
      match builder.push_clip(vb) {
        Err(e) => return Err(draw_error_to_string(e))
        Ok(_) => ()
      }
      match self.push_fill(builder, vb, 0xFF0D1118U) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      let scroll = self.scroll_y.get()
      match builder.push_offset(0.0, -scroll) {
        Err(e) => return Err(draw_error_to_string(e))
        Ok(_) => ()
      }
      let visible_box : @c.Rect = {
        x: vb.x,
        y: vb.y + scroll,
        w: vb.w,
        h: vb.h,
      }
      let visible_ids = self.store.spatial.query_intersects(visible_box)
      for id in visible_ids {
        match self.store.nodes.get(id) {
          Some(widget) =>
            if widget.kind is Row {
              match self.store.bounds.get(id) {
                Some(rb) => {
                  match self.push_fill(builder, rb, widget.color) {
                    Err(e) => return Err(e)
                    Ok(_) => ()
                  }
                  let label_rect : @c.Rect = {
                    x: rb.x + 8.0,
                    y: rb.y + 4.0,
                    w: rb.w - 16.0,
                    h: rb.h - 8.0,
                  }
                  match
                    self.push_text(
                      builder,
                      widget.text,
                      label_rect,
                      widget.font_size,
                      0xFFD7E2F0U,
                    ) {
                    Err(e) => return Err(e)
                    Ok(_) => ()
                  }
                }
                None => ()
              }
            }
          None => ()
        }
      }
      match builder.pop_offset() {
        Err(e) => return Err(draw_error_to_string(e))
        Ok(_) => ()
      }
      let max_scroll = self.scroll_state.max_scroll
      if max_scroll > 0.0 {
        let track_w = 5.0
        let track_x = vb.x + vb.w - track_w - 2.0
        let thumb_h = (vb.h * (vb.h / (vb.h + max_scroll)))
          .max(18.0)
          .min(vb.h)
        let ratio = (self.scroll_y.get() / max_scroll).max(0.0).min(1.0)
        let thumb_y = vb.y + ratio * (vb.h - thumb_h)
        match
          self.push_fill(
            builder,
            { x: track_x, y: vb.y, w: track_w, h: vb.h },
            0xFF1B2433U,
          ) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        match
          self.push_fill(
            builder,
            { x: track_x, y: thumb_y, w: track_w, h: thumb_h },
            0xFF5A6B85U,
          ) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      }
      match builder.pop_clip() {
        Err(e) => return Err(draw_error_to_string(e))
        Ok(_) => ()
      }
    }
    None => ()
  }
  match self.store.bounds.get(self.image_panel_id) {
    Some(b) => {
      match self.push_fill(builder, b, 0xFF1A2330U) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      let inner : @c.Rect = { x: b.x + 8.0, y: b.y + 8.0, w: b.w - 16.0, h: b.h - 16.0 }
      match self.image_resource {
        Some(id) =>
          match builder.image(id, inner) {
            Err(e) => return Err(draw_error_to_string(e))
            Ok(_) => ()
          }
        None =>
          match self.push_fill(builder, inner, 0xFF2A3A52U) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
      }
    }
    None => ()
  }
  match self.store.nodes.get(self.footer_id) {
    Some(info) =>
      match self.store.bounds.get(self.footer_id) {
        Some(b) => {
          match
            self.push_text(builder, info.text, b, info.font_size, 0xFF9FB0C8U) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
        }
        None => ()
      }
    None => ()
  }
  if !self.flags.removed {
    match self.store.nodes.get(self.removable_id) {
      Some(info) =>
        match self.store.bounds.get(self.removable_id) {
          Some(b) => {
            match self.push_fill(builder, b, info.color) {
              Err(e) => return Err(e)
              Ok(_) => ()
            }
            match
              self.push_line(builder, b.x, b.y, b.x + b.w, b.y, 1.0, 0xFFFFD7A8U) {
              Err(e) => return Err(e)
              Ok(_) => ()
            }
            if b.w > 24.0 && b.h > 12.0 {
              let label_rect : @c.Rect = {
                x: b.x + 12.0,
                y: b.y + 6.0,
                w: b.w - 24.0,
                h: b.h - 12.0,
              }
              match
                self.push_text(
                  builder,
                  info.text,
                  label_rect,
                  info.font_size,
                  0xFFFFFFFFU,
                ) {
                Err(e) => return Err(e)
                Ok(_) => ()
              }
            }
          }
          None => ()
        }
      None => ()
    }
  }
  Ok(())
}

///|
/// Recompute layout (incremental; layout reuses cached nodes when unchanged),
/// build the complete draw list, and publish an immutable FrameSnapshot with
/// normalized damage. Resets pending dirty and damage state.
pub fn Scene::build_snapshot(
  self : Scene,
  seq : Int64,
  scale : Double,
) -> Result[@c.FrameSnapshot, String] {
  let build_start = @task_queue.monotonic_time_us()
  self.sync_button_style()
  match self.recompute_layout() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let builder = @display_list.DisplayListBuilder::new()
  match
    self.push_fill(
      builder,
      { x: 0.0, y: 0.0, w: self.width_dip, h: self.height_dip },
      0xFF141821U,
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.draw_widgets(builder) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let damage = @spatial_index.damage_normalize(self.damage)
  let snapshot = match builder.publish(seq, scale, damage) {
    Err(e) =>
      return Err("display list publish failed: " + draw_error_to_string(e))
    Ok(s) => s
  }
  let build_end = @task_queue.monotonic_time_us()
  self.last_build_us = if build_end >= build_start {
    build_end - build_start
  } else {
    0L
  }
  self.damage = { rects: [] }
  self.flags.layout_dirty = false
  self.flags.render_dirty = false
  Ok(snapshot)
}

///|
/// Dispatch one input event through the component tree (capture/target/bubble),
/// apply focus/removal/animation follow-ups, and mark damage.
pub fn Scene::dispatch_event(
  self : Scene,
  ev : @c.InputEvent,
  now_us : Int64,
) -> @input.DispatchReport {
  self.flags.input_events = self.flags.input_events + 1L
  let report = self.store.dispatcher.dispatch(ev)
  match ev.kind {
    @c.EventKind::Down => {
      if report.target == self.button_id {
        ignore(
          self.store.dispatcher.set_focus(self.button_id, time_us=ev.time_us),
        )
      } else if report.target == self.removable_id && !self.flags.removed {
        ignore(
          self.store.dispatcher.set_focus(
            self.removable_id,
            time_us=ev.time_us,
          ),
        )
      }
    }
    _ => ()
  }
  if self.flags.pending_remove {
    self.flags.pending_remove = false
    ignore(self.remove_removable(ev.time_us))
  }
  if self.flags.animation_requested {
    self.flags.animation_requested = false
    let anim_now = if now_us > 0L {
      now_us
    } else if self.flags.pending_anim_us > 0L {
      self.flags.pending_anim_us
    } else {
      ev.time_us
    }
    self.start_pulse_animation(anim_now)
  }
  self.sync_button_style()
  if report.target != 0 {
    self.damage_widget(report.target)
  }
  report
}

///|
/// Remove the keyed "removable" child from the component tree, layout tree,
/// input dispatcher and spatial index. Returns true on the first removal.
pub fn Scene::remove_removable(self : Scene, now_us : Int64) -> Bool {
  if self.flags.removed {
    return false
  }
  let root_nid = node_id(self.root_id)
  let res = self.store.tree.remove_child_by_key(root_nid, "removable")
  match res {
    Err(_) => return false
    Ok(_) => ()
  }
  ignore(self.store.tree.mark_dirty(root_nid))
  let layout_id = self.store.layout_of.get(self.removable_id).unwrap()
  let root_layout = self.store.layout_of.get(self.root_id).unwrap()
  ignore(self.store.layout.remove_child(root_layout, layout_id))
  match self.store.bounds.get(self.removable_id) {
    Some(b) => self.mark_damage(b)
    None => ()
  }
  self.store.deactivate(self.removable_id, now_us)
  self.flags.removed = true
  self.flags.layout_dirty = true
  self.flags.render_dirty = true
  true
}

///|
/// Start a one-shot 600ms pulse animation on the progress bar.
pub fn Scene::start_pulse_animation(self : Scene, now_us : Int64) -> Unit {
  match self.anim_track {
    Some(id) => ignore(self.timeline.cancel(id))
    None => ()
  }
  let id = self.timeline.add_track_now(
    now_us,
    0L,
    600_000L,
    0.0,
    1.0,
    @animation.Easing::EaseOut,
    None,
  )
  self.anim_track = Some(id)
  self.anim_progress.set(0.0)
  self.flags.render_dirty = true
  match self.store.bounds.get(self.header_id) {
    Some(b) => self.mark_damage(b)
    None => ()
  }
}

///|
/// Sample the animation timeline at a monotonic microsecond timestamp.
/// Returns true while more frames are required.
pub fn Scene::sample_animation(self : Scene, now_us : Int64) -> Bool {
  let update = self.timeline.sample(now_us)
  let mut changed = false
  for sample in update.samples {
    self.anim_progress.set(sample.value)
    changed = true
  }
  if update.completed.length() > 0 {
    self.anim_progress.set(1.0)
    changed = true
  }
  if changed {
    match self.store.bounds.get(self.header_id) {
      Some(b) => self.mark_damage(b)
      None => ()
    }
  }
  self.last_update = Some(update)
  self.timeline.has_pending_work()
}

///|
pub fn Scene::pause_animation(self : Scene, now_us : Int64) -> Int32 {
  self.timeline.pause_all(now_us)
}

///|
pub fn Scene::resume_animation(self : Scene, now_us : Int64) -> Int32 {
  self.timeline.resume_all(now_us)
}

///|
pub fn Scene::dispose(self : Scene) -> Unit {
  self.layout_effect.dispose()
  self.render_effect.dispose()
  self.button_label.dispose()
  self.clicks.dispose()
  self.button_color.dispose()
  self.scroll_y.dispose()
  self.anim_progress.dispose()
  self.rt.dispose_all()
  ignore(self.timeline.cancel_all())
  self.store.dispatcher.clear()
  self.store.spatial.clear()
}

///|
pub fn Scene::new(
  measure : &@c.Measure,
  width_dip : Double,
  height_dip : Double,
) -> Scene {
  Scene::create_with_step(measure, width_dip, height_dip, @c.R3_DEFAULT_WHEEL_STEP_DIP)
}

///|
pub fn Scene::new_with_wheel_step(
  measure : &@c.Measure,
  width_dip : Double,
  height_dip : Double,
  wheel_step_dip : Double,
) -> Result[Scene, String] {
  match @c.r3_positive_finite(wheel_step_dip, "wheel_step_dip") {
    Err(e) => return Err(e)
    Ok(step) => Ok(Scene::create_with_step(measure, width_dip, height_dip, step))
  }
}

///|
pub fn Scene::wheel_step_dip(self : Scene) -> Double {
  self.wheel_step_dip
}
