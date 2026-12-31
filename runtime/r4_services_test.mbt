// R4.4 system services (clipboard adapter, dialogs, HDROP) + UIA bridge tests.

///|
test "r4 clipboard adapter and mock system provider dialogs" {
  let mock = @system_services.MockSystemProvider::new()
  let adapter = R4ClipboardAdapter::new(mock)
  let clip : &@c.Clipboard = adapter
  match clip.set_text("héllo 世界") {
    Ok(_) => ()
    Err(e) => fail("clipboard set failed: " + e)
  }
  if mock.clip_text != "héllo 世界" {
    fail("clipboard adapter did not reach provider: " + mock.clip_text)
  }
  match clip.get_text() {
    Ok(t) => if t != "héllo 世界" {
      fail("clipboard get mismatch: " + t)
    }
    Err(e) => fail("clipboard get failed: " + e)
  }
  // Dialog cancel and multi-select through the SystemProvider trait.
  let p : &@system_services.SystemProvider = mock
  mock.set_open_result({ paths: [], cancelled: true })
  let req : @system_services.FileDialogRequest = {
    title: "Open",
    filters: ["*.txt", "*.md"],
    multiple: true,
  }
  match p.open_files(req) {
    Ok(r) => if !r.cancelled || r.paths.length() != 0 {
      fail("cancel result wrong")
    }
    Err(e) => fail("open cancel failed: " + e)
  }
  mock.set_open_result({ paths: ["C:\\tmp\\a.txt", "C:\\tmp\\b.txt"], cancelled: false })
  match p.open_files(req) {
    Ok(r) => if r.cancelled || r.paths.length() != 2 || r.paths[0] != "C:\\tmp\\a.txt" {
      fail("multi file result wrong")
    }
    Err(e) => fail("open multi failed: " + e)
  }
  mock.set_save_fail(Some("disk full"))
  match p.save_file("Save") {
    Err(_) => ()
    Ok(_) => fail("save failure not propagated")
  }
  let released_handles = mock.release()
  if released_handles != 2 || mock.open_handles() != 0 {
    fail("mock dialog handles leaked: released=\{released_handles}")
  }
  // Native provider lifecycle (no interactive dialog is shown in tests).
  let bridge = match R4SystemBridge::new(0UL) {
    Err(e) => fail("native system bridge create failed: " + e)
    Ok(b) => b
  }
  let line = bridge.stats_line()
  if !line.contains("clipboard_sets=") {
    fail("native system stats line missing fields: " + line)
  }
  if bridge.is_released() {
    fail("native provider already released before release()")
  }
  bridge.release()
  if !bridge.is_released() {
    fail("native provider not released")
  }
  bridge.release()
}

///|
test "r4 uia bridge exposes real controls, invoke and removal invalidation" {
  let engine = match @directwrite.TextEngine::new() {
    Err(e) => fail("text engine create failed: " + e)
    Ok(e) => e
  }
  let measure : &@c.Measure = engine
  let surface = match R4UiSurface::new(measure, 480.0, 360.0, @theme.ThemeMode::Light) {
    Err(e) => fail("surface create failed: " + e)
    Ok(s) => s
  }
  defer surface.dispose()
  match surface.add_panel(1, @containers.ContainerKind::Column, 8.0, 8.0, 1) {
    Ok(_) => ()
    Err(e) => fail("panel failed: " + e)
  }
  match surface.add_button(1, 31, "Run") {
    Ok(_) => ()
    Err(e) => fail("button failed: " + e)
  }
  match surface.add_checkbox(1, 32, "Option", false) {
    Ok(_) => ()
    Err(e) => fail("checkbox failed: " + e)
  }
  match surface.add_slider(1, 33, 0.0, 100.0, 1.0, 20.0) {
    Ok(_) => ()
    Err(e) => fail("slider failed: " + e)
  }
  match surface.layout(480.0, 360.0) {
    Ok(_) => ()
    Err(e) => fail("layout failed: " + e)
  }
  let bridge = match R4UiaBridge::new(480, 360, "Cairn R4 Sheet") {
    Err(e) => fail("uia bridge create failed: " + e)
    Ok(b) => b
  }
  defer bridge.close()
  for id in [31, 32, 33] {
    match bridge.add_control_node(surface, id) {
      Ok(_) => ()
      Err(e) => fail("add control node failed: " + e)
    }
  }
  match bridge.publish() {
    Ok(_) => ()
    Err(e) => fail("uia publish failed: " + e)
  }
  let info = match bridge.query_element("Run") {
    Ok(i) => i
    Err(e) => fail("query Run failed: " + e)
  }
  if info.name != "Run" || info.control_type != @accessibility.UIA_BUTTON_CONTROL_TYPE ||
    !info.focusable {
    fail(
      "Run element properties wrong: name=\{info.name} type=\{info.control_type} focusable=\{info.focusable}",
    )
  }
  // Independent UIA client Invoke maps back to the real control surface.
  let applied = match bridge.invoke_by_name(surface, "Run") {
    Ok(n) => n
    Err(e) => fail("uia invoke Run failed: " + e)
  }
  if applied != 1 || surface.click_count() != 1 || surface.last_action() != "activate:31" {
    fail(
      "uia invoke did not reach control: applied=\{applied} clicks=\{surface.click_count()} action=\{surface.last_action()}",
    )
  }
  let option_info = match bridge.query_element("Option") {
    Ok(i) => i
    Err(e) => fail("query Option failed: " + e)
  }
  if option_info.name != "Option" {
    fail("Option element name mismatch: " + option_info.name)
  }
  // Keep an old element reference, delete the node, and verify the provider
  // returns UIA_E_ELEMENTNOTAVAILABLE.
  let client = match @accessibility.UiaClient::new() {
    Err(e) => fail("uia client failed: " + e)
    Ok(c) => c
  }
  let root = match client.element_from_handle(bridge.hwnd()) {
    Ok(r) => r
    Err(e) => {
      client.release()
      fail("element_from_handle failed: " + e.message())
    }
  }
  let old_btn = match root.find_by_name("Run") {
    Ok(Some(el)) => el
    Ok(None) => {
      root.release()
      client.release()
      fail("Run element not found")
    }
    Err(e) => {
      root.release()
      client.release()
      fail("find Run failed: " + e.message())
    }
  }
  match bridge.remove_control_node(31) {
    Ok(true) => ()
    Ok(false) => fail("control node removal reported false")
    Err(e) => fail("control node removal failed: " + e)
  }
  match old_btn.name() {
    Err(err) =>
      if !err.is_element_not_available() {
        fail("deleted element expected element unavailable, got " + err.message())
      }
    Ok(n) => fail("deleted element still queryable: " + n)
  }
  old_btn.release()
  root.release()
  client.release()
  let stats = bridge.stats_line()
  if !stats.contains("wm_getobject=") || !stats.contains("closed=false") {
    fail("uia stats line missing fields: " + stats)
  }
  // Closing the provider window invalidates queries.
  bridge.close()
  match bridge.query_element("Option") {
    Err(_) => ()
    Ok(_) => fail("closed uia bridge still served elements")
  }
  let closed_stats = bridge.stats_line()
  if !closed_stats.contains("closed=true") {
    fail("uia host did not record close: " + closed_stats)
  }
}
