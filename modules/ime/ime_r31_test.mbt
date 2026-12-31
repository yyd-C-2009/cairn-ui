// R3.1 D01 pure state-machine tests: dedupe by composition sequence / source
// / immediately following character sequence, legitimate repeated inputs,
// blur/cancel/destroy staging cleanup, Enter/Space consumption, surrogate
// pairs and candidate DIP conversion once for client vs screen space at
// 96/144/192 DPI.

///|
fn r31_rect(x : Double, y : Double, w : Double, h : Double) -> @c.Rect {
  { x, y, w, h, }
}

///|
fn r31_eq_rect(a : @c.Rect, b : @c.Rect) -> Bool {
  (a.x - b.x).abs() <= 0.000001 &&
  (a.y - b.y).abs() <= 0.000001 &&
  (a.w - b.w).abs() <= 0.000001 &&
  (a.h - b.h).abs() <= 0.000001
}

///|
fn r31_ev(
  phase : @c.ImePhase,
  text : String,
  cursor : Int32,
  candidate : @c.Rect?,
) -> @c.ImeEvent {
  { phase, text, cursor_utf16: cursor, anchor_utf16: 0, candidate, }
}

///|
fn r31_expect(cond : Bool, msg : String) -> Unit raise {
  if !cond {
    fail(msg)
  }
}

///|
test "commit dedupe keys sequence source and following character echo" {
  let b = ImeBridge::new(Tsf)
  b.focus()
  let start = b.handle_from(
    Tsf,
    Client,
    r31_ev(@c.ImePhase::Start, "", 0, None),
  )
  r31_expect(start.action == Preedit, "start action")
  r31_expect(b.composition_seq() == 1L, "first composition seq must be 1")
  let commit = r31_ev(@c.ImePhase::Commit, "中", 1, None)
  let c1 = b.handle_from(Tsf, Client, commit)
  r31_expect(c1.action == Commit("中"), "first commit not delivered")
  r31_expect(b.commit_count() == 1, "commit_count after first")
  r31_expect(b.last_commit_source() is Some(Tsf), "commit source must be Tsf")
  r31_expect(
    b.pending_echo_source() is Some(Tsf),
    "pending echo source must be Tsf",
  )
  r31_expect(b.awaiting_char_echo(), "commit arms following-char dedupe")
  // Same composition sequence + text from another source is a duplicate commit;
  // only one commit source may win per composition.
  let dup_other = b.handle_from(Imm32, Client, commit)
  r31_expect(dup_other.action == None, "cross-source duplicate commit emitted")
  r31_expect(b.commit_count() == 1, "duplicate commit incremented count")
  r31_expect(b.duplicate_commits() == 1, "duplicate counter")
  r31_expect(b.source_conflicts() == 1, "source conflict not recorded")
  // The immediately following character message echoing the commit is dropped.
  let echo = b.handle_char("中")
  r31_expect(echo.action == None && echo.consumed, "char echo not suppressed")
  r31_expect(!b.awaiting_char_echo(), "echo state not cleared after match")
  r31_expect(b.suppressed_chars() == 1, "suppressed char counter")
  r31_expect(b.char_commit_count() == 0, "echo counted as character commit")
  // A second identical character right afterwards is legitimate typed text.
  let repeated = b.handle_char("中")
  r31_expect(repeated.action == Commit("中"), "repeated legitimate char lost")
  r31_expect(b.char_commit_count() == 1, "character commit count")
  r31_expect(b.commit_count() == 1, "character text changed IME commit count")

  // Two separate compositions producing identical text must both be preserved.
  ignore(b.handle_from(Tsf, Client, r31_ev(@c.ImePhase::Start, "", 0, None)))
  let same1 = b.handle_from(
    Tsf,
    Client,
    @c.ImeEvent::simple(@c.ImePhase::Commit, "文字"),
  )
  r31_expect(
    same1.action == Commit("文字"),
    "first legitimate repeated input lost",
  )
  ignore(b.handle_from(Tsf, Client, r31_ev(@c.ImePhase::Start, "", 0, None)))
  let same2 = b.handle_from(
    Tsf,
    Client,
    @c.ImeEvent::simple(@c.ImePhase::Commit, "文字"),
  )
  r31_expect(
    same2.action == Commit("文字"),
    "second legitimate repeated input lost",
  )
  r31_expect(b.commit_count() == 3, "both repeated compositions counted")
  r31_expect(b.duplicate_commits() == 1, "legitimate repeats marked duplicate")

  // Multi-chunk character echo is matched as a sequence, then cleared.
  let before_suppressed = b.suppressed_chars()
  ignore(b.handle_char("文"))
  ignore(b.handle_char("字"))
  r31_expect(
    b.suppressed_chars() == before_suppressed + 2,
    "multi-char echo count",
  )
  r31_expect(!b.awaiting_char_echo(), "multi-char echo not cleared")
  let after_echo = b.handle_char("字")
  r31_expect(after_echo.action == Commit("字"), "post-echo character dropped")

  // A mismatching character is delivered and clears the pending echo.
  ignore(b.handle_from(Tsf, Client, r31_ev(@c.ImePhase::Start, "", 0, None)))
  ignore(
    b.handle_from(Tsf, Client, @c.ImeEvent::simple(@c.ImePhase::Commit, "中")),
  )
  let mismatch = b.handle_char("a")
  r31_expect(mismatch.action == Commit("a"), "mismatching char not delivered")
  r31_expect(!b.awaiting_char_echo(), "mismatch did not clear echo")

  // A chunk with the full echo prefix plus extra text keeps the extra suffix.
  ignore(b.handle_from(Tsf, Client, r31_ev(@c.ImePhase::Start, "", 0, None)))
  ignore(
    b.handle_from(Tsf, Client, @c.ImeEvent::simple(@c.ImePhase::Commit, "中")),
  )
  let prefix_plus = b.handle_char("中x")
  r31_expect(prefix_plus.action == Commit("x"), "extra suffix after echo lost")

  // Starting a new composition clears any remaining echo staging.
  ignore(b.handle_from(Tsf, Client, r31_ev(@c.ImePhase::Start, "", 0, None)))
  ignore(
    b.handle_from(Tsf, Client, @c.ImeEvent::simple(@c.ImePhase::Commit, "中")),
  )
  ignore(b.handle_from(Tsf, Client, r31_ev(@c.ImePhase::Start, "", 0, None)))
  r31_expect(!b.awaiting_char_echo(), "new Start did not clear echo")
  let fresh_char = b.handle_char("中")
  r31_expect(fresh_char.action == Commit("中"), "char after new Start dropped")
}

