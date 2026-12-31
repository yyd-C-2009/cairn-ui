// R4.3 Direct2D vector scene rendering: geometry registration/caching,
// nested clip layers and styled baseline text. Coordinates are DIP; the
// renderer applies the frame scale exactly once.

///|
#borrow(commands)
extern "C" fn cairn_d2d_renderer_register_geometry(
  handle : UInt64,
  key : UInt64,
  commands : FixedArray[Double],
  command_count : Int32,
  fill_rule : Int32,
) -> Int32 = "cairn_d2d_renderer_register_geometry"

///|
#borrow(dash)
extern "C" fn cairn_d2d_renderer_draw_geometry(
  handle : UInt64,
  key : UInt64,
  a : Double,
  b : Double,
  c : Double,
  d : Double,
  e : Double,
  f : Double,
  frame_scale : Double,
  fill_argb : UInt32,
  has_fill : Int32,
  stroke_argb : UInt32,
  has_stroke : Int32,
  stroke_width : Double,
  cap : Int32,
  join : Int32,
  miter_limit : Double,
  dash : FixedArray[Double],
  dash_count : Int32,
) -> Int32 = "cairn_d2d_renderer_draw_geometry"

///|
extern "C" fn cairn_d2d_renderer_restore_frame(handle : UInt64, scale : Double) -> Int32 = "cairn_d2d_renderer_restore_frame"

///|
extern "C" fn cairn_d2d_renderer_push_clip_rect(
  handle : UInt64,
  left : Double,
  top : Double,
  right : Double,
  bottom : Double,
  frame_scale : Double,
) -> Int32 = "cairn_d2d_renderer_push_clip_rect"

///|
extern "C" fn cairn_d2d_renderer_pop_clip_rect(handle : UInt64) -> Int32 = "cairn_d2d_renderer_pop_clip_rect"

///|
extern "C" fn cairn_d2d_renderer_push_clip_geometry(
  handle : UInt64,
  key : UInt64,
  a : Double,
  b : Double,
  c : Double,
  d : Double,
  e : Double,
  f : Double,
  frame_scale : Double,
) -> Int32 = "cairn_d2d_renderer_push_clip_geometry"

///|
extern "C" fn cairn_d2d_renderer_pop_clip_geometry(handle : UInt64) -> Int32 = "cairn_d2d_renderer_pop_clip_geometry"

///|
#borrow(text, family)
extern "C" fn cairn_d2d_renderer_draw_text_styled(
  handle : UInt64,
  text : Bytes,
  text_len : Int32,
  family : Bytes,
  family_len : Int32,
  x : Double,
  baseline_y : Double,
  font_size : Double,
  bold : Int32,
  italic : Int32,
  anchor : Int32,
  argb : UInt32,
  a : Double,
  b : Double,
  c : Double,
  d : Double,
  e : Double,
  f : Double,
  frame_scale : Double,
) -> Int32 = "cairn_d2d_renderer_draw_text_styled"

///|
#borrow(out)
extern "C" fn cairn_d2d_renderer_vector_cache_stats(
  handle : UInt64,
  out : FixedArray[Int32],
) -> Int32 = "cairn_d2d_renderer_vector_cache_stats"

///|
extern "C" fn cairn_d2d_renderer_clear_vector_cache(handle : UInt64) -> Int32 = "cairn_d2d_renderer_clear_vector_cache"

///|
pub(all) struct VectorCacheStats {
  uploaded_geometries : Int32
  cache_hits : Int32
  geometries : Int32
  stroke_styles : Int32
  draws : Int32
  open_layers : Int32
}

///|
fn vector_cap_index(cap : @vg.VectorLineCap) -> Int32 {
  match cap {
    ButtCap => 0
    RoundCap => 1
    SquareCap => 2
  }
}

///|
fn vector_join_index(join : @vg.VectorLineJoin) -> Int32 {
  match join {
    MiterJoin => 0
    RoundJoin => 1
    BevelJoin => 2
  }
}

///|
fn vector_text_anchor_index(anchor : @vg.VectorTextAnchor) -> Int32 {
  match anchor {
    AnchorStart => 0
    AnchorMiddle => 1
    AnchorEnd => 2
  }
}

