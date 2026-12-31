// C03 virtual list: stable keys, Fenwick row-height index, visible range,
// overscan buffer, scroll anchoring and node reuse plan.
// All operations use DIP; offsets are non-negative distances from the top.

///|
pub(all) struct VisibleRange {
  first : Int32
  last_exclusive : Int32
  top_spacer : Double
  bottom_spacer : Double
  total_height : Double
  node_budget : Int32
  prefix_queries : Int32
}

///|
pub(all) struct ReusePlan {
  first : Int32
  last_exclusive : Int32
  reuse_keys : Array[Int64]
  create_keys : Array[Int64]
  release_keys : Array[Int64]
  top_spacer : Double
  bottom_spacer : Double
}

///|
pub struct VirtualList {
  priv mut keys : Array[Int64]
  priv mut heights : Array[Double]
  priv mut tree : Array[Double]
  priv mut total : Double
  priv mut prefix_queries : Int32
  priv key_index : Map[Int64, Int32]
  priv estimate : Double
  priv overscan : Int32
  priv mut viewport_extent : Double
}

///|
fn virtual_finite_positive(v : Double, name : String) -> Result[Double, String] {
  @c.r3_positive_finite(v, name)
}

///|
fn fenwick_build(heights : Array[Double]) -> Array[Double] {
  let n = heights.length()
  let tree : Array[Double] = Array::make(n + 1, 0.0)
  for i in 0..<n {
    tree[i + 1] = tree[i + 1] + heights[i]
    let parent = i + 1 + ((i + 1) & -(i + 1))
    if parent <= n {
      tree[parent] = tree[parent] + tree[i + 1]
    }
  }
  tree
}

///|
fn fenwick_add(tree : Array[Double], index : Int32, delta : Double) -> Unit {
  let n = tree.length() - 1
  let mut i = index + 1
  while i <= n {
    tree[i] = tree[i] + delta
    i = i + (i & -i)
  }
}

///|
fn fenwick_prefix(tree : Array[Double], count : Int32) -> Double {
  let mut sum = 0.0
  let mut i = count.max(0).min(tree.length() - 1)
  while i > 0 {
    sum = sum + tree[i]
    i = i - (i & -i)
  }
  sum
}

///|
fn fenwick_lower_bound(tree : Array[Double], target : Double) -> Int32 {
  let n = tree.length() - 1
  if n <= 0 {
    return 0
  }
  let mut idx = 0
  let mut sum = 0.0
  let mut bit = 1
  while bit * 2 <= n {
    bit = bit * 2
  }
  while bit > 0 {
    let next = idx + bit
    if next <= n && sum + tree[next] < target {
      idx = next
      sum = sum + tree[next]
    }
    bit = bit >> 1
  }
  idx
}

///|
pub fn VirtualList::new(
  estimated_height : Double,
  overscan : Int32,
  viewport_extent : Double,
) -> Result[VirtualList, String] {
  match virtual_finite_positive(estimated_height, "estimated_height") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match virtual_finite_positive(viewport_extent, "viewport_extent") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if overscan < 0 {
    return Err("overscan must be non-negative")
  }
  Ok({
    keys: [],
    heights: [],
    tree: [0.0],
    total: 0.0,
    prefix_queries: 0,
    key_index: Map([]),
    estimate: estimated_height,
    overscan,
    viewport_extent,
  })
}

///|
pub fn VirtualList::count(self : VirtualList) -> Int32 {
  self.keys.length()
}

///|
pub fn VirtualList::total_height(self : VirtualList) -> Double {
  self.total
}

///|
pub fn VirtualList::estimated_height(self : VirtualList) -> Double {
  self.estimate
}

///|
pub fn VirtualList::viewport_extent(self : VirtualList) -> Double {
  self.viewport_extent
}

///|
pub fn VirtualList::set_viewport_extent(
  self : VirtualList,
  extent : Double,
) -> Result[Unit, String] {
  match virtual_finite_positive(extent, "viewport_extent") {
    Err(e) => Err(e)
    Ok(_) => {
      self.viewport_extent = extent
      Ok(())
    }
  }
}

///|
fn virtual_rebuild_keys(self : VirtualList) -> Unit {
  self.key_index.clear()
  for i in 0..<self.keys.length() {
    self.key_index.set(self.keys[i], i)
  }
}

///|
fn virtual_rebuild_tree(self : VirtualList) -> Unit {
  self.tree = fenwick_build(self.heights)
  let mut sum = 0.0
  for h in self.heights {
    sum = sum + h
  }
  self.total = sum
}

