// Native host probe tests (initial probe: records actual TSF/IMM32 paths).
// These tests only create hidden windows and send simulated WM_IME_* messages;
// no dialogs, no focus stealing and no real user input.

///|
fn open_ok(r : Result[ImeWindowHost, ImeHostError]) -> ImeWindowHost raise {
  match r {
    Ok(h) => h
    Err(e) => {
      fail("IME host open failed: " + e.message())
      abort("unreachable")
    }
  }
}

///|
fn host_stats(host : ImeWindowHost) -> ImeHostStats raise {
  match host.stats() {
    Ok(s) => s
    Err(e) => {
      fail("IME host stats failed: " + e.message())
      abort("unreachable")
    }
  }
}

///|
fn expect_ime(cond : Bool, msg : String) -> Unit raise {
  if !cond {
    fail(msg)
  }
}

///|
fn r31n_capability_blocked(what : String) -> Bool {
  let cap = ime_environment_capability()
  println("D01_IME_CAPABILITY " + cap.to_string())
  if !cap.himc_supported() {
    println(
      "D01_IME_BLOCKED " +
      what +
      " reason=session_has_no_imm32_context probe=" +
      cap.to_string(),
    )
    true
  } else {
    false
  }
}

///|
fn expect_unit(r : Result[Unit, ImeHostError], what : String) -> Unit raise {
  match r {
    Ok(_) => ()
    Err(e) => fail(what + " failed: " + e.message())
  }
}

///|
fn backend_name(b : ImeBackend) -> String {
  match b {
    Tsf => "Tsf"
    Imm32 => "Imm32"
    None => "None"
  }
}

///|
fn rect_opt_str(r : @c.Rect?) -> String {
  match r {
    None => "None"
    Some(v) =>
      "(" +
      v.x.to_string() +
      "," +
      v.y.to_string() +
      "," +
      v.w.to_string() +
      "," +
      v.h.to_string() +
      ")"
  }
}

///|
test "ime native host probes TSF and IMM32 paths" {
  let before = ime_live_counters()
  println("D01_IME_LIVE before: " + before.to_string())
  let auto = open_ok(
    ImeWindowHost::open_hidden("Cairn IME auto probe", 320.0, 200.0),
  )
  defer auto.close()
  let auto_stats = host_stats(auto)
  println(
    "D01_IME_PATH auto=" +
    backend_name(auto.actual_path()) +
    " hwnd=" +
    auto.hwnd().to_string() +
    " dpi=" +
    auto.dpi().to_string() +
    " tsf_create_hr=" +
    auto_stats.tsf_create_hr.to_string() +
    " tsf_activate_hr=" +
    auto_stats.tsf_activate_hr.to_string() +
    " tsf_docmgr_hr=" +
    auto_stats.tsf_docmgr_hr.to_string() +
    " tsf_context_hr=" +
    auto_stats.tsf_context_hr.to_string() +
    " tsf_advise_ok=" +
    auto_stats.tsf_advise_ok.to_string() +
    " tsf_context_created=" +
    auto_stats.tsf_context_created.to_string() +
    " imm_get_ok=" +
    auto_stats.imm_get_ok.to_string(),
  )
  expect_ime(auto.hwnd() != 0UL, "auto host hwnd is null")
  auto.close()

  let imm = open_ok(
    ImeWindowHost::open_hidden_forced(
      "Cairn IME imm32 probe",
      320.0,
      200.0,
      ImeBackend::Imm32,
    ),
  )
  defer imm.close()
  let imm_stats0 = host_stats(imm)
  println(
    "D01_IME_PATH forced_imm32=" +
    backend_name(imm.actual_path()) +
    " hwnd=" +
    imm.hwnd().to_string() +
    " dpi=" +
    imm.dpi().to_string() +
    " tsf_create_hr=" +
    imm_stats0.tsf_create_hr.to_string(),
  )
  expect_ime(imm.actual_path() == Imm32, "forced IMM32 path not recorded")
  expect_ime(imm.hwnd() != 0UL, "imm32 host hwnd is null")
  expect_unit(imm.test_focus(), "test_focus")
  let imm_stats1 = host_stats(imm)
  println(
    "D01_IME_FOCUS focused=" +
    imm_stats1.focused.to_string() +
    " composing=" +
    imm_stats1.composing.to_string() +
    " imm_get_ok=" +
    imm_stats1.imm_get_ok.to_string() +
    " imm_get_fail=" +
    imm_stats1.imm_get_fail.to_string() +
    " himc_held=" +
    imm_stats1.imm_himc_held.to_string(),
  )
  let rect : @c.Rect = { x: 10.0, y: 20.0, w: 32.0, h: 18.0, }
  match imm.set_candidate(rect, Client, 144) {
    Ok(_) => println("D01_IME_CANDIDATE set ok")
    Err(e) => println("D01_IME_CANDIDATE set failed: " + e.message())
  }
  let imm_stats2 = host_stats(imm)
  println(
    "D01_IME_CANDIDATE dpi=" +
    imm_stats2.candidate_apply_dpi.to_string() +
    " space=" +
    imm_stats2.candidate_apply_space.to_string() +
    " client=" +
    rect_opt_str(imm_stats2.candidate_client_px) +
    " screen=" +
    rect_opt_str(imm_stats2.candidate_screen_px) +
    " origin=(" +
    imm_stats2.window_origin_px.0.to_string() +
    "," +
    imm_stats2.window_origin_px.1.to_string() +
    ") cand_ok=" +
    imm_stats2.imm_set_candidate_ok.to_string() +
    " cand_fail=" +
    imm_stats2.imm_set_candidate_fail.to_string() +
    " comp_ok=" +
    imm_stats2.imm_set_composition_ok.to_string() +
    " comp_fail=" +
    imm_stats2.imm_set_composition_fail.to_string(),
  )
  expect_unit(imm.destroy_window(), "destroy_window")
  let imm_stats3 = host_stats(imm)
  println(
    "D01_IME_DESTROY destroyed=" +
    imm_stats3.destroyed.to_string() +
    " himc_held=" +
    imm_stats3.imm_himc_held.to_string() +
    " get_ok=" +
    imm_stats3.imm_get_ok.to_string() +
    " rel_ok=" +
    imm_stats3.imm_release_ok.to_string() +
    " release_fail=" +
    imm_stats3.imm_release_fail.to_string() +
    " wm_destroy=" +
    imm_stats3.wm_destroy_count.to_string(),
  )
  imm.close()

  match
    ImeWindowHost::open_hidden_forced(
      "Cairn IME tsf probe",
      320.0,
      200.0,
      ImeBackend::Tsf,
    ) {
    Ok(tsf) => {
      defer tsf.close()
     let st = host_stats(tsf)
      println(
        "D01_IME_PATH forced_tsf=" +
        backend_name(tsf.actual_path()) +
        " hwnd=" +
        tsf.hwnd().to_string() +
        " dpi=" +
        tsf.dpi().to_string() +
        " tsf_create_hr=" +
        st.tsf_create_hr.to_string() +
        " tsf_activate_hr=" +
        st.tsf_activate_hr.to_string() +
        " tsf_docmgr_hr=" +
        st.tsf_docmgr_hr.to_string() +
        " tsf_context_hr=" +
        st.tsf_context_hr.to_string() +
        " tsf_context_created=" +
        st.tsf_context_created.to_string(),
      )
      tsf.close()
    }
    Err(e) =>
      println(
        "D01_IME_PATH forced_tsf=BLOCKED stage=" +
        e.stage.name() +
        " code=" +
        e.code.to_string() +
        " message=" +
        e.message(),
      )
  }
  let after = ime_live_counters()
  println("D01_IME_LIVE after: " + after.to_string())
  expect_ime(
    r31n_live_equal(before, after),
    "native IME live resources leaked: before=" +
    before.to_string() +
    " after=" +
    after.to_string(),
  )
}