///|
test "surrogate pair cursor clamp and UTF-16 character handling" {
  let b = ImeBridge::new(Tsf)
  b.focus()
  ignore(b.handle(r31_ev(@c.ImePhase::Start, "😀a", 1, None)))
  r31_expect(
    b.preedit_cursor() == 0 || b.preedit_cursor() == 2,
    "cursor split surrogate pair was not rounded",
  )
  r31_expect(
    @c.r3_is_utf16_boundary(b.preedit(), b.preedit_cursor()),
    "preedit cursor not on UTF-16 boundary",
  )
  ignore(b.handle(r31_ev(@c.ImePhase::Update, "😀a", 3, None)))
  r31_expect(b.preedit_cursor() == 3, "valid boundary cursor changed")
  ignore(b.handle(r31_ev(@c.ImePhase::Update, "😀a", 999, None)))
  r31_expect(b.preedit_cursor() == 3, "cursor overrun not clamped")
  ignore(b.handle(r31_ev(@c.ImePhase::Update, "😀a", -5, None)))
  r31_expect(b.preedit_cursor() == 0, "negative cursor not clamped")
  let commit = b.handle(r31_ev(@c.ImePhase::Commit, "😀中文", 99, None))
  r31_expect(
    commit.action == Commit("😀中文"),
    "surrogate commit text wrong",
  )
  r31_expect(
    @c.r3_utf16_len("😀中文") == 4,
    "UTF-16 length of emoji commit",
  )

  // Reassemble a surrogate pair from WM_CHAR-style UTF-16 code units and match
  // it against the commit echo, then deliver the next legitimate pair.
  ignore(b.handle_from(Tsf, Client, r31_ev(@c.ImePhase::Start, "", 0, None)))
  ignore(
    b.handle_from(Tsf, Client, @c.ImeEvent::simple(@c.ImePhase::Commit, "😀")),
  )
  let hi = b.handle_char_code(0xD83D)
  r31_expect(hi.action == None && hi.consumed, "high surrogate should stage")
  let lo = b.handle_char_code(0xDE00)
  r31_expect(lo.action == None, "surrogate echo not suppressed")
  r31_expect(!b.awaiting_char_echo(), "surrogate echo not cleared")
  let hi2 = b.handle_char_code(0xD83D)
  r31_expect(hi2.action == None, "second high surrogate should stage")
  let lo2 = b.handle_char_code(0xDE00)
  r31_expect(lo2.action == Commit("😀"), "second legitimate surrogate lost")
}

