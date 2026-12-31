// R4.3 wiring: variable-height virtual list index (C03) + scroll state/config
// (C04, 48 DIP default / 24 legacy fallback) into the runtime scene node pool
// (widget_tree ComponentTree + spatial index), with reuse_plan driven node
// creation/release, per-slot/generation row texture caching, the declared 4096
// damage-rect full-redraw fallback and software compositor pixel parity checks.

///|
pub(all) struct R4ReuseReport {
  first : Int32
  last_exclusive : Int32
  active_nodes : Int32
  created : Int32
  reused : Int32
  released : Int32
  top_spacer : Double
  bottom_spacer : Double
  redraw_full : Bool
  redraw_reason : String
  repaint_area : Double
  damage_rects : Int32
  prefix_queries : Int32
  anchor_key : Int64
  scroll_offset : Double
}

///|
pub(all) struct R4ScrollReport {
  offset : Double
  consumed_dip : Double
  residual_dip : Double
  needs_next_frame : Bool
}

///|
priv struct R4RowNode {
  key : Int64
  slot : Int32
  node : @c.NodeId
  rect : @c.Rect
  tex_slot : Int32
  tex_generation : Int32
  tex_w : Int32
  tex_h : Int32
  tex_dpi : Int32
  tex_device_gen : Int32
  tex_valid : Bool
}

///|
pub struct R4VirtualView {
  priv list : @virtual_list.VirtualList
  priv scroll : @scrolling.ScrollState
  priv mut config : @scrolling.ScrollConfig
  priv spatial : @spatial_index.SpatialIndex
  priv tree : @widget_tree.ComponentTree
  priv root : @c.NodeId
  priv live : Map[Int64, R4RowNode]
  priv mut live_keys : Array[Int64]
  priv slot_generations : Map[Int32, Int32]
  priv free_slots : Array[Int32]
  priv mut next_slot : Int32
  priv mut viewport_w : Double
  priv mut viewport_h : Double
  priv mut dpi : Int32
  priv mut device_generation : Int32
  priv mut pool : @compositor.MockTexturePool
  priv mut prev_pixels : Array[UInt32]
  priv mut prev_scroll_x_px : Double
  priv mut prev_scroll_y_px : Double
  priv mut prev_valid : Bool
  priv mut prev_scroll_offset : Double
  priv mut prev_w : Int32
  priv mut prev_h : Int32
  priv mut pixel_parity : Bool
  priv mut last_diff_mismatches : Int32
  priv mut last_diff_identical : Bool
  priv mut active_nodes : Int32
  priv mut created_total : Int32
  priv mut released_total : Int32
  priv mut reused_total : Int32
  priv mut repaint_area : Double
  priv mut redraw_full : Bool
  priv mut redraw_reason : String
  priv mut damage_rects : Int32
  priv mut full_redraws : Int32
  priv mut incremental_redraws : Int32
  priv mut force_full_reason : String
  priv dirty_keys : Map[Int64, Bool]
  priv mut texture_allocations : Int32
  priv mut texture_invalidations : Int32
  priv mut texture_live : Int32
  priv mut forced_extra_damage : Int32
  priv mut last_first : Int32
  priv mut last_last : Int32
  priv mut last_top_spacer : Double
  priv mut last_bottom_spacer : Double
  priv mut last_anchor_key : Int64
}