///|
fn ensure_vector_geometries(
  self : Renderer,
  scene : @vg.VectorFlatScene,
) -> Result[Unit, String] {
  for g in scene.geometries {
    if self.vector_keys.contains(g.key) {
      continue
    }
    let commands = @vg.vector_path_serialize(g.path)
    let count = commands.length() / @vg.VG_SERIALIZED_COMMAND_STRIDE
    let rule = match g.fill_rule {
      NonZero => 0
      EvenOdd => 1
    }
    let status = cairn_d2d_renderer_register_geometry(
      self.handle,
      g.key.reinterpret_as_uint64(),
      commands,
      count,
      rule,
    )
    match check_ffi_status("Renderer::register_geometry", status) {
      Err(e) => return Err(e)
      Ok(_) => self.vector_keys.set(g.key, ())
    }
  }
  Ok(())
}

///|
fn paint_vector_request(
  self : Renderer,
  request : @vg.VectorDrawRequest,
  frame_scale : Double,
) -> Result[Unit, String] {
  let handle = self.handle
  match request.clip_rect {
    Some(r) =>
      if !r.is_empty() {
        let status = cairn_d2d_renderer_push_clip_rect(
          handle,
          r.x,
          r.y,
          r.right(),
          r.bottom(),
          frame_scale,
        )
        match check_ffi_status("Renderer::vector_clip", status) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      }
    None => ()
  }
  let mut failure : String? = None
  let mut open_clips = 0
  for op in request.scene.ops {
    match failure {
      Some(_) => ()
      None =>
        match op {
          @vg.FlatShape(key, style, world) => {
            let combined = request.transform.mul(world)
            if combined.is_finite() && !combined.is_singular() {
              let fill_argb = match style.fill {
                Some(c) => c
                None => 0U
              }
              let stroke_argb = match style.stroke {
                Some(c) => c
                None => 0U
              }
              let st = style.stroke_style
              let dash_arr = FixedArray::make(st.dash.length(), 0.0)
              for i, d in st.dash {
                dash_arr[i] = d
              }
              let status = cairn_d2d_renderer_draw_geometry(
                handle,
                key.reinterpret_as_uint64(),
                combined.a,
                combined.b,
                combined.c,
                combined.d,
                combined.e,
                combined.f,
                frame_scale,
                fill_argb,
                match style.fill {
                  Some(_) => 1
                  None => 0
                },
                stroke_argb,
                match style.stroke {
                  Some(_) => 1
                  None => 0
                },
                st.width,
                vector_cap_index(st.cap),
                vector_join_index(st.join),
                st.miter_limit,
                dash_arr,
                st.dash.length(),
              )
              match check_ffi_status("Renderer::draw_geometry", status) {
                Err(e) => failure = Some(e)
                Ok(_) => ()
              }
            }
          }
          @vg.FlatText(t, color, world) => {
            let combined = request.transform.mul(world)
            if combined.is_finite() && !combined.is_singular() {
              let text_bytes = @utf8.encode(t.text)
              let family_bytes = @utf8.encode(t.font_family)
              let status = cairn_d2d_renderer_draw_text_styled(
                handle,
                text_bytes,
                text_bytes.length().to_int(),
                family_bytes,
                family_bytes.length().to_int(),
                t.x,
                t.y,
                t.font_size,
                if t.bold {
                  1
                } else {
                  0
                },
                if t.italic {
                  1
                } else {
                  0
                },
                vector_text_anchor_index(t.anchor),
                color,
                combined.a,
                combined.b,
                combined.c,
                combined.d,
                combined.e,
                combined.f,
                frame_scale,
              )
              match check_ffi_status("Renderer::draw_text_styled", status) {
                Err(e) => failure = Some(e)
                Ok(_) => ()
              }
            }
          }
          @vg.FlatPushClip(key, world) => {
            let combined = request.transform.mul(world)
            let status = cairn_d2d_renderer_push_clip_geometry(
              handle,
              key.reinterpret_as_uint64(),
              combined.a,
              combined.b,
              combined.c,
              combined.d,
              combined.e,
              combined.f,
              frame_scale,
            )
            match check_ffi_status("Renderer::push_clip_geometry", status) {
              Err(e) => failure = Some(e)
              Ok(_) => open_clips = open_clips + 1
            }
          }
          @vg.FlatPopClip => {
            if open_clips > 0 {
              let status = cairn_d2d_renderer_pop_clip_geometry(handle)
              match check_ffi_status("Renderer::pop_clip_geometry", status) {
                Err(e) => failure = Some(e)
                Ok(_) => open_clips = open_clips - 1
              }
            }
          }
        }
    }
  }
  while open_clips > 0 {
    ignore(cairn_d2d_renderer_pop_clip_geometry(handle))
    open_clips = open_clips - 1
  }
  match request.clip_rect {
    Some(r) =>
      if !r.is_empty() {
        ignore(cairn_d2d_renderer_pop_clip_rect(handle))
      }
    None => ()
  }
  let restored = cairn_d2d_renderer_restore_frame(handle, frame_scale)
  if restored != 0 { return check_ffi_status("Renderer::restore_frame", restored) }
  match failure {
    Some(e) => Err(e)
    None => Ok(())
  }
}

