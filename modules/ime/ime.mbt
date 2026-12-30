// D01 Windows IME bridge state machine: TSF vs IMM32 backend selection,
// preedit/commit/cancel handling, surrogate-safe UTF-16 offsets, commit
// de-duplication, focus/blur cleanup and DPI-aware candidate positioning.

///|
#derive(Eq, Debug)
pub(all) enum ImeBackend {
  Tsf
  Imm32
  None
}

///|
pub fn select_backend(tsf_available : Bool, imm32_available : Bool, prefer_tsf : Bool) -> ImeBackend {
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
  priv mut composing : Bool
  priv mut preedit : String
  priv mut preedit_cursor : Int32
  priv mut last_commit : String?
  priv mut commit_count : Int32
  priv mut duplicate_commits : Int32
  priv mut candidate_dip : @c.Rect?
}

///|
pub fn ImeBridge::new(backend : ImeBackend) -> ImeBridge {
  {
    backend,
    focused: false,
    composing: false,
    preedit: "",
    preedit_cursor: 0,
    last_commit: None,
    commit_count: 0,
    duplicate_commits: 0,
    candidate_dip: None,
  }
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
pub fn ImeBridge::focus(self : ImeBridge) -> Unit {
  self.focused = true
}

///|
pub fn ImeBridge::blur(self : ImeBridge) -> Unit {
  self.focused = false
  self.composing = false
  self.preedit = ""
  self.preedit_cursor = 0
  self.last_commit = None
  self.candidate_dip = None
}

///|
pub fn ImeBridge::candidate_px(self : ImeBridge, dpi : Int32) -> @c.Rect? {
  match self.candidate_dip {
    None => None
    Some(r) => Some({
      x: @c.r3_dip_to_px(r.x, dpi),
      y: @c.r3_dip_to_px(r.y, dpi),
      w: @c.r3_dip_to_px(r.w, dpi),
      h: @c.r3_dip_to_px(r.h, dpi),
    })
  }
}

///|
/// Keys that belong to an active composition (Enter/Space/Escape/navigation)
/// must be routed to the IME and not to editor commands.
pub fn ImeBridge::key_consumed(self : ImeBridge, code : Int32) -> Bool {
  if !self.composing {
    return false
  }
  code == 13 || code == 32 || code == 27 || code == 8 || code == 46 ||
  code == 37 || code == 39 || code == 38 || code == 40 || code == 36 || code == 35
}

///|
pub fn ImeBridge::handle(self : ImeBridge, ev : @c.ImeEvent) -> ImeOutcome {
  if !self.focused {
    return { action: None, consumed: false, candidate_px: None }
  }
  let candidate_px : @c.Rect? = match ev.candidate {
    None => None
    Some(r) => {
      self.candidate_dip = Some(r)
      Some(r)
    }
  }
  match ev.phase {
    Start | Update => {
      self.composing = true
      self.preedit = ev.text
      let len = @c.r3_utf16_len(ev.text)
      let clamped = @c.r3_round_utf16_boundary(
        ev.text,
        ev.cursor_utf16.max(0).min(len),
        false,
      )
      self.preedit_cursor = clamped
      self.last_commit = None
      { action: Preedit, consumed: true, candidate_px }
    }
    Commit => {
      let text = if ev.text.length() > 0 { ev.text } else { self.preedit }
      self.composing = false
      self.preedit = ""
      self.preedit_cursor = 0
      self.candidate_dip = None
      if text.length() == 0 {
        return { action: None, consumed: true, candidate_px: None }
      }
      match self.last_commit {
        Some(prev) if prev == text => {
          self.duplicate_commits = self.duplicate_commits + 1
          { action: None, consumed: true, candidate_px: None }
        }
        _ => {
          self.last_commit = Some(text)
          self.commit_count = self.commit_count + 1
          { action: Commit(text), consumed: true, candidate_px: None }
        }
      }
    }
    Cancel => {
      self.composing = false
      self.preedit = ""
      self.preedit_cursor = 0
      self.candidate_dip = None
      self.last_commit = None
      { action: Cancel, consumed: true, candidate_px: None }
    }
  }
}