///|
pub fn R4VirtualView::new(
  estimated_height : Double,
  overscan : Int32,
  viewport_w : Double,
  viewport_h : Double,
  wheel_step_dip : Double,
) -> Result[R4VirtualView, String] {
  let list = match @virtual_list.VirtualList::new(estimated_height, overscan, viewport_h) {
    Err(e) => return Err("virtual list: " + e)
    Ok(l) => l
  }
  let scroll = match @scrolling.ScrollState::new(viewport_h, 0.0) {
    Err(e) => return Err("scroll state: " + e)
    Ok(s) => s
  }
  let config = match @scrolling.ScrollConfig::direct(wheel_step_dip) {
    Err(e) => return Err("scroll config: " + e)
    Ok(c) => c
  }
  let tree = @widget_tree.ComponentTree::new()
  let root = tree.root_id()
  let pool = match @compositor.MockTexturePool::new(64, 1) {
    Err(e) => return Err("pool: " + e)
    Ok(p) => p
  }
  Ok({
    list,
    scroll,
    config,
    spatial: @spatial_index.SpatialIndex::new(),
    tree,
    root,
    live: {},
    live_keys: [],
    slot_generations: {},
    free_slots: [],
    next_slot: 1,
    viewport_w,
    viewport_h,
    dpi: 96,
    device_generation: 1,
    pool,
    prev_pixels: [],
    prev_scroll_x_px: 0.0,
    prev_scroll_y_px: 0.0,
    prev_valid: false,
    prev_scroll_offset: 0.0,
    prev_w: 0,
    prev_h: 0,
    pixel_parity: false,
    last_diff_mismatches: 0,
    last_diff_identical: true,
    active_nodes: 0,
    created_total: 0,
    released_total: 0,
    reused_total: 0,
    repaint_area: 0.0,
    redraw_full: true,
    redraw_reason: "initial",
    damage_rects: 0,
    full_redraws: 0,
    incremental_redraws: 0,
    force_full_reason: "initial",
    dirty_keys: {},
    texture_allocations: 0,
    texture_invalidations: 0,
    texture_live: 0,
    forced_extra_damage: 0,
    last_first: 0,
    last_last: 0,
    last_top_spacer: 0.0,
    last_bottom_spacer: 0.0,
    last_anchor_key: 0L,
  })
}

///|
pub fn R4VirtualView::set_smooth_inertia(
  self : R4VirtualView,
  smooth : Bool,
  inertia : Bool,
  friction : Double,
) -> Result[Unit, String] {
  let next = self.config.with_smooth(smooth).with_inertia(inertia)
  let next = match next.with_friction(friction) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  match next.validate() {
    Err(e) => Err(e)
    Ok(_) => {
      self.config = next
      Ok(())
    }
  }
}

///|
pub fn R4VirtualView::wheel_step_dip(self : R4VirtualView) -> Double {
  self.config.wheel_step_dip
}

///|
pub fn R4VirtualView::enable_pixel_parity(self : R4VirtualView, enabled : Bool) -> Unit {
  self.pixel_parity = enabled
}

///|
pub fn R4VirtualView::inject_extra_damage_for_test(self : R4VirtualView, count : Int32) -> Unit {
  self.forced_extra_damage = count.max(0)
}

///|
pub fn R4VirtualView::set_count(self : R4VirtualView, n : Int32) -> Unit {
  self.list.set_count(n)
  self.sync_scroll_bounds()
  self.force_full_reason = "count_reset"
}

///|
fn R4VirtualView::sync_scroll_bounds(self : R4VirtualView) -> Unit {
  ignore(self.scroll.set_bounds(self.viewport_h, self.list.total_height()))
}

///|
pub fn R4VirtualView::append_row(
  self : R4VirtualView,
  key : Int64,
  height : Double?,
) -> Result[Int32, String] {
  match self.list.append(key, height) {
    Err(e) => Err(e)
    Ok(index) => {
      self.sync_scroll_bounds()
      self.dirty_keys.set(key, true)
      self.force_full_reason = "row_inserted"
      Ok(index)
    }
  }
}

///|
pub fn R4VirtualView::scroll_offset(self : R4VirtualView) -> Double {
  self.scroll.offset()
}

///|
pub fn R4VirtualView::max_scroll_offset(self : R4VirtualView) -> Double {
  self.scroll.max_offset()
}

///|
pub fn R4VirtualView::total_height(self : R4VirtualView) -> Double {
  self.list.total_height()
}

///|
pub fn R4VirtualView::prefix_query_count(self : R4VirtualView) -> Int32 {
  self.list.prefix_query_count()
}