///|
/// Append a row with a stable key and explicit height (or estimate when None).
pub fn VirtualList::append(
  self : VirtualList,
  key : Int64,
  height : Double?,
) -> Result[Int32, String] {
  if self.key_index.contains(key) {
    return Err("duplicate row key \{key}")
  }
  let h = match height {
    Some(v) => v
    None => self.estimate
  }
  if !@c.r3_is_finite(h) || h <= 0.0 {
    return Err("row height must be positive and finite")
  }
  let index = self.keys.length()
  // Incremental Fenwick append at one-based position i = index + 1.
  // tree[i] covers rows [i - lowbit(i), i), so the new cell is the new
  // height plus the old range sum. No full rebuild is needed.
  let i = index + 1
  let low = i & -i
  let tree_value = h +
    fenwick_prefix(self.tree, i - 1) -
    fenwick_prefix(self.tree, i - low)
  self.keys.push(key)
  self.heights.push(h)
  self.tree.push(tree_value)
  self.total = self.total + h
  self.key_index.set(key, index)
  Ok(index)
}

///|
/// Bulk append of sequentially keyed rows with estimated heights in O(n).
pub fn VirtualList::set_count(self : VirtualList, n : Int32) -> Unit {
  if n < 0 {
    return
  }
  self.keys = []
  self.heights = []
  self.key_index.clear()
  for i in 0..<n {
    self.keys.push((i + 1).to_int64())
    self.heights.push(self.estimate)
  }
  virtual_rebuild_tree(self)
  virtual_rebuild_keys(self)
}

///|
pub fn VirtualList::set_height(
  self : VirtualList,
  index : Int32,
  height : Double,
) -> Result[Unit, String] {
  if index < 0 || index >= self.heights.length() {
    return Err("row index out of range")
  }
  if !@c.r3_is_finite(height) || height <= 0.0 {
    return Err("row height must be positive and finite")
  }
  let delta = height - self.heights[index]
  self.heights[index] = height
  fenwick_add(self.tree, index, delta)
  self.total = self.total + delta
  Ok(())
}

///|
pub fn VirtualList::height_of(self : VirtualList, index : Int32) -> Double? {
  if index < 0 || index >= self.heights.length() {
    None
  } else {
    Some(self.heights[index])
  }
}

///|
pub fn VirtualList::key_at(self : VirtualList, index : Int32) -> Int64? {
  if index < 0 || index >= self.keys.length() {
    None
  } else {
    Some(self.keys[index])
  }
}

///|
pub fn VirtualList::index_of_key(self : VirtualList, key : Int64) -> Int32? {
  self.key_index.get(key)
}

///|
/// Sum of heights of rows [0, count). Counts a Fenwick prefix query.
pub fn VirtualList::prefix_height(self : VirtualList, count : Int32) -> Double {
  self.prefix_queries = self.prefix_queries + 1
  fenwick_prefix(self.tree, count)
}

///|
pub fn VirtualList::prefix_query_count(self : VirtualList) -> Int32 {
  self.prefix_queries
}

///|
pub fn VirtualList::reset_prefix_counter(self : VirtualList) -> Unit {
  self.prefix_queries = 0
}

///|
pub fn VirtualList::insert(
  self : VirtualList,
  index : Int32,
  key : Int64,
  height : Double?,
) -> Result[Unit, String] {
  if index < 0 || index > self.keys.length() {
    return Err("insert index out of range")
  }
  if self.key_index.contains(key) {
    return Err("duplicate row key \{key}")
  }
  let h = match height {
    Some(v) => v
    None => self.estimate
  }
  if !@c.r3_is_finite(h) || h <= 0.0 {
    return Err("row height must be positive and finite")
  }
  let next_keys : Array[Int64] = []
  let next_heights : Array[Double] = []
  for i in 0..<self.keys.length() {
    if i == index {
      next_keys.push(key)
      next_heights.push(h)
    }
    next_keys.push(self.keys[i])
    next_heights.push(self.heights[i])
  }
  if index == self.keys.length() {
    next_keys.push(key)
    next_heights.push(h)
  }
  self.keys = next_keys
  self.heights = next_heights
  virtual_rebuild_tree(self)
  virtual_rebuild_keys(self)
  Ok(())
}

///|
pub fn VirtualList::remove(
  self : VirtualList,
  index : Int32,
) -> Result[Int64, String] {
  if index < 0 || index >= self.keys.length() {
    return Err("remove index out of range")
  }
  let removed = self.keys[index]
  let next_keys : Array[Int64] = []
  let next_heights : Array[Double] = []
  for i in 0..<self.keys.length() {
    if i != index {
      next_keys.push(self.keys[i])
      next_heights.push(self.heights[i])
    }
  }
  self.keys = next_keys
  self.heights = next_heights
  virtual_rebuild_tree(self)
  virtual_rebuild_keys(self)
  Ok(removed)
}

///|
pub fn VirtualList::remove_key(
  self : VirtualList,
  key : Int64,
) -> Result[Int64, String] {
  match self.key_index.get(key) {
    None => Err("unknown row key \{key}")
    Some(index) => self.remove(index)
  }
}

