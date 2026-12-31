///|
/// Layout node kinds supported by this incremental layout engine.
pub(all) enum LayoutKind {
  /// A leaf node with preferred outer dimensions.
  Leaf
  /// Horizontal container: children are laid out left-to-right.
  Row
  /// Vertical container: children are laid out top-to-bottom.
  Column
}

///|
/// Style of a layout node.
///
/// `pref_w` / `pref_h` are preferred outer dimensions (padding included).
/// When a container has no preferred dimension on an axis, its intrinsic
/// outer dimension is the sum/max of its children plus padding.
/// `grow` / `shrink` are non-negative flex weights. `stretch` asks a child
/// to fill the parent's cross axis (height in a Row, width in a Column).
pub(all) struct NodeStyle {
  kind : LayoutKind
  pref_w : Double?
  pref_h : Double?
  gap : Double
  pad_left : Double
  pad_top : Double
  pad_right : Double
  pad_bottom : Double
  grow : Double
  shrink : Double
  stretch : Bool
}

///|
pub fn NodeStyle::new(kind : LayoutKind) -> NodeStyle {
  {
    kind,
    pref_w: None,
    pref_h: None,
    gap: 0.0,
    pad_left: 0.0,
    pad_top: 0.0,
    pad_right: 0.0,
    pad_bottom: 0.0,
    grow: 0.0,
    shrink: 1.0,
    stretch: false,
  }
}

///|
pub fn NodeStyle::leaf(w : Double, h : Double) -> NodeStyle {
  { ..NodeStyle::new(Leaf), pref_w: Some(w), pref_h: Some(h), }
}

///|
pub fn NodeStyle::row() -> NodeStyle {
  NodeStyle::new(Row)
}

///|
pub fn NodeStyle::column() -> NodeStyle {
  NodeStyle::new(Column)
}

///|
pub fn NodeStyle::with_pref(
  self : NodeStyle,
  w : Double?,
  h : Double?,
) -> NodeStyle {
  { ..self, pref_w: w, pref_h: h, }
}

///|
pub fn NodeStyle::with_gap(self : NodeStyle, gap : Double) -> NodeStyle {
  { ..self, gap, }
}

///|
pub fn NodeStyle::with_padding(
  self : NodeStyle,
  left : Double,
  top : Double,
  right : Double,
  bottom : Double,
) -> NodeStyle {
  {
    ..self,
    pad_left: left,
    pad_top: top,
    pad_right: right,
    pad_bottom: bottom,
  }
}

///|
pub fn NodeStyle::with_grow(self : NodeStyle, grow : Double) -> NodeStyle {
  { ..self, grow, }
}

///|
pub fn NodeStyle::with_shrink(self : NodeStyle, shrink : Double) -> NodeStyle {
  { ..self, shrink, }
}

///|
pub fn NodeStyle::with_stretch(self : NodeStyle, stretch : Bool) -> NodeStyle {
  { ..self, stretch, }
}

///|
/// Observable accounting for one layout pass.
///
/// Every node in the laid-out tree is counted exactly once:
/// `total_nodes == recomputed_nodes + reused_nodes`.
/// `cache_hits` is the number of cache-hit subtree roots (a single root hit
/// can account for many reused descendants).
pub(all) struct LayoutStats {
  recomputed_nodes : Int32
  reused_nodes : Int32
  total_nodes : Int32
  cache_hits : Int32
}

///|
/// Result of laying out a tree: bounds for all visited nodes in pre-order.
pub(all) struct LayoutOutput {
  root : @c.NodeId
  bounds : Array[@c.LayoutResult]
  stats : LayoutStats
}

///|
pub fn LayoutOutput::find(
  self : LayoutOutput,
  node : @c.NodeId,
) -> @c.LayoutResult? {
  for r in self.bounds {
    if r.node.value == node.value {
      return Some(r)
    }
  }
  None
}

