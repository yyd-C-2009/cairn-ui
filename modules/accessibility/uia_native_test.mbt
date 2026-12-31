// Native UIA provider + independent IUIAutomation client tests.
// Uses the real Win32 hidden window, WM_GETOBJECT, UiaReturnRawElementProvider,
// UiaHostProviderFromHwnd and the Windows IUIAutomation COM client.

///|
fn same_runtime_id(a : Array[Int32], b : Array[Int32]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
test "native UIA provider and independent client: name, focus, invoke, lifetime" {
  let model = @accessibility.AccessibilityModel::new(1L)
  let root_id = match
    model.add_node(
      @accessibility.AriaRole::Window,
      "Main",
      { x: 0.0, y: 0.0, w: 640.0, h: 480.0, },
      0,
      [],
    ) {
    Ok(id) => id
    Err(e) => fail("add root failed: " + e)
  }
  let button_id = match
    model.add_node(
      @accessibility.AriaRole::Button,
      "OK",
      { x: 10.0, y: 20.0, w: 80.0, h: 30.0, },
      root_id,
      ["Invoke"],
    ) {
    Ok(id) => id
    Err(e) => fail("add button failed: " + e)
  }
  let _ = match
    model.add_node(
      @accessibility.AriaRole::Text,
      "Hint",
      { x: 10.0, y: 60.0, w: 80.0, h: 20.0, },
      root_id,
      [],
    ) {
    Ok(id) => id
    Err(e) => fail("add text failed: " + e)
  }
  if model.snapshot().length() != 3 {
    fail("model snapshot node count wrong")
  }
  if !model.set_focus(button_id) || model.focused_id() != button_id {
    fail("model focus state not recorded")
  }

  let host = match @accessibility.UiaNativeHost::new(640, 480) {
    Ok(h) => h
    Err(e) => fail("host create failed: " + e)
  }
  let hwnd = host.hwnd()
  if hwnd == 0UL {
    fail("host hwnd is null")
  }
  match host.publish_model(model) {
    Ok(_) => ()
    Err(e) => fail("publish_model failed: " + e)
  }
  if host.stats().focused_id != button_id {
    fail("published model focus id not applied")
  }
  let client = match @accessibility.UiaClient::new() {
    Ok(c) => c
    Err(e) => fail("client create failed: " + e)
  }
  let root = match client.element_from_handle(hwnd) {
    Ok(e) => e
    Err(err) => fail("ElementFromHandle failed: " + err.message())
  }
  let root_name = match root.name() {
    Ok(n) => n
    Err(err) => fail("root name failed: " + err.message())
  }
  if root_name != "Main" {
    fail("root name mismatch: " + root_name)
  }
  let root_type = match root.control_type() {
    Ok(t) => t
    Err(err) => fail("root type failed: " + err.message())
  }
  if root_type != @accessibility.UIA_WINDOW_CONTROL_TYPE {
    fail("root control type wrong: " + root_type.to_string())
  }
  let root_runtime_id = match root.runtime_id() {
    Ok(ids) => ids
    Err(err) => fail("root runtime id failed: " + err.message())
  }
  let hint = match root.find_by_name("Hint") {
    Ok(Some(h)) => h
    Ok(None) => fail("hint not found through UIA tree walker")
    Err(err) => fail("find hint failed: " + err.message())
  }
  match hint.control_type() {
    Ok(t) =>
      if t != @accessibility.UIA_TEXT_CONTROL_TYPE {
        fail("hint control type wrong")
      }
    Err(err) => fail("hint type failed: " + err.message())
  }
  match hint.has_keyboard_focus() {
    Ok(v) => if v { fail("hint reports keyboard focus") }
    Err(err) => fail("hint focus query failed: " + err.message())
  }
  hint.release()
  let button = match root.find_by_name("OK") {
    Ok(Some(b)) => b
    Ok(None) => fail("button not found through UIA tree walker")
    Err(err) => fail("find button failed: " + err.message())
  }
  let button_name = match button.name() {
    Ok(n) => n
    Err(err) => fail("button name failed: " + err.message())
  }
  if button_name != "OK" {
    fail("button name mismatch: " + button_name)
  }
  let button_type = match button.control_type() {
    Ok(t) => t
    Err(err) => fail("button type failed: " + err.message())
  }
  if button_type != @accessibility.UIA_BUTTON_CONTROL_TYPE {
    fail("button control type wrong: " + button_type.to_string())
  }
  match button.is_enabled() {
    Ok(v) => if !v { fail("button not enabled") }
    Err(err) => fail("button enabled query failed: " + err.message())
  }
  match button.is_keyboard_focusable() {
    Ok(v) => if !v { fail("button not focusable") }
    Err(err) => fail("button focusable query failed: " + err.message())
  }
  match button.has_keyboard_focus() {
    Ok(v) => if !v { fail("published model focus not visible") }
    Err(err) => fail("initial focus query failed: " + err.message())
  }
  let button_rect = match button.bounding_rect() {
    Ok(r) => r
    Err(err) => fail("button rect failed: " + err.message())
  }
  if !(button_rect.w > 0.0) || !(button_rect.h > 0.0) {
    fail("button bounding rect empty")
  }
  let button_runtime_before = match button.runtime_id() {
    Ok(ids) => ids
    Err(err) => fail("button runtime id failed: " + err.message())
  }
  if button_runtime_before.length() < 2 ||
    button_runtime_before[button_runtime_before.length() - 1] != button_id {
    fail("button runtime id does not carry stable node id")
  }
  // Real UIA SetFocus reaches the provider fragment; verify both the property
  // and the provider focused node id.
  match button.set_focus() {
    Ok(_) => ()
    Err(err) => fail("SetFocus failed: " + err.message())
  }
  match button.has_keyboard_focus() {
    Ok(v) => if !v { fail("button does not report keyboard focus") }
    Err(err) => fail("focus query failed: " + err.message())
  }
  if host.stats().focused_id != button_id {
    fail("provider focused id mismatch")
  }
  // Real UIA Invoke pattern action.
  match button.invoke() {
    Ok(_) => ()
    Err(err) => fail("Invoke failed: " + err.message())
  }
  // Direct provider Invoke from this non-UI test thread exercises the
  // provider's own cross-thread marshaling path. The UI action handler sleeps
  // 40 ms while holding the short snapshot mutex; if the waiting caller held
  // that mutex the call would deadlock/time out.
  host.test_set_action_delay_ms(40)
  match host.test_provider_invoke(button_id) {
    Ok(_) => ()
    Err(err) => fail("cross-thread provider Invoke failed: " + err.message())
  }
  host.test_set_action_delay_ms(0)
  let button_runtime_after = match button.runtime_id() {
    Ok(ids) => ids
    Err(err) => fail("button runtime id after invoke failed: " + err.message())
  }
  if !same_runtime_id(button_runtime_before, button_runtime_after) {
    fail("button runtime id changed across queries")
  }
  let st = host.stats()
  if st.invoke_actions != 2 || st.focus_actions < 1 {
    fail("provider action counts wrong")
  }
  let total_actions = st.invoke_actions + st.focus_actions
  if st.ui_thread_actions != total_actions {
    fail("actions not executed on UI thread")
  }
  if st.cross_thread_actions != 1 {
    fail(
      "cross-thread provider action was not marshaled: " +
      st.cross_thread_actions.to_string(),
    )
  }
  if st.action_mismatches != 0 || st.action_timeouts != 0 {
    fail("UI thread action mismatch/timeout")
  }
  if st.wm_getobject_count == 0 || !st.wm_getobject_on_ui_thread {
    fail("WM_GETOBJECT was not handled on provider UI thread")
  }
  let actions = host.actions()
  if actions.length() != total_actions {
    fail("action log count wrong: " + actions.length().to_string())
  }
  let mut saw_focus = false
  let mut invoked = 0
  for a in actions {
    if !a.on_ui_thread || !a.success || a.node_id != button_id {
      fail("action log record wrong")
    }
    if a.kind == @accessibility.UiaActionKind::FocusAction {
      saw_focus = true
    }
    if a.kind == @accessibility.UiaActionKind::InvokeAction {
      if a.name != "OK" {
        fail("invoke action log name wrong")
      }
      invoked += 1
    }
  }
  if !saw_focus || invoked != 2 {
    fail("action log missing focus or invoke")
  }

  // Hold old references, delete the button node from the snapshot, then query
  // through the old UIA element reference: provider returns
  // UIA_E_ELEMENTNOTAVAILABLE.
  let kept : Array[@accessibility.SemanticNode] = []
  for n in model.snapshot() {
    if n.id != button_id {
      kept.push(n)
    }
  }
  match host.publish(kept, 0) {
    Ok(_) => ()
    Err(e) => fail("republish after delete failed: " + e)
  }
  match button.name() {
    Err(err) =>
      if !err.is_element_not_available() {
        fail(
          "deleted button query expected UIA_E_ELEMENTNOTAVAILABLE, got " +
          err.message(),
        )
      }
    Ok(n) => fail("deleted button still queryable: " + n)
  }
  // UIA's client pattern lookup turns a stale provider element into a
  // not-supported pattern error; the provider's own Invoke path must return
  // UIA_E_ELEMENTNOTAVAILABLE exactly (checked through the direct hook).
  match button.invoke() {
    Err(_) => ()
    Ok(_) => fail("deleted button still invokable")
  }
  match host.test_provider_invoke(button_id) {
    Err(err) =>
      if !err.is_element_not_available() {
        fail(
          "deleted provider Invoke expected UIA_E_ELEMENTNOTAVAILABLE, got " +
          err.message(),
        )
      }
    Ok(_) => fail("deleted provider Invoke succeeded")
  }
  match root.name() {
    Ok(n) => if n != "Main" { fail("root changed unexpectedly: " + n) }
    Err(err) => fail("root query after node delete failed: " + err.message())
  }
  let root_runtime_after = match root.runtime_id() {
    Ok(ids) => ids
    Err(err) => fail("root runtime id after republish failed: " + err.message())
  }
  if !same_runtime_id(root_runtime_id, root_runtime_after) {
    fail("root runtime id changed across snapshot publication")
  }

  // Close the window: invalidate first, then disconnect/release/destroy.
  host.close()
  match root.name() {
    Err(err) =>
      if !err.is_element_not_available() {
        fail(
          "closed root query expected UIA_E_ELEMENTNOTAVAILABLE, got " +
          err.message(),
        )
      }
    Ok(n) => fail("closed root still queryable: " + n)
  }
  match button.name() {
    Err(err) =>
      if !err.is_element_not_available() {
        fail(
          "closed button query expected UIA_E_ELEMENTNOTAVAILABLE, got " +
          err.message(),
        )
      }
    Ok(n) => fail("closed button still queryable: " + n)
  }
  // Direct provider calls after close must also return ELEMENTNOTAVAILABLE.
  match host.test_provider_get_name(button_id) {
    Err(err) =>
      if !err.is_element_not_available() {
        fail(
          "provider late call expected ELEMENTNOTAVAILABLE: " + err.message(),
        )
      }
    Ok(name) => fail("provider late call succeeded: " + name)
  }
  match host.test_provider_invoke(button_id) {
    Err(err) =>
      if !err.is_element_not_available() {
        fail(
          "provider late Invoke expected ELEMENTNOTAVAILABLE: " + err.message(),
        )
      }
    Ok(_) => fail("provider late Invoke succeeded")
  }
  host.close()
  let closing = host.stats()
  if closing.late_calls == 0 {
    fail("late provider calls were not counted")
  }
  if !closing.closed {
    fail("host stats not marked closed")
  }
  if closing.events_raised == 0 {
    fail("provider did not raise any UIA events")
  }
  if closing.action_timeouts != 0 || closing.action_mismatches != 0 {
    fail("provider action timeouts/mismatches observed")
  }
  // Client still holds old root/button references, so provider COM objects are
  // alive; the outstanding-reference sum must be at least the live object
  // count (some objects are referenced more than once while UIA holds them).
  if closing.live_provider_objects <= 0 {
    fail("expected live provider objects while old client refs are held")
  }
  let outstanding = closing.com_creates +
    closing.com_addrefs -
    closing.com_release_calls
  if outstanding < closing.live_provider_objects || outstanding <= 0 {
    fail(
      "COM reference balance wrong: creates=" +
      closing.com_creates.to_string() +
      " addrefs=" +
      closing.com_addrefs.to_string() +
      " releases=" +
      closing.com_release_calls.to_string() +
      " live=" +
      closing.live_provider_objects.to_string() +
      " outstanding=" +
      outstanding.to_string(),
    )
  }
  button.release()
  root.release()
  client.release()
  host.destroy()
  let settle = @accessibility.uia_test_wait_live_zero(2000)
  if settle < 0 {
    fail("asynchronous provider references did not settle after destroy")
  }
  let g = @accessibility.uia_global_stats()
  if g.live_hosts != 0 ||
    g.live_windows != 0 ||
    g.live_provider_objects != 0 ||
    g.live_client_elements != 0 ||
    g.live_clients != 0 {
    fail(
      "global live objects leaked: hosts=" +
      g.live_hosts.to_string() +
      " windows=" +
      g.live_windows.to_string() +
      " providers=" +
      g.live_provider_objects.to_string() +
      " client_elements=" +
      g.live_client_elements.to_string() +
      " clients=" +
      g.live_clients.to_string(),
    )
  }
  if g.total_com_creates != g.total_com_destroys ||
    g.total_com_creates + g.total_com_addrefs != g.total_com_release_calls {
    fail(
      "global COM reference balance wrong: creates=" +
      g.total_com_creates.to_string() +
      " destroys=" +
      g.total_com_destroys.to_string() +
      " addrefs=" +
      g.total_com_addrefs.to_string() +
      " releases=" +
      g.total_com_release_calls.to_string(),
    )
  }
  if g.total_action_timeouts != 0 {
    fail("global action timeouts: " + g.total_action_timeouts.to_string())
  }
  println(
    "UIA_NATIVE_OK creates=\{closing.com_creates} addrefs=\{closing.com_addrefs} releases=\{closing.com_release_calls} live_at_close=\{closing.live_provider_objects} late=\{closing.late_calls} wm_getobject=\{closing.wm_getobject_count} events_raised=\{closing.events_raised} settle_ms=\{settle}",
  )
}

///|
test "native UIA 100 create/query/destroy cycles without leaks or hangs" {
  let model = @accessibility.AccessibilityModel::new(1L)
  let root_id = match
    model.add_node(
      @accessibility.AriaRole::Window,
      "CycleWindow",
      { x: 0.0, y: 0.0, w: 320.0, h: 240.0, },
      0,
      [],
    ) {
    Ok(id) => id
    Err(e) => fail("add root failed: " + e)
  }
  let button_id = match
    model.add_node(
      @accessibility.AriaRole::Button,
      "OK",
      { x: 10.0, y: 20.0, w: 80.0, h: 30.0, },
      root_id,
      ["Invoke"],
    ) {
    Ok(id) => id
    Err(e) => fail("add button failed: " + e)
  }
  let cycle_count = 100
  let mut completed = 0
  let mut sum_creates = 0
  let mut sum_addrefs = 0
  let mut sum_release_calls = 0
  let mut sum_late = 0
  let mut sum_wm_getobject = 0
  let mut sum_invokes = 0
  let mut sum_focus = 0
  let mut sum_events = 0
  let mut sum_action_timeouts = 0
  let mut max_settle_ms = 0
  for cycle in 0..<cycle_count {
    let host = match @accessibility.UiaNativeHost::new(320, 240) {
      Ok(h) => h
      Err(e) => fail("cycle \{cycle}: host create failed: " + e)
    }
    let client = match @accessibility.UiaClient::new() {
      Ok(c) => c
      Err(e) => fail("cycle \{cycle}: client create failed: " + e)
    }
    match host.publish_model(model) {
      Ok(_) => ()
      Err(e) => fail("cycle \{cycle}: publish failed: " + e)
    }
    let hwnd = host.hwnd()
    if hwnd == 0UL {
      fail("cycle \{cycle}: null hwnd")
    }
    let root = match client.element_from_handle(hwnd) {
      Ok(e) => e
      Err(err) => fail("cycle \{cycle}: ElementFromHandle: " + err.message())
    }
    let button = match root.find_by_name("OK") {
      Ok(Some(b)) => b
      Ok(None) => fail("cycle \{cycle}: button not found")
      Err(err) => fail("cycle \{cycle}: find button: " + err.message())
    }
    let name = match button.name() {
      Ok(n) => n
      Err(err) => fail("cycle \{cycle}: name: " + err.message())
    }
    if name != "OK" {
      fail("cycle \{cycle}: name mismatch " + name)
    }
    match button.control_type() {
      Ok(t) =>
        if t != @accessibility.UIA_BUTTON_CONTROL_TYPE {
          fail("cycle \{cycle}: control type wrong")
        }
      Err(err) => fail("cycle \{cycle}: control type: " + err.message())
    }
    match button.set_focus() {
      Ok(_) => ()
      Err(err) => fail("cycle \{cycle}: SetFocus: " + err.message())
    }
    match button.has_keyboard_focus() {
      Ok(v) => if !v { fail("cycle \{cycle}: missing focus") }
      Err(err) => fail("cycle \{cycle}: focus query: " + err.message())
    }
    match button.invoke() {
      Ok(_) => ()
      Err(err) => fail("cycle \{cycle}: Invoke: " + err.message())
    }
    match host.test_provider_invoke(button_id) {
      Ok(_) => ()
      Err(err) => fail("cycle \{cycle}: cross-thread invoke: " + err.message())
    }
    host.close()
    match root.name() {
      Err(err) =>
        if !err.is_element_not_available() {
          fail("cycle \{cycle}: closed query: " + err.message())
        }
      Ok(n) => fail("cycle \{cycle}: closed root query returned " + n)
    }
    let st = host.stats()
    if st.action_timeouts != 0 || st.action_mismatches != 0 {
      fail("cycle \{cycle}: UI action timeout/mismatch")
    }
    if st.late_calls == 0 ||
      st.wm_getobject_count == 0 ||
      !st.wm_getobject_on_ui_thread {
      fail("cycle \{cycle}: missing WM_GETOBJECT/late call accounting")
    }
    if st.invoke_actions < 2 ||
      st.focus_actions < 1 ||
      st.cross_thread_actions < 1 ||
      st.ui_thread_actions != st.invoke_actions + st.focus_actions {
      fail("cycle \{cycle}: action accounting wrong")
    }
    sum_creates += st.com_creates
    sum_addrefs += st.com_addrefs
    sum_release_calls += st.com_release_calls
    sum_late += st.late_calls
    sum_wm_getobject += st.wm_getobject_count
    sum_invokes += st.invoke_actions
    sum_focus += st.focus_actions
    sum_events += st.events_raised
    sum_action_timeouts += st.action_timeouts
    button.release()
    root.release()
    client.release()
    host.destroy()
    let settle = @accessibility.uia_test_wait_live_zero(2000)
    if settle < 0 {
      let gd = @accessibility.uia_global_stats()
      fail(
        "cycle \{cycle}: asynchronous provider refs did not settle hosts=\{gd.live_hosts} providers=\{gd.live_provider_objects} root=\{gd.live_root_providers} child=\{gd.live_child_providers} event=\{gd.live_event_providers} hook=\{gd.live_hook_providers}",
      )
    }
    if settle > max_settle_ms {
      max_settle_ms = settle
    }
    let g = @accessibility.uia_global_stats()
    if g.live_hosts != 0 ||
      g.live_windows != 0 ||
      g.live_provider_objects != 0 ||
      g.live_client_elements != 0 {
      fail(
        "cycle \{cycle}: live objects leaked hosts=\{g.live_hosts} windows=\{g.live_windows} providers=\{g.live_provider_objects} client_elements=\{g.live_client_elements}",
      )
    }
    if g.total_action_timeouts != 0 {
      fail("cycle \{cycle}: global timeouts")
    }
    completed += 1
  }
  let final_settle = @accessibility.uia_test_wait_live_zero(2000)
  if final_settle < 0 {
    fail("final asynchronous provider refs did not settle")
  }
  let gf = @accessibility.uia_global_stats()
  if gf.live_hosts != 0 ||
    gf.live_windows != 0 ||
    gf.live_provider_objects != 0 ||
    gf.live_client_elements != 0 ||
    gf.live_clients != 0 {
    fail(
      "final global live objects leaked hosts=\{gf.live_hosts} windows=\{gf.live_windows} providers=\{gf.live_provider_objects} client_elements=\{gf.live_client_elements} clients=\{gf.live_clients}",
    )
  }
  if gf.total_com_creates != gf.total_com_destroys ||
    gf.total_com_creates + gf.total_com_addrefs != gf.total_com_release_calls {
    fail(
      "final COM balance wrong creates=\{gf.total_com_creates} destroys=\{gf.total_com_destroys} addrefs=\{gf.total_com_addrefs} releases=\{gf.total_com_release_calls}",
    )
  }
  if completed != 100 ||
    sum_invokes < 200 ||
    sum_focus < 100 ||
    sum_late < 100 ||
    sum_wm_getobject < 100 ||
    sum_action_timeouts != 0 {
    fail("cycle summary wrong")
  }
  println(
    "UIA_NATIVE_100_CYCLES_OK cycles=\{completed} creates=\{sum_creates} addrefs=\{sum_addrefs} releases=\{sum_release_calls} late=\{sum_late} wm_getobject=\{sum_wm_getobject} invokes=\{sum_invokes} focus=\{sum_focus} events=\{sum_events} timeouts=\{sum_action_timeouts} max_settle_ms=\{max_settle_ms} final_creates=\{gf.total_com_creates} final_destroys=\{gf.total_com_destroys} final_addrefs=\{gf.total_com_addrefs} final_releases=\{gf.total_com_release_calls}",
  )
}