///|
/// Render a snapshot plus vector draw requests into the offscreen target. The
/// requests follow display-list order. Unpositioned requests paint last.
pub fn Renderer::render_frame_with_vectors(
  self : Renderer,
  frame : @c.FrameSnapshot,
  requests : Array[@vg.VectorDrawRequest],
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
  let mut last = 0
  for req in requests {
    let position = match req.before_op {
      None => frame.commands.items.length()
      Some(i) => {
        if i < last || i >= frame.commands.items.length() {
          return Err("invalid vector insertion order")
        }
        i
      }
    }
    last = position
    if !req.transform.is_finite() || req.transform.is_singular() {
      return Err("vector request transform must be finite and invertible")
    }
    match req.clip_rect {
      Some(r) =>
        if !@vg.vg_finite(r.x) || !@vg.vg_finite(r.y) ||
          !@vg.vg_finite(r.w) || !@vg.vg_finite(r.h) {
          return Err("vector request clip rect contains a non-finite value")
        }
      None => ()
    }
    match ensure_vector_geometries(self, req.scene) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  let started = cairn_d2d_now_us()
  let begin_status = cairn_d2d_renderer_begin(self.handle, frame.scale)
  match check_ffi_status("Renderer::render(begin)", begin_status) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match paint_commands(self, requests, self.handle, self.width_px, self.height_px, frame, self.images) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  for req in requests {
    if req.before_op is Some(_) { continue }
    match paint_vector_request(self, req, frame.scale) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  let end_status = cairn_d2d_renderer_end(self.handle)
  match check_ffi_status("Renderer::render(end)", end_status) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let finished = cairn_d2d_now_us()
  let paint_us = if finished >= started { finished - started } else { 0L }
  Ok({ seq: frame.seq, layout_us: 0L, paint_us, present_us: 0L })
}

///|
pub fn Renderer::render_frame_with_vectors_typed(
  self : Renderer,
  frame : @c.FrameSnapshot,
  requests : Array[@vg.VectorDrawRequest],
) -> Result[@c.RenderStats, RendererError] {
  match self.render_frame_with_vectors(frame, requests) {
    Ok(stats) => Ok(stats)
    Err(e) => Err(capture_renderer_error(e))
  }
}

///|
pub fn Renderer::vector_cache_stats(self : Renderer) -> VectorCacheStats {
  let out : FixedArray[Int32] = FixedArray::make(6, 0)
  let status = cairn_d2d_renderer_vector_cache_stats(self.handle, out)
  if status != 0 {
    return {
      uploaded_geometries: 0,
      cache_hits: 0,
      geometries: 0,
      stroke_styles: 0,
      draws: 0,
      open_layers: 0,
    }
  }
  {
    uploaded_geometries: out[0],
    cache_hits: out[1],
    geometries: out[2],
    stroke_styles: out[3],
    draws: out[4],
    open_layers: out[5],
  }
}

///|
/// Releases every cached Direct2D geometry and stroke style. Must be called
/// between frames (no active clip layers). Geometry is re-uploaded on the next
/// frame that references it.
pub fn Renderer::clear_vector_cache(self : Renderer) -> Unit {
  if self.handle == 0UL {
    return
  }
  ignore(cairn_d2d_renderer_clear_vector_cache(self.handle))
  self.vector_keys.clear()
}
