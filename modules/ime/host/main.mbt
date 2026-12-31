// D01 runnable Chinese input window host.
//
// Default mode opens a visible hidden-safe host with the IMM32 path (the most
// compatible path for real system Chinese IMEs in this standalone host); pass
// `--tsf` to force the TSF path, `--auto` to prefer TSF and fall back to IMM32,
// or `--selftest` to run a deterministic hidden-window smoke test (no dialog,
// no focus stealing) with exit 0 on success and non-zero on failure.

///|
extern "C" fn exit(code : Int32) = "exit"

///|
fn backend_name(b : @ime.ImeBackend) -> String {
  match b {
    @ime.ImeBackend::Tsf => "Tsf"
    @ime.ImeBackend::Imm32 => "Imm32"
    @ime.ImeBackend::None => "None"
  }
}

///|
fn selftest_fail(what : String) -> Unit {
  println("HOST SELFTEST FAIL: " + what)
  exit(1)
}

///|
fn selftest_expect(cond : Bool, what : String) -> Unit {
  if !cond {
    selftest_fail(what)
  }
}

///|
fn open_for_mode(
  mode : String,
  visible : Bool,
  title : String,
) -> @ime.ImeWindowHost {
  let opened = if mode == "tsf" {
    if visible {
      @ime.ImeWindowHost::open_visible_forced(
        title,
        900.0,
        600.0,
        @ime.ImeBackend::Tsf,
      )
    } else {
      @ime.ImeWindowHost::open_hidden_forced(
        title,
        480.0,
        240.0,
        @ime.ImeBackend::Tsf,
      )
    }
  } else if mode == "auto" {
    if visible {
      @ime.ImeWindowHost::open_visible_auto(title, 900.0, 600.0, true)
    } else {
      @ime.ImeWindowHost::open_hidden_auto(title, 480.0, 240.0, true)
    }
  } else if visible {
    @ime.ImeWindowHost::open_visible_forced(
      title,
      900.0,
      600.0,
      @ime.ImeBackend::Imm32,
    )
  } else {
    @ime.ImeWindowHost::open_hidden_forced(
      title,
      480.0,
      240.0,
      @ime.ImeBackend::Imm32,
    )
  }
  match opened {
    Ok(host) => host
    Err(e) => {
      if e.stage == @ime.ImeHostStage::TsfTextStore {
        println(
          "HOST OPEN FAILED: forced TSF is unsupported in this build (" +
          e.message() +
          "): a real TSF text pipeline (ITfTextStoreACP/TIP composition) is required; use --auto or --imm32 for a path that can complete composition",
        )
      } else {
        println("HOST OPEN FAILED: " + e.message())
      }
      exit(1)
      abort("unreachable")
    }
  }
}

///|
fn drain_one(host : @ime.ImeWindowHost) -> @ime.ImeWindowEvent? {
  host.poll_event()
}

///|
fn poll_expect(
  host : @ime.ImeWindowHost,
  kind : @ime.ImeWindowEventKind,
  what : String,
) -> @ime.ImeWindowEvent {
  match drain_one(host) {
    Some(ev) => {
      if ev.kind != kind {
        selftest_fail(what + ": unexpected event kind")
      }
      ev
    }
    None => {
      selftest_fail(what + ": event queue empty")
      abort("unreachable")
    }
  }
}

///|
fn expect_action(
  ev : @ime.ImeWindowEvent,
  expected : @ime.ImeAction,
  what : String,
) -> Unit {
  if ev.outcome.action != expected {
    selftest_fail(what)
  }
}

