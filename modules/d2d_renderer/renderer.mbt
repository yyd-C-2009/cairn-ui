// Direct2D renderer for Cairn UI.
//
// Renderer binds a borrowed ID3D11Device* handle (as UInt64), owns one AddRef
// on that device, and paints @c.FrameSnapshot commands (fill, line, text,
// image and clip/offset stacks) into an offscreen premultiplied BGRA8 texture.
// It can attach a borrowed swapchain, copy the finished target to that
// swapchain's back buffer on the GPU, and expose single-pixel readback for
// validation.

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
#borrow(text)
extern "C" fn cairn_d2d_renderer_text(
  handle : UInt64,
  text : Bytes,
  text_len : Int32,
  left : Double,
  top : Double,
  right : Double,
  bottom : Double,
  font_size : Double,
  argb : UInt32,
  clip_left : Double,
  clip_top : Double,
  clip_right : Double,
  clip_bottom : Double,
) -> Int32 = "cairn_d2d_renderer_text"

///|
extern "C" fn cairn_d2d_renderer_image(
  handle : UInt64,
  texture_handle : UInt64,
  left : Double,
  top : Double,
  right : Double,
  bottom : Double,
  clip_left : Double,
  clip_top : Double,
  clip_right : Double,
  clip_bottom : Double,
) -> Int32 = "cairn_d2d_renderer_image"

///|
extern "C" fn cairn_d2d_renderer_bind_swapchain(
  handle : UInt64,
  swapchain : UInt64,
) -> Int32 = "cairn_d2d_renderer_bind_swapchain"

///|
extern "C" fn cairn_d2d_renderer_resize(
  handle : UInt64,
  width : Int32,
  height : Int32,
) -> Int32 = "cairn_d2d_renderer_resize"

///|
extern "C" fn cairn_d2d_renderer_blit(handle : UInt64) -> Int32 = "cairn_d2d_renderer_blit"

///|
extern "C" fn cairn_d2d_renderer_read_backbuffer_pixel(
  handle : UInt64,
  x : Int32,
  y : Int32,
) -> Int32 = "cairn_d2d_renderer_read_backbuffer_pixel"

///|
extern "C" fn cairn_d2d_last_error_phase() -> Int32 = "cairn_d2d_last_error_phase"

///|
extern "C" fn cairn_d2d_last_error_hr() -> Int32 = "cairn_d2d_last_error_hr"

///|
extern "C" fn cairn_d2d_last_pixel() -> UInt32 = "cairn_d2d_last_pixel"

///|
extern "C" fn cairn_d2d_now_us() -> Int64 = "cairn_d2d_now_us"

///|
priv struct BoundImage {
  slot : Int32
  generation : Int32
  texture : UInt64
}

