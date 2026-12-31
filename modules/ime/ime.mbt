// D01 Windows IME bridge state machine: TSF vs IMM32 backend selection,
// preedit/commit/cancel handling, surrogate-safe UTF-16 offsets, commit
// de-duplication keyed by composition sequence/source/following character
// echo, focus/blur/cancel/destroy staging cleanup and DPI-aware candidate
// positioning with explicit client vs screen DIP coordinate space.

///|
#derive(Eq, Debug)
pub(all) enum ImeBackend {
  Tsf
  Imm32
  None
}

///|
/// Origin of one IME notification. `Char` models a Win32 `WM_CHAR`/`WM_IME_CHAR`
/// message that may echo an IME commit or carry independent typed text. TSF and
/// IMM32 are the two commit-producing sources; one composition accepts only one
/// commit source.
#derive(Eq, Debug)
pub(all) enum ImeSource {
  Tsf
  Imm32
  Char
}

///|
/// Coordinate space of a candidate rectangle. `Client` is relative to the
/// window client origin; `Screen` is relative to the desktop origin (which may
/// be negative on a left/top monitor). Conversion happens once per space.
#derive(Eq, Debug)
pub(all) enum ImeCoordSpace {
  Client
  Screen
}

///|
pub fn select_backend(
  tsf_available : Bool,
  imm32_available : Bool,
  prefer_tsf : Bool,
) -> ImeBackend {
  if prefer_tsf && tsf_available {
    Tsf
  } else if imm32_available {
    Imm32
  } else if tsf_available {
    Tsf
  } else {
    None
  }
}

///|
#derive(Eq, Debug)
pub(all) enum ImeAction {
  None
  Preedit
  Commit(String)
  Cancel
}

///|
pub(all) struct ImeOutcome {
  action : ImeAction
  consumed : Bool
  candidate_px : @c.Rect?
}

///|
pub struct ImeBridge {
  priv backend : ImeBackend
  priv mut focused : Bool
  priv mut destroyed : Bool
  priv mut composing : Bool
  priv mut preedit : String
  priv mut preedit_cursor : Int32
  priv mut candidate_dip : @c.Rect?
  priv mut candidate_space : ImeCoordSpace?
  priv mut dpi : Int32
  priv mut composition_seq : Int64
  priv mut active_seq : Int64
  priv mut has_last_commit : Bool
  priv mut last_commit_seq : Int64
  priv mut last_commit_text : String
  priv mut last_commit_source : ImeSource
  priv mut has_echo : Bool
  priv mut echo_seq : Int64
  priv mut echo_text : String
  priv mut echo_source : ImeSource
  priv mut echo_matched_utf16 : Int32
  priv mut pending_high_surrogate : Int32
  priv mut commit_count : Int32
  priv mut duplicate_commits : Int32
  priv mut source_conflicts : Int32
  priv mut suppressed_chars : Int32
  priv mut char_commit_count : Int32
}

///|
pub fn ImeBridge::new(backend : ImeBackend) -> ImeBridge {
  {
    backend,
    focused: false,
    destroyed: false,
    composing: false,
    preedit: "",
    preedit_cursor: 0,
    candidate_dip: None,
    candidate_space: None,
    dpi: 96,
    composition_seq: 0L,
    active_seq: 0L,
    has_last_commit: false,
    last_commit_seq: 0L,
    last_commit_text: "",
    last_commit_source: Imm32,
    has_echo: false,
    echo_seq: 0L,
    echo_text: "",
    echo_source: Imm32,
    echo_matched_utf16: 0,
    pending_high_surrogate: 0,
    commit_count: 0,
    duplicate_commits: 0,
    source_conflicts: 0,
    suppressed_chars: 0,
    char_commit_count: 0,
  }
}

///|
/// Creates a bridge whose `handle` outcome candidate rectangles are already
/// converted from DIP at `dpi` exactly once. `set_dpi` changes this default.
pub fn ImeBridge::new_with_dpi(backend : ImeBackend, dpi : Int32) -> ImeBridge {
  let bridge = ImeBridge::new(backend)
  bridge.set_dpi(dpi)
  bridge
}

///|
pub fn ImeBridge::backend(self : ImeBridge) -> ImeBackend {
  self.backend
}

///|
pub fn ImeBridge::is_composing(self : ImeBridge) -> Bool {
  self.composing
}

///|
pub fn ImeBridge::is_destroyed(self : ImeBridge) -> Bool {
  self.destroyed
}

///|
pub fn ImeBridge::preedit(self : ImeBridge) -> String {
  self.preedit
}

///|
pub fn ImeBridge::preedit_cursor(self : ImeBridge) -> Int32 {
  self.preedit_cursor
}