///|
/// Wheel input in notches. Positive moves content down (decreases offset).
/// Returns consumed/residual DIP so a parent scroller can consume the rest.
pub fn R4VirtualView::wheel(
  self : R4VirtualView,
  delta_notches : Double,
  now_us : Int64,
) -> Result[R4ScrollReport, String] {
  let out = match self.scroll.apply_wheel(delta_notches, now_us, self.config) {
    Err(e) => return Err(e)
    Ok(o) => o
  }
  Ok({
    offset: out.offset,
    consumed_dip: out.consumed_dip,
    residual_dip: out.residual_dip,
    needs_next_frame: out.needs_next_frame,
  })
}

///|
pub fn R4VirtualView::tick(self : R4VirtualView, now_us : Int64) -> Result[Bool, String] {
  let out = match self.scroll.tick(now_us, self.config) {
    Err(e) => return Err(e)
    Ok(o) => o
  }
  Ok(out.needs_next_frame)
}

///|
pub fn R4VirtualView::stop_animation(self : R4VirtualView) -> Unit {
  self.scroll.stop()
}

///|
fn R4VirtualView::set_offset_checked(
  self : R4VirtualView,
  offset : Double,
) -> Result[Unit, String] {
  match self.scroll.set_offset(offset) {
    Err(e) => Err(e)
    Ok(_) => {
      self.dirty_keys.set(-1L, true)
      Ok(())
    }
  }
}

///|
pub fn R4VirtualView::jump_to_offset(
  self : R4VirtualView,
  offset : Double,
) -> Result[Unit, String] {
  self.set_offset_checked(offset)
}

///|
pub fn R4VirtualView::jump_to_key(
  self : R4VirtualView,
  key : Int64,
  align_bottom : Bool,
) -> Result[Unit, String] {
  let off = match self.list.offset_of_key(key, align_bottom) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  self.set_offset_checked(off)
}

///|
pub fn R4VirtualView::jump_to_end(self : R4VirtualView) -> Result[Unit, String] {
  let off = self.list.scroll_to_end()
  self.set_offset_checked(off)
}

///|
pub fn R4VirtualView::set_viewport(
  self : R4VirtualView,
  width : Double,
  height : Double,
) -> Result[Unit, String] {
  match @c.r3_positive_finite(width, "width") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match @c.r3_positive_finite(height, "height") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.viewport_w = width
  self.viewport_h = height
  ignore(self.list.set_viewport_extent(height))
  match self.scroll.set_bounds(height, self.list.total_height()) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.invalidate_all_textures()
  self.force_full_reason = "viewport_resize"
  Ok(())
}

///|
pub fn R4VirtualView::set_dpi(self : R4VirtualView, dpi : Int32) -> Result[Unit, String] {
  if dpi < 48 || dpi > 960 {
    return Err("dpi out of range: \{dpi}")
  }
  if dpi == self.dpi {
    return Ok(())
  }
  self.dpi = dpi
  self.invalidate_all_textures()
  self.force_full_reason = "dpi_change"
  Ok(())
}

///|
pub fn R4VirtualView::note_device_generation(self : R4VirtualView, generation : Int32) -> Unit {
  if generation == self.device_generation {
    return
  }
  self.device_generation = generation
  self.invalidate_all_textures()
  match @compositor.MockTexturePool::new(64, generation) {
    Ok(p) => self.pool = p
    Err(_) => ()
  }
  self.prev_valid = false
  self.force_full_reason = "device_generation"
}

///|
fn R4VirtualView::invalidate_all_textures(self : R4VirtualView) -> Unit {
  for key, node in self.live {
    if node.tex_valid {
      self.free_slots.push(node.tex_slot)
      self.live.set(key, { ..node, tex_valid: false })
    }
  }
  self.texture_invalidations = self.texture_invalidations + 1
  self.prev_valid = false
  self.texture_live = 0
}