///|
priv struct LayoutNode {
  mut style : NodeStyle
  mut children : Array[@c.NodeId]
  /// 0 means the node currently has no parent.
  mut parent : Int32
  mut dirty : Bool
  mut has_cache : Bool
  mut cached_constraints : @c.Constraints
  mut cached_w : Double
  mut cached_h : Double
  mut cached_child_offsets : Array[(Double, Double)]
  mut natural_valid : Bool
  mut natural_w : Double
  mut natural_h : Double
}

///|
/// Incremental layout engine.
///
/// The tree is stored in an arena indexed by `NodeId.value`; id 0 is reserved
/// as "no target" per CONTRACTS.md, so real nodes start at 1.
pub struct LayoutEngine {
  priv nodes : Array[LayoutNode]
  priv mut stat_recomputed : Int32
  priv mut stat_reused : Int32
  priv mut stat_hits : Int32
  priv mut set_children_ancestor_visits : Int32
  priv mut set_children_child_visits : Int32
  priv mut set_children_dedup_checks : Int32
  priv mut set_children_detach_visits : Int32
  priv mut last_stats : LayoutStats
  priv mut last_bounds : Array[@c.LayoutResult]
}

///|
pub fn LayoutEngine::new() -> LayoutEngine {
  let dummy_style = NodeStyle::leaf(0.0, 0.0)
  let dummy_constraints : @c.Constraints = {
    min_w: 0.0,
    max_w: 0.0,
    min_h: 0.0,
    max_h: 0.0,
  }
  let dummy : LayoutNode = {
    style: dummy_style,
    children: [],
    parent: 0,
    dirty: false,
    has_cache: false,
    cached_constraints: dummy_constraints,
    cached_w: 0.0,
    cached_h: 0.0,
    cached_child_offsets: [],
    natural_valid: false,
    natural_w: 0.0,
    natural_h: 0.0,
  }
  let empty_stats : LayoutStats = {
    recomputed_nodes: 0,
    reused_nodes: 0,
    total_nodes: 0,
    cache_hits: 0,
  }
  {
    nodes: [dummy],
    stat_recomputed: 0,
    stat_reused: 0,
    stat_hits: 0,
    set_children_ancestor_visits: 0,
    set_children_child_visits: 0,
    set_children_dedup_checks: 0,
    set_children_detach_visits: 0,
    last_stats: empty_stats,
    last_bounds: [],
  }
}

///|
pub fn LayoutEngine::node_count(self : LayoutEngine) -> Int32 {
  self.nodes.length() - 1
}

///|
pub fn LayoutEngine::contains(self : LayoutEngine, node : @c.NodeId) -> Bool {
  node.value > 0 && node.value < self.nodes.length()
}

///|
pub fn LayoutEngine::add_node(
  self : LayoutEngine,
  style : NodeStyle,
) -> @c.NodeId {
  let id : Int32 = self.nodes.length()
  let constraints : @c.Constraints = {
    min_w: 0.0,
    max_w: 0.0,
    min_h: 0.0,
    max_h: 0.0,
  }
  let node : LayoutNode = {
    style,
    children: [],
    parent: 0,
    dirty: true,
    has_cache: false,
    cached_constraints: constraints,
    cached_w: 0.0,
    cached_h: 0.0,
    cached_child_offsets: [],
    natural_valid: false,
    natural_w: 0.0,
    natural_h: 0.0,
  }
  self.nodes.push(node)
  { value: id, }
}

///|
pub fn LayoutEngine::add_leaf(
  self : LayoutEngine,
  w : Double,
  h : Double,
) -> @c.NodeId {
  self.add_node(NodeStyle::leaf(w, h))
}

///|
pub fn LayoutEngine::add_row(self : LayoutEngine) -> @c.NodeId {
  self.add_node(NodeStyle::row())
}

///|
pub fn LayoutEngine::add_column(self : LayoutEngine) -> @c.NodeId {
  self.add_node(NodeStyle::column())
}