///|
pub fn ImeBridge::commit_count(self : ImeBridge) -> Int32 {
  self.commit_count
}

///|
pub fn ImeBridge::duplicate_commits(self : ImeBridge) -> Int32 {
  self.duplicate_commits
}

///|
pub fn ImeBridge::source_conflicts(self : ImeBridge) -> Int32 {
  self.source_conflicts
}

///|
pub fn ImeBridge::suppressed_chars(self : ImeBridge) -> Int32 {
  self.suppressed_chars
}

///|
pub fn ImeBridge::char_commit_count(self : ImeBridge) -> Int32 {
  self.char_commit_count
}

///|
pub fn ImeBridge::composition_seq(self : ImeBridge) -> Int64 {
  self.composition_seq
}

///|
pub fn ImeBridge::awaiting_char_echo(self : ImeBridge) -> Bool {
  self.has_echo && self.echo_seq == self.active_seq
}

///|
pub fn ImeBridge::pending_echo_source(self : ImeBridge) -> ImeSource? {
  if self.has_echo {
    Some(self.echo_source)
  } else {
    None
  }
}

///|
pub fn ImeBridge::last_commit_source(self : ImeBridge) -> ImeSource? {
  if self.has_last_commit {
    Some(self.last_commit_source)
  } else {
    None
  }
}

///|
pub fn ImeBridge::dpi(self : ImeBridge) -> Int32 {
  self.dpi
}

///|
pub fn ImeBridge::set_dpi(self : ImeBridge, dpi : Int32) -> Unit {
  self.dpi = if dpi > 0 { dpi } else { 96 }
}

///|
pub fn ImeBridge::focus(self : ImeBridge) -> Unit {
  if !self.destroyed {
    self.focused = true
  }
}

///|
pub fn ImeBridge::blur(self : ImeBridge) -> Unit {
  self.focused = false
  self.clear_staged_state()
}

///|
/// Final teardown: clears focus and every staged preedit/commit/candidate
/// field and makes all further input ignored.
pub fn ImeBridge::destroy(self : ImeBridge) -> Unit {
  self.focused = false
  self.clear_staged_state()
  self.destroyed = true
}

///|
/// Internal staged-state wipe shared by blur/cancel/destroy. Counters are
/// preserved for diagnostics but no preedit, candidate, commit or echo staging
/// survives.
fn ImeBridge::clear_staged_state(self : ImeBridge) -> Unit {
  self.composing = false
  self.preedit = ""
  self.preedit_cursor = 0
  self.candidate_dip = None
  self.candidate_space = None
  self.has_last_commit = false
  self.last_commit_text = ""
  self.has_echo = false
  self.echo_text = ""
  self.echo_matched_utf16 = 0
  self.pending_high_surrogate = 0
}

///|
/// Stores one candidate rectangle in DIP together with its coordinate space
/// without pre-converting it. Conversion happens exactly once in
/// `candidate_px` / `candidate_px_for` or in `outcome.candidate_px`.
pub fn ImeBridge::set_candidate(
  self : ImeBridge,
  rect_dip : @c.Rect,
  space : ImeCoordSpace,
) -> Unit {
  if !self.destroyed {
    self.candidate_dip = Some(rect_dip)
    self.candidate_space = Some(space)
  }
}

///|
pub fn ImeBridge::candidate_dip(self : ImeBridge) -> @c.Rect? {
  self.candidate_dip
}

///|
pub fn ImeBridge::candidate_space(self : ImeBridge) -> ImeCoordSpace? {
  self.candidate_space
}

///|
fn ime_dip_rect_to_px(r : @c.Rect, dpi : Int32) -> @c.Rect {
  {
    x: @c.r3_dip_to_px(r.x, dpi),
    y: @c.r3_dip_to_px(r.y, dpi),
    w: @c.r3_dip_to_px(r.w, dpi),
    h: @c.r3_dip_to_px(r.h, dpi),
  }
}

///|
pub fn ImeBridge::candidate_px(self : ImeBridge, dpi : Int32) -> @c.Rect? {
  match self.candidate_dip {
    None => None
    Some(r) => Some(ime_dip_rect_to_px(r, dpi))
  }
}

///|
/// Converts the staged candidate DIP rectangle only when it belongs to the
/// requested coordinate space. A screen-space candidate is never returned as a
/// client pixel rectangle (and vice versa).
pub fn ImeBridge::candidate_px_for(
  self : ImeBridge,
  space : ImeCoordSpace,
  dpi : Int32,
) -> @c.Rect? {
  match self.candidate_space {
    Some(s) if s == space => self.candidate_px(dpi)
    _ => None
  }
}

