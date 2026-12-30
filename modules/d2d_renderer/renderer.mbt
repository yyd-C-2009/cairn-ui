// Direct2D renderer for Cairn UI.
//
// Public entry point: Renderer binds a borrowed ID3D11Device* handle (passed
// as an opaque UInt64 raw pointer), owns one AddRef on that device, and paints
// @c.FrameSnapshot commands into an offscreen premultiplied BGRA8 texture via
// Direct2D. Text and Image draw operations are intentionally unimplemented in
// renderer and return explicit errors.

///|
extern "C" fn cairn_d2d_renderer_create(
  device : UInt64,
  width : Int32,
  height : Int32,
) -> UInt64 = "cairn_d2d_renderer_create"

///|
extern "C" fn cairn_d2d_renderer_destroy(handle : UInt64) -> Unit = "cairn_d2d_renderer_destroy"

///|
extern "C" fn cairn_d2d_renderer_begin(handle : UInt64, scale : Double) -> Int32 = "cairn_d2d_renderer_begin"

///|
extern "C" fn cairn_d2d_renderer_fill(
  handle : UInt64,
  left : Double,
  top : Double,
  right : Double,
  bottom : Double,
  argb : UInt32,
  clip_left : Double,
  clip_top : Double,
  clip_right : Double,
  clip_bottom : Double,
) -> Int32 = "cairn_d2d_renderer_fill"

///|
extern "C" fn cairn_d2d_renderer_line(
  handle : UInt64,
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  width : Double,
  argb : UInt32,
  clip_left : Double,
  clip_top : Double,
  clip_right : Double,
  clip_bottom : Double,
) -> Int32 = "cairn_d2d_renderer_line"

///|
extern "C" fn cairn_d2d_renderer_end(handle : UInt64) -> Int32 = "cairn_d2d_renderer_end"

///|
extern "C" fn cairn_d2d_renderer_read_pixel(
  handle : UInt64,
  x : Int32,
  y : Int32,
) -> Int32 = "cairn_d2d_renderer_read_pixel"

///|
extern "C" fn cairn_d2d_last_error_phase() -> Int32 = "cairn_d2d_last_error_phase"

///|
extern "C" fn cairn_d2d_last_error_hr() -> Int32 = "cairn_d2d_last_error_hr"

///|
extern "C" fn cairn_d2d_last_pixel() -> UInt32 = "cairn_d2d_last_pixel"

///|
extern "C" fn cairn_d2d_now_us() -> Int64 = "cairn_d2d_now_us"

///|
/// A Direct2D renderer bound to a borrowed D3D11 device.
///
/// The renderer holds its own COM reference to the device (AddRef on
/// creation, Release on close). Callers must invoke close when done; there is
/// no GC finalizer. Rendering targets a fixed-size offscreen premultiplied
/// BGRA8 texture that is cleared to transparent black at the start of each
/// successful render.
pub struct Renderer {
  priv mut handle : UInt64
  /// Physical pixel width of the offscreen render target.
  width_px : Int32
  /// Physical pixel height of the offscreen render target.
  height_px : Int32
}

///|
fn is_finite(x : Double) -> Bool {
  x - x == 0.0
}

///|
fn phase_name(phase : Int32) -> String {
  match phase {
    0 => "none"
    1 => "null_device"
    2 => "invalid_size"
    3 => "device_no_bgra_support"
    4 => "get_immediate_context"
    5 => "query_dxgi_device"
    6 => "d2d_create_factory"
    7 => "d2d_create_device"
    8 => "d2d_create_device_context"
    9 => "d3d_create_target_texture"
    10 => "query_target_dxgi_surface"
    11 => "d2d_create_bitmap_from_dxgi_surface"
    12 => "d2d_create_solid_color_brush"
    13 => "d3d_create_staging_texture"
    14 => "invalid_handle"
    15 => "d2d_end_draw"
    16 => "readback_copy"
    17 => "readback_map"
    18 => "readback_bounds"
    19 => "fixture_create_device"
    _ => "unknown(\{phase})"
  }
}

///|
fn ffi_error(prefix : String, phase : Int32, hr : Int32) -> String {
  "\{prefix} failed at phase=\{phase_name(phase)} HRESULT=0x\{hr.reinterpret_as_uint().to_string(radix=16)}"
}

