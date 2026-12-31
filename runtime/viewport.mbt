///|
/// Client-space DIP rectangle. Editor selection and caret coordinates already
/// include internal scrolling. Translate them once, never add line Y again.
pub(all) struct EditorViewport {
  bounds : @c.Rect
}

///|
pub fn EditorViewport::local_point(self : EditorViewport, x : Double, y : Double) -> (Double, Double) {
  (x - self.bounds.x, y - self.bounds.y)
}

///|
pub fn EditorViewport::client_rect(self : EditorViewport, local : @c.Rect) -> @c.Rect {
  { ..local, x: self.bounds.x + local.x, y: self.bounds.y + local.y }
}

///|
pub fn EditorViewport::contains(self : EditorViewport, x : Double, y : Double) -> Bool {
  let (u, v) = self.local_point(x, y)
  u >= 0.0 && v >= 0.0 && u < self.bounds.w && v < self.bounds.h
}

///|
fn math_source_viewport(panel : @c.Rect) -> EditorViewport {
  { bounds: { x: panel.x + 8.0, y: panel.y + 24.0,
    w: (panel.w - 16.0).max(0.0), h: (panel.h - 32.0).max(0.0) } }
}

///|
struct FrameChanges {
  resize : Bool
  reflow : Bool
  redraw : Bool
}

///|
/// Compare against the last rendered surface even if no input event fired.
fn frame_changes(win : @win32_window.Win32Window, graphics : GraphicsStack,
  last_dpi : Int32, dirty : Bool) -> FrameChanges {
  let w = win.width_px()
  let h = win.height_px()
  if win.is_minimized() || w <= 0 || h <= 0 {
    return { resize: false, reflow: false, redraw: false }
  }
  let resize = w != graphics.width_px() || h != graphics.height_px()
  let reflow = resize || win.dpi() != last_dpi
  { resize, reflow, redraw: dirty || reflow }
}

///|
/// Each baseline is in client DIP, computed from the same wrapped layout
/// as pointer hit testing. The caller supplies the scrolled logical line top.
pub(all) struct VisualRow {
  text : String
  baseline : Double
}

///|
pub fn EditorViewport::visible_rows(
  self : EditorViewport, editor : R4EditorSession, text : String,
  font_size : Double, local_top : Double,
) -> Result[Array[VisualRow], String] {
  let engine : &@c.TextLayoutEngine = editor.layout_engine
  let rows = match engine.layout_line_metrics(text, font_size, self.bounds.w) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let out : Array[VisualRow] = []
  let mut start = 0
  let mut top = local_top
  for row in rows {
    let end = (start + row.length_utf16).min(text.length())
    if end > start && top + row.height > 0.0 {
      out.push({ text: text[start:end].to_owned(),
        baseline: self.bounds.y + top + row.baseline })
    }
    start = end
    top = top + row.height
    if top >= self.bounds.h {
      break
    }
  }
  if top < self.bounds.h && start < text.length() {
    return Err("incomplete visual line metrics")
  }
  Ok(out)
}