///|
pub fn LayoutEngine::child_ids(
  self : LayoutEngine,
  parent : @c.NodeId,
) -> Array[@c.NodeId] {
  let out : Array[@c.NodeId] = []
  if self.contains(parent) {
    for c in self.nodes[parent.value].children {
      out.push(c)
    }
  }
  out
}

///|
pub fn LayoutEngine::get_style(
  self : LayoutEngine,
  node : @c.NodeId,
) -> NodeStyle? {
  if self.contains(node) {
    Some(self.nodes[node.value].style)
  } else {
    None
  }
}

///|
fn LayoutEngine::is_ancestor(
  self : LayoutEngine,
  possible_ancestor : Int32,
  node : Int32,
) -> Bool {
  let mut cur = node
  while cur != 0 {
    if cur == possible_ancestor {
      return true
    }
    cur = self.nodes[cur].parent
  }
  false
}

///|
fn LayoutEngine::mark_dirty(self : LayoutEngine, id : Int32) -> Unit {
  let mut cur = id
  while cur != 0 && cur < self.nodes.length() {
    self.nodes[cur].dirty = true
    self.nodes[cur].natural_valid = false
    cur = self.nodes[cur].parent
  }
}

///|
/// Explicitly mark a node (and its ancestors) dirty.
pub fn LayoutEngine::invalidate(
  self : LayoutEngine,
  node : @c.NodeId,
) -> Result[Unit, String] {
  if !self.contains(node) {
    return Err("invalid NodeId: \{node.value}")
  }
  self.mark_dirty(node.value)
  Ok(())
}

///|
/// Mark every node dirty and drop cached layout values, forcing a full pass.
pub fn LayoutEngine::invalidate_all(self : LayoutEngine) -> Unit {
  for i in 1..<self.nodes.length() {
    self.nodes[i].dirty = true
    self.nodes[i].natural_valid = false
    self.nodes[i].has_cache = false
  }
}

///|
pub fn LayoutEngine::add_child(
  self : LayoutEngine,
  parent : @c.NodeId,
  child : @c.NodeId,
) -> Result[Unit, String] {
  if !self.contains(parent) {
    return Err("invalid parent NodeId: \{parent.value}")
  }
  if !self.contains(child) {
    return Err("invalid child NodeId: \{child.value}")
  }
  if parent.value == child.value {
    return Err("cannot add a node as its own child")
  }
  if self.nodes[child.value].parent != 0 {
    return Err("child already has a parent")
  }
  if self.nodes[parent.value].style.kind is Leaf {
    return Err("cannot add a child to a Leaf node")
  }
  if self.is_ancestor(child.value, parent.value) {
    return Err("adding child would create a cycle")
  }
  self.nodes[parent.value].children.push(child)
  self.nodes[child.value].parent = parent.value
  self.mark_dirty(parent.value)
  Ok(())
}

///|
pub fn LayoutEngine::set_children(
  self : LayoutEngine,
  parent : @c.NodeId,
  children : Array[@c.NodeId],
) -> Result[Unit, String] {
  if !self.contains(parent) {
    return Err("invalid parent NodeId: \{parent.value}")
  }
  if self.nodes[parent.value].style.kind is Leaf {
    if children.length() > 0 {
      return Err("cannot add children to a Leaf node")
    }
  }
  // Build the parent's ancestor set once: O(h) expected hash work. A child in
  // this set (parent itself or any ancestor) would close a cycle.
  let ancestors : Set[Int32] = Set([])
  let mut cur = parent.value
  while cur != 0 {
    self.set_children_ancestor_visits = self.set_children_ancestor_visits + 1
    ancestors.insert(cur)
    let next_parent = self.nodes[cur].parent
    if next_parent == cur {
      break
    }
    cur = next_parent
  }
  // Validate every child before mutating the tree. The hash set makes dedup
  // O(k) expected, and ancestor membership is O(1) expected per child, giving
  // O(k + h) validation plus O(old children) commit.
  let seen : Set[Int32] = Set([])
  for i in 0..<children.length() {
    self.set_children_child_visits = self.set_children_child_visits + 1
    let child = children[i]
    if !self.contains(child) {
      return Err("invalid child NodeId: \{child.value}")
    }
    if child.value == parent.value {
      return Err("cannot add a node as its own child")
    }
    let existing_parent = self.nodes[child.value].parent
    if existing_parent != 0 && existing_parent != parent.value {
      return Err("child already has a different parent")
    }
    if ancestors.contains(child.value) {
      return Err("adding child would create a cycle")
    }
    self.set_children_dedup_checks = self.set_children_dedup_checks + 1
    if !seen.insert_and_check(child.value) {
      return Err("duplicate child NodeId: \{child.value}")
    }
  }
  // Validation passed; detach old children and attach the new list.
  for old in self.nodes[parent.value].children {
    self.set_children_detach_visits = self.set_children_detach_visits + 1
    if old.value != parent.value {
      self.nodes[old.value].parent = 0
    }
  }
  let next : Array[@c.NodeId] = []
  for child in children {
    next.push(child)
    self.nodes[child.value].parent = parent.value
  }
  self.nodes[parent.value].children = next
  self.mark_dirty(parent.value)
  Ok(())
}