///|
/// Keys that belong to an active composition (Enter/Space/Escape/navigation)
/// must be routed to the IME and not to editor commands.
pub fn ImeBridge::key_consumed(self : ImeBridge, code : Int32) -> Bool {
  if !self.composing {
    return false
  }
  code == 13 ||
  code == 32 ||
  code == 27 ||
  code == 8 ||
  code == 46 ||
  code == 37 ||
  code == 39 ||
  code == 38 ||
  code == 40 ||
  code == 36 ||
  code == 35
}

///|
pub fn ImeBridge::handle_key(self : ImeBridge, code : Int32) -> ImeOutcome {
  if !self.focused || self.destroyed {
    return { action: None, consumed: false, candidate_px: None, }
  }
  { action: None, consumed: self.key_consumed(code), candidate_px: None, }
}

///|
fn ImeBridge::default_source(self : ImeBridge) -> ImeSource {
  match self.backend {
    Tsf => Tsf
    Imm32 | None => Imm32
  }
}

///|
fn ImeBridge::update_candidate(
  self : ImeBridge,
  cand : @c.Rect?,
  space : ImeCoordSpace,
) -> @c.Rect? {
  match cand {
    None => None
    Some(r) => {
      self.candidate_dip = Some(r)
      self.candidate_space = Some(space)
      Some(ime_dip_rect_to_px(r, self.dpi))
    }
  }
}

///|
pub fn ImeBridge::handle(self : ImeBridge, ev : @c.ImeEvent) -> ImeOutcome {
  let source = self.default_source()
  self.handle_from(source, ImeCoordSpace::Client, ev)
}

///|
/// Handles one notification from an explicit source and candidate coordinate
/// space. One composition sequence accepts only one commit source; duplicate
/// commits with the same sequence and text are suppressed (and counted as a
/// source conflict when the source differs). A new composition bumps the
/// sequence so two legitimate identical inputs are both committed.
/// `outcome.candidate_px` converts the DIP rectangle once at the bridge DPI.
pub fn ImeBridge::handle_from(
  self : ImeBridge,
  source : ImeSource,
  space : ImeCoordSpace,
  ev : @c.ImeEvent,
) -> ImeOutcome {
  if self.destroyed || !self.focused {
    return { action: None, consumed: false, candidate_px: None, }
  }
  match ev.phase {
    Start => {
      self.composition_seq = self.composition_seq + 1L
      self.active_seq = self.composition_seq
      self.composing = true
      self.preedit = ev.text
      let len = @c.r3_utf16_len(ev.text)
      self.preedit_cursor = @c.r3_round_utf16_boundary(
        ev.text,
        ev.cursor_utf16.max(0).min(len),
        false,
      )
      self.has_last_commit = false
      self.last_commit_text = ""
      self.has_echo = false
      self.echo_text = ""
      self.echo_matched_utf16 = 0
      self.pending_high_surrogate = 0
      self.candidate_dip = None
      self.candidate_space = None
      let cand_px = self.update_candidate(ev.candidate, space)
      { action: Preedit, consumed: true, candidate_px: cand_px, }
    }
    Update => {
      if !self.composing {
        self.composition_seq = self.composition_seq + 1L
        self.active_seq = self.composition_seq
        self.composing = true
        self.has_last_commit = false
        self.last_commit_text = ""
        self.has_echo = false
        self.echo_text = ""
        self.echo_matched_utf16 = 0
      }
      self.preedit = ev.text
      let len = @c.r3_utf16_len(ev.text)
      self.preedit_cursor = @c.r3_round_utf16_boundary(
        ev.text,
        ev.cursor_utf16.max(0).min(len),
        false,
      )
      let cand_px = self.update_candidate(ev.candidate, space)
      { action: Preedit, consumed: true, candidate_px: cand_px, }
    }
    Commit => {
      let text = if ev.text.length() > 0 { ev.text } else { self.preedit }
      let seq = self.active_seq
      self.composing = false
      self.preedit = ""
      self.preedit_cursor = 0
      self.candidate_dip = None
      self.candidate_space = None
      self.pending_high_surrogate = 0
      if text.length() == 0 {
        return { action: None, consumed: true, candidate_px: None, }
      }
      if self.has_last_commit &&
        self.last_commit_seq == seq &&
        self.last_commit_text == text {
        self.duplicate_commits = self.duplicate_commits + 1
        if self.last_commit_source != source {
          self.source_conflicts = self.source_conflicts + 1
        }
        return { action: None, consumed: true, candidate_px: None, }
      }
      self.has_last_commit = true
      self.last_commit_seq = seq
      self.last_commit_text = text
      self.last_commit_source = source
      self.commit_count = self.commit_count + 1
      self.has_echo = true
      self.echo_seq = seq
      self.echo_text = text
      self.echo_source = source
      self.echo_matched_utf16 = 0
      { action: Commit(text), consumed: true, candidate_px: None, }
    }
    Cancel => {
      self.clear_staged_state()
      { action: Cancel, consumed: true, candidate_px: None, }
    }
  }
}