///|
/// Visible range for scroll offset and extent, padded by overscan rows.
/// Uses Fenwick binary lifting; steady scrolling does not scan the table.
pub fn VirtualList::visible_range(
  self : VirtualList,
  offset : Double,
  extent : Double,
) -> Result[VisibleRange, String] {
  if !@c.r3_is_finite(offset) ||
    !@c.r3_is_finite(extent) ||
    offset < 0.0 ||
    extent <= 0.0 {
    return Err("visible_range requires finite offset >= 0 and extent > 0")
  }
  let n = self.keys.length()
  if n == 0 {
    return Ok({
      first: 0,
      last_exclusive: 0,
      top_spacer: 0.0,
      bottom_spacer: 0.0,
      total_height: 0.0,
      node_budget: 0,
      prefix_queries: self.prefix_queries,
    })
  }
  let clamped_offset = offset.min(self.total)
  let start_q = fenwick_lower_bound(self.tree, clamped_offset)
  // Fenwick lower bound returns count of rows with prefix < target; the row
  // whose range contains target is that index (clamped).
  let start_row = start_q.max(0).min(n - 1)
  let end_target = clamped_offset + extent
  let end_lb = fenwick_lower_bound(self.tree, end_target)
  let last_raw = if end_target >= self.total {
    n
  } else {
    (end_lb + 1).max(start_row + 1).min(n)
  }
  let first = (start_row - self.overscan).max(0)
  let last_exclusive = (last_raw + self.overscan).min(n)
  let top_spacer = fenwick_prefix(self.tree, first)
  let bottom_spacer = (self.total - fenwick_prefix(self.tree, last_exclusive)).max(
    0.0,
  )
  self.prefix_queries = self.prefix_queries + 4
  Ok({
    first,
    last_exclusive,
    top_spacer,
    bottom_spacer,
    total_height: self.total,
    node_budget: last_exclusive - first,
    prefix_queries: self.prefix_queries,
  })
}

///|
/// Compute reuse plan against currently live node keys. Existing keys inside
/// the visible range are reused; keys outside are released; missing visible
/// keys are created.
pub fn VirtualList::reuse_plan(
  self : VirtualList,
  live_keys : Array[Int64],
  offset : Double,
  extent : Double,
) -> Result[ReusePlan, String] {
  let range = match self.visible_range(offset, extent) {
    Err(e) => return Err(e)
    Ok(r) => r
  }
  // Build one membership set per side, then emit reuse/create in visible row
  // order and release in live array order. This is O(visible + live) expected.
  let live_set = Set::from_array(live_keys)
  let visible_set : Set[Int64] = Set([])
  let reuse : Array[Int64] = []
  let create : Array[Int64] = []
  let release : Array[Int64] = []
  for i in range.first..<range.last_exclusive {
    let key = self.keys[i]
    visible_set.insert(key)
    if live_set.contains(key) {
      reuse.push(key)
    } else {
      create.push(key)
    }
  }
  for live in live_keys {
    if !visible_set.contains(live) {
      release.push(live)
    }
  }
  Ok({
    first: range.first,
    last_exclusive: range.last_exclusive,
    reuse_keys: reuse,
    create_keys: create,
    release_keys: release,
    top_spacer: range.top_spacer,
    bottom_spacer: range.bottom_spacer,
  })
}

///|
/// Scroll offset that places `key` at the top (or bottom/center variant).
pub fn VirtualList::offset_of_key(
  self : VirtualList,
  key : Int64,
  align_bottom : Bool,
) -> Result[Double, String] {
  match self.key_index.get(key) {
    None => Err("unknown row key \{key}")
    Some(index) => {
      let start = fenwick_prefix(self.tree, index)
      self.prefix_queries = self.prefix_queries + 1
      if align_bottom {
        let h = self.heights[index]
        let max_off = (self.total - self.viewport_extent).max(0.0)
        Ok((start + h - self.viewport_extent).max(0.0).min(max_off))
      } else {
        let max_off = (self.total - self.viewport_extent).max(0.0)
        Ok(start.min(max_off))
      }
    }
  }
}

///|
/// Preserve an anchored row's pixel position after a change: returns the new
/// scroll offset for the same `offset_in_row` relative to key.
pub fn VirtualList::anchored_offset(
  self : VirtualList,
  key : Int64,
  offset_in_row : Double,
) -> Result[Double, String] {
  match self.key_index.get(key) {
    None => Err("unknown row key \{key}")
    Some(index) => {
      let start = fenwick_prefix(self.tree, index)
      self.prefix_queries = self.prefix_queries + 1
      let max_off = (self.total - self.viewport_extent).max(0.0)
      Ok((start + offset_in_row).max(0.0).min(max_off))
    }
  }
}

///|
pub fn VirtualList::scroll_to_end(self : VirtualList) -> Double {
  (self.total - self.viewport_extent).max(0.0)
}
