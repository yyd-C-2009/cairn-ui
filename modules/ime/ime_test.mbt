// Independent tests for D01 IME bridge with simulated message sequences.

///|
fn ime_ev(phase : @c.ImePhase, text : String) -> @c.ImeEvent {
  @c.ImeEvent::{
    phase,
    text,
    cursor_utf16: @c.r3_utf16_len(text),
    anchor_utf16: 0,
    candidate: Some({ x: 10.0, y: 20.0, w: 2.0, h: 18.0, }),
  }
}

///|
test "backend selection, focus/blur, preedit cancel and surrogate cursor" {
  if select_backend(true, true, true) != Tsf ||
    select_backend(true, true, false) != Imm32 ||
    select_backend(false, true, true) != Imm32 ||
    select_backend(false, false, true) != None {
    fail("IME backend selection/fallback wrong")
  }
  let bridge = ImeBridge::new(Tsf)
  // Before focus events are ignored.
  let ignored = bridge.handle(ime_ev(@c.ImePhase::Start, "ni"))
  if ignored.consumed || bridge.is_composing() {
    fail("unfocused bridge accepted composition")
  }
  bridge.focus()
  ignore(bridge.handle(ime_ev(@c.ImePhase::Start, "")))
  let upd = bridge.handle(ime_ev(@c.ImePhase::Update, "😀"))
  if upd.action != Preedit ||
    !bridge.is_composing() ||
    bridge.preedit() != "😀" {
    fail("preedit update wrong")
  }
  // Cursor inside surrogate pair is rounded to valid boundary.
  let bad = @c.ImeEvent::{
    phase: @c.ImePhase::Update,
    text: "😀",
    cursor_utf16: 1,
    anchor_utf16: 0,
    candidate: None,
  }
  ignore(bridge.handle(bad))
  if bridge.preedit_cursor() == 1 ||
    !@c.r3_is_utf16_boundary("😀", bridge.preedit_cursor()) {
    fail("surrogate preedit cursor not clamped")
  }
  if !bridge.key_consumed(13) || !bridge.key_consumed(32) {
    fail("composing Enter/Space not consumed")
  }
  let cancel = bridge.handle(ime_ev(@c.ImePhase::Cancel, ""))
  if cancel.action != Cancel || bridge.is_composing() || bridge.preedit() != "" {
    fail("cancel did not clear state")
  }
  // Blur clears candidate and composition.
  ignore(bridge.handle(ime_ev(@c.ImePhase::Start, "a")))
  if bridge.candidate_px(96) is None {
    fail("candidate rect missing")
  }
  bridge.blur()
  if bridge.is_composing() || bridge.candidate_px(96) is Some(_) {
    fail("blur did not clear composition/candidate")
  }
}

///|
test "commit deduplicate and cross-DPI candidate conversion" {
  let bridge = ImeBridge::new(Imm32)
  bridge.focus()
  ignore(bridge.handle(ime_ev(@c.ImePhase::Start, "")))
  let commit = @c.ImeEvent::{
    phase: @c.ImePhase::Commit,
    text: "中",
    cursor_utf16: 1,
    anchor_utf16: 0,
    candidate: Some({ x: 10.0, y: 20.0, w: 2.0, h: 18.0, }),
  }
  let out = bridge.handle(commit)
  if out.action != Commit("中") || bridge.commit_count() != 1 {
    fail("first commit wrong")
  }
  // Duplicate commit without new composition is ignored, no double insert.
  let dup = bridge.handle(commit)
  if dup.action != None ||
    bridge.commit_count() != 1 ||
    bridge.duplicate_commits() != 1 {
    fail("duplicate commit not suppressed")
  }
  // New composition resets dedupe.
  ignore(bridge.handle(ime_ev(@c.ImePhase::Start, "")))
  let out2 = bridge.handle(commit)
  if out2.action != Commit("中") || bridge.commit_count() != 2 {
    fail("new composition commit suppressed")
  }
  // Cross-DPI candidate positioning uses DIP * dpi / 96.
  ignore(bridge.handle(ime_ev(@c.ImePhase::Start, "x")))
  let px96 = match bridge.candidate_px(96) {
    Some(r) => r
    None => fail("candidate missing at 96")
  }
  let px192 = match bridge.candidate_px(192) {
    Some(r) => r
    None => fail("candidate missing at 192")
  }
  if (px96.x - 10.0).abs() > 0.001 ||
    (px192.x - 20.0).abs() > 0.001 ||
    (px192.y - 40.0).abs() > 0.001 ||
    (px192.h - 36.0).abs() > 0.001 {
    fail("candidate DPI conversion wrong")
  }
}