///|
test "blur cancel destroy clear staging and Enter Space are consumed" {
  let b = ImeBridge::new(Imm32)
  b.focus()
  ignore(b.handle(r31_ev(@c.ImePhase::Start, "n", 1, None)))
  ignore(b.handle(r31_ev(@c.ImePhase::Update, "ni", 2, None)))
  r31_expect(b.is_composing(), "should be composing")
  r31_expect(b.key_consumed(13), "Enter not consumed while composing")
  r31_expect(b.key_consumed(32), "Space not consumed while composing")
  let key_enter = b.handle_key(13)
  r31_expect(
    key_enter.consumed && key_enter.action == None,
    "Enter outcome wrong",
  )
  let key_space = b.handle_key(32)
  r31_expect(
    key_space.consumed && key_space.action == None,
    "Space outcome wrong",
  )
  r31_expect(!b.handle_key(65).consumed, "ordinary key must not be consumed")

  // Blur clears preedit, composition, candidate and pending commit state.
  ignore(
    b.handle(
      r31_ev(@c.ImePhase::Update, "ni", 2, Some(r31_rect(1.0, 2.0, 3.0, 4.0))),
    ),
  )
  ignore(b.handle(r31_ev(@c.ImePhase::Commit, "你", 1, None)))
  r31_expect(b.awaiting_char_echo(), "commit should arm echo")
  b.blur()
  r31_expect(!b.is_composing() && b.preedit() == "", "blur left preedit")
  r31_expect(b.candidate_px(96) is None, "blur left candidate")
  r31_expect(!b.awaiting_char_echo(), "blur left echo staging")
  r31_expect(b.last_commit_source() is None, "blur left commit record")
  r31_expect(!b.key_consumed(13), "blur kept composing keys")
  let ignored = b.handle(r31_ev(@c.ImePhase::Start, "x", 1, None))
  r31_expect(
    ignored.action == None && !ignored.consumed,
    "unfocused accepted input",
  )

  // Cancel clears staged preedit/candidate/echo and leaves focus usable.
  b.focus()
  ignore(
    b.handle(
      r31_ev(@c.ImePhase::Start, "你", 1, Some(r31_rect(5.0, 6.0, 7.0, 8.0))),
    ),
  )
  r31_expect(b.candidate_px(96) is Some(_), "candidate missing before cancel")
  let cancel = b.handle(r31_ev(@c.ImePhase::Cancel, "", 0, None))
  r31_expect(cancel.action == Cancel, "cancel action")
  r31_expect(!b.is_composing() && b.preedit() == "", "cancel left preedit")
  r31_expect(b.candidate_px(96) is None, "cancel left candidate")
  r31_expect(b.last_commit_source() is None, "cancel left commit record")
  r31_expect(!b.key_consumed(13), "cancel left Enter consumed")

  // Destroy clears everything and ignores all further input.
  ignore(
    b.handle(
      r31_ev(@c.ImePhase::Start, "a", 1, Some(r31_rect(9.0, 8.0, 7.0, 6.0))),
    ),
  )
  b.destroy()
  r31_expect(b.is_destroyed(), "destroy flag missing")
  r31_expect(!b.is_composing() && b.preedit() == "", "destroy left preedit")
  r31_expect(b.candidate_px(96) is None, "destroy left candidate")
  let after_destroy = b.handle(r31_ev(@c.ImePhase::Start, "b", 1, None))
  r31_expect(
    after_destroy.action == None && !after_destroy.consumed,
    "destroyed bridge accepted input",
  )
  let after_char = b.handle_char("b")
  r31_expect(after_char.action == None, "destroyed bridge delivered char")
  b.destroy()
  r31_expect(b.is_destroyed(), "destroy not idempotent")
}