///|
fn run_selftest(mode : String) -> Unit {
  let host = open_for_mode(mode, false, "Cairn IME host selftest")
  let path = host.actual_path()
  println(
    "HOST SELFTEST path=" +
    backend_name(path) +
    " dpi=" +
    host.dpi().to_string(),
  )
  // Creating-thread diagnostics: HWND/threads, input locale, desktop, the
  // default-HIMC probes, the control-window probe and the per-path reports.
  match host.diagnostics() {
    Ok(dg) => println(dg.to_string())
    Err(e) => println("HOST SELFTEST diagnostics unavailable: " + e.message())
  }
  selftest_expect(host.hwnd() != 0UL, "hwnd is null")
  match host.test_focus() {
    Ok(_) => ()
    Err(e) => selftest_fail("focus: " + e.message())
  }
  ignore(poll_expect(host, @ime.ImeWindowEventKind::Focus, "focus event"))
  let cand : @c.Rect = { x: 12.0, y: 40.0, w: 2.0, h: 24.0, }
  match host.set_candidate_window_dpi(cand, @ime.ImeCoordSpace::Client) {
    Ok(_) => ()
    Err(e) => selftest_fail("candidate: " + e.message())
  }
  match host.test_start() {
    Ok(_) => ()
    Err(e) => selftest_fail("start: " + e.message())
  }
  let st = poll_expect(host, @ime.ImeWindowEventKind::Start, "start event")
  expect_action(st, @ime.ImeAction::Preedit, "start action")
  match host.test_update("zhong", 5) {
    Ok(_) => ()
    Err(e) => selftest_fail("update: " + e.message())
  }
  let up = poll_expect(host, @ime.ImeWindowEventKind::Update, "update event")
  expect_action(up, @ime.ImeAction::Preedit, "update action")
  selftest_expect(host.preedit() == "zhong", "preedit text")
  match host.test_key(13) {
    Ok(_) => ()
    Err(e) => selftest_fail("enter key: " + e.message())
  }
  let key = poll_expect(host, @ime.ImeWindowEventKind::Key, "enter event")
  selftest_expect(key.outcome.consumed, "Enter not consumed while composing")
  let commits0 = host.commit_count()
  match host.test_commit("中") {
    Ok(_) => ()
    Err(e) => selftest_fail("commit: " + e.message())
  }
  let commit_ev = poll_expect(
    host,
    @ime.ImeWindowEventKind::Commit,
    "commit event",
  )
  expect_action(commit_ev, @ime.ImeAction::Commit("中"), "commit action")
  selftest_expect(host.commit_count() == commits0 + 1, "commit count")
  // Duplicate commit of the same composition is suppressed.
  match host.test_commit("中") {
    Ok(_) => ()
    Err(e) => selftest_fail("duplicate commit: " + e.message())
  }
  let dup_ev = poll_expect(host, @ime.ImeWindowEventKind::Commit, "dup event")
  expect_action(dup_ev, @ime.ImeAction::None, "duplicate commit not suppressed")
  selftest_expect(host.duplicate_commits() == 1, "duplicate counter")
  // Trailing char echo is suppressed; next identical char is kept.
  match host.test_char_code(0x4E2D, false) {
    Ok(_) => ()
    Err(e) => selftest_fail("echo char: " + e.message())
  }
  let echo_ev = poll_expect(host, @ime.ImeWindowEventKind::Char, "echo event")
  expect_action(echo_ev, @ime.ImeAction::None, "echo char not suppressed")
  match host.test_char_code(0x4E2D, true) {
    Ok(_) => ()
    Err(e) => selftest_fail("repeat char: " + e.message())
  }
  let rep_ev = poll_expect(host, @ime.ImeWindowEventKind::Char, "repeat event")
  expect_action(rep_ev, @ime.ImeAction::Commit("中"), "repeated char lost")
  // Two legitimate identical compositions both commit.
  let commits1 = host.commit_count()
  for _ in 0..<2 {
    match host.test_start() {
      Ok(_) => ()
      Err(e) => selftest_fail("repeat start: " + e.message())
    }
    ignore(
      poll_expect(host, @ime.ImeWindowEventKind::Start, "repeat start event"),
    )
    match host.test_commit("中") {
      Ok(_) => ()
      Err(e) => selftest_fail("repeat commit: " + e.message())
    }
    let ev = poll_expect(
      host,
      @ime.ImeWindowEventKind::Commit,
      "repeat commit event",
    )
    expect_action(ev, @ime.ImeAction::Commit("中"), "legitimate repeat lost")
  }
  selftest_expect(host.commit_count() == commits1 + 2, "repeated commit count")
  // Blur clears composition and candidate staging.
  match host.test_start() {
    Ok(_) => ()
    Err(e) => selftest_fail("blur start: " + e.message())
  }
  ignore(poll_expect(host, @ime.ImeWindowEventKind::Start, "blur start event"))
  match host.test_update("ni", 2) {
    Ok(_) => ()
    Err(e) => selftest_fail("blur update: " + e.message())
  }
  ignore(
    poll_expect(host, @ime.ImeWindowEventKind::Update, "blur update event"),
  )
  match host.test_blur() {
    Ok(_) => ()
    Err(e) => selftest_fail("blur: " + e.message())
  }
  ignore(poll_expect(host, @ime.ImeWindowEventKind::Blur, "blur event"))
  selftest_expect(
    host.preedit() == "" && host.candidate_px(host.dpi()) is None,
    "blur did not clear staging",
  )
  match host.destroy_window() {
    Ok(_) => ()
    Err(e) => selftest_fail("destroy: " + e.message())
  }
  ignore(host.poll_events())
  let stats = match host.stats() {
    Ok(s) => s
    Err(e) => {
      selftest_fail("stats: " + e.message())
      abort("unreachable")
    }
  }
  selftest_expect(stats.destroyed && !stats.imm_himc_held, "destroy state")
  selftest_expect(
    stats.imm_get_fail == 0 && stats.imm_release_fail == 0,
    "IMM handles",
  )
  host.close()
  let live = @ime.ime_live_counters()
  selftest_expect(live.all_zero(), "resource leak: " + live.to_string())
  println(
    "HOST SELFTEST PASS path=" +
    backend_name(path) +
    " commits=" +
    host.commit_count().to_string() +
    " tsf_released=" +
    stats.tsf_released.to_string(),
  )
  exit(0)
}