///|
/// A Direct2D renderer bound to a borrowed D3D11 device.
///
/// The renderer holds its own COM reference to the device (AddRef on
/// creation, Release on close). Callers must invoke close when done; there is
/// no GC finalizer. Rendering targets a resizable offscreen premultiplied
/// BGRA8 texture that is cleared to transparent black at the start of each
/// successful render.
#warnings("-pub_struct_all_private")
pub struct Renderer {
  priv mut handle : UInt64
  priv mut width_px : Int32
  priv mut height_px : Int32
  priv mut images : Array[BoundImage]
  priv mut swapchain : UInt64
  priv vector_keys : Map[Int64, Unit]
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
    20 => "dwrite_create_factory"
    21 => "dwrite_create_format"
    22 => "dwrite_create_layout"
    23 => "d2d_draw_text"
    24 => "d2d_image_surface"
    25 => "d2d_image_bitmap"
    26 => "swapchain_missing"
    27 => "swapchain_get_buffer"
    28 => "swapchain_copy_backbuffer"
    29 => "swapchain_readback"
    30 => "vector_geometry_create"
    31 => "vector_geometry_decode"
    32 => "vector_stroke_style"
    33 => "vector_layer_push"
    34 => "vector_missing"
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
fn find_bound_image(
  images : Array[BoundImage],
  id : @c.ResourceId,
) -> BoundImage? {
  for img in images {
    if img.slot == id.slot && img.generation == id.generation {
      return Some(img)
    }
  }
  None
}

///|
fn validate_commands(
  width_px : Int32,
  height_px : Int32,
  scale : Double,
  commands : @c.DisplayList,
  images : Array[BoundImage],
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
      Text(_, r, font_size, _) => {
        match validate_rect("Text", r) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        if !is_finite(font_size) || font_size <= 0.0 {
          return Err(
            "Text: font size must be finite and positive (got \{font_size})",
          )
        }
      }
      Image(id, r) => {
        match validate_rect("Image", r) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        match find_bound_image(images, id) {
          None =>
            return Err(
              "Image: ResourceId(slot=\{id.slot}, generation=\{id.generation}) is not bound to a live texture",
            )
          Some(_) => ()
        }
      }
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
  renderer : Renderer,
  requests : Array[@vg.VectorDrawRequest],
  handle : UInt64,
  width_px : Int32,
  height_px : Int32,
  frame : @c.FrameSnapshot,
  images : Array[BoundImage],
) -> Result[Unit, String] {
  let state = DrawState::new(width_px, height_px, frame.scale)
  let mut next = 0
  for index, op in frame.commands.items {
    while next < requests.length() && requests[next].before_op == Some(index) {
      let req = requests[next]
      next += 1
      let clip = match req.clip_rect {
        Some(b) => intersect_rect(state.clip, { x: b.x, y: b.y, w: b.w, h: b.h })
        None => state.clip
      }
      if clip.w > 0.0 && clip.h > 0.0 {
        let bounds = @vg.VectorBounds::from_rect(clip.x, clip.y, clip.w, clip.h)
        match paint_vector_request(renderer, { ..req, clip_rect: Some(bounds) }, frame.scale) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      }
    }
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
      Text(text, r, font_size, color) =>
        if r.w > 0.0 && r.h > 0.0 && state.clip.w > 0.0 && state.clip.h > 0.0 {
          let tr = translate_rect(r, state.off_x, state.off_y)
          let bytes = @utf8.encode(text)
          let status = cairn_d2d_renderer_text(
            handle,
            bytes,
            bytes.length().to_int(),
            tr.x,
            tr.y,
            rect_right(tr),
            rect_bottom(tr),
            font_size,
            color,
            state.clip.x,
            state.clip.y,
            rect_right(state.clip),
            rect_bottom(state.clip),
          )
          match check_ffi_status("Renderer::render(Text)", status) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
        }
      Image(id, r) =>
        if r.w > 0.0 && r.h > 0.0 && state.clip.w > 0.0 && state.clip.h > 0.0 {
          match find_bound_image(images, id) {
            None =>
              return Err(
                "Image: ResourceId(slot=\{id.slot}, generation=\{id.generation}) is not bound to a live texture",
              )
            Some(img) => {
              let tr = translate_rect(r, state.off_x, state.off_y)
              let status = cairn_d2d_renderer_image(
                handle,
                img.texture,
                tr.x,
                tr.y,
                rect_right(tr),
                rect_bottom(tr),
                state.clip.x,
                state.clip.y,
                rect_right(state.clip),
                rect_bottom(state.clip),
              )
              match check_ffi_status("Renderer::render(Image)", status) {
                Err(e) => return Err(e)
                Ok(_) => ()
              }
            }
          }
        }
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
    Ok({
      handle,
      width_px,
      height_px,
      images: [],
      swapchain: 0UL,
      vector_keys: Map([]),
    })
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
  self.images = []
  self.swapchain = 0UL
  self.vector_keys.clear()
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
      self.images,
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
  match paint_commands(self, [], self.handle, self.width_px, self.height_px, frame, self.images) {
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

///|
/// Create a renderer and attach a borrowed swapchain for direct back-buffer
/// presentation. The renderer takes its own AddRef on the swapchain; the
/// caller keeps ownership of its original reference.
pub fn Renderer::new_for_swapchain(
  device : UInt64,
  swapchain : UInt64,
  width_px : Int32,
  height_px : Int32,
) -> Result[Renderer, String] {
  match Renderer::new(device, width_px, height_px) {
    Err(e) => Err(e)
    Ok(renderer) =>
      match renderer.attach_swapchain(swapchain) {
        Ok(_) => Ok(renderer)
        Err(e) => {
          renderer.close()
          Err(e)
        }
      }
  }
}

///|
/// Attach a borrowed IDXGISwapChain1* for back-buffer copies. The renderer
/// AddRefs the swapchain and releases it on close or replacement.
pub fn Renderer::attach_swapchain(
  self : Renderer,
  swapchain : UInt64,
) -> Result[Unit, String] {
  if self.handle == 0UL {
    return Err("Renderer::attach_swapchain: renderer is closed")
  }
  if swapchain == 0UL {
    return Err("Renderer::attach_swapchain: swapchain handle is null")
  }
  let status = cairn_d2d_renderer_bind_swapchain(self.handle, swapchain)
  match check_ffi_status("Renderer::attach_swapchain", status) {
    Err(e) => Err(e)
    Ok(_) => {
      self.swapchain = swapchain
      Ok(())
    }
  }
}

///|
pub fn Renderer::has_swapchain(self : Renderer) -> Bool {
  self.handle != 0UL && self.swapchain != 0UL
}

///|
/// Resize the offscreen render target. Existing image bindings are unchanged;
/// callers resize the swapchain separately with the owning device.
pub fn Renderer::resize(
  self : Renderer,
  width_px : Int32,
  height_px : Int32,
) -> Result[Unit, String] {
  if self.handle == 0UL {
    return Err("Renderer::resize: renderer is closed")
  }
  if width_px <= 0 || height_px <= 0 {
    return Err(
      "Renderer::resize: target width/height must be positive (got \{width_px}x\{height_px})",
    )
  }
  let status = cairn_d2d_renderer_resize(self.handle, width_px, height_px)
  match check_ffi_status("Renderer::resize", status) {
    Err(e) => Err(e)
    Ok(_) => {
      self.width_px = width_px
      self.height_px = height_px
      Ok(())
    }
  }
}

///|
/// Bind a live texture handle to a contract ResourceId for Image draw ops. The
/// caller must keep the texture alive (for example by pinning it in the
/// texture pool) for the duration of the render call.
pub fn Renderer::bind_image(
  self : Renderer,
  id : @c.ResourceId,
  texture : UInt64,
) -> Result[Unit, String] {
  if self.handle == 0UL {
    return Err("Renderer::bind_image: renderer is closed")
  }
  if texture == 0UL {
    return Err("Renderer::bind_image: texture handle is null")
  }
  let kept : Array[BoundImage] = []
  for img in self.images {
    if !(img.slot == id.slot && img.generation == id.generation) {
      kept.push(img)
    }
  }
  kept.push({ slot: id.slot, generation: id.generation, texture, })
  self.images = kept
  Ok(())
}

///|
pub fn Renderer::clear_images(self : Renderer) -> Unit {
  self.images = []
}

///|
/// Copy the finished offscreen target to the attached swapchain's back buffer
/// on the GPU. Must be called after render_frame has completed EndDraw and
/// before the owning device presents. No back-buffer reference is retained
/// after this call, so ResizeBuffers is safe afterwards.
pub fn Renderer::blit_to_backbuffer(self : Renderer) -> Result[Unit, String] {
  if self.handle == 0UL {
    return Err("Renderer::blit_to_backbuffer: renderer is closed")
  }
  if self.swapchain == 0UL {
    return Err("Renderer::blit_to_backbuffer: no swapchain attached")
  }
  let status = cairn_d2d_renderer_blit(self.handle)
  check_ffi_status("Renderer::blit_to_backbuffer", status)
}

///|
/// Single-pixel validation readback from the attached swapchain's current back
/// buffer. Intended for tests and smoke checks, not per-frame presentation.
pub fn Renderer::read_backbuffer_pixel(
  self : Renderer,
  x : Int32,
  y : Int32,
) -> Result[UInt32, String] {
  if self.handle == 0UL {
    return Err("Renderer::read_backbuffer_pixel: renderer is closed")
  }
  if self.swapchain == 0UL {
    return Err("Renderer::read_backbuffer_pixel: no swapchain attached")
  }
  if x < 0 || y < 0 || x >= self.width_px || y >= self.height_px {
    return Err(
      "Renderer::read_backbuffer_pixel: pixel (\{x},\{y}) is outside \{self.width_px}x\{self.height_px} target",
    )
  }
  let status = cairn_d2d_renderer_read_backbuffer_pixel(self.handle, x, y)
  match check_ffi_status("Renderer::read_backbuffer_pixel", status) {
    Err(e) => Err(e)
    Ok(_) => Ok(cairn_d2d_last_pixel())
  }
}

///|
/// Structured renderer error preserving FFI phase and HRESULT for callers that
/// classify recoverable device/target failures without inspecting strings.
pub(all) struct RendererError {
  phase : Int32
  hresult : Int32
  detail : String
}

///|
pub fn RendererError::to_string(self : RendererError) -> String {
  "phase=\{self.phase} HRESULT=0x\{self.hresult.reinterpret_as_uint().to_string(radix=16)}: \{self.detail}"
}

///|
fn capture_renderer_error(detail : String) -> RendererError {
  let phase = cairn_d2d_last_error_phase()
  let hr = cairn_d2d_last_error_hr()
  { phase, hresult: hr, detail }
}

///|
pub fn Renderer::render_frame_typed(
  self : Renderer,
  frame : @c.FrameSnapshot,
) -> Result[@c.RenderStats, RendererError] {
  match self.render_frame(frame) {
    Ok(stats) => Ok(stats)
    Err(e) => Err(capture_renderer_error(e))
  }
}

///|
pub fn Renderer::blit_to_backbuffer_typed(
  self : Renderer,
) -> Result[Unit, RendererError] {
  match self.blit_to_backbuffer() {
    Ok(_) => Ok(())
    Err(e) => Err(capture_renderer_error(e))
  }
}

///|
pub fn Renderer::resize_typed(
  self : Renderer,
  width_px : Int32,
  height_px : Int32,
) -> Result[Unit, RendererError] {
  match self.resize(width_px, height_px) {
    Ok(_) => Ok(())
    Err(e) => Err(capture_renderer_error(e))
  }
}