///|
fn R4VirtualView::allocate_texture(
  self : R4VirtualView,
  node : R4RowNode,
  w_px : Int32,
  h_px : Int32,
) -> R4RowNode {
  let slot = if self.free_slots.length() > 0 {
    let s = self.free_slots.pop().unwrap()
    s
  } else {
    let s = self.next_slot
    self.next_slot = self.next_slot + 1
    s
  }
  let prev_gen = match self.slot_generations.get(slot) {
    Some(g) => g
    None => 0
  }
  let gen = prev_gen + 1
  self.slot_generations.set(slot, gen)
  self.texture_allocations = self.texture_allocations + 1
  self.texture_live = self.texture_live + 1
  {
    ..node,
    tex_slot: slot,
    tex_generation: gen,
    tex_w: w_px,
    tex_h: h_px,
    tex_dpi: self.dpi,
    tex_device_gen: self.device_generation,
    tex_valid: true,
  }
}

///|
fn R4VirtualView::release_texture(self : R4VirtualView, node : R4RowNode) -> Unit {
  if node.tex_valid {
    self.free_slots.push(node.tex_slot)
    if self.texture_live > 0 {
      self.texture_live = self.texture_live - 1
    }
  }
}

///|
/// Corrects one row height while preserving the pixel position of the first
/// visible anchored row.
pub fn R4VirtualView::correct_row_height(
  self : R4VirtualView,
  index : Int32,
  new_height : Double,
) -> Result[Double, String] {
  let offset = self.scroll.offset()
  let range = match self.list.visible_range(offset.min(self.list.total_height()), self.viewport_h) {
    Err(e) => return Err(e)
    Ok(r) => r
  }
  let anchor_key = match self.list.key_at(range.first) {
    Some(k) => k
    None => -1L
  }
  let offset_in_row = if anchor_key > 0L {
    offset - self.list.prefix_height(range.first)
  } else {
    0.0
  }
  match self.list.set_height(index, new_height) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.sync_scroll_bounds()
  if anchor_key > 0L {
    match self.list.anchored_offset(anchor_key, offset_in_row) {
      Ok(off) => {
        ignore(self.scroll.set_offset(off))
      }
      Err(_) => ()
    }
  }
  match self.list.key_at(index) {
    Some(k) => {
      self.dirty_keys.set(k, true)
      self.force_full_reason = "row_height_corrected"
    }
    None => ()
  }
  Ok(self.scroll.offset())
}

///|
fn R4VirtualView::row_color(key : Int64) -> UInt32 {
  let v = ((key * 2654435761L) >> 8) & 0x00FFFFFFL
  0xFF000000U | v.to_int().to_uint()
}