///|
fn candidate_rect_for(committed : String, preedit : String) -> @c.Rect {
  let units = committed.length() + preedit.length()
  let x = 12.0 + units.to_double() * 10.0
  { x, y: 44.0, w: 2.0, h: 24.0, }
}

///|
fn run_visible_host(mode : String) -> Unit {
  let host = open_for_mode(mode, true, "Cairn UI Chinese IME Host")
  println(
    "Cairn UI Chinese IME Host ready. path=" +
    backend_name(host.actual_path()) +
    " hwnd=" +
    host.hwnd().to_string() +
    " dpi=" +
    host.dpi().to_string(),
  )
  println(
    "Type Chinese with a system IME; close the window to exit. Modes: default --imm32, optional --tsf / --auto.",
  )
  match host.diagnostics() {
    Ok(dg) => println(dg.to_string())
    Err(e) => println("HOST diagnostics unavailable: " + e.message())
  }
  let mut committed = ""
  while !host.is_destroyed() {
    ignore(host.pump())
    let events = host.poll_events()
    for ev in events {
      match ev.outcome.action {
        @ime.ImeAction::Commit(text) => {
          committed += text
          host.set_display(committed, "")
          println("HOST COMMIT text=" + text + " buffer=" + committed)
        }
        @ime.ImeAction::Preedit => {
          host.set_display(committed, host.preedit())
          println("HOST PREEDIT " + host.preedit())
        }
        @ime.ImeAction::Cancel => {
          host.set_display(committed, "")
          println("HOST CANCEL")
        }
        @ime.ImeAction::None =>
          match ev.kind {
            @ime.ImeWindowEventKind::Update => {
              host.set_display(committed, host.preedit())
              println("HOST COMPOSING " + host.preedit())
            }
            @ime.ImeWindowEventKind::Blur => {
              host.set_display(committed, "")
              println("HOST BLUR")
            }
            @ime.ImeWindowEventKind::Focus => println("HOST FOCUS")
            @ime.ImeWindowEventKind::Destroy => println("HOST DESTROY")
            @ime.ImeWindowEventKind::Key =>
              if ev.outcome.consumed {
                println("HOST KEY consumed=" + ev.code.to_string())
              }
            _ => ()
          }
      }
      match ev.kind {
        @ime.ImeWindowEventKind::Start | @ime.ImeWindowEventKind::Update => {
          let rect = candidate_rect_for(committed, host.preedit())
          match
            host.set_candidate_window_dpi(rect, @ime.ImeCoordSpace::Client) {
            Ok(_) => ()
            Err(e) => println("HOST CANDIDATE WARN: " + e.message())
          }
        }
        _ => ()
      }
    }
    if !host.is_destroyed() {
      host.wait_for_message()
    }
  }
  host.set_display(committed, "")
  host.close()
  println("Cairn UI Chinese IME Host closed. final buffer=" + committed)
  exit(0)
}

///|
fn main {
  let mut mode = "imm32"
  let mut selftest = false
  for arg in @env.args() {
    if arg == "--tsf" {
      mode = "tsf"
    } else if arg == "--auto" {
      mode = "auto"
    } else if arg == "--imm32" {
      mode = "imm32"
    } else if arg == "--selftest" {
      selftest = true
    }
  }
  if selftest {
    run_selftest(mode)
  } else {
    run_visible_host(mode)
  }
}