///|
fn r31n_source_name(s : ImeSource) -> String {
  match s {
    Tsf => "Tsf"
    Imm32 => "Imm32"
    Char => "Char"
  }
}

///|
fn r31n_space_name(s : ImeCoordSpace) -> String {
  match s {
    Client => "Client"
    Screen => "Screen"
  }
}

///|
fn r31n_rect(x : Double, y : Double, w : Double, h : Double) -> @c.Rect {
  { x, y, w, h, }
}

///|
fn r31n_rect_eq(a : @c.Rect, b : @c.Rect) -> Bool {
  (a.x - b.x).abs() <= 0.000001 &&
  (a.y - b.y).abs() <= 0.000001 &&
  (a.w - b.w).abs() <= 0.000001 &&
  (a.h - b.h).abs() <= 0.000001
}

///|
fn r31n_expect_rect_opt(
  opt : @c.Rect?,
  exp : @c.Rect,
  msg : String,
) -> Unit raise {
  match opt {
    None => fail(msg + ": expected rectangle, got None")
    Some(r) => expect_ime(r31n_rect_eq(r, exp), msg)
  }
}

///|
fn r31n_poll(host : ImeWindowHost, what : String) -> ImeWindowEvent raise {
  match host.poll_event() {
    Some(ev) => ev
    None => {
      fail(what + ": expected native event, queue empty")
      abort("unreachable")
    }
  }
}

///|
fn r31n_expect_kind(
  ev : ImeWindowEvent,
  kind : ImeWindowEventKind,
  msg : String,
) -> Unit raise {
  expect_ime(ev.kind == kind, msg)
}

///|
fn r31n_expect_action(
  ev : ImeWindowEvent,
  expected : ImeAction,
  msg : String,
) -> Unit raise {
  expect_ime(ev.outcome.action == expected, msg)
}

///|
fn r31n_live_equal(a : @ime.ImeLiveCounters, b : @ime.ImeLiveCounters) -> Bool {
  a.live_hosts == b.live_hosts &&
  a.live_windows == b.live_windows &&
  a.live_himc == b.live_himc &&
  a.live_tsf_thread_mgrs == b.live_tsf_thread_mgrs &&
  a.live_tsf_doc_mgrs == b.live_tsf_doc_mgrs &&
  a.live_tsf_contexts == b.live_tsf_contexts &&
  a.live_tsf_sinks == b.live_tsf_sinks &&
  a.live_com_inits == b.live_com_inits
}

///|
fn r31n_expect_no_event(host : ImeWindowHost, msg : String) -> Unit raise {
  match host.poll_event() {
    None => ()
    Some(_) => fail(msg + ": unexpected native event")
  }
}