///|
pub fn LayoutEngine::remove_child(
  self : LayoutEngine,
  parent : @c.NodeId,
  child : @c.NodeId,
) -> Result[Unit, String] {
  if !self.contains(parent) {
    return Err("invalid parent NodeId: \{parent.value}")
  }
  if !self.contains(child) {
    return Err("invalid child NodeId: \{child.value}")
  }
  let old_children = self.nodes[parent.value].children
  let next : Array[@c.NodeId] = []
  let mut removed = false
  for c in old_children {
    if !removed && c.value == child.value {
      removed = true
      self.nodes[child.value].parent = 0
    } else {
      next.push(c)
    }
  }
  if !removed {
    return Err("node is not a child of the given parent")
  }
  self.nodes[parent.value].children = next
  self.mark_dirty(parent.value)
  Ok(())
}

///|
pub fn LayoutEngine::clear_children(
  self : LayoutEngine,
  parent : @c.NodeId,
) -> Result[Unit, String] {
  if !self.contains(parent) {
    return Err("invalid parent NodeId: \{parent.value}")
  }
  for old in self.nodes[parent.value].children {
    self.nodes[old.value].parent = 0
  }
  self.nodes[parent.value].children = []
  self.mark_dirty(parent.value)
  Ok(())
}

///|
pub fn LayoutEngine::set_style(
  self : LayoutEngine,
  node : @c.NodeId,
  style : NodeStyle,
) -> Result[Unit, String] {
  if !self.contains(node) {
    return Err("invalid NodeId: \{node.value}")
  }
  if style.kind is Leaf && self.nodes[node.value].children.length() > 0 {
    return Err("cannot change a node with children into a Leaf")
  }
  self.nodes[node.value].style = style
  self.mark_dirty(node.value)
  Ok(())
}

///|
pub fn LayoutEngine::last_stats(self : LayoutEngine) -> LayoutStats {
  self.last_stats
}

///|
pub fn LayoutEngine::last_bounds_of(
  self : LayoutEngine,
  node : @c.NodeId,
) -> @c.Rect? {
  for r in self.last_bounds {
    if r.node.value == node.value {
      return Some(r.bounds)
    }
  }
  None
}

///|
fn finite_nonneg(v : Double) -> Double {
  if v.is_nan() || v < 0.0 || v.is_inf() {
    0.0
  } else {
    v
  }
}

///|
fn nonneg(v : Double) -> Double {
  if v.is_nan() || v < 0.0 {
    0.0
  } else {
    v
  }
}