///|
/// Synchronizes the visible window at the current scroll offset: releases
/// nodes outside the plan, reuses existing nodes, creates missing ones,
/// allocates row textures, computes damage and decides incremental vs full
/// redraw. With pixel parity enabled it renders an incremental frame and a
/// full reference frame and compares them pixel by pixel.
pub fn R4VirtualView::sync(self : R4VirtualView) -> Result[R4ReuseReport, String] {
  let offset = self.scroll.offset()
  let plan = match self.list.reuse_plan(self.live_keys, offset, self.viewport_h) {
    Err(e) => return Err(e)
    Ok(p) => p
  }
  let w_px = ((self.viewport_w * self.dpi.to_double()) / 96.0).round().to_int().max(1)
  let h_px = ((self.viewport_h * self.dpi.to_double()) / 96.0).round().to_int().max(1)
  let scale = self.dpi.to_double() / 96.0
  let damaged : Array[@c.Rect] = []
  // 1. Release nodes outside the visible plan.
  for key in plan.release_keys {
    match self.live.get(key) {
      Some(node) => {
        self.release_texture(node)
        ignore(self.tree.release(node.node))
        ignore(self.spatial.remove(node.node.value))
        self.live.remove(key)
        self.dirty_keys.remove(key)
        self.released_total = self.released_total + 1
      }
      None => ()
    }
  }
  let next_keys : Array[Int64] = []
  // 2. Reuse keys in visible row order, updating rect and texture generations.
  let mut y_dip = self.list.prefix_height(plan.first) - offset
  for i in plan.first..<plan.last_exclusive {
    let key = match self.list.key_at(i) {
      Some(k) => k
      None => continue
    }
    let row_h = match self.list.height_of(i) {
      Some(h) => h
      None => 1.0
    }
    let rel_rect : @c.Rect = { x: 0.0, y: y_dip, w: self.viewport_w, h: row_h }
    y_dip = y_dip + row_h
    next_keys.push(key)
    if plan.reuse_keys.contains(key) {
      match self.live.get(key) {
        Some(node) => {
          let old = node.rect
          let changed = old.x != rel_rect.x || old.y != rel_rect.y ||
            old.w != rel_rect.w || old.h != rel_rect.h
          let mut n = { ..node, rect: rel_rect }
          // Verify node-pool key binding; a mismatch forces a full redraw.
          let bound = match self.tree.key_of(node.node) {
            Ok(Some(k)) => k == "row:\{key}"
            _ => false
          }
          if !bound {
            self.force_full_reason = "node_rebind"
            let fresh_key = "row:\{key}"
            ignore(self.tree.release(node.node))
            ignore(self.spatial.remove(node.node.value))
            let fresh = match self.tree.create_child(self.root, fresh_key) {
              Ok(id) => id
              Err(_) => node.node
            }
            n = { ..node, node: fresh, rect: rel_rect }
          }
          // Texture cache validity: size, DPI or device generation changes
          // invalidate the row texture (slot + generation bumped on realloc).
          let need_tex = !n.tex_valid || n.tex_w != w_px || n.tex_h != h_px ||
            n.tex_dpi != self.dpi || n.tex_device_gen != self.device_generation
          if need_tex {
            self.release_texture(n)
            n = self.allocate_texture(n, w_px, h_px)
          }
          let spatial_changed = old.y != rel_rect.y || old.h != rel_rect.h ||
            old.w != rel_rect.w
          if spatial_changed {
            ignore(self.spatial.update(n.node.value, rel_rect))
          } else {
            ignore(self.spatial.insert(n.node.value, rel_rect))
          }
          let _ = changed
          if self.dirty_keys.contains(key) {
            self.dirty_keys.remove(key)
            damaged.push(rel_rect)
          }
          self.reused_total = self.reused_total + 1
          self.live.set(key, n)
        }
        None => ()
      }
    } else {
      // 3. Create missing visible node in the pool and spatial index.
      let node_key = "row:\{key}"
      let node_id = match self.tree.create_child(self.root, node_key) {
        Err(_) => return Err("node pool create failed (key=\{key})")
        Ok(id) => id
      }
      let base : R4RowNode = {
        key,
        slot: node_id.value,
        node: node_id,
        rect: rel_rect,
        tex_slot: 0,
        tex_generation: 0,
        tex_w: 0,
        tex_h: 0,
        tex_dpi: 0,
        tex_device_gen: 0,
        tex_valid: false,
      }
      let with_tex = self.allocate_texture(base, w_px, h_px)
      ignore(self.spatial.insert(node_id.value, rel_rect))
      self.live.set(key, with_tex)
      self.dirty_keys.remove(key)
      self.created_total = self.created_total + 1
      damaged.push(rel_rect)
    }
  }
  self.live_keys = next_keys
  self.active_nodes = self.live_keys.length()
  // 4. Damage normalization and 4096 threshold fallback.
  let extra = self.forced_extra_damage
  self.forced_extra_damage = 0
  let damage_input = damaged
  for _ in 0..<extra {
    damage_input.push({ x: 0.0, y: 0.0, w: 1.0, h: 1.0 })
  }
  let empty : @c.DamageRegion = { rects: [] }
  let region = @spatial_index.damage_add_many(empty, damage_input)
  let normalized = @spatial_index.damage_rects_normalize_with_stats(region.rects)
  let raw_count = damage_input.length()
  let mut area = 0.0
  for r in normalized.0 {
    area = area + r.w * r.h
  }
  self.damage_rects = normalized.0.length()
  // 5. Compositor scroll plan / pixel parity.
  let layers : Array[@compositor.Layer] = []
  for key in self.live_keys {
    match self.live.get(key) {
      Some(node) => {
        // Row layer is expressed in world coordinates (content space).
        let layer_y = (node.rect.y + offset) * scale
        ignore(self.pool.ensure(node.node.value, self.device_generation))
        layers.push({
          id: node.node.value,
          x: 0.0,
          y: layer_y,
          w: self.viewport_w * scale,
          h: node.rect.h * scale,
          color: r4_row_color(key),
          alpha: 1.0,
          scale: 1.0,
          generation: self.device_generation,
          children: [],
        })
      }
      None => ()
    }
  }
  let sx_px = 0.0
  let sy_px = offset * scale
  let mut forced_reason = self.force_full_reason
  let mut plan_full = true
  let mut plan_area = self.viewport_w * self.viewport_h
  let mut plan_reason = "initial"
  if forced_reason == "" && !@spatial_index.damage_prefers_full_redraw(raw_count) {
    if self.pixel_parity {
      let plan = @compositor.plan_frame_scroll(
        layers,
        self.prev_scroll_x_px,
        self.prev_scroll_y_px,
        sx_px,
        sy_px,
        self.viewport_w * scale,
        self.viewport_h * scale,
        self.pool,
        self.device_generation,
      )
      plan_full = plan.full_redraw || !self.prev_valid
      plan_area = plan.redraw_area
      plan_reason = if !self.prev_valid { "no_prev_frame" } else { plan.reason }
      // Pixel parity reference: incremental update from previous pixels vs a
      // full redraw of the same frame.
      if self.prev_valid && self.prev_w == w_px && self.prev_h == h_px &&
        (w_px.to_int64() * h_px.to_int64()) <= 65536L && !plan_full {
        match
          @compositor.render_incremental_checked(
            self.prev_pixels,
            self.prev_scroll_x_px,
            self.prev_scroll_y_px,
            layers,
            plan,
            w_px,
            h_px,
            sx_px,
            sy_px,
            0xFF101418U,
          ) {
          Ok(inc) =>
            match @compositor.render_full_checked(layers, w_px, h_px, sx_px, sy_px, 0xFF101418U) {
              Ok(full) => {
                let diff = @compositor.compare_pixels(full, inc, w_px)
                self.last_diff_identical = !diff.different
                self.last_diff_mismatches = diff.mismatch_count
                self.prev_pixels = inc
              }
              Err(_) => {
                self.prev_pixels = inc
              }
            }
          Err(_) => {
            plan_full = true
            plan_reason = "incremental_error"
          }
        }
      } else if !plan_full {
        match @compositor.render_full_checked(layers, w_px, h_px, sx_px, sy_px, 0xFF101418U) {
          Ok(full) => self.prev_pixels = full
          Err(_) => ()
        }
      }
    } else {
      plan_full = false
      plan_reason = "reuse"
      let exposed = (offset - self.prev_scroll_offset).abs() * self.viewport_w
      plan_area = area + exposed
    }
  } else {
    plan_full = true
    plan_reason = if forced_reason != "" {
      forced_reason
    } else {
      "damage_threshold_4096"
    }
    forced_reason = ""
    if self.pixel_parity {
      match @compositor.render_full_checked(layers, w_px, h_px, sx_px, sy_px, 0xFF101418U) {
        Ok(full) => self.prev_pixels = full
        Err(_) => ()
      }
    }
  }
  if self.pixel_parity && plan_full {
    match
      @compositor.render_full_checked(
        layers,
        w_px,
        h_px,
        sx_px,
        sy_px,
        0xFF101418U,
      ) {
      Ok(full) => self.prev_pixels = full
      Err(_) => ()
    }
  }
  self.force_full_reason = ""
  self.prev_valid = true
  self.prev_scroll_x_px = sx_px
  self.prev_scroll_y_px = sy_px
  self.prev_scroll_offset = offset
  self.prev_w = w_px
  self.prev_h = h_px
  self.redraw_full = plan_full
  self.redraw_reason = plan_reason
  self.repaint_area = if plan_full {
    self.viewport_w * self.viewport_h
  } else {
    plan_area.max(area)
  }
  if plan_full {
    self.full_redraws = self.full_redraws + 1
  } else {
    self.incremental_redraws = self.incremental_redraws + 1
  }
  let anchor_key = match self.list.key_at(plan.first) {
    Some(k) => k
    None => 0L
  }
  self.last_first = plan.first
  self.last_last = plan.last_exclusive
  self.last_top_spacer = plan.top_spacer
  self.last_bottom_spacer = plan.bottom_spacer
  self.last_anchor_key = anchor_key
  Ok({
    first: plan.first,
    last_exclusive: plan.last_exclusive,
    active_nodes: self.active_nodes,
    created: plan.create_keys.length(),
    reused: plan.reuse_keys.length(),
    released: plan.release_keys.length(),
    top_spacer: plan.top_spacer,
    bottom_spacer: plan.bottom_spacer,
    redraw_full: plan_full,
    redraw_reason: plan_reason,
    repaint_area: self.repaint_area,
    damage_rects: self.damage_rects,
    prefix_queries: self.list.prefix_query_count(),
    anchor_key,
    scroll_offset: offset,
  })
}