///|
fn r31n_run_flow(host : ImeWindowHost, label : String) -> Unit raise {
  defer host.close()
  let path = host.actual_path()
  let src : ImeSource = match path {
    ImeBackend::Tsf => ImeSource::Tsf
    ImeBackend::Imm32 => ImeSource::Imm32
    ImeBackend::None => ImeSource::Imm32
  }
  let dpi = host.dpi()
  println(
    "D01_IME_FLOW begin label=" +
    label +
    " path=" +
    backend_name(path) +
    " dpi=" +
    dpi.to_string(),
  )
  let st0 = host_stats(host)
  expect_ime(st0.width_px > 0 && st0.height_px > 0, label + " window size")
  expect_ime(host.hwnd() != 0UL, label + " hwnd")
  if path == Tsf {
    expect_ime(
      st0.tsf_create_hr == 0 &&
      st0.tsf_activate_hr == 0 &&
      st0.tsf_docmgr_hr == 0,
      label + " TSF init HRESULTs must be S_OK",
    )
    expect_ime(
      st0.tsf_context_created && st0.tsf_advise_ok,
      label + " TSF context/sink not created",
    )
  }
  // Focus, then stage a candidate before composition.
  expect_unit(host.test_focus(), label + " focus")
  let ef = r31n_poll(host, label + " focus event")
  r31n_expect_kind(ef, Focus, label + " focus kind")
  expect_ime(ef.outcome.consumed, label + " focus consumed")
  let st_focus = host_stats(host)
  expect_ime(st_focus.focused, label + " focused stat")
  expect_ime(
    st_focus.imm_get_ok >= 1 && st_focus.imm_get_fail == 0,
    label + " ImmGetContext handle check",
  )
  let cand = r31n_rect(12.0, 18.0, 40.0, 22.0)
  expect_unit(host.set_candidate_window_dpi(cand, Client), label + " candidate")
  let st_cand = host_stats(host)
  expect_ime(
    st_cand.has_candidate && st_cand.candidate_converted,
    label + " candidate converted stat",
  )
  let cand_px = match host.candidate_px(dpi) {
    Some(r) => r
    None => {
      fail(label + " candidate_px missing after set_candidate")
      abort("unreachable")
    }
  }
  expect_ime(
    r31n_rect_eq(
      cand_px,
      r31n_rect(
        @c.r3_dip_to_px(cand.x, dpi),
        @c.r3_dip_to_px(cand.y, dpi),
        @c.r3_dip_to_px(cand.w, dpi),
        @c.r3_dip_to_px(cand.h, dpi),
      ),
    ),
    label + " bridge candidate_px conversion",
  )

  // Start / Update carry the native path as source and staged DIP candidate.
  let seq0 = host.composition_seq()
  expect_unit(host.test_start(), label + " start")
  let es = r31n_poll(host, label + " start event")
  r31n_expect_kind(es, Start, label + " start kind")
  expect_ime(es.source == src, label + " start source")
  r31n_expect_action(es, Preedit, label + " start action")
  r31n_expect_rect_opt(es.candidate, cand, label + " start candidate")
  expect_ime(
    host.composition_seq() == seq0 + 1L,
    label + " composition sequence increment",
  )
  expect_ime(
    host.is_composing() && host.preedit() == "",
    label + " start bridge",
  )
  expect_unit(host.test_update("zhong", 5), label + " update")
  let eu = r31n_poll(host, label + " update event")
  r31n_expect_kind(eu, Update, label + " update kind")
  expect_ime(eu.source == src, label + " update source")
  r31n_expect_action(eu, Preedit, label + " update action")
  expect_ime(
    eu.text == "zhong" && eu.cursor_utf16 == 5,
    label + " update payload",
  )
  r31n_expect_rect_opt(eu.candidate, cand, label + " update candidate")
  expect_ime(
    host.preedit() == "zhong" && host.preedit_cursor() == 5,
    label + " bridge preedit",
  )

  // Enter / Space / ordinary key while composing.
  expect_unit(host.test_key(13), label + " key enter")
  let ek_enter = r31n_poll(host, label + " enter event")
  r31n_expect_kind(ek_enter, Key, label + " enter kind")
  expect_ime(
    ek_enter.code == 13 && ek_enter.outcome.consumed,
    label + " Enter consumed",
  )
  expect_unit(host.test_key(32), label + " key space")
  let ek_space = r31n_poll(host, label + " space event")
  r31n_expect_kind(ek_space, Key, label + " space kind")
  expect_ime(
    ek_space.code == 32 && ek_space.outcome.consumed,
    label + " Space consumed",
  )
  expect_unit(host.test_key(65), label + " key a")
  let ek_a = r31n_poll(host, label + " a event")
  expect_ime(
    ek_a.code == 65 && !ek_a.outcome.consumed,
    label + " ordinary key consumed",
  )

  // Commit, then a duplicate commit for the same composition is suppressed.
  let commits0 = host.commit_count()
  let dups0 = host.duplicate_commits()
  let suppressed0 = host.suppressed_chars()
  let chars0 = host.char_commit_count()
  expect_unit(host.test_commit("中"), label + " commit")
  let ec = r31n_poll(host, label + " commit event")
  r31n_expect_kind(ec, Commit, label + " commit kind")
  expect_ime(ec.source == src, label + " commit source")
  r31n_expect_action(ec, Commit("中"), label + " commit action")
  expect_ime(ec.text == "中", label + " commit text")
  expect_ime(host.commit_count() == commits0 + 1, label + " commit count")
  expect_ime(
    host.duplicate_commits() == dups0,
    label + " commit duplicate count",
  )
  expect_ime(host.awaiting_char_echo(), label + " commit arms echo dedupe")
  expect_ime(
    host.last_commit_source() is Some(s),
    label + " last commit source recorded",
  )
  let st_commit = host_stats(host)
  expect_ime(
    !st_commit.composing &&
    st_commit.preedit_len_utf16 == 0 &&
    !st_commit.has_candidate,
    label + " commit clears native staging",
  )
  expect_ime(
    host.candidate_px(dpi) is None,
    label + " commit clears bridge candidate",
  )
  expect_unit(host.test_commit("中"), label + " duplicate commit")
  let ed = r31n_poll(host, label + " duplicate commit event")
  r31n_expect_kind(ed, Commit, label + " duplicate commit kind")
  r31n_expect_action(ed, None, label + " duplicate commit not suppressed")
  expect_ime(
    host.commit_count() == commits0 + 1,
    label + " duplicate commit count",
  )
  expect_ime(
    host.duplicate_commits() == dups0 + 1,
    label + " duplicate commit counter",
  )

  // Trailing WM_CHAR/WM_IME_CHAR echo is suppressed, then a repeated same
  // character is delivered; two independent identical chars are both kept.
  expect_unit(host.test_char_code(0x4E2D, false), label + " echo char")
  let ech = r31n_poll(host, label + " echo char event")
  r31n_expect_kind(ech, Char, label + " echo kind")
  r31n_expect_kind(ech, Char, label + " echo kind")
  expect_ime(ech.source == Char && ech.text == "中", label + " echo payload")
  r31n_expect_action(ech, None, label + " echo char not suppressed")
  expect_ime(
    host.suppressed_chars() == suppressed0 + 1 &&
    host.char_commit_count() == chars0,
    label + " echo counters",
  )
  expect_ime(!host.awaiting_char_echo(), label + " echo state cleared")
  expect_unit(host.test_char_code(0x4E2D, true), label + " repeated char")
  let ech2 = r31n_poll(host, label + " repeated char event")
  r31n_expect_kind(ech2, Char, label + " repeated char kind")
  r31n_expect_action(ech2, Commit("中"), label + " repeated char dropped")
  expect_ime(
    host.char_commit_count() == chars0 + 1,
    label + " char commit count",
  )
  for _ in 0..<2 {
    expect_unit(host.test_char_code(0x41, false), label + " char A")
    let ea = r31n_poll(host, label + " char A event")
    r31n_expect_action(ea, Commit("A"), label + " identical typed char lost")
  }
  expect_ime(
    host.char_commit_count() == chars0 + 3,
    label + " char commit count 2",
  )

  // Two separate compositions with identical text must both be preserved.
  let commits1 = host.commit_count()
  for _ in 0..<2 {
    expect_unit(host.test_start(), label + " repeat start")
    let ers = r31n_poll(host, label + " repeat start event")
    r31n_expect_kind(ers, Start, label + " repeat start kind")
    expect_unit(host.test_commit("中"), label + " repeat commit")
    let erc = r31n_poll(host, label + " repeat commit event")
    r31n_expect_kind(erc, Commit, label + " repeat commit kind")
    r31n_expect_action(
      erc,
      Commit("中"),
      label + " legitimate repeated input lost",
    )
  }
  expect_ime(
    host.commit_count() == commits1 + 2,
    label + " repeated input count",
  )
  expect_ime(
    host.duplicate_commits() == dups0 + 1,
    label + " repeated input duplicate",
  )
  expect_unit(host.test_char_code(0x4E2D, false), label + " echo after repeat")
  let er_echo = r31n_poll(host, label + " echo after repeat event")
  r31n_expect_action(er_echo, None, label + " echo after repeat not suppressed")

  // Surrogate pair preedit cursor clamp, commit, and WM_CHAR surrogate echo.
  expect_unit(host.test_start(), label + " emoji start")
  ignore(r31n_poll(host, label + " emoji start event"))
  expect_unit(host.test_update("😀", 1), label + " emoji update")
  let eemoji = r31n_poll(host, label + " emoji update event")
  r31n_expect_kind(eemoji, Update, label + " emoji update kind")
  expect_ime(eemoji.text == "😀", label + " emoji text")
  expect_ime(host.preedit() == "😀", label + " emoji bridge preedit")
  expect_ime(
    host.preedit_cursor() == 0 || host.preedit_cursor() == 2,
    label + " surrogate cursor not clamped",
  )
  expect_ime(
    @c.r3_is_utf16_boundary(host.preedit(), host.preedit_cursor()),
    label + " surrogate cursor not on boundary",
  )
  expect_unit(host.test_commit("😀"), label + " emoji commit")
  let eemojic = r31n_poll(host, label + " emoji commit event")
  r31n_expect_action(eemojic, Commit("😀"), label + " emoji commit action")
  let chars1 = host.char_commit_count()
  expect_unit(host.test_char_code(0xD83D, false), label + " emoji high echo")
  r31n_expect_no_event(host, label + " emoji high echo staged")
  expect_unit(host.test_char_code(0xDE00, false), label + " emoji low echo")
  let eeh = r31n_poll(host, label + " emoji pair echo event")
  r31n_expect_kind(eeh, Char, label + " emoji echo kind")
  expect_ime(eeh.text == "😀", label + " emoji echo text")
  r31n_expect_action(eeh, None, label + " emoji echo not suppressed")
  expect_unit(host.test_char_code(0xD83D, false), label + " emoji high typed")
  r31n_expect_no_event(host, label + " emoji high typed staged")
  expect_unit(host.test_char_code(0xDE00, false), label + " emoji low typed")
  let eet = r31n_poll(host, label + " emoji typed event")
  r31n_expect_action(eet, Commit("😀"), label + " repeated emoji pair lost")
  expect_ime(
    host.char_commit_count() == chars1 + 1,
    label + " emoji char count",
  )

  // After commit Enter/Space are no longer consumed.
  expect_unit(host.test_key(13), label + " post-commit enter")
  let ep_enter = r31n_poll(host, label + " post-commit enter event")
  expect_ime(
    ep_enter.code == 13 && !ep_enter.outcome.consumed,
    label + " Enter consumed after commit",
  )
  expect_unit(host.test_key(32), label + " post-commit space")
  let ep_space = r31n_poll(host, label + " post-commit space event")
  expect_ime(
    ep_space.code == 32 && !ep_space.outcome.consumed,
    label + " Space consumed after commit",
  )

  // Cancel clears preedit, candidate and composition state.
  expect_unit(host.test_start(), label + " cancel start")
  ignore(r31n_poll(host, label + " cancel start event"))
  expect_unit(host.test_update("ni", 2), label + " cancel update")
  ignore(r31n_poll(host, label + " cancel update event"))
  expect_unit(
    host.set_candidate_window_dpi(cand, Client),
    label + " cancel candidate",
  )
  let st_before_cancel = host_stats(host)
  expect_ime(st_before_cancel.has_candidate, label + " cancel candidate staged")
  expect_unit(host.test_cancel(), label + " cancel")
  let exc = r31n_poll(host, label + " cancel event")
  r31n_expect_kind(exc, Cancel, label + " cancel kind")
  expect_ime(exc.source == src, label + " cancel source")
  r31n_expect_action(exc, Cancel, label + " cancel action")
  let st_cancel = host_stats(host)
  expect_ime(
    !st_cancel.composing &&
    st_cancel.preedit_len_utf16 == 0 &&
    !st_cancel.has_candidate,
    label + " cancel clears native staging",
  )
  expect_ime(
    !host.is_composing() &&
    host.preedit() == "" &&
    host.candidate_px(dpi) is None &&
    !host.key_consumed(13),
    label + " cancel clears bridge staging",
  )
  expect_ime(st_cancel.imm_himc_held, label + " cancel should keep focus himc")

  // Blur clears staging and releases the input context exactly once.
  expect_unit(host.test_start(), label + " blur start")
  ignore(r31n_poll(host, label + " blur start event"))
  expect_unit(host.test_update("abc", 3), label + " blur update")
  ignore(r31n_poll(host, label + " blur update event"))
  expect_unit(
    host.set_candidate_window_dpi(cand, Client),
    label + " blur candidate",
  )
  let st_before_blur = host_stats(host)
  expect_unit(host.test_blur(), label + " blur")
  let eblur = r31n_poll(host, label + " blur event")
  r31n_expect_kind(eblur, Blur, label + " blur kind")
  let st_blur = host_stats(host)
  expect_ime(
    !st_blur.focused &&
    !st_blur.composing &&
    st_blur.preedit_len_utf16 == 0 &&
    !st_blur.has_candidate &&
    !st_blur.imm_himc_held,
    label + " blur clears native staging/himc",
  )
  expect_ime(
    st_blur.imm_release_ok == st_before_blur.imm_release_ok + 1 &&
    st_blur.imm_release_fail == 0 &&
    st_blur.imm_get_fail == 0,
    label + " blur ImmReleaseContext handle return",
  )
  expect_ime(
    !host.is_composing() &&
    host.preedit() == "" &&
    host.candidate_px(dpi) is None &&
    !host.key_consumed(13),
    label + " blur clears bridge staging",
  )

  // Focus again, stage composition, then destroy the window: all staged state
  // and native handles must be released before host release.
  expect_unit(host.test_focus(), label + " second focus")
  let ef2 = r31n_poll(host, label + " second focus event")
  r31n_expect_kind(ef2, Focus, label + " second focus kind")
  expect_unit(host.test_start(), label + " destroy start")
  ignore(r31n_poll(host, label + " destroy start event"))
  expect_unit(host.test_update("xyz", 3), label + " destroy update")
  ignore(r31n_poll(host, label + " destroy update event"))
  expect_unit(
    host.set_candidate_window_dpi(cand, Client),
    label + " destroy candidate",
  )
  expect_unit(host.destroy_window(), label + " destroy window")
  let destroyed_events = host.poll_events()
  let mut saw_destroy = false
  for ev in destroyed_events {
    if ev.kind == Destroy {
      saw_destroy = true
    }
  }
  expect_ime(saw_destroy, label + " Destroy event not emitted")
  expect_ime(host.is_bridge_destroyed(), label + " bridge not destroyed")
  expect_ime(
    host.preedit() == "" &&
    !host.is_composing() &&
    host.candidate_px(dpi) is None,
    label + " destroy clears bridge staging",
  )
  let st_destroy = host_stats(host)
  expect_ime(
    st_destroy.destroyed &&
    !st_destroy.focused &&
    !st_destroy.composing &&
    st_destroy.preedit_len_utf16 == 0 &&
    !st_destroy.has_candidate &&
    !st_destroy.imm_himc_held,
    label + " destroy clears native staging/himc",
  )
  expect_ime(
    st_destroy.imm_get_fail == 0 &&
    st_destroy.imm_release_fail == 0 &&
    st_destroy.imm_get_ok == st_destroy.imm_release_ok,
    label + " destroy balances ImmGet/Release handle returns",
  )
  expect_ime(
    st_destroy.imm_set_candidate_ok > 0 &&
    st_destroy.imm_set_candidate_fail == 0 &&
    st_destroy.imm_set_composition_ok > 0 &&
    st_destroy.imm_set_composition_fail == 0,
    label + " IMM candidate/composition handle returns",
  )
  if path == Tsf {
    expect_ime(st_destroy.tsf_released, label + " TSF release marker")
    expect_ime(
      st_destroy.tsf_create_hr == 0 &&
      st_destroy.tsf_activate_hr == 0 &&
      st_destroy.tsf_docmgr_hr == 0,
      label + " TSF init HRESULTs must be S_OK",
    )
    expect_ime(
      st_destroy.tsf_context_created && st_destroy.tsf_advise_ok,
      label + " TSF context/sink not created",
    )
  }
  match host.destroy_window() {
    Err(e) =>
      expect_ime(e.stage == InvalidHandle, label + " second destroy stage")
    Ok(_) => fail(label + " second destroy unexpectedly succeeded")
  }
  let final_stats = host_stats(host)
  println(
    "D01_IME_FLOW done label=" +
    label +
    " path=" +
    backend_name(path) +
    " wm_ime_start=" +
    final_stats.wm_ime_start_count.to_string() +
    " wm_ime_comp=" +
    final_stats.wm_ime_composition_count.to_string() +
    " wm_ime_end=" +
    final_stats.wm_ime_end_count.to_string() +
    " wm_char=" +
    final_stats.wm_char_count.to_string() +
    " wm_ime_char=" +
    final_stats.wm_ime_char_count.to_string() +
    " commits=" +
    host.commit_count().to_string() +
    " chars=" +
    host.char_commit_count().to_string() +
    " dups=" +
    host.duplicate_commits().to_string() +
    " suppressed=" +
    host.suppressed_chars().to_string() +
    " imm_get_ok=" +
    final_stats.imm_get_ok.to_string() +
    " imm_rel_ok=" +
    final_stats.imm_release_ok.to_string() +
    " tsf_released=" +
    final_stats.tsf_released.to_string(),
  )
  host.close()
  let live = ime_live_counters()
  println(label + " live after close: " + live.to_string())
}

