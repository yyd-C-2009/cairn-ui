// R3.1.1 independent tests for C07: multi-level inheritance, state override
// precedence, reparenting, cycle/unknown errors and cache-visible semantics.

///|
fn r311_tok(
  name : String,
  value : @theme.TokenValue,
) -> (String, @theme.TokenValue) {
  (name, value)
}

///|
fn r311_resolve(
  theme : @theme.Theme,
  node_id : Int32,
  state : @theme.ControlVisualState,
) -> @theme.ResolvedStyle raise {
  match theme.resolve(node_id, state) {
    Ok(s) => s
    Err(e) => {
      fail("resolve(\{node_id}) failed: \{e}")
      panic()
    }
  }
}

///|
test "R3.1.1 multi-level inheritance and state override ordering" {
  let theme = @theme.Theme::new(@theme.Light)
  match
    theme.add_node(
      1,
      0,
      [
        r311_tok("color.text", @theme.Color(0xFF111111U)),
        r311_tok("padding", @theme.Number(1.0)),
      ],
      [
        (
          @theme.Hover,
          [
            r311_tok("color.text", @theme.Color(0xFF121212U)),
            r311_tok("padding", @theme.Number(2.0)),
          ],
        ),
        (@theme.Pressed, [r311_tok("color.text", @theme.Color(0xFF131313U))]),
      ],
    ) {
    Ok(_) => ()
    Err(e) => fail("add root failed: " + e)
  }
  match
    theme.add_node(
      2,
      1,
      [
        r311_tok("color.text", @theme.Color(0xFF212121U)),
        r311_tok("padding", @theme.Number(3.0)),
      ],
      [
        (@theme.Hover, [r311_tok("color.text", @theme.Color(0xFF222222U))]),
        (@theme.Disabled, [r311_tok("padding", @theme.Number(9.0))]),
      ],
    ) {
    Ok(_) => ()
    Err(e) => fail("add mid failed: " + e)
  }
  match
    theme.add_node(3, 2, [r311_tok("padding", @theme.Number(4.0))], [
      (
        @theme.Hover,
        [
          r311_tok("color.text", @theme.Color(0xFF232323U)),
          r311_tok("padding", @theme.Number(5.0)),
        ],
      ),
      (@theme.Checked, [r311_tok("radius", @theme.Number(7.0))]),
    ]) {
    Ok(_) => ()
    Err(e) => fail("add leaf failed: " + e)
  }
  let normal = r311_resolve(theme, 3, @theme.Normal)
  if normal.color != 0xFF212121U || normal.padding != 4.0 {
    fail(
      "normal inheritance wrong: color=\{normal.color} pad=\{normal.padding}",
    )
  }
  let hover = r311_resolve(theme, 3, @theme.Hover)
  if hover.color != 0xFF232323U || hover.padding != 5.0 {
    fail("hover override wrong: color=\{hover.color} pad=\{hover.padding}")
  }
  // Ancestor Hover must not leak into Disabled; leaf base wins over mid's
  // Disabled override because the leaf base is applied later on the path.
  let disabled = r311_resolve(theme, 3, @theme.Disabled)
  if disabled.color != 0xFF212121U || disabled.padding != 4.0 {
    fail(
      "disabled leaked/overrode wrong: color=\{disabled.color} pad=\{disabled.padding}",
    )
  }
  let checked = r311_resolve(theme, 3, @theme.Checked)
  if checked.radius != 7.0 ||
    checked.color != 0xFF212121U ||
    checked.padding != 4.0 {
    fail("checked override wrong")
  }
  // Mid base color is applied after the root Pressed override, so it wins;
  // Pressed only affects the root style itself.
  let pressed = r311_resolve(theme, 2, @theme.Pressed)
  if pressed.color != 0xFF212121U || pressed.padding != 3.0 {
    fail("pressed hierarchy precedence wrong")
  }
  let root_pressed = r311_resolve(theme, 1, @theme.Pressed)
  if root_pressed.color != 0xFF131313U {
    fail("root pressed override wrong")
  }
  let root_hover = r311_resolve(theme, 1, @theme.Hover)
  if root_hover.color != 0xFF121212U || root_hover.padding != 2.0 {
    fail("root hover wrong")
  }
}

///|
test "R3.1.1 set_parent reparents subtree and updates inherited styles" {
  let theme = @theme.Theme::new(@theme.Light)
  ignore(
    theme.add_node(10, 0, [r311_tok("color.text", @theme.Color(0xFFAA0001U))], []),
  )
  ignore(
    theme.add_node(20, 0, [r311_tok("color.text", @theme.Color(0xFFBB0002U))], []),
  )
  ignore(theme.add_node(30, 10, [r311_tok("padding", @theme.Number(5.0))], []))
  ignore(theme.add_node(40, 30, [r311_tok("gap", @theme.Number(6.0))], []))
  let before = r311_resolve(theme, 40, @theme.Normal)
  if before.color != 0xFFAA0001U || before.padding != 5.0 || before.gap != 6.0 {
    fail("initial subtree style wrong")
  }
  match theme.set_parent(30, 20) {
    Ok(_) => ()
    Err(e) => fail("reparent failed: " + e)
  }
  let moved = r311_resolve(theme, 40, @theme.Normal)
  if moved.color != 0xFFBB0002U || moved.padding != 5.0 || moved.gap != 6.0 {
    fail("reparented subtree style wrong: color=\{moved.color}")
  }
  match theme.set_parent(30, 0) {
    Ok(_) => ()
    Err(e) => fail("detach failed: " + e)
  }
  let detached = r311_resolve(theme, 40, @theme.Normal)
  if detached.color != 0xFF1F2937U ||
    detached.padding != 5.0 ||
    detached.gap != 6.0 {
    fail("detached subtree did not fall back to theme token")
  }
}

///|
test "R3.1.1 cycle and unknown node errors are rejected without mutation" {
  let theme = @theme.Theme::new(@theme.Light)
  ignore(
    theme.add_node(10, 0, [r311_tok("color.text", @theme.Color(0xFF101010U))], []),
  )
  ignore(theme.add_node(11, 10, [], []))
  ignore(theme.add_node(12, 11, [], []))
  if theme.set_parent(10, 12) is Ok(_) {
    fail("multi-level cycle accepted")
  }
  if theme.set_parent(12, 12) is Ok(_) {
    fail("self cycle accepted")
  }
  if theme.set_parent(10, 999) is Ok(_) {
    fail("unknown parent accepted")
  }
  if theme.set_parent(999, 10) is Ok(_) {
    fail("unknown node accepted")
  }
  let after = r311_resolve(theme, 12, @theme.Normal)
  if after.color != 0xFF101010U {
    fail("rejected mutations changed style")
  }
  match theme.resolve(999, @theme.Normal) {
    Err(e) =>
      if e != "unknown style node 999" {
        fail("unexpected unknown-node error: " + e)
      }
    Ok(_) => fail("resolving unknown node succeeded")
  }
  match theme.add_node(10, 0, [], []) {
    Err(e) =>
      if e != "duplicate style node id 10" {
        fail("unexpected duplicate error: " + e)
      }
    Ok(_) => fail("duplicate node accepted")
  }
  match theme.add_node(13, 999, [], []) {
    Err(e) =>
      if e != "parent style node 999 does not exist" {
        fail("unexpected missing-parent error: " + e)
      }
    Ok(_) => fail("missing parent accepted")
  }
}
