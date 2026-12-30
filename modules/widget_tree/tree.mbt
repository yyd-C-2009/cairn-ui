// WidgetTree component tree: stable NodeIds, keyed children, explicit release and
// dirty flag propagation. The tree is a single-threaded UI structure; callers
// must only mutate it on the UI main thread.

///|
pub suberror TreeError {
  InvalidNodeId(@c.NodeId)
  NodeNotFound(@c.NodeId)
  NodeReleased(@c.NodeId)
  DuplicateKey(String)
  KeyNotFound(String)
  NotAChild(@c.NodeId)
  IndexOutOfBounds(Int32)
  CannotReleaseRoot
  IdExhausted
}

///|
pub(all) struct TreeStats {
  live_nodes : Int32
  dirty_nodes : Int32
  created_total : Int32
  released_total : Int32
  dirty_mark_calls : Int32
  dirty_new_marks : Int32
  dirty_path_visits : Int32
  dirty_clear_calls : Int32
  dirty_cleared : Int32
}

///|
priv struct Node {
  id : Int32
  key : String?
  parent : Int32
  children : Array[Int32]
  dirty : Bool
}

///|
fn Node::with_dirty(self : Node, value : Bool) -> Node {
  {
    id: self.id,
    key: self.key,
    parent: self.parent,
    children: self.children,
    dirty: value,
  }
}

///|
pub(all) struct ComponentTree {
  priv nodes : Map[Int32, Node]
  priv released : Map[Int32, Unit]
  priv root : Int32
  priv mut next_id : Int32
  priv mut created_total : Int32
  priv mut released_total : Int32
  priv mut dirty_mark_calls : Int32
  priv mut dirty_new_marks : Int32
  priv mut dirty_path_visits : Int32
  priv mut dirty_clear_calls : Int32
  priv mut dirty_cleared : Int32
}

///|
fn make_node_id(raw : Int32) -> @c.NodeId {
  { value: raw, }
}

///|
pub fn ComponentTree::new() -> ComponentTree {
  let root_raw : Int32 = 1
  let nodes : Map[Int32, Node] = Map([])
  nodes.set(root_raw, {
    id: root_raw,
    key: None,
    parent: 0,
    children: [],
    dirty: false,
  })
  {
    nodes,
    released: Map([]),
    root: root_raw,
    next_id: 2,
    created_total: 1,
    released_total: 0,
    dirty_mark_calls: 0,
    dirty_new_marks: 0,
    dirty_path_visits: 0,
    dirty_clear_calls: 0,
    dirty_cleared: 0,
  }
}

///|
fn ComponentTree::alive_raw(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Int32, TreeError] {
  if id.value <= 0 {
    Err(InvalidNodeId(id))
  } else if self.nodes.contains(id.value) {
    Ok(id.value)
  } else if self.released.contains(id.value) {
    Err(NodeReleased(id))
  } else {
    Err(NodeNotFound(id))
  }
}

///|
fn ComponentTree::alloc_id(self : ComponentTree) -> Result[Int32, TreeError] {
  if self.next_id <= 0 {
    return Err(IdExhausted)
  }
  let id = self.next_id
  if id == 2147483647 {
    self.next_id = 0
  } else {
    self.next_id = id + 1
  }
  Ok(id)
}

///|
fn ComponentTree::can_alloc(self : ComponentTree, count : Int32) -> Bool {
  if count <= 0 {
    true
  } else {
    self.next_id > 0 && 2147483647 - self.next_id >= count - 1
  }
}

///|
fn ComponentTree::find_child_raw_by_key(
  self : ComponentTree,
  parent_raw : Int32,
  key : String,
) -> Int32? {
  let parent = self.nodes.at(parent_raw)
  let mut i = 0
  while i < parent.children.length() {
    let child = self.nodes.at(parent.children[i])
    match child.key {
      Some(k) => if k == key { return Some(i) }
      None => ()
    }
    i += 1
  }
  None
}

///|
fn ComponentTree::release_subtree_raw(
  self : ComponentTree,
  root_raw : Int32,
) -> Int32 {
  let stack : Array[Int32] = [root_raw]
  let mut count = 0
  while !stack.is_empty() {
    let top = stack.length() - 1
    let raw = stack[top]
    let _ = stack.remove(top)
    match self.nodes.remove_and_get(raw) {
      Some(node) => {
        let mut i = 0
        while i < node.children.length() {
          stack.push(node.children[i])
          i += 1
        }
        self.released.set(raw, ())
        self.released_total += 1
        count += 1
      }
      None => ()
    }
  }
  count
}

///|
fn ComponentTree::count_dirty(self : ComponentTree) -> Int32 {
  let entries = self.nodes.to_array()
  let mut count = 0
  let mut i = 0
  while i < entries.length() {
    let node = entries[i].1
    if node.dirty {
      count += 1
    }
    i += 1
  }
  count
}