///|
test "ime native host runs TSF and IMM32 flows separately" {
  if r31n_capability_blocked("native TSF and IMM32 flows") {
    return
  }
  let before = ime_live_counters()
  // Auto-preferring TSF, with honest IMM32 fallback if TSF is unavailable.
  let auto = open_ok(
    ImeWindowHost::open_hidden_auto("Cairn IME auto flow", 320.0, 200.0, true),
  )
  defer auto.close()
  let auto_stats = host_stats(auto)
  println(
    "D01_IME_PATH auto_flow=" +
    backend_name(auto.actual_path()) +
    " tsf_create_hr=" +
    auto_stats.tsf_create_hr.to_string() +
    " tsf_activate_hr=" +
    auto_stats.tsf_activate_hr.to_string() +
    " tsf_docmgr_hr=" +
    auto_stats.tsf_docmgr_hr.to_string() +
    " tsf_context_hr=" +
    auto_stats.tsf_context_hr.to_string() +
    " tsf_context_created=" +
    auto_stats.tsf_context_created.to_string() +
    " tsf_advise_ok=" +
    auto_stats.tsf_advise_ok.to_string(),
  )
  if auto.actual_path() == Tsf {
    expect_ime(
      auto_stats.tsf_create_hr == 0 &&
      auto_stats.tsf_activate_hr == 0 &&
      auto_stats.tsf_docmgr_hr == 0,
      "auto TSF path HRESULTs",
    )
  } else {
    println(
      "D01_IME_PATH auto_flow_fallback=IMM32 (TSF unavailable in this session)",
    )
  }
  r31n_run_flow(auto, "auto")

  let imm = open_ok(
    ImeWindowHost::open_hidden_forced(
      "Cairn IME imm32 flow",
      320.0,
      200.0,
      ImeBackend::Imm32,
    ),
  )
  defer imm.close()
  expect_ime(imm.actual_path() == Imm32, "forced IMM32 path not recorded")
  println("D01_IME_PATH forced_imm32_flow=Imm32")
  r31n_run_flow(imm, "forced_imm32")

  match
    ImeWindowHost::open_hidden_forced(
      "Cairn IME tsf flow",
      320.0,
      200.0,
      ImeBackend::Tsf,
    ) {
    Ok(tsf) => {
      defer tsf.close()
     expect_ime(tsf.actual_path() == Tsf, "forced TSF path not recorded")
      println("D01_IME_PATH forced_tsf_flow=Tsf")
      r31n_run_flow(tsf, "forced_tsf")
    }
    Err(e) => {
      // Honest BLOCKED recording: TSF unavailable on this machine/session.
      println(
        "D01_IME_PATH forced_tsf_flow=BLOCKED stage=" +
        e.stage.name() +
        " code=" +
        e.code.to_string() +
        " message=" +
        e.message(),
      )
      expect_ime(
        e.is_tsf_unavailable(),
        "forced TSF failed for an unexpected stage: " + e.message(),
      )
    }
  }
  let after = ime_live_counters()
  expect_ime(
    r31n_live_equal(before, after),
    "native resources leaked after flows: before=" +
    before.to_string() +
    " after=" +
    after.to_string(),
  )
}

