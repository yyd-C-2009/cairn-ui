// R3.1.1 whitebox tests for C07: ID index, visit-stamp cycle detection,
// parent-style cache hit/miss and revision invalidation with access counters.

///|
fn r311_add(
  theme : Theme,
  id : Int32,
  parent : Int32,
  base : Array[(String, TokenValue)],
  states : Array[(ControlVisualState, Array[(String, TokenValue)])],
) -> Unit raise {
  match theme.add_node(id, parent, base, states) {
    Ok(_) => ()
    Err(e) => {
      fail("add_node(\{id}) failed: \{e}")
      panic()
    }
  }
}

///|
fn r311_build_chain(depth : Int32) -> Theme raise {
  let theme = Theme::new(Light)
  let mut id = 1
  while id <= depth {
    let parent = if id == 1 { 0 } else { id - 1 }
    let base : Array[(String, TokenValue)] = [
      ("color.text", Color(0xFF000000U + id.reinterpret_as_uint())),
      ("padding", Number(id.to_double())),
    ]
    r311_add(theme, id, parent, base, [])
    id = id + 1
  }
  theme
}

///|
test "R3.1.1 deep chain resolve access count scales linearly with height" {
  let depths : Array[Int32] = [64, 128, 256, 512]
  let mut previous_visits = 0
  for depth in depths {
    let theme = r311_build_chain(depth)
    let before = theme.chain_visits
    let style = match theme.resolve(depth, Normal) {
      Ok(s) => s
      Err(e) => {
        fail("deep resolve failed: " + e)
        panic()
      }
    }
    let visits = theme.chain_visits - before
    if visits != depth {
      fail("depth=\{depth}: chain visits \{visits}, expected \{depth}")
    }
    if style.color != 0xFF000000U + depth.reinterpret_as_uint() ||
      style.padding != depth.to_double() {
      fail("deep chain inherited style wrong at depth \{depth}")
    }
    if previous_visits != 0 && visits <= previous_visits {
      fail("chain visits did not scale with depth")
    }
    previous_visits = visits
    // Repeated resolution of the leaf is a pure cache hit.
    let hits_before = theme.cache_hits
    let visits_before = theme.chain_visits
    let again = match theme.resolve(depth, Normal) {
      Ok(s) => s
      Err(e) => {
        fail("cached deep resolve failed: " + e)
        panic()
      }
    }
    if theme.chain_visits != visits_before {
      fail("cached resolve walked the parent chain")
    }
    if theme.cache_hits != hits_before + 1 {
      fail("cached resolve did not count a cache hit")
    }
    if again.color != style.color || again.padding != style.padding {
      fail("cached style differs from first resolve")
    }
  }
}

///|
test "R3.1.1 chain visits depend on height, not total node count" {
  let theme = Theme::new(Light)
  let mut id = 1
  while id <= 64 {
    let parent = if id == 1 { 0 } else { id - 1 }
    r311_add(
      theme,
      id,
      parent,
      [("color.text", Color(0xFF000000U + id.reinterpret_as_uint()))],
      [],
    )
    id = id + 1
  }
  // Add many unrelated root nodes; resolving id 64 must still visit 64 nodes.
  let mut extra = 1000
  while extra < 1512 {
    r311_add(theme, extra, 0, [("padding", Number(99.0))], [])
    extra = extra + 1
  }
  let before = theme.chain_visits
  let style = match theme.resolve(64, Normal) {
    Ok(s) => s
    Err(e) => {
      fail("resolve failed: " + e)
      panic()
    }
  }
  let visits = theme.chain_visits - before
  if visits != 64 {
    fail("chain visits \{visits} should be height 64, not total nodes")
  }
  if style.color != 0xFF000040U {
    fail("wrong inherited color in wide theme")
  }
}

///|
test "R3.1.1 parent style cache hit, state key separation and override order" {
  let theme = Theme::new(Light)
  r311_add(
    theme,
    1,
    0,
    [("color.text", Color(0xFF111111U)), ("padding", Number(4.0))],
    [(Hover, [("color.text", Color(0xFF121212U)), ("padding", Number(8.0))])],
  )
  r311_add(theme, 2, 1, [("padding", Number(12.0))], [
    (Hover, [("color.text", Color(0xFF222222U))]),
  ])
  // Child with only base color: on Hover it must beat the cached parent Hover
  // color because child base is applied after the parent's state override.
  r311_add(theme, 3, 1, [("color.text", Color(0xFF333333U))], [])
  let visits_before = theme.chain_visits
  let child_hover = match theme.resolve(2, Hover) {
    Ok(s) => s
    Err(e) => {
      fail("child hover resolve failed: " + e)
      panic()
    }
  }
  if child_hover.color != 0xFF222222U || child_hover.padding != 12.0 {
    fail("child hover style wrong")
  }
  if theme.chain_visits - visits_before != 2 {
    fail("first child hover should walk exactly two nodes")
  }
  // Root Hover effective style was cached while resolving child Hover.
  let hits_before = theme.cache_hits
  let root_hover = match theme.resolve(1, Hover) {
    Ok(s) => s
    Err(e) => {
      fail("root hover resolve failed: " + e)
      panic()
    }
  }
  if root_hover.color != 0xFF121212U || root_hover.padding != 8.0 {
    fail("root hover style wrong")
  }
  if theme.chain_visits != visits_before + 2 ||
    theme.cache_hits != hits_before + 1 {
    fail("root Hover should reuse the cached parent style")
  }
  // State is part of the cache key: Normal must not reuse Hover.
  let child_normal = match theme.resolve(2, Normal) {
    Ok(s) => s
    Err(e) => {
      fail("child normal resolve failed: " + e)
      panic()
    }
  }
  if child_normal.color != 0xFF111111U || child_normal.padding != 12.0 {
    fail("normal style leaked Hover cache")
  }
  // Child 3 Hover: cached parent Hover color is overridden by child base.
  let child3_hover = match theme.resolve(3, Hover) {
    Ok(s) => s
    Err(e) => {
      fail("child3 hover resolve failed: " + e)
      panic()
    }
  }
  if child3_hover.color != 0xFF333333U || child3_hover.padding != 8.0 {
    fail("child base did not override parent cached state style")
  }
}