///|
/// Convert a straight sRGB 0xAARRGGBB color to premultiplied channels packed
/// as 0xAARRGGBB (R/G/B premultiplied by A, rounded to nearest). The raw
/// little-endian memory byte order of that value is premultiplied BGRA, which
/// matches the renderer's offscreen texture and read_pixel encoding.
pub fn premultiply_argb(argb : UInt32) -> UInt32 {
  let a = (argb >> 24) & 0xFFU
  let r = (argb >> 16) & 0xFFU
  let g = (argb >> 8) & 0xFFU
  let b = argb & 0xFFU
  let pr = (r * a + 127U) / 255U
  let pg = (g * a + 127U) / 255U
  let pb = (b * a + 127U) / 255U
  (a << 24) | (pr << 16) | (pg << 8) | pb
}

///|
fn rect_right(r : @c.Rect) -> Double {
  r.x + r.w
}

///|
fn rect_bottom(r : @c.Rect) -> Double {
  r.y + r.h
}

///|
fn translate_rect(r : @c.Rect, ox : Double, oy : Double) -> @c.Rect {
  { x: r.x + ox, y: r.y + oy, w: r.w, h: r.h, }
}

///|
fn intersect_rect(a : @c.Rect, b : @c.Rect) -> @c.Rect {
  let left = a.x.max(b.x)
  let top = a.y.max(b.y)
  let right = rect_right(a).min(rect_right(b))
  let bottom = rect_bottom(a).min(rect_bottom(b))
  let w = (right - left).max(0.0)
  let h = (bottom - top).max(0.0)
  { x: left, y: top, w, h, }
}

///|
priv struct StackEntry {
  is_clip : Bool
  saved_clip : @c.Rect
  saved_off_x : Double
  saved_off_y : Double
}

///|
priv struct DrawState {
  mut clip : @c.Rect
  mut off_x : Double
  mut off_y : Double
  stack : Array[StackEntry]
}

///|
fn DrawState::new(
  width_px : Int32,
  height_px : Int32,
  scale : Double,
) -> DrawState {
  {
    clip: {
      x: 0.0,
      y: 0.0,
      w: width_px.to_double() / scale,
      h: height_px.to_double() / scale,
    },
    off_x: 0.0,
    off_y: 0.0,
    stack: [],
  }
}

///|
fn DrawState::push_clip(self : DrawState, r : @c.Rect) -> Result[Unit, String] {
  let moved = translate_rect(r, self.off_x, self.off_y)
  let next_clip = intersect_rect(self.clip, moved)
  self.stack.push({
    is_clip: true,
    saved_clip: self.clip,
    saved_off_x: self.off_x,
    saved_off_y: self.off_y,
  })
  self.clip = next_clip
  Ok(())
}

///|
fn DrawState::pop_clip(self : DrawState) -> Result[Unit, String] {
  match self.stack.pop() {
    None => Err("clip stack underflow: PopClip without matching PushClip")
    Some(entry) =>
      if entry.is_clip {
        self.clip = entry.saved_clip
        self.off_x = entry.saved_off_x
        self.off_y = entry.saved_off_y
        Ok(())
      } else {
        Err(
          "draw stack mismatch: PopClip encountered a PushOffset frame on top",
        )
      }
  }
}

///|
fn DrawState::push_offset(
  self : DrawState,
  dx : Double,
  dy : Double,
) -> Result[Unit, String] {
  let next_x = self.off_x + dx
  let next_y = self.off_y + dy
  if !is_finite(next_x) || !is_finite(next_y) {
    return Err("PushOffset: accumulated offset is not finite")
  }
  self.stack.push({
    is_clip: false,
    saved_clip: self.clip,
    saved_off_x: self.off_x,
    saved_off_y: self.off_y,
  })
  self.off_x = next_x
  self.off_y = next_y
  Ok(())
}

///|
fn DrawState::pop_offset(self : DrawState) -> Result[Unit, String] {
  match self.stack.pop() {
    None => Err("offset stack underflow: PopOffset without matching PushOffset")
    Some(entry) =>
      if entry.is_clip {
        Err(
          "draw stack mismatch: PopOffset encountered a PushClip frame on top",
        )
      } else {
        self.clip = entry.saved_clip
        self.off_x = entry.saved_off_x
        self.off_y = entry.saved_off_y
        Ok(())
      }
  }
}