///|
fn r4_row_color(key : Int64) -> UInt32 {
  R4VirtualView::row_color(key)
}

///|
pub fn R4VirtualView::active_node_count(self : R4VirtualView) -> Int32 {
  self.active_nodes
}

///|
pub fn R4VirtualView::created_total(self : R4VirtualView) -> Int32 {
  self.created_total
}

///|
pub fn R4VirtualView::released_total(self : R4VirtualView) -> Int32 {
  self.released_total
}

///|
pub fn R4VirtualView::reused_total(self : R4VirtualView) -> Int32 {
  self.reused_total
}

///|
pub fn R4VirtualView::redraw_full(self : R4VirtualView) -> Bool {
  self.redraw_full
}

///|
pub fn R4VirtualView::redraw_reason(self : R4VirtualView) -> String {
  self.redraw_reason
}

///|
pub fn R4VirtualView::repaint_area(self : R4VirtualView) -> Double {
  self.repaint_area
}

///|
pub fn R4VirtualView::incremental_redraws(self : R4VirtualView) -> Int32 {
  self.incremental_redraws
}

///|
pub fn R4VirtualView::full_redraws(self : R4VirtualView) -> Int32 {
  self.full_redraws
}

///|
pub fn R4VirtualView::texture_allocations(self : R4VirtualView) -> Int32 {
  self.texture_allocations
}