///|
fn normalize_constraints(c : @c.Constraints) -> @c.Constraints {
  let min_w = nonneg(c.min_w)
  let max_w_raw = if c.max_w.is_nan() { min_w } else { c.max_w }
  let max_w = if max_w_raw < min_w { min_w } else { max_w_raw }
  let min_h = nonneg(c.min_h)
  let max_h_raw = if c.max_h.is_nan() { min_h } else { c.max_h }
  let max_h = if max_h_raw < min_h { min_h } else { max_h_raw }
  { min_w, max_w, min_h, max_h, }
}

///|
fn clamp_dim(v : Double, lo : Double, hi : Double) -> Double {
  let x = if v.is_nan() { lo } else { v }
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
}

///|
fn constraints_equal(a : @c.Constraints, b : @c.Constraints) -> Bool {
  a.min_w == b.min_w &&
  a.max_w == b.max_w &&
  a.min_h == b.min_h &&
  a.max_h == b.max_h
}

///|
fn LayoutEngine::natural_size(
  self : LayoutEngine,
  id : @c.NodeId,
) -> (Double, Double) {
  let idx = id.value
  if self.nodes[idx].natural_valid {
    return (self.nodes[idx].natural_w, self.nodes[idx].natural_h)
  }
  let style = self.nodes[idx].style
  let children = self.nodes[idx].children
  let pl = finite_nonneg(style.pad_left)
  let pt = finite_nonneg(style.pad_top)
  let pr = finite_nonneg(style.pad_right)
  let pb = finite_nonneg(style.pad_bottom)
  let gap = finite_nonneg(style.gap)
  let (content_w, content_h) = match style.kind {
    Leaf => (0.0, 0.0)
    Row => {
      let mut sum_w = 0.0
      let mut max_h = 0.0
      let mut count = 0
      for child in children {
        let (cw, ch) = self.natural_size(child)
        sum_w = sum_w + cw
        if ch > max_h {
          max_h = ch
        }
        count = count + 1
      }
      if count > 1 {
        sum_w = sum_w + gap * (count - 1).to_double()
      }
      (sum_w, max_h)
    }
    Column => {
      let mut max_w = 0.0
      let mut sum_h = 0.0
      let mut count = 0
      for child in children {
        let (cw, ch) = self.natural_size(child)
        if cw > max_w {
          max_w = cw
        }
        sum_h = sum_h + ch
        count = count + 1
      }
      if count > 1 {
        sum_h = sum_h + gap * (count - 1).to_double()
      }
      (max_w, sum_h)
    }
  }
  let base_w = content_w + pl + pr
  let base_h = content_h + pt + pb
  let w = match style.pref_w {
    Some(p) => finite_nonneg(p)
    None => base_w
  }
  let h = match style.pref_h {
    Some(p) => finite_nonneg(p)
    None => base_h
  }
  self.nodes[idx].natural_w = w
  self.nodes[idx].natural_h = h
  self.nodes[idx].natural_valid = true
  (w, h)
}

///|
fn LayoutEngine::subtree_size(self : LayoutEngine, id : @c.NodeId) -> Int32 {
  let mut n = 1
  for child in self.nodes[id.value].children {
    n = n + self.subtree_size(child)
  }
  n
}