///|
test "ime native candidate DPI conversion cross-screen and handle returns" {
  if r31n_capability_blocked("candidate DPI conversion") {
    return
  }
  let before = ime_live_counters()
  let host = open_ok(
    ImeWindowHost::open_hidden_forced(
      "Cairn IME candidate test",
      400.0,
      240.0,
      ImeBackend::Imm32,
    ),
  )
  defer host.close()
  expect_unit(host.test_focus(), "candidate focus")
  let ef = r31n_poll(host, "candidate focus event")
  r31n_expect_kind(ef, Focus, "candidate focus kind")
  let st0 = host_stats(host)
  let vx = st0.virtual_screen_x
  let vy = st0.virtual_screen_y
  let vw = st0.virtual_screen_w
  let vh = st0.virtual_screen_h
  println(
    "D01_IME_SCREEN monitors=" +
    st0.monitor_count.to_string() +
    " virtual=(" +
    vx.to_string() +
    "," +
    vy.to_string() +
    "," +
    vw.to_string() +
    "x" +
    vh.to_string() +
    ") system_dpi=" +
    st0.system_dpi.to_string() +
    " host_dpi=" +
    host.dpi().to_string(),
  )
  if st0.monitor_count <= 1 {
    println(
      "D01_IME_SCREEN_NOTE single monitor in this session; cross-screen geometry checked on virtual desktop boundary coordinates",
    )
  }

  // Move the hidden window to negative virtual-desktop coordinates (left/top
  // monitor region) and verify client-to-screen translation without rescaling.
  expect_unit(host.test_move_window(vx - 320, vy - 240), "move negative")
  let rect = r31n_rect(10.0, 20.0, 32.0, 18.0)
  let diags : Array[Int32] = [96, 144, 192]
  for dpi in diags {
    expect_unit(
      host.set_candidate(rect, Client, dpi),
      "set candidate client dpi",
    )
    let st = host_stats(host)
    let exp = match dpi {
      96 => r31n_rect(10.0, 20.0, 32.0, 18.0)
      144 => r31n_rect(15.0, 30.0, 48.0, 27.0)
      _ => r31n_rect(20.0, 40.0, 64.0, 36.0)
    }
    r31n_expect_rect_opt(st.candidate_dip, rect, "candidate DIP roundtrip")
    expect_ime(st.candidate_space is Some(Client), "client candidate space")
    r31n_expect_rect_opt(st.candidate_client_px, exp, "client px once at dpi")
    expect_ime(st.candidate_apply_dpi == dpi, "apply dpi recorded")
    expect_ime(st.candidate_apply_space == 1, "client apply uses CFS_POINT")
    expect_ime(
      st.candidate_converted && st.client_origin_valid,
      "conversion flags",
    )
    let origin = st.window_origin_px
    let screen = match st.candidate_screen_px {
      Some(r) => r
      None => {
        fail("screen px missing")
        abort("unreachable")
      }
    }
    expect_ime(
      (screen.x - (origin.0 + exp.x)).abs() <= 0.000001 &&
      (screen.y - (origin.1 + exp.y)).abs() <= 0.000001 &&
      (screen.w - exp.w).abs() <= 0.000001 &&
      (screen.h - exp.h).abs() <= 0.000001,
      "screen rect must add client origin px once without re-scaling",
    )
    let via_host = match host.candidate_px(dpi) {
      Some(r) => r
      None => {
        fail("host candidate_px missing")
        abort("unreachable")
      }
    }
    expect_ime(r31n_rect_eq(via_host, exp), "host candidate_px(dpi) mismatch")
    r31n_expect_rect_opt(
      host.candidate_px_for(Client, dpi),
      exp,
      "candidate_px_for Client",
    )
    expect_ime(
      host.candidate_px_for(Screen, dpi) is None,
      "client candidate leaked into Screen lookup",
    )
    expect_ime(
      st.imm_set_candidate_ok > 0 &&
      st.imm_set_candidate_fail == 0 &&
      st.imm_set_composition_ok > 0 &&
      st.imm_set_composition_fail == 0,
      "IMM candidate/composition handle returns at dpi",
    )
    println(
      "D01_IME_DPI dpi=" +
      dpi.to_string() +
      " client=" +
      rect_opt_str(st.candidate_client_px) +
      " screen=" +
      rect_opt_str(st.candidate_screen_px) +
      " origin=(" +
      origin.0.to_string() +
      "," +
      origin.1.to_string() +
      ") scale=" +
      st.conversion_scale.to_string() +
      " candidate_px=" +
      rect_opt_str(host.candidate_px(dpi)),
    )
  }
  // Explicitly reject a double conversion: at 192 DPI client x is 20, not 40.
  expect_unit(
    host.set_candidate(rect, Client, 192),
    "set candidate 192 recheck",
  )
  let st_recheck = host_stats(host)
  r31n_expect_rect_opt(
    st_recheck.candidate_client_px,
    r31n_rect(20.0, 40.0, 64.0, 36.0),
    "192 DPI must not be double converted",
  )

  // Screen-space candidate: DIP is screen-space, converted once with no client
  // origin added; the client rect is only an unscaled translation.
  let screen_dip = r31n_rect(300.0, 200.0, 20.0, 16.0)
  expect_unit(
    host.set_candidate(screen_dip, Screen, 192),
    "screen candidate 192",
  )
  let st_scr = host_stats(host)
  expect_ime(st_scr.candidate_apply_dpi == 192, "screen apply dpi")
  expect_ime(
    st_scr.candidate_apply_space == 2,
    "screen apply uses CFS_CANDIDATEPOS",
  )
  expect_ime(st_scr.candidate_space is Some(Screen), "screen candidate space")
  r31n_expect_rect_opt(
    st_scr.candidate_screen_px,
    r31n_rect(600.0, 400.0, 40.0, 32.0),
    "screen DIP converted once",
  )
  let scr_origin = st_scr.window_origin_px
  let scr_client = match st_scr.candidate_client_px {
    Some(r) => r
    None => {
      fail("screen candidate client translation missing")
      abort("unreachable")
    }
  }
  expect_ime(
    (scr_client.x - (600.0 - scr_origin.0)).abs() <= 0.000001 &&
    (scr_client.y - (400.0 - scr_origin.1)).abs() <= 0.000001,
    "screen->client translation must subtract origin once in px",
  )
  r31n_expect_rect_opt(
    host.candidate_px_for(Screen, 192),
    r31n_rect(600.0, 400.0, 40.0, 32.0),
    "candidate_px_for Screen 192",
  )
  expect_ime(
    host.candidate_px_for(Client, 192) is None,
    "screen candidate leaked into Client lookup",
  )
  r31n_expect_rect_opt(
    host.candidate_px_for(Screen, 96),
    screen_dip,
    "candidate_px_for Screen 96",
  )
  r31n_expect_rect_opt(
    host.candidate_px_for(Screen, 144),
    r31n_rect(450.0, 300.0, 30.0, 24.0),
    "candidate_px_for Screen 144",
  )
  println(
    "D01_IME_SCREEN_CAND dpi=192 client=" +
    rect_opt_str(st_scr.candidate_client_px) +
    " screen=" +
    rect_opt_str(st_scr.candidate_screen_px) +
    " origin=(" +
    scr_origin.0.to_string() +
    "," +
    scr_origin.1.to_string() +
    ") apply_space=" +
    st_scr.candidate_apply_space.to_string(),
  )

  // Events carry the candidate DIP and explicit space through the bridge.
  expect_unit(host.test_start(), "screen candidate start")
  let escr = r31n_poll(host, "screen candidate start event")
  r31n_expect_kind(escr, Start, "screen candidate start kind")
  expect_ime(escr.space == Screen, "event space must stay Screen")
  r31n_expect_rect_opt(escr.candidate, screen_dip, "event candidate DIP")
  let bridge_dpi = host.bridge_dpi()
  let exp_out = r31n_rect(
    @c.r3_dip_to_px(screen_dip.x, bridge_dpi),
    @c.r3_dip_to_px(screen_dip.y, bridge_dpi),
    @c.r3_dip_to_px(screen_dip.w, bridge_dpi),
    @c.r3_dip_to_px(screen_dip.h, bridge_dpi),
  )
  match escr.outcome.candidate_px {
    Some(r) =>
      expect_ime(r31n_rect_eq(r, exp_out), "event outcome candidate_px")
    None => fail("event outcome candidate_px missing")
  }
  expect_unit(host.test_cancel(), "screen candidate cancel")
  ignore(r31n_poll(host, "screen candidate cancel event"))

  // WM_DPICHANGED updates the window DPI used when dpi_override <= 0.
  for dpi in diags {
    expect_unit(host.test_dpi_change(dpi), "test_dpi_change")
    let st_dpi = host_stats(host)
    expect_ime(
      st_dpi.dpi == dpi && host.dpi() == dpi,
      "WM_DPICHANGED dpi recorded",
    )
    expect_unit(host.set_candidate(rect, Client, 0), "set candidate host dpi")
    let st_after = host_stats(host)
    let exp = match dpi {
      96 => r31n_rect(10.0, 20.0, 32.0, 18.0)
      144 => r31n_rect(15.0, 30.0, 48.0, 27.0)
      _ => r31n_rect(20.0, 40.0, 64.0, 36.0)
    }
    expect_ime(st_after.candidate_apply_dpi == dpi, "window dpi apply recorded")
    r31n_expect_rect_opt(
      st_after.candidate_client_px,
      exp,
      "WM_DPICHANGED candidate px",
    )
    r31n_expect_rect_opt(
      host.candidate_px(dpi),
      exp,
      "bridge candidate px after dpi change",
    )
    println(
      "D01_IME_DPICHANGED dpi=" +
      dpi.to_string() +
      " client=" +
      rect_opt_str(st_after.candidate_client_px),
    )
  }

  // Cross-screen far positive virtual desktop coordinates.
  expect_unit(
    host.test_move_window(vx + vw + 200, vy + vh + 120),
    "move far positive",
  )
  expect_unit(host.set_candidate(rect, Client, 144), "far positive candidate")
  let st_far = host_stats(host)
  let far_origin = st_far.window_origin_px
  let far_screen = match st_far.candidate_screen_px {
    Some(r) => r
    None => {
      fail("far positive screen rect missing")
      abort("unreachable")
    }
  }
  expect_ime(
    far_origin.0 > vx.to_double() + vw.to_double() &&
    far_origin.1 > vy.to_double() + vh.to_double(),
    "window origin did not move beyond virtual desktop",
  )
  expect_ime(
    (far_screen.x - (far_origin.0 + 15.0)).abs() <= 0.000001 &&
    (far_screen.y - (far_origin.1 + 30.0)).abs() <= 0.000001 &&
    (far_screen.w - 48.0).abs() <= 0.000001 &&
    (far_screen.h - 27.0).abs() <= 0.000001,
    "far positive screen rect offset/scaling wrong",
  )
  println(
    "D01_IME_CROSSSCREEN origin=(" +
    far_origin.0.to_string() +
    "," +
    far_origin.1.to_string() +
    ") client=" +
    rect_opt_str(st_far.candidate_client_px) +
    " screen=" +
    rect_opt_str(st_far.candidate_screen_px) +
    " monitors=" +
    st_far.monitor_count.to_string(),
  )

  // Invalid candidate arguments fail with a preserved stage, no silent success.
  let bad_rect : @c.Rect = { x: 0.0 / 0.0, y: 0.0, w: 1.0, h: 1.0, }
  match host.set_candidate(bad_rect, Client, 96) {
    Err(e) => expect_ime(e.stage == InvalidArgument, "NaN candidate stage")
    Ok(_) => fail("NaN candidate rectangle accepted")
  }
  let st_bad = host_stats(host)
  expect_ime(
    st_bad.imm_set_candidate_fail == 0 && st_bad.imm_set_composition_fail == 0,
    "invalid candidate should fail before IMM apply",
  )

  // Blur releases the held context; handles/counters stay balanced.
  expect_unit(host.test_blur(), "candidate blur")
  ignore(r31n_poll(host, "candidate blur event"))
  let st_blur = host_stats(host)
  expect_ime(!st_blur.imm_himc_held, "blur should release himc")
  expect_ime(
    st_blur.imm_get_ok == st_blur.imm_release_ok &&
    st_blur.imm_get_fail == 0 &&
    st_blur.imm_release_fail == 0,
    "ImmGet/Release handle balance after blur",
  )
  expect_unit(host.destroy_window(), "candidate destroy window")
  ignore(host.poll_events())
  host.close()
  // Closed wrapper must reject all handle operations without native calls.
  expect_ime(host.hwnd() == 0UL, "hwnd must be zero after close")
  match host.stats() {
    Err(e) => expect_ime(e.stage == InvalidHandle, "closed stats stage")
    Ok(_) => fail("closed host stats unexpectedly succeeded")
  }
  match host.set_candidate(rect, Client, 96) {
    Err(e) => expect_ime(e.stage == InvalidHandle, "closed set_candidate stage")
    Ok(_) => fail("closed host set_candidate unexpectedly succeeded")
  }
  match host.destroy_window() {
    Err(e) => expect_ime(e.stage == InvalidHandle, "closed destroy stage")
    Ok(_) => fail("closed host destroy unexpectedly succeeded")
  }
  host.close()
  let after = ime_live_counters()
  expect_ime(
    r31n_live_equal(before, after),
    "candidate resources leaked: before=" +
    before.to_string() +
    " after=" +
    after.to_string(),
  )
  println("D01_IME_CANDIDATE_LIVE after: " + after.to_string())
}