///|
pub fn R4VirtualView::texture_invalidations(self : R4VirtualView) -> Int32 {
  self.texture_invalidations
}

///|
pub fn R4VirtualView::texture_live(self : R4VirtualView) -> Int32 {
  self.texture_live
}

///|
pub fn R4VirtualView::last_pixel_diff(self : R4VirtualView) -> (Bool, Int32) {
  (self.last_diff_identical, self.last_diff_mismatches)
}

///|
pub fn R4VirtualView::row_node_id(self : R4VirtualView, key : Int64) -> Int32? {
  match self.live.get(key) {
    Some(n) => Some(n.node.value)
    None => None
  }
}

///|
pub fn R4VirtualView::row_texture_of(self : R4VirtualView, key : Int64) -> (Int32, Int32, Bool)? {
  match self.live.get(key) {
    Some(n) => Some((n.tex_slot, n.tex_generation, n.tex_valid))
    None => None
  }
}

///|
pub fn R4VirtualView::tree_live_nodes(self : R4VirtualView) -> Int32 {
  self.tree.stats().live_nodes
}

///|
pub fn R4VirtualView::spatial_len(self : R4VirtualView) -> Int32 {
  self.spatial.len()
}

///|
pub fn R4VirtualView::row_rect(self : R4VirtualView, key : Int64) -> @c.Rect? {
  match self.live.get(key) {
    Some(n) => Some(n.rect)
    None => None
  }
}

///|
/// Sets one row height without anchor adjustment (initial construction).
pub fn R4VirtualView::set_row_height_raw(
  self : R4VirtualView,
  index : Int32,
  height : Double,
) -> Result[Unit, String] {
  match self.list.set_height(index, height) {
    Err(e) => Err(e)
    Ok(_) => {
      self.sync_scroll_bounds()
      Ok(())
    }
  }
}
