// Independent tests for C07 theme inheritance, state overrides and invalidation.

///|
fn tok(name : String, value : TokenValue) -> (String, TokenValue) {
  (name, value)
}

///|
test "override priority, parent inheritance and state switching" {
  let theme = Theme::new(Light)
  match
    theme.add_node(
      1,
      0,
      [tok("color.text", Color(0xFF111111U)), tok("font.size", Number(14.0))],
      [
        (
          Hover,
          [tok("color.text", Color(0xFF222222U))],
        ),
      ],
    ) {
    Ok(_) => ()
    Err(e) => fail("add root failed: " + e)
  }
  match
    theme.add_node(
      2,
      1,
      [tok("padding", Number(12.0))],
      [
        (
          Hover,
          [tok("color.text", Color(0xFF444444U)), tok("padding", Number(16.0))],
        ),
      ],
    ) {
    Ok(_) => ()
    Err(e) => fail("add child failed: " + e)
  }
  let normal = match theme.resolve(2, Normal) {
    Ok(s) => s
    Err(e) => fail("resolve normal failed: " + e)
  }
  if normal.color != 0xFF111111U || normal.font_size != 14.0 ||
    normal.padding != 12.0 || normal.background != 0xFFFFFFFFU {
    fail(
      "inherited normal style wrong: color=\{normal.color} font=\{normal.font_size} pad=\{normal.padding}",
    )
  }
  let hover = match theme.resolve(2, Hover) {
    Ok(s) => s
    Err(e) => fail("resolve hover failed: " + e)
  }
  if hover.color != 0xFF444444U || hover.padding != 16.0 {
    fail("state override did not win over parent/state")
  }
  let parent_hover = match theme.resolve(1, Hover) {
    Ok(s) => s
    Err(_) => fail("resolve parent hover failed")
  }
  if parent_hover.color != 0xFF222222U {
    fail("parent hover override wrong")
  }
  // Switching to disabled falls back to base/theme values.
  let disabled = match theme.resolve(2, Disabled) {
    Ok(s) => s
    Err(_) => fail("resolve disabled failed")
  }
  if disabled.color != 0xFF111111U || disabled.padding != 12.0 {
    fail("disabled state leaked hover override")
  }
  // Invalidation classification.
  let hover2 = match theme.resolve(2, Hover) {
    Ok(s) => s
    Err(_) => fail("resolve hover2 failed")
  }
  if theme_diff(normal, hover2) != Relayout {
    fail("padding change should force relayout")
  }
  let color_only = match theme.resolve(2, Normal) {
    Ok(s) => s
    Err(_) => fail("resolve normal2 failed")
  }
  let recolored : ResolvedStyle = { ..color_only, color: 0xFF999999U }
  if theme_diff(color_only, recolored) != RepaintOnly {
    fail("color-only change should be repaint-only")
  }
  if theme_diff(color_only, color_only) != None {
    fail("identical styles should produce no invalidation")
  }
}

///|
test "missing tokens fall back, cycle rejected, modes differ" {
  let theme = Theme::new(Light)
  theme.set_token("custom.missing", Bool(true))
  // Remove relevant styling by giving invalid token types on a node.
  match theme.add_node(7, 0, [tok("color.text", Text("bad")), tok("font.size", Bool(false))], []) {
    Ok(_) => ()
    Err(e) => fail("add node 7 failed: " + e)
  }
  let resolved = match theme.resolve(7, Normal) {
    Ok(s) => s
    Err(e) => fail("resolve invalid tokens failed: " + e)
  }
  if resolved.missing_tokens.length() < 2 || resolved.fallback_tokens.length() < 2 {
    fail("invalid token types were not reported as fallback")
  }
  if resolved.color != 0xFF000000U || resolved.font_size != 16.0 {
    fail("fallback defaults unexpected")
  }
  // Add two nodes and attempt cycles: self, child under descendant.
  ignore(theme.add_node(8, 0, [], []))
  ignore(theme.add_node(9, 8, [], []))
  match theme.set_parent(9, 9) {
    Err(_) => ()
    Ok(_) => fail("self-parent accepted")
  }
  match theme.set_parent(8, 9) {
    Err(_) => ()
    Ok(_) => fail("cycle accepted")
  }
  match theme.set_parent(8, 999) {
    Err(_) => ()
    Ok(_) => fail("unknown parent accepted")
  }
  // Light/dark mode tokens differ and switch cleanly.
  let light = Theme::new(Light)
  let dark = Theme::new(Dark)
  ignore(light.add_node(1, 0, [], []))
  ignore(dark.add_node(1, 0, [], []))
  let ls = match light.resolve(1, Normal) {
    Ok(s) => s
    Err(_) => fail("light resolve")
  }
  let ds = match dark.resolve(1, Normal) {
    Ok(s) => s
    Err(_) => fail("dark resolve")
  }
  if ls.background == ds.background || ls.color == ds.color {
    fail("light/dark themes did not differ")
  }
  let switched = Theme::new(Light)
  ignore(switched.add_node(1, 0, [], []))
  switched.set_mode(Dark)
  let ds2 = match switched.resolve(1, Normal) {
    Ok(s) => s
    Err(_) => fail("switched resolve")
  }
  if ds2.background != ds.background || ds2.mode != Dark {
    fail("mode switch did not apply dark tokens")
  }
}