///|
fn validate_rect(op_name : String, r : @c.Rect) -> Result[Unit, String] {
  if !is_finite(r.x) || !is_finite(r.y) || !is_finite(r.w) || !is_finite(r.h) {
    return Err("\{op_name}: rect contains a non-finite value")
  }
  if r.w < 0.0 || r.h < 0.0 {
    return Err(
      "\{op_name}: rect width/height must be non-negative (got w=\{r.w} h=\{r.h})",
    )
  }
  Ok(())
}

///|
fn validate_commands(
  width_px : Int32,
  height_px : Int32,
  scale : Double,
  commands : @c.DisplayList,
) -> Result[Unit, String] {
  if !is_finite(scale) || scale <= 0.0 {
    return Err("FrameSnapshot.scale must be finite and positive (got \{scale})")
  }
  let state = DrawState::new(width_px, height_px, scale)
  for op in commands.items {
    match op {
      Fill(r, _) =>
        match validate_rect("Fill", r) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      Line(x1, y1, x2, y2, stroke_width, _) => {
        if !is_finite(x1) ||
          !is_finite(y1) ||
          !is_finite(x2) ||
          !is_finite(y2) ||
          !is_finite(stroke_width) {
          return Err(
            "Line: coordinates/stroke width contain a non-finite value",
          )
        }
        if stroke_width < 0.0 {
          return Err(
            "Line: stroke width must be non-negative (got \{stroke_width})",
          )
        }
      }
      Text(_, _, _, _) =>
        return Err(
          "unsupported draw op Text: Direct2D renderer has no text interface; wire a DirectWrite text adapter before emitting Text",
        )
      Image(_, _) =>
        return Err(
          "unsupported draw op Image: Direct2D renderer has no image/texture interface; wire a texture pool adapter before emitting Image",
        )
      PushClip(r) => {
        match validate_rect("PushClip", r) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        match state.push_clip(r) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      }
      PopClip =>
        match state.pop_clip() {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      PushOffset(dx, dy) => {
        if !is_finite(dx) || !is_finite(dy) {
          return Err("PushOffset: offset contains a non-finite value")
        }
        match state.push_offset(dx, dy) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      }
      PopOffset =>
        match state.pop_offset() {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
    }
  }
  let remaining = state.stack.length()
  if remaining > 0 {
    return Err(
      "unbalanced draw stack at end of frame: \{remaining} PushClip/PushOffset frame(s) were not popped",
    )
  }
  Ok(())
}

///|
fn check_ffi_status(prefix : String, status : Int32) -> Result[Unit, String] {
  if status == 0 {
    Ok(())
  } else {
    Err(ffi_error(prefix, cairn_d2d_last_error_phase(), cairn_d2d_last_error_hr()))
  }
}

///|
fn paint_commands(
  handle : UInt64,
  width_px : Int32,
  height_px : Int32,
  frame : @c.FrameSnapshot,
) -> Result[Unit, String] {
  let state = DrawState::new(width_px, height_px, frame.scale)
  for op in frame.commands.items {
    match op {
      Fill(r, color) =>
        if r.w > 0.0 && r.h > 0.0 && state.clip.w > 0.0 && state.clip.h > 0.0 {
          let tr = translate_rect(r, state.off_x, state.off_y)
          let status = cairn_d2d_renderer_fill(
            handle,
            tr.x,
            tr.y,
            rect_right(tr),
            rect_bottom(tr),
            color,
            state.clip.x,
            state.clip.y,
            rect_right(state.clip),
            rect_bottom(state.clip),
          )
          match check_ffi_status("Renderer::render(Fill)", status) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
        }
      Line(x1, y1, x2, y2, stroke_width, color) =>
        if stroke_width > 0.0 && state.clip.w > 0.0 && state.clip.h > 0.0 {
          let status = cairn_d2d_renderer_line(
            handle,
            x1 + state.off_x,
            y1 + state.off_y,
            x2 + state.off_x,
            y2 + state.off_y,
            stroke_width,
            color,
            state.clip.x,
            state.clip.y,
            rect_right(state.clip),
            rect_bottom(state.clip),
          )
          match check_ffi_status("Renderer::render(Line)", status) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
        }
      Text(_, _, _, _) | Image(_, _) =>
        // Rejected during validation; kept for exhaustiveness.
        return Err("internal error: unsupported op reached paint pass")
      PushClip(r) =>
        match state.push_clip(r) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      PopClip =>
        match state.pop_clip() {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      PushOffset(dx, dy) =>
        match state.push_offset(dx, dy) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      PopOffset =>
        match state.pop_offset() {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
    }
  }
  Ok(())
}

///|
pub impl @c.Renderer for Renderer with fn render(self, frame) {
  self.render_frame(frame)
}

///|
pub fn Renderer::new(
  device : UInt64,
  width_px : Int32,
  height_px : Int32,
) -> Result[Renderer, String] {
  if device == 0UL {
    return Err("Renderer::new: borrowed ID3D11Device* handle is null")
  }
  if width_px <= 0 || height_px <= 0 {
    return Err(
      "Renderer::new: target width/height must be positive (got \{width_px}x\{height_px})",
    )
  }
  let handle = cairn_d2d_renderer_create(device, width_px, height_px)
  if handle == 0UL {
    Err(ffi_error("Renderer::new", cairn_d2d_last_error_phase(), cairn_d2d_last_error_hr()))
  } else {
    Ok({ handle, width_px, height_px, })
  }
}

///|
/// Physical pixel width of the offscreen render target.
pub fn Renderer::width(self : Renderer) -> Int32 {
  self.width_px
}

///|
/// Physical pixel height of the offscreen render target.
pub fn Renderer::height(self : Renderer) -> Int32 {
  self.height_px
}

///|
/// Whether close has already released the renderer's native resources.
pub fn Renderer::is_closed(self : Renderer) -> Bool {
  self.handle == 0UL
}

///|
/// Release the native Direct2D/D3D11 resources and the renderer's own
/// reference on the borrowed device. Idempotent.
pub fn Renderer::close(self : Renderer) -> Unit {
  if self.handle != 0UL {
    cairn_d2d_renderer_destroy(self.handle)
    self.handle = 0UL
  }
}

///|
/// Render a FrameSnapshot into the offscreen target.
///
/// All commands are validated before any GPU state is touched, so a failed
/// render leaves the previous target contents intact. On success the target
/// is cleared to transparent black first and then painted in array order.
/// paint_us is measured with a monotonic microsecond clock; layout_us and
/// present_us are 0 because renderer neither lays out nor presents.
pub fn Renderer::render_frame(
  self : Renderer,
  frame : @c.FrameSnapshot,
) -> Result[@c.RenderStats, String] {
  if self.handle == 0UL {
    return Err("Renderer::render: renderer is closed")
  }
  match
    validate_commands(
      self.width_px,
      self.height_px,
      frame.scale,
      frame.commands,
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let started = cairn_d2d_now_us()
  let begin_status = cairn_d2d_renderer_begin(self.handle, frame.scale)
  match check_ffi_status("Renderer::render(begin)", begin_status) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match paint_commands(self.handle, self.width_px, self.height_px, frame) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let end_status = cairn_d2d_renderer_end(self.handle)
  match check_ffi_status("Renderer::render(end)", end_status) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let finished = cairn_d2d_now_us()
  let paint_us = if finished >= started { finished - started } else { 0L }
  Ok({ seq: frame.seq, layout_us: 0L, paint_us, present_us: 0L, })
}

///|
/// Read one pixel from the offscreen target. The returned UInt32 has
/// premultiplied R/G/B channels packed as 0xAARRGGBB, i.e. the texture's
/// little-endian premultiplied BGRA bytes are B | G<<8 | R<<16 | A<<24.
pub fn Renderer::read_pixel(
  self : Renderer,
  x : Int32,
  y : Int32,
) -> Result[UInt32, String] {
  if self.handle == 0UL {
    return Err("Renderer::read_pixel: renderer is closed")
  }
  if x < 0 || y < 0 || x >= self.width_px || y >= self.height_px {
    return Err(
      "Renderer::read_pixel: pixel (\{x},\{y}) is outside \{self.width_px}x\{self.height_px} target",
    )
  }
  let status = cairn_d2d_renderer_read_pixel(self.handle, x, y)
  match check_ffi_status("Renderer::read_pixel", status) {
    Err(e) => Err(e)
    Ok(_) => Ok(cairn_d2d_last_pixel())
  }
}