///|
test "R3.1.1 cache invalidates on token, parent, mode and add_node changes" {
  let theme = Theme::new(Light)
  r311_add(theme, 1, 0, [], [])
  r311_add(theme, 2, 1, [], [])
  r311_add(theme, 3, 0, [("color.text", Color(0xFFABCDEFU))], [])
  let initial = match theme.resolve(2, Normal) {
    Ok(s) => s
    Err(e) => {
      fail("initial resolve failed: " + e)
      panic()
    }
  }
  if initial.color != 0xFF1F2937U || initial.background != 0xFFFFFFFFU {
    fail("initial token style wrong")
  }
  // Warm cache hit.
  let visits_before = theme.chain_visits
  ignore(theme.resolve(2, Normal))
  if theme.chain_visits != visits_before {
    fail("second resolve should be a cache hit")
  }
  // set_token invalidates and changes the value.
  theme.set_token("color.text", Color(0xFF123456U))
  let misses_before = theme.cache_misses
  let after_token = match theme.resolve(2, Normal) {
    Ok(s) => s
    Err(e) => {
      fail("resolve after set_token failed: " + e)
      panic()
    }
  }
  if after_token.color != 0xFF123456U {
    fail("stale cached style returned after set_token")
  }
  if theme.chain_visits - visits_before != 2 {
    fail("set_token did not force a full chain miss")
  }
  if theme.cache_misses <= misses_before {
    fail("set_token miss was not counted")
  }
  // set_parent invalidates and changes inherited values.
  match theme.set_parent(2, 3) {
    Ok(_) => ()
    Err(e) => {
      fail("set_parent failed: " + e)
      panic()
    }
  }
  let after_parent = match theme.resolve(2, Normal) {
    Ok(s) => s
    Err(e) => {
      fail("resolve after set_parent failed: " + e)
      panic()
    }
  }
  if after_parent.color != 0xFFABCDEFU {
    fail("stale cached style returned after set_parent")
  }
  // set_mode invalidates and switches token defaults.
  theme.set_mode(Dark)
  let after_mode = match theme.resolve(2, Normal) {
    Ok(s) => s
    Err(e) => {
      fail("resolve after set_mode failed: " + e)
      panic()
    }
  }
  if after_mode.background != 0xFF101418U || after_mode.mode != Dark {
    fail("stale cached style returned after set_mode")
  }
  // add_node invalidates the existing cache entry as well.
  let hits_before_add = theme.cache_hits
  r311_add(theme, 4, 0, [("gap", Number(20.0))], [])
  let after_add = match theme.resolve(2, Normal) {
    Ok(s) => s
    Err(e) => {
      fail("resolve after add_node failed: " + e)
      panic()
    }
  }
  if after_add.background != 0xFF101418U || theme.cache_hits != hits_before_add {
    fail("add_node did not invalidate cached styles")
  }
  // A rejected mutation must not bump revision or throw away a warm cache.
  ignore(theme.resolve(2, Normal))
  let warm_visits = theme.chain_visits
  if theme.set_parent(2, 2) is Ok(_) {
    fail("self-parent should be rejected")
  }
  ignore(theme.resolve(2, Normal))
  if theme.chain_visits != warm_visits {
    fail("failed set_parent needlessly invalidated cache")
  }
}

///|
test "R3.1.1 visit stamp detects injected cycle during resolve" {
  let theme = Theme::new(Light)
  r311_add(theme, 1, 0, [("color.text", Color(0xFF010101U))], [])
  r311_add(theme, 2, 1, [], [])
  r311_add(theme, 3, 2, [], [])
  // Warm cache with a valid tree first.
  let valid = match theme.resolve(3, Normal) {
    Ok(s) => s
    Err(e) => {
      fail("valid resolve failed: " + e)
      panic()
    }
  }
  if valid.color != 0xFF010101U {
    fail("valid style wrong")
  }
  // Corrupt the parent pointer directly (bypassing the public guard) and bump
  // the revision so the cached entries are invalidated. Resolve must use its
  // visit stamp to detect 1 -> 3 -> 2 -> 1 instead of looping forever.
  let idx1 = match theme.node_index(1) {
    Some(i) => i
    None => {
      fail("index missing node 1")
      panic()
    }
  }
  theme.nodes[idx1].parent = 3
  theme.bump_revision()
  let err = match theme.resolve(3, Normal) {
    Ok(_) => {
      fail("cycle was not detected during resolve")
      ""
    }
    Err(e) => e
  }
  if err != "cycle detected while resolving style 3" {
    fail("unexpected cycle error: " + err)
  }
  // A cyclic chain also cannot be used to create a new cycle via set_parent.
  if theme.set_parent(1, 3) is Ok(_) {
    fail("set_parent accepted an edge into a cyclic chain")
  }
}