///|
test "candidate DIP converted once for client and screen at 96 144 192 DPI" {
  let b = ImeBridge::new_with_dpi(Tsf, 144)
  b.focus()
  let dip = r31_rect(10.0, 20.0, 32.0, 18.0)
  let start = b.handle_from(
    Tsf,
    Client,
    r31_ev(@c.ImePhase::Start, "", 0, Some(dip)),
  )
  r31_expect(start.action == Preedit, "start with candidate")
  let out_px = match start.candidate_px {
    Some(r) => r
    None => fail("outcome candidate_px missing")
  }
  r31_expect(
    r31_eq_rect(out_px, r31_rect(15.0, 30.0, 48.0, 27.0)),
    "outcome candidate_px not converted exactly once at 144 DPI",
  )
  r31_expect(
    b.candidate_dip() is Some(d) && r31_eq_rect(d, dip),
    "stored candidate DIP must stay canonical",
  )
  r31_expect(
    b.candidate_space() is Some(Client),
    "candidate space must be Client",
  )
  let px96 = match b.candidate_px(96) {
    Some(r) => r
    None => fail("candidate missing at 96")
  }
  r31_expect(
    r31_eq_rect(px96, r31_rect(10.0, 20.0, 32.0, 18.0)),
    "96 DPI wrong",
  )
  let px144 = match b.candidate_px(144) {
    Some(r) => r
    None => fail("candidate missing at 144")
  }
  r31_expect(
    r31_eq_rect(px144, r31_rect(15.0, 30.0, 48.0, 27.0)),
    "144 DPI wrong",
  )
  let px192 = match b.candidate_px(192) {
    Some(r) => r
    None => fail("candidate missing at 192")
  }
  r31_expect(
    r31_eq_rect(px192, r31_rect(20.0, 40.0, 64.0, 36.0)),
    "192 DPI wrong",
  )
  // Double-converting a 192 DPI result would produce 40/80/128/72 here.
  r31_expect(
    !r31_eq_rect(px192, r31_rect(40.0, 80.0, 128.0, 72.0)),
    "double conversion",
  )
  r31_expect(
    b.candidate_px_for(Client, 144) is Some(_),
    "client lookup missing",
  )
  r31_expect(
    b.candidate_px_for(Screen, 144) is None,
    "client rect leaked as screen",
  )

  // Screen-space candidate DIP keeps its own space and converts once.
  let screen_dip = r31_rect(300.0, 200.0, 20.0, 16.0)
  let upd = b.handle_from(
    Tsf,
    Screen,
    r31_ev(@c.ImePhase::Update, "你", 1, Some(screen_dip)),
  )
  let screen_out = match upd.candidate_px {
    Some(r) => r
    None => fail("screen outcome candidate missing")
  }
  r31_expect(
    r31_eq_rect(screen_out, r31_rect(450.0, 300.0, 30.0, 24.0)),
    "screen outcome not converted once at 144",
  )
  r31_expect(
    b.candidate_space() is Some(Screen),
    "candidate space must be Screen",
  )
  r31_expect(
    b.candidate_px_for(Client, 144) is None,
    "screen rect leaked as client",
  )
  let screen96 = match b.candidate_px_for(Screen, 96) {
    Some(r) => r
    None => fail("screen candidate missing at 96")
  }
  let screen192 = match b.candidate_px_for(Screen, 192) {
    Some(r) => r
    None => fail("screen candidate missing at 192")
  }
  r31_expect(r31_eq_rect(screen96, screen_dip), "screen 96 DPI wrong")
  r31_expect(
    r31_eq_rect(screen192, r31_rect(600.0, 400.0, 40.0, 32.0)),
    "screen 192 DPI wrong",
  )
  // Commit clears the staged candidate regardless of space.
  ignore(b.handle(r31_ev(@c.ImePhase::Commit, "你", 1, None)))
  r31_expect(b.candidate_px(96) is None, "commit left candidate staging")
  r31_expect(b.candidate_space() is None, "commit left candidate space")
}

///|
test "handle return invariants and empty commit fallback" {
  let b = ImeBridge::new(Imm32)
  // Unfocused handle calls return explicit ignored outcomes, not success.
  let ignored = b.handle(r31_ev(@c.ImePhase::Start, "a", 1, None))
  r31_expect(ignored.action == None && !ignored.consumed, "unfocused ignored")
  let ignored_char = b.handle_char("a")
  r31_expect(
    ignored_char.action == None && !ignored_char.consumed,
    "unfocused char",
  )
  b.focus()
  // Update without Start starts a fresh composition with a new sequence.
  let upd = b.handle(r31_ev(@c.ImePhase::Update, "ni", 2, None))
  r31_expect(
    upd.action == Preedit && b.is_composing(),
    "Update did not start comp",
  )
  let seq1 = b.composition_seq()
  r31_expect(seq1 == 1L, "Update composition seq")
  // Empty commit text falls back to the current preedit.
  let commit = b.handle(r31_ev(@c.ImePhase::Commit, "", 0, None))
  r31_expect(
    commit.action == Commit("ni"),
    "commit did not fall back to preedit",
  )
  r31_expect(b.preedit() == "", "commit left preedit")
  // Empty commit with no preedit is consumed but emits no action.
  ignore(b.handle(r31_ev(@c.ImePhase::Start, "", 0, None)))
  let empty = b.handle(r31_ev(@c.ImePhase::Commit, "", 0, None))
  r31_expect(
    empty.action == None && empty.consumed,
    "empty commit wrong outcome",
  )
  // Repeated identical commit in same composition suppressed.
  ignore(b.handle(r31_ev(@c.ImePhase::Start, "", 0, None)))
  let c1 = b.handle(r31_ev(@c.ImePhase::Commit, "同", 1, None))
  let c2 = b.handle(r31_ev(@c.ImePhase::Commit, "同", 1, None))
  r31_expect(c1.action == Commit("同"), "first commit missing")
  r31_expect(c2.action == None, "same composition duplicate not suppressed")
  r31_expect(b.duplicate_commits() == 1, "duplicate count mismatch")
}