///|
pub fn ComponentTree::root_id(self : ComponentTree) -> @c.NodeId {
  make_node_id(self.root)
}

///|
pub fn ComponentTree::contains(self : ComponentTree, id : @c.NodeId) -> Bool {
  id.value > 0 && self.nodes.contains(id.value)
}

///|
pub fn ComponentTree::is_released(self : ComponentTree, id : @c.NodeId) -> Bool {
  id.value > 0 && self.released.contains(id.value)
}

///|
pub fn ComponentTree::parent_of(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[@c.NodeId, TreeError] {
  match self.alive_raw(id) {
    Err(e) => Err(e)
    Ok(raw) => Ok(make_node_id(self.nodes.at(raw).parent))
  }
}

///|
pub fn ComponentTree::key_of(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[String?, TreeError] {
  match self.alive_raw(id) {
    Err(e) => Err(e)
    Ok(raw) => Ok(self.nodes.at(raw).key)
  }
}

///|
pub fn ComponentTree::children(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Array[@c.NodeId], TreeError] {
  match self.alive_raw(id) {
    Err(e) => Err(e)
    Ok(raw) => {
      let node = self.nodes.at(raw)
      let out : Array[@c.NodeId] = []
      let mut i = 0
      while i < node.children.length() {
        out.push(make_node_id(node.children[i]))
        i += 1
      }
      Ok(out)
    }
  }
}

///|
pub fn ComponentTree::child_keys(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Array[String], TreeError] {
  match self.alive_raw(id) {
    Err(e) => Err(e)
    Ok(raw) => {
      let node = self.nodes.at(raw)
      let out : Array[String] = []
      let mut i = 0
      while i < node.children.length() {
        let child = self.nodes.at(node.children[i])
        match child.key {
          Some(k) => out.push(k)
          None => ()
        }
        i += 1
      }
      Ok(out)
    }
  }
}

///|
pub fn ComponentTree::child_by_key(
  self : ComponentTree,
  parent : @c.NodeId,
  key : String,
) -> Result[@c.NodeId, TreeError] {
  match self.alive_raw(parent) {
    Err(e) => Err(e)
    Ok(parent_raw) =>
      match self.find_child_raw_by_key(parent_raw, key) {
        None => Err(KeyNotFound(key))
        Some(index) => {
          let child_raw = self.nodes.at(parent_raw).children[index]
          Ok(make_node_id(child_raw))
        }
      }
  }
}

///|
pub fn ComponentTree::create_child(
  self : ComponentTree,
  parent : @c.NodeId,
  key : String,
) -> Result[@c.NodeId, TreeError] {
  let parent_raw = match self.alive_raw(parent) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  match self.find_child_raw_by_key(parent_raw, key) {
    Some(_) => return Err(DuplicateKey(key))
    None => ()
  }
  let child_raw = match self.alloc_id() {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  self.nodes.set(child_raw, {
    id: child_raw,
    key: Some(key),
    parent: parent_raw,
    children: [],
    dirty: false,
  })
  self.created_total += 1
  self.nodes.at(parent_raw).children.push(child_raw)
  Ok(make_node_id(child_raw))
}

///|
pub fn ComponentTree::insert_child(
  self : ComponentTree,
  parent : @c.NodeId,
  index : Int32,
  key : String,
) -> Result[@c.NodeId, TreeError] {
  let parent_raw = match self.alive_raw(parent) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  match self.find_child_raw_by_key(parent_raw, key) {
    Some(_) => return Err(DuplicateKey(key))
    None => ()
  }
  let parent_node = self.nodes.at(parent_raw)
  if index < 0 || index > parent_node.children.length() {
    return Err(IndexOutOfBounds(index))
  }
  let child_raw = match self.alloc_id() {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  self.nodes.set(child_raw, {
    id: child_raw,
    key: Some(key),
    parent: parent_raw,
    children: [],
    dirty: false,
  })
  self.created_total += 1
  self.nodes.at(parent_raw).children.insert(index, child_raw)
  Ok(make_node_id(child_raw))
}

///|
pub fn ComponentTree::move_child(
  self : ComponentTree,
  parent : @c.NodeId,
  from_index : Int32,
  to_index : Int32,
) -> Result[Unit, TreeError] {
  let parent_raw = match self.alive_raw(parent) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  let parent_node = self.nodes.at(parent_raw)
  let len = parent_node.children.length()
  if from_index < 0 || from_index >= len {
    return Err(IndexOutOfBounds(from_index))
  }
  if to_index < 0 || to_index >= len {
    return Err(IndexOutOfBounds(to_index))
  }
  if from_index != to_index {
    let moved = parent_node.children.remove(from_index)
    parent_node.children.insert(to_index, moved)
  }
  Ok(())
}

///|
pub fn ComponentTree::move_child_by_key(
  self : ComponentTree,
  parent : @c.NodeId,
  key : String,
  to_index : Int32,
) -> Result[Unit, TreeError] {
  let parent_raw = match self.alive_raw(parent) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  match self.find_child_raw_by_key(parent_raw, key) {
    None => Err(KeyNotFound(key))
    Some(from_index) => self.move_child(parent, from_index, to_index)
  }
}

///|
pub fn ComponentTree::remove_child(
  self : ComponentTree,
  parent : @c.NodeId,
  child_id : @c.NodeId,
) -> Result[Int32, TreeError] {
  let parent_raw = match self.alive_raw(parent) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  let child_raw = match self.alive_raw(child_id) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  let parent_node = self.nodes.at(parent_raw)
  match parent_node.children.search(child_raw) {
    None => Err(NotAChild(child_id))
    Some(index) => {
      let _ = parent_node.children.remove(index)
      Ok(self.release_subtree_raw(child_raw))
    }
  }
}

///|
pub fn ComponentTree::remove_child_by_key(
  self : ComponentTree,
  parent : @c.NodeId,
  key : String,
) -> Result[Int32, TreeError] {
  let parent_raw = match self.alive_raw(parent) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  match self.find_child_raw_by_key(parent_raw, key) {
    None => Err(KeyNotFound(key))
    Some(index) => {
      let child_raw = self.nodes.at(parent_raw).children.remove(index)
      Ok(self.release_subtree_raw(child_raw))
    }
  }
}

///|
pub fn ComponentTree::release_subtree(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Int32, TreeError] {
  let raw = match self.alive_raw(id) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  if raw == self.root {
    return Err(CannotReleaseRoot)
  }
  let node = self.nodes.at(raw)
  let parent_raw = node.parent
  let parent_node = self.nodes.at(parent_raw)
  match parent_node.children.search(raw) {
    Some(index) => {
      let _ = parent_node.children.remove(index)
    }
    None => ()
  }
  Ok(self.release_subtree_raw(raw))
}

///|
pub fn ComponentTree::release(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Int32, TreeError] {
  self.release_subtree(id)
}

///|
/// Keyed reconciliation for the children of `parent`. Existing keys keep their
/// NodeId (and subtree); new keys allocate fresh NodeIds; removed keys release
/// their whole subtrees. Validation is atomic: duplicate keys in `keys` fail
/// before any mutation.
pub fn ComponentTree::set_children(
  self : ComponentTree,
  parent : @c.NodeId,
  keys : Array[String],
) -> Result[Array[@c.NodeId], TreeError] {
  let parent_raw = match self.alive_raw(parent) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  // Validate uniqueness before touching the tree.
  let wanted : Map[String, Unit] = Map([])
  let mut i = 0
  while i < keys.length() {
    let key = keys[i]
    if wanted.contains(key) {
      return Err(DuplicateKey(key))
    }
    wanted.set(key, ())
    i += 1
  }
  let parent_node = self.nodes.at(parent_raw)
  let existing : Map[String, Int32] = Map([])
  let mut j = 0
  while j < parent_node.children.length() {
    let child = self.nodes.at(parent_node.children[j])
    match child.key {
      Some(k) => existing.set(k, parent_node.children[j])
      None => ()
    }
    j += 1
  }
  let mut new_count : Int32 = 0
  let mut k = 0
  while k < keys.length() {
    if !existing.contains(keys[k]) {
      new_count += 1
    }
    k += 1
  }
  if !self.can_alloc(new_count) {
    return Err(IdExhausted)
  }
  // Detach subtrees for keys that disappear from the list.
  let to_release : Array[Int32] = []
  let mut m = 0
  while m < parent_node.children.length() {
    let child_raw = parent_node.children[m]
    let child = self.nodes.at(child_raw)
    match child.key {
      Some(old_key) =>
        if !wanted.contains(old_key) {
          to_release.push(child_raw)
        }
      None => to_release.push(child_raw)
    }
    m += 1
  }
  let new_children : Array[Int32] = []
  let mut n = 0
  while n < keys.length() {
    let key = keys[n]
    match existing.get(key) {
      Some(child_raw) => new_children.push(child_raw)
      None => {
        let child_raw = match self.alloc_id() {
          Err(e) => return Err(e)
          Ok(raw) => raw
        }
        self.nodes.set(child_raw, {
          id: child_raw,
          key: Some(key),
          parent: parent_raw,
          children: [],
          dirty: false,
        })
        self.created_total += 1
        new_children.push(child_raw)
      }
    }
    n += 1
  }
  // Replace the parent's child list, preserving the parent's own state.
  self.nodes.set(parent_raw, {
    id: parent_node.id,
    key: parent_node.key,
    parent: parent_node.parent,
    children: new_children,
    dirty: parent_node.dirty,
  })
  let mut r = 0
  while r < to_release.length() {
    let _ = self.release_subtree_raw(to_release[r])
    r += 1
  }
  let result : Array[@c.NodeId] = []
  let mut q = 0
  while q < new_children.length() {
    result.push(make_node_id(new_children[q]))
    q += 1
  }
  Ok(result)
}

///|
/// Marks `id` and every ancestor dirty. Returns the number of nodes whose
/// dirty flag transitioned from clean to dirty.
pub fn ComponentTree::mark_dirty(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Int32, TreeError] {
  let raw = match self.alive_raw(id) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  self.dirty_mark_calls += 1
  let mut newly : Int32 = 0
  let mut visits : Int32 = 0
  let mut cur = raw
  while cur != 0 {
    visits += 1
    let node = self.nodes.at(cur)
    if !node.dirty {
      self.nodes.set(cur, node.with_dirty(true))
      newly += 1
    }
    cur = node.parent
  }
  self.dirty_new_marks += newly
  self.dirty_path_visits += visits
  Ok(newly)
}

///|
pub fn ComponentTree::is_dirty(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Bool, TreeError] {
  match self.alive_raw(id) {
    Err(e) => Err(e)
    Ok(raw) => Ok(self.nodes.at(raw).dirty)
  }
}

///|
pub fn ComponentTree::has_dirty(self : ComponentTree) -> Bool {
  self.count_dirty() > 0
}

///|
pub fn ComponentTree::dirty_nodes(self : ComponentTree) -> Array[@c.NodeId] {
  let entries = self.nodes.to_array()
  let out : Array[@c.NodeId] = []
  let mut i = 0
  while i < entries.length() {
    let node = entries[i].1
    if node.dirty {
      out.push(make_node_id(node.id))
    }
    i += 1
  }
  out
}

///|
/// Clears only `id`'s dirty flag. Returns whether it was dirty.
pub fn ComponentTree::clear_dirty(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Bool, TreeError] {
  let raw = match self.alive_raw(id) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  self.dirty_clear_calls += 1
  let node = self.nodes.at(raw)
  if node.dirty {
    self.nodes.set(raw, node.with_dirty(false))
    self.dirty_cleared += 1
    Ok(true)
  } else {
    Ok(false)
  }
}

///|
/// Clears the dirty flag on `id` and its ancestors. Returns the number of
/// flags actually cleared.
pub fn ComponentTree::refresh(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Int32, TreeError] {
  let raw = match self.alive_raw(id) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  self.dirty_clear_calls += 1
  let mut cleared : Int32 = 0
  let mut cur = raw
  while cur != 0 {
    let node = self.nodes.at(cur)
    if node.dirty {
      self.nodes.set(cur, node.with_dirty(false))
      cleared += 1
    }
    cur = node.parent
  }
  self.dirty_cleared += cleared
  Ok(cleared)
}

///|
/// Clears dirty flags throughout the subtree rooted at `id` (not ancestors).
pub fn ComponentTree::clear_subtree_dirty(
  self : ComponentTree,
  id : @c.NodeId,
) -> Result[Int32, TreeError] {
  let raw = match self.alive_raw(id) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  self.dirty_clear_calls += 1
  let mut cleared : Int32 = 0
  let stack : Array[Int32] = [raw]
  while !stack.is_empty() {
    let top = stack.length() - 1
    let cur = stack[top]
    let _ = stack.remove(top)
    let node = self.nodes.at(cur)
    if node.dirty {
      self.nodes.set(cur, node.with_dirty(false))
      cleared += 1
    }
    let mut i = 0
    while i < node.children.length() {
      stack.push(node.children[i])
      i += 1
    }
  }
  self.dirty_cleared += cleared
  Ok(cleared)
}

///|
pub fn ComponentTree::clear_all_dirty(self : ComponentTree) -> Int32 {
  self.dirty_clear_calls += 1
  let entries = self.nodes.to_array()
  let mut cleared : Int32 = 0
  let mut i = 0
  while i < entries.length() {
    let raw = entries[i].0
    let node = entries[i].1
    if node.dirty {
      self.nodes.set(raw, node.with_dirty(false))
      cleared += 1
    }
    i += 1
  }
  self.dirty_cleared += cleared
  cleared
}

///|
pub fn ComponentTree::stats(self : ComponentTree) -> TreeStats {
  {
    live_nodes: self.nodes.length(),
    dirty_nodes: self.count_dirty(),
    created_total: self.created_total,
    released_total: self.released_total,
    dirty_mark_calls: self.dirty_mark_calls,
    dirty_new_marks: self.dirty_new_marks,
    dirty_path_visits: self.dirty_path_visits,
    dirty_clear_calls: self.dirty_clear_calls,
    dirty_cleared: self.dirty_cleared,
  }
}