///|
fn LayoutEngine::layout_node(
  self : LayoutEngine,
  id : @c.NodeId,
  constraints : @c.Constraints,
) -> (Double, Double) {
  let idx = id.value
  let norm = normalize_constraints(constraints)
  let node = self.nodes[idx]
  if !node.dirty &&
    node.has_cache &&
    constraints_equal(node.cached_constraints, norm) {
    self.stat_reused = self.stat_reused + self.subtree_size(id)
    self.stat_hits = self.stat_hits + 1
    return (node.cached_w, node.cached_h)
  }
  self.stat_recomputed = self.stat_recomputed + 1
  let style = self.nodes[idx].style
  let (nat_w, nat_h) = self.natural_size(id)
  let own_w = clamp_dim(nat_w, norm.min_w, norm.max_w)
  let own_h = clamp_dim(nat_h, norm.min_h, norm.max_h)
  let children = self.nodes[idx].children
  let offsets : Array[(Double, Double)] = []
  match style.kind {
    Leaf => ()
    Row => {
      let pl = finite_nonneg(style.pad_left)
      let pt = finite_nonneg(style.pad_top)
      let pr = finite_nonneg(style.pad_right)
      let pb = finite_nonneg(style.pad_bottom)
      let gap = finite_nonneg(style.gap)
      let content_w_raw = own_w - pl - pr
      let content_w = if content_w_raw < 0.0 { 0.0 } else { content_w_raw }
      let content_h_raw = own_h - pt - pb
      let content_h = if content_h_raw < 0.0 { 0.0 } else { content_h_raw }
      let n = children.length()
      let base_w : Array[Double] = []
      let grow_w : Array[Double] = []
      let shrink_w : Array[Double] = []
      let mut sum_base = 0.0
      for i in 0..<n {
        let child = children[i]
        let (cnw, _) = self.natural_size(child)
        let cstyle = self.nodes[child.value].style
        base_w.push(cnw)
        grow_w.push(finite_nonneg(cstyle.grow))
        shrink_w.push(finite_nonneg(cstyle.shrink))
        sum_base = sum_base + cnw
      }
      if n > 1 {
        sum_base = sum_base + gap * (n - 1).to_double()
      }
      let free = content_w - sum_base
      let mut grow_total = 0.0
      let mut shrink_total = 0.0
      if free > 0.0 {
        for i in 0..<n {
          grow_total = grow_total + grow_w[i]
        }
      } else if free < 0.0 {
        for i in 0..<n {
          shrink_total = shrink_total + shrink_w[i] * base_w[i]
        }
      }
      let alloc_w : Array[Double] = []
      for i in 0..<n {
        let mut alloc = base_w[i]
        if free > 0.0 && grow_total > 0.0 {
          alloc = alloc + free * (grow_w[i] / grow_total)
        } else if free < 0.0 && shrink_total > 0.0 {
          alloc = alloc + free * (shrink_w[i] * base_w[i] / shrink_total)
        }
        if alloc < 0.0 {
          alloc = 0.0
        }
        alloc_w.push(alloc)
      }
      let mut cursor = pl
      for i in 0..<n {
        let child = children[i]
        let cstyle = self.nodes[child.value].style
        let child_w = alloc_w[i]
        let cross_min = if cstyle.stretch { content_h } else { 0.0 }
        let child_constraints : @c.Constraints = {
          min_w: child_w,
          max_w: child_w,
          min_h: cross_min,
          max_h: content_h,
        }
        let _ = self.layout_node(child, child_constraints)
        offsets.push((cursor, pt))
        cursor = cursor + child_w + gap
      }
    }
    Column => {
      let pl = finite_nonneg(style.pad_left)
      let pt = finite_nonneg(style.pad_top)
      let pr = finite_nonneg(style.pad_right)
      let pb = finite_nonneg(style.pad_bottom)
      let gap = finite_nonneg(style.gap)
      let content_w_raw = own_w - pl - pr
      let content_w = if content_w_raw < 0.0 { 0.0 } else { content_w_raw }
      let content_h_raw = own_h - pt - pb
      let content_h = if content_h_raw < 0.0 { 0.0 } else { content_h_raw }
      let n = children.length()
      let base_h : Array[Double] = []
      let grow_w : Array[Double] = []
      let shrink_w : Array[Double] = []
      let mut sum_base = 0.0
      for i in 0..<n {
        let child = children[i]
        let (_, cnh) = self.natural_size(child)
        let cstyle = self.nodes[child.value].style
        base_h.push(cnh)
        grow_w.push(finite_nonneg(cstyle.grow))
        shrink_w.push(finite_nonneg(cstyle.shrink))
        sum_base = sum_base + cnh
      }
      if n > 1 {
        sum_base = sum_base + gap * (n - 1).to_double()
      }
      let free = content_h - sum_base
      let mut grow_total = 0.0
      let mut shrink_total = 0.0
      if free > 0.0 {
        for i in 0..<n {
          grow_total = grow_total + grow_w[i]
        }
      } else if free < 0.0 {
        for i in 0..<n {
          shrink_total = shrink_total + shrink_w[i] * base_h[i]
        }
      }
      let alloc_h : Array[Double] = []
      for i in 0..<n {
        let mut alloc = base_h[i]
        if free > 0.0 && grow_total > 0.0 {
          alloc = alloc + free * (grow_w[i] / grow_total)
        } else if free < 0.0 && shrink_total > 0.0 {
          alloc = alloc + free * (shrink_w[i] * base_h[i] / shrink_total)
        }
        if alloc < 0.0 {
          alloc = 0.0
        }
        alloc_h.push(alloc)
      }
      let mut cursor = pt
      for i in 0..<n {
        let child = children[i]
        let cstyle = self.nodes[child.value].style
        let child_h = alloc_h[i]
        let cross_min = if cstyle.stretch { content_w } else { 0.0 }
        let child_constraints : @c.Constraints = {
          min_w: cross_min,
          max_w: content_w,
          min_h: child_h,
          max_h: child_h,
        }
        let _ = self.layout_node(child, child_constraints)
        offsets.push((pl, cursor))
        cursor = cursor + child_h + gap
      }
    }
  }
  self.nodes[idx].cached_constraints = norm
  self.nodes[idx].cached_w = own_w
  self.nodes[idx].cached_h = own_h
  self.nodes[idx].cached_child_offsets = offsets
  self.nodes[idx].has_cache = true
  self.nodes[idx].dirty = false
  (own_w, own_h)
}