///|
fn ImeBridge::emit_char_commit(self : ImeBridge, text : String) -> ImeOutcome {
  self.char_commit_count = self.char_commit_count + 1
  { action: Commit(text), consumed: true, candidate_px: None, }
}

///|
fn ime_char_from_code(code : Int32) -> Char {
  match code.to_char() {
    Some(c) => c
    None => {
      let fallback : Int32 = 0xFFFD
      match fallback.to_char() {
        Some(c) => c
        None => '?'
      }
    }
  }
}

///|
/// Handles a trailing `WM_CHAR`/`WM_IME_CHAR` text chunk. If it matches the
/// character sequence immediately following an IME commit (same composition
/// sequence and source), it is suppressed as the duplicate echo; a mismatch or
/// a later independent character is delivered so two legitimate identical
/// inputs are never collapsed. If an incoming chunk contains the full expected
/// echo plus extra text, the extra suffix is still delivered.
pub fn ImeBridge::handle_char(self : ImeBridge, text : String) -> ImeOutcome {
  if self.destroyed || !self.focused {
    return { action: None, consumed: false, candidate_px: None, }
  }
  if text.length() == 0 {
    return { action: None, consumed: true, candidate_px: None, }
  }
  if self.has_echo && self.echo_seq == self.active_seq {
    let expected = self.echo_text
    let expected_len = @c.r3_utf16_len(expected)
    let incoming_len = @c.r3_utf16_len(text)
    let matched = self.echo_matched_utf16
    if matched < expected_len {
      let remaining = expected_len - matched
      let suffix = match @c.r3_slice_utf16(expected, matched, expected_len) {
        Some(s) => s
        None => ""
      }
      if suffix.length() > 0 && incoming_len >= remaining {
        match @c.r3_slice_utf16(text, 0, remaining) {
          Some(prefix) if prefix == suffix => {
            self.has_echo = false
            self.echo_matched_utf16 = expected_len
            self.suppressed_chars = self.suppressed_chars + 1
            if incoming_len > remaining {
              let rest = match
                @c.r3_slice_utf16(text, remaining, incoming_len) {
                Some(s) => s
                None => ""
              }
              if rest.length() > 0 {
                return self.emit_char_commit(rest)
              }
            }
            return { action: None, consumed: true, candidate_px: None, }
          }
          _ => ()
        }
      } else if suffix.length() > 0 {
        let end = matched + incoming_len
        match @c.r3_slice_utf16(expected, matched, end) {
          Some(part) if part == text => {
            self.echo_matched_utf16 = end
            self.suppressed_chars = self.suppressed_chars + 1
            return { action: None, consumed: true, candidate_px: None, }
          }
          _ => ()
        }
      }
    }
    self.has_echo = false
    self.echo_matched_utf16 = 0
    return self.emit_char_commit(text)
  }
  self.emit_char_commit(text)
}

///|
/// UTF-16 code-unit entry point matching Win32 `WM_CHAR`/`WM_IME_CHAR`
/// messages. Surrogate pairs are reassembled before echo/dedupe handling.
pub fn ImeBridge::handle_char_code(
  self : ImeBridge,
  code_utf16 : Int32,
) -> ImeOutcome {
  if self.destroyed || !self.focused {
    return { action: None, consumed: false, candidate_px: None, }
  }
  let code = code_utf16
  if code >= 0xD800 && code <= 0xDBFF {
    self.pending_high_surrogate = code
    return { action: None, consumed: true, candidate_px: None, }
  }
  if code >= 0xDC00 && code <= 0xDFFF {
    if self.pending_high_surrogate != 0 {
      let hi = self.pending_high_surrogate
      self.pending_high_surrogate = 0
      let cp = 0x10000 + ((hi - 0xD800) << 10) + (code - 0xDC00)
      return self.handle_char(ime_char_from_code(cp).to_string())
    }
    return self.handle_char(ime_char_from_code(0xFFFD).to_string())
  }
  self.pending_high_surrogate = 0
  let c = if code >= 0 && code <= 0x10FFFF {
    ime_char_from_code(code)
  } else {
    ime_char_from_code(0xFFFD)
  }
  self.handle_char(c.to_string())
}