///|
fn LayoutEngine::collect_bounds(
  self : LayoutEngine,
  id : @c.NodeId,
  origin_x : Double,
  origin_y : Double,
  out : Array[@c.LayoutResult],
) -> Unit {
  let idx = id.value
  let node = self.nodes[idx]
  let rect : @c.Rect = {
    x: origin_x,
    y: origin_y,
    w: node.cached_w,
    h: node.cached_h,
  }
  out.push({ node: id, bounds: rect, })
  let children = node.children
  let offsets = node.cached_child_offsets
  for i in 0..<children.length() {
    let (dx, dy) = if i < offsets.length() { offsets[i] } else { (0.0, 0.0) }
    self.collect_bounds(children[i], origin_x + dx, origin_y + dy, out)
  }
}

///|
/// Compute layout for `root` under `constraints`.
///
/// Nodes whose dirty flag is clear and whose cached constraints equal the
/// incoming constraints are reused (including their whole subtree). Results
/// are deterministic and incremental output is bit-identical to a full pass.
pub fn LayoutEngine::compute(
  self : LayoutEngine,
  root : @c.NodeId,
  constraints : @c.Constraints,
) -> Result[LayoutOutput, String] {
  if !self.contains(root) {
    return Err("invalid root NodeId: \{root.value}")
  }
  let norm = normalize_constraints(constraints)
  self.stat_recomputed = 0
  self.stat_reused = 0
  self.stat_hits = 0
  let _ = self.layout_node(root, norm)
  let bounds : Array[@c.LayoutResult] = []
  self.collect_bounds(root, 0.0, 0.0, bounds)
  let stats : LayoutStats = {
    recomputed_nodes: self.stat_recomputed,
    reused_nodes: self.stat_reused,
    total_nodes: self.stat_recomputed + self.stat_reused,
    cache_hits: self.stat_hits,
  }
  self.last_stats = stats
  self.last_bounds = bounds
  Ok({ root, bounds, stats, })
}

///|
pub impl @c.Layout for LayoutEngine with fn layout(self, node, constraints) {
  let fallback : @c.LayoutResult = {
    node,
    bounds: { x: 0.0, y: 0.0, w: 0.0, h: 0.0, },
  }
  match self.compute(node, constraints) {
    Ok(out) =>
      match out.find(node) {
        Some(r) => r
        None => fallback
      }
    Err(_) => fallback
  }
}
