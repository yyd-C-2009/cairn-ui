///|
/// Opaque DirectWrite engine handle wrapper implementing `@c.Measure` and
/// owning a generation-checked table of `IDWriteTextLayout` handles.
struct TextEngine {
  raw : Ref[Int64]
}

///|
/// Handle identifying one live DirectWrite text layout owned by a
/// `TextEngine`. `slot` and `generation` must both match for the handle to be
/// valid; releasing a layout bumps the slot generation.
pub(all) struct LayoutHandle {
  slot : Int32
  generation : Int32
}

///|
/// Engine lifetime counters. `live_layouts` must return to 0 after every
/// created layout is released or the engine is closed.
pub(all) struct EngineStats {
  live_layouts : Int32
  created_layouts : Int32
  released_layouts : Int32
  measure_calls : Int32
  measure_failures : Int32
}

///|
fn zero_layout() -> @c.TextLayout {
  { width: 0.0, height: 0.0, baseline: 0.0, lines: 0, }
}

///|
fn hresult_error(phase : String, hr : Int32) -> String {
  "\{phase} failed: HRESULT \{hr}"
}

///|
#borrow(family, locale, out_hr)
extern "C" fn engine_create_ffi(
  family : Bytes,
  family_len : Int32,
  locale : Bytes,
  locale_len : Int32,
  out_hr : FixedArray[Int32],
) -> Int64 = "cairn_dwrite_engine_create"

///|
extern "C" fn engine_destroy_ffi(engine : Int64) -> Unit = "cairn_dwrite_engine_destroy"

///|
#borrow(text, out_d, out_i)
extern "C" fn measure_ffi(
  engine : Int64,
  text : Bytes,
  text_len : Int32,
  font_size : Double,
  max_width : Double,
  out_d : FixedArray[Double],
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_measure"

///|
#borrow(text, out_i)
extern "C" fn layout_create_ffi(
  engine : Int64,
  text : Bytes,
  text_len : Int32,
  font_size : Double,
  max_width : Double,
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_layout_create"

///|
#borrow(out_d, out_i)
extern "C" fn layout_metrics_ffi(
  engine : Int64,
  slot : Int32,
  generation : Int32,
  out_d : FixedArray[Double],
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_layout_metrics"

///|
extern "C" fn layout_release_ffi(
  engine : Int64,
  slot : Int32,
  generation : Int32,
) -> Int32 = "cairn_dwrite_layout_release"

///|
#borrow(out_i)
extern "C" fn engine_stats_ffi(
  engine : Int64,
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_engine_stats"

///|
/// Creates an engine using the default Latin family and locale. DirectWrite
/// performs system font fallback for glyphs absent from the chosen family.
pub fn TextEngine::new() -> Result[TextEngine, String] {
  TextEngine::with_font("Segoe UI", "en-US")
}

///|
/// Creates an engine bound to an explicit font family and BCP-47 locale name.
/// The family is validated eagerly by DirectWrite.
pub fn TextEngine::with_font(
  family : String,
  locale : String,
) -> Result[TextEngine, String] {
  let family_bytes = @utf8.encode(family)
  let locale_bytes = @utf8.encode(locale)
  let out_hr : FixedArray[Int32] = FixedArray::make(1, 0)
  let raw = engine_create_ffi(
    family_bytes,
    family_bytes.length().to_int(),
    locale_bytes,
    locale_bytes.length().to_int(),
    out_hr,
  )
  if raw == 0L {
    return Err(hresult_error("engine_create", out_hr[0]))
  }
  Ok({ raw: { val: raw, }, })
}

///|
/// Releases all outstanding layouts and the DirectWrite factory. Idempotent;
/// copies of the same `TextEngine` share the closed state.
pub fn TextEngine::close(self : TextEngine) -> Unit {
  let raw = self.raw.val
  if raw != 0L {
    self.raw.val = 0L
    engine_destroy_ffi(raw)
  }
}

///|
pub fn TextEngine::is_closed(self : TextEngine) -> Bool {
  self.raw.val == 0L
}

///|
/// Measures `text` at `font_size` DIP with `max_width` DIP. Returns an error
/// on closed engine, invalid font size, or DirectWrite failure.
/// `max_width <= 0` means unbounded single-line measurement.
/// Empty text is normalized to an all-zero layout with 0 lines.
pub fn TextEngine::try_measure(
  self : TextEngine,
  text : String,
  font_size : Double,
  max_width : Double,
) -> Result[@c.TextLayout, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("measure failed: TextEngine is closed")
  }
  let text_bytes = @utf8.encode(text)
  let out_d : FixedArray[Double] = FixedArray::make(3, 0.0)
  let out_i : FixedArray[Int32] = FixedArray::make(1, 0)
  let hr = measure_ffi(
    raw,
    text_bytes,
    text_bytes.length().to_int(),
    font_size,
    max_width,
    out_d,
    out_i,
  )
  if hr != 0 {
    return Err(hresult_error("measure", hr))
  }
  Ok({ width: out_d[0], height: out_d[1], baseline: out_d[2], lines: out_i[0], })
}

///|
/// Creates a live DirectWrite layout handle. The layout remains owned by the
/// engine until `release_layout` or `close`.
pub fn TextEngine::create_layout(
  self : TextEngine,
  text : String,
  font_size : Double,
  max_width : Double,
) -> Result[LayoutHandle, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("create_layout failed: TextEngine is closed")
  }
  let text_bytes = @utf8.encode(text)
  let out_i : FixedArray[Int32] = FixedArray::make(2, 0)
  let hr = layout_create_ffi(
    raw,
    text_bytes,
    text_bytes.length().to_int(),
    font_size,
    max_width,
    out_i,
  )
  if hr != 0 {
    return Err(hresult_error("create_layout", hr))
  }
  Ok({ slot: out_i[0], generation: out_i[1], })
}

///|
/// Reads metrics of a live layout handle. Stale, released, or fabricated
/// handles fail with an HRESULT error instead of dereferencing freed storage.
pub fn TextEngine::layout_metrics(
  self : TextEngine,
  handle : LayoutHandle,
) -> Result[@c.TextLayout, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("layout_metrics failed: TextEngine is closed")
  }
  let out_d : FixedArray[Double] = FixedArray::make(3, 0.0)
  let out_i : FixedArray[Int32] = FixedArray::make(1, 0)
  let hr = layout_metrics_ffi(raw, handle.slot, handle.generation, out_d, out_i)
  if hr != 0 {
    return Err(hresult_error("layout_metrics", hr))
  }
  Ok({ width: out_d[0], height: out_d[1], baseline: out_d[2], lines: out_i[0], })
}

///|
/// Releases one live layout handle and invalidates its slot generation.
/// Releasing the same handle twice returns an error.
pub fn TextEngine::release_layout(
  self : TextEngine,
  handle : LayoutHandle,
) -> Result[Unit, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("release_layout failed: TextEngine is closed")
  }
  let hr = layout_release_ffi(raw, handle.slot, handle.generation)
  if hr != 0 {
    return Err(hresult_error("release_layout", hr))
  }
  Ok(())
}

///|
/// Returns lifetime counters for layout handle management and measure calls.
pub fn TextEngine::stats(self : TextEngine) -> Result[EngineStats, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("stats failed: TextEngine is closed")
  }
  let out_i : FixedArray[Int32] = FixedArray::make(5, 0)
  let hr = engine_stats_ffi(raw, out_i)
  if hr != 0 {
    return Err(hresult_error("stats", hr))
  }
  Ok({
    live_layouts: out_i[0],
    created_layouts: out_i[1],
    released_layouts: out_i[2],
    measure_calls: out_i[3],
    measure_failures: out_i[4],
  })
}

///|
#borrow(text, out_d, out_i)
extern "C" fn hit_test_point_ffi(
  engine : Int64,
  text : Bytes,
  text_len : Int32,
  font_size : Double,
  max_width : Double,
  point_x : Double,
  point_y : Double,
  out_d : FixedArray[Double],
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_hit_test_point"

///|
#borrow(text, out_d, out_i)
extern "C" fn hit_test_text_position_ffi(
  engine : Int64,
  text : Bytes,
  text_len : Int32,
  font_size : Double,
  max_width : Double,
  text_position : Int32,
  trailing_hit : Int32,
  out_d : FixedArray[Double],
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_hit_test_text_position"

///|
#borrow(text, out_d, out_i)
extern "C" fn hit_test_text_range_ffi(
  engine : Int64,
  text : Bytes,
  text_len : Int32,
  font_size : Double,
  max_width : Double,
  start : Int32,
  length : Int32,
  origin_x : Double,
  origin_y : Double,
  max_rects : Int32,
  out_d : FixedArray[Double],
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_hit_test_text_range"

///|
pub(all) struct HitTestPoint {
  text_position : Int32
  length : Int32
  is_trailing_hit : Bool
  is_inside : Bool
  rect : @c.Rect
}

///|
pub(all) struct HitTestCaret {
  point_x : Double
  point_y : Double
  rect : @c.Rect
  text_position : Int32
  length : Int32
  bidi_level : Int32
  is_text : Bool
}

///|
pub(all) struct HitTestRangeResult {
  rects : Array[@c.Rect]
  text_positions : Array[Int32]
  text_lengths : Array[Int32]
  actual_count : Int32
  needed_count : Int32
}

///|
/// Native `IDWriteTextLayout::HitTestPoint` on an ephemeral layout of `text`.
/// Coordinates and the returned rectangle are DIPs relative to the layout
/// origin. Empty text yields position 0 with a zero rectangle.
pub fn TextEngine::hit_test_point(
  self : TextEngine,
  text : String,
  font_size : Double,
  max_width : Double,
  point_x : Double,
  point_y : Double,
) -> Result[HitTestPoint, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("hit_test_point failed: TextEngine is closed")
  }
  let text_bytes = @utf8.encode(text)
  let out_d : FixedArray[Double] = FixedArray::make(4, 0.0)
  let out_i : FixedArray[Int32] = FixedArray::make(4, 0)
  let hr = hit_test_point_ffi(
    raw, text_bytes, text_bytes.length().to_int(), font_size, max_width, point_x,
    point_y, out_d, out_i,
  )
  if hr != 0 {
    return Err(hresult_error("hit_test_point", hr))
  }
  Ok({
    text_position: out_i[0],
    length: out_i[1],
    is_trailing_hit: out_i[2] != 0,
    is_inside: out_i[3] != 0,
    rect: { x: out_d[0], y: out_d[1], w: out_d[2], h: out_d[3] },
  })
}

///|
/// Native `IDWriteTextLayout::HitTestTextPosition`: caret point and the
/// enclosing cluster rectangle for a UTF-16 text position.
pub fn TextEngine::hit_test_text_position(
  self : TextEngine,
  text : String,
  font_size : Double,
  max_width : Double,
  text_position : Int32,
  trailing_hit : Bool,
) -> Result[HitTestCaret, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("hit_test_text_position failed: TextEngine is closed")
  }
  let text_bytes = @utf8.encode(text)
  let out_d : FixedArray[Double] = FixedArray::make(6, 0.0)
  let out_i : FixedArray[Int32] = FixedArray::make(4, 0)
  let hr = hit_test_text_position_ffi(
    raw, text_bytes, text_bytes.length().to_int(), font_size, max_width,
    text_position, if trailing_hit { 1 } else { 0 }, out_d, out_i,
  )
  if hr != 0 {
    return Err(hresult_error("hit_test_text_position", hr))
  }
  Ok({
    point_x: out_d[0],
    point_y: out_d[1],
    rect: { x: out_d[2], y: out_d[3], w: out_d[4], h: out_d[5] },
    text_position: out_i[0],
    length: out_i[1],
    bidi_level: out_i[2],
    is_text: out_i[3] != 0,
  })
}

///|
/// Native `IDWriteTextLayout::HitTestTextRange`: one rectangle per line /
/// bidi run intersecting [start, start+length), with UTF-16 ranges.
pub fn TextEngine::hit_test_text_range(
  self : TextEngine,
  text : String,
  font_size : Double,
  max_width : Double,
  start : Int32,
  length : Int32,
  origin_x : Double,
  origin_y : Double,
) -> Result[HitTestRangeResult, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("hit_test_text_range failed: TextEngine is closed")
  }
  let max_rects = 32
  let text_bytes = @utf8.encode(text)
  let out_d : FixedArray[Double] = FixedArray::make(max_rects * 4, 0.0)
  let out_i : FixedArray[Int32] = FixedArray::make(2 + max_rects * 2, 0)
  let hr = hit_test_text_range_ffi(
    raw, text_bytes, text_bytes.length().to_int(), font_size, max_width, start,
    length, origin_x, origin_y, max_rects, out_d, out_i,
  )
  if hr != 0 {
    return Err(hresult_error("hit_test_text_range", hr))
  }
  let actual = out_i[0].max(0).min(max_rects)
  let rects : Array[@c.Rect] = []
  let positions : Array[Int32] = []
  let lengths : Array[Int32] = []
  for i in 0..<actual {
    rects.push({
      x: out_d[i * 4 + 0],
      y: out_d[i * 4 + 1],
      w: out_d[i * 4 + 2],
      h: out_d[i * 4 + 3],
    })
    positions.push(out_i[2 + i * 2 + 0])
    lengths.push(out_i[2 + i * 2 + 1])
  }
  Ok({
    rects,
    text_positions: positions,
    text_lengths: lengths,
    actual_count: out_i[0],
    needed_count: out_i[1],
  })
}

///|
/// Implements the shared contract. Trait `measure` has no error channel, so
/// closed-engine or invalid-input failures yield an all-zero `TextLayout`;
/// callers needing diagnostics should use `try_measure`.
pub impl @c.Measure for TextEngine with fn measure(
  self,
  text,
  font_size,
  max_width,
) {
  match self.try_measure(text, font_size, max_width) {
    Ok(layout) => layout
    Err(_) => zero_layout()
  }
}
///|
#borrow(out_d, out_i)
extern "C" fn layout_ext_metrics_ffi(
  engine : Int64,
  slot : Int32,
  generation : Int32,
  out_d : FixedArray[Double],
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_layout_ext_metrics"

///|
#borrow(out_i, out_d)
extern "C" fn layout_line_metrics_ffi(
  engine : Int64,
  slot : Int32,
  generation : Int32,
  max_lines : Int32,
  out_i : FixedArray[Int32],
  out_d : FixedArray[Double],
) -> Int32 = "cairn_dwrite_layout_line_metrics"

///|
#borrow(out_d, out_i)
extern "C" fn layout_hit_test_point_ffi(
  engine : Int64,
  slot : Int32,
  generation : Int32,
  point_x : Double,
  point_y : Double,
  out_d : FixedArray[Double],
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_layout_hit_test_point"

///|
#borrow(out_d, out_i)
extern "C" fn layout_hit_test_text_position_ffi(
  engine : Int64,
  slot : Int32,
  generation : Int32,
  text_position : Int32,
  trailing_hit : Int32,
  out_d : FixedArray[Double],
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_layout_hit_test_text_position"

///|
#borrow(out_d, out_i)
extern "C" fn layout_hit_test_text_range_ffi(
  engine : Int64,
  slot : Int32,
  generation : Int32,
  start : Int32,
  length : Int32,
  origin_x : Double,
  origin_y : Double,
  max_rects : Int32,
  out_d : FixedArray[Double],
  out_i : FixedArray[Int32],
) -> Int32 = "cairn_dwrite_layout_hit_test_text_range"

///|
pub(all) struct LayoutExtMetrics {
  width : Double
  width_including_trailing : Double
  height : Double
  layout_width : Double
  layout_height : Double
  line_count : Int32
}

///|
pub(all) struct LayoutLineMetric {
  length : Int32
  trailing_whitespace_length : Int32
  newline_length : Int32
  height : Double
  baseline : Double
  is_trimmed : Bool
}

///|
/// Extended metrics of a live layout, including the width with trailing
/// whitespace and the layout box dimensions.
pub fn TextEngine::layout_ext_metrics(
  self : TextEngine,
  handle : LayoutHandle,
) -> Result[LayoutExtMetrics, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("layout_ext_metrics failed: TextEngine is closed")
  }
  let out_d : FixedArray[Double] = FixedArray::make(5, 0.0)
  let out_i : FixedArray[Int32] = FixedArray::make(1, 0)
  let hr = layout_ext_metrics_ffi(raw, handle.slot, handle.generation, out_d, out_i)
  if hr != 0 {
    return Err(hresult_error("layout_ext_metrics", hr))
  }
  Ok({
    width: out_d[0],
    width_including_trailing: out_d[1],
    height: out_d[2],
    layout_width: out_d[3],
    layout_height: out_d[4],
    line_count: out_i[0],
  })
}

///|
/// Real DirectWrite line metrics (height, baseline, lengths, trimming) of a
/// live layout. `max_lines` bounds the returned visual lines (1..256).
pub fn TextEngine::layout_line_metrics(
  self : TextEngine,
  handle : LayoutHandle,
  max_lines : Int32,
) -> Result[Array[LayoutLineMetric], String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("layout_line_metrics failed: TextEngine is closed")
  }
  if max_lines <= 0 || max_lines > 256 {
    return Err("layout_line_metrics: max_lines out of range")
  }
  let out_i : FixedArray[Int32] = FixedArray::make(2 + max_lines * 4, 0)
  let out_d : FixedArray[Double] = FixedArray::make(max_lines * 2, 0.0)
  let hr = layout_line_metrics_ffi(raw, handle.slot, handle.generation, max_lines, out_i, out_d)
  if hr != 0 {
    return Err(hresult_error("layout_line_metrics", hr))
  }
  let actual = out_i[0].max(0).min(max_lines)
  let out : Array[LayoutLineMetric] = []
  for i in 0..<actual {
    out.push({
      length: out_i[2 + i * 4 + 0],
      trailing_whitespace_length: out_i[2 + i * 4 + 1],
      newline_length: out_i[2 + i * 4 + 2],
      height: out_d[i * 2 + 0],
      baseline: out_d[i * 2 + 1],
      is_trimmed: out_i[2 + i * 4 + 3] != 0,
    })
  }
  Ok(out)
}

///|
pub fn TextEngine::layout_hit_test_point(
  self : TextEngine,
  handle : LayoutHandle,
  point_x : Double,
  point_y : Double,
) -> Result[HitTestPoint, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("layout_hit_test_point failed: TextEngine is closed")
  }
  let out_d : FixedArray[Double] = FixedArray::make(4, 0.0)
  let out_i : FixedArray[Int32] = FixedArray::make(4, 0)
  let hr = layout_hit_test_point_ffi(raw, handle.slot, handle.generation, point_x, point_y, out_d, out_i)
  if hr != 0 {
    return Err(hresult_error("layout_hit_test_point", hr))
  }
  Ok({
    text_position: out_i[0],
    length: out_i[1],
    is_trailing_hit: out_i[2] != 0,
    is_inside: out_i[3] != 0,
    rect: { x: out_d[0], y: out_d[1], w: out_d[2], h: out_d[3] },
  })
}

///|
pub fn TextEngine::layout_hit_test_text_position(
  self : TextEngine,
  handle : LayoutHandle,
  text_position : Int32,
  trailing_hit : Bool,
) -> Result[HitTestCaret, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("layout_hit_test_text_position failed: TextEngine is closed")
  }
  let out_d : FixedArray[Double] = FixedArray::make(6, 0.0)
  let out_i : FixedArray[Int32] = FixedArray::make(4, 0)
  let hr = layout_hit_test_text_position_ffi(
    raw, handle.slot, handle.generation, text_position,
    if trailing_hit { 1 } else { 0 }, out_d, out_i,
  )
  if hr != 0 {
    return Err(hresult_error("layout_hit_test_text_position", hr))
  }
  Ok({
    point_x: out_d[0],
    point_y: out_d[1],
    rect: { x: out_d[2], y: out_d[3], w: out_d[4], h: out_d[5] },
    text_position: out_i[0],
    length: out_i[1],
    bidi_level: out_i[2],
    is_text: out_i[3] != 0,
  })
}

///|
pub fn TextEngine::layout_hit_test_text_range(
  self : TextEngine,
  handle : LayoutHandle,
  start : Int32,
  length : Int32,
  origin_x : Double,
  origin_y : Double,
) -> Result[HitTestRangeResult, String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("layout_hit_test_text_range failed: TextEngine is closed")
  }
  let max_rects = 32
  let out_d : FixedArray[Double] = FixedArray::make(max_rects * 4, 0.0)
  let out_i : FixedArray[Int32] = FixedArray::make(2 + max_rects * 2, 0)
  let hr = layout_hit_test_text_range_ffi(
    raw, handle.slot, handle.generation, start, length, origin_x, origin_y,
    max_rects, out_d, out_i,
  )
  if hr != 0 {
    return Err(hresult_error("layout_hit_test_text_range", hr))
  }
  let actual = out_i[0].max(0).min(max_rects)
  let rects : Array[@c.Rect] = []
  let positions : Array[Int32] = []
  let lengths : Array[Int32] = []
  for i in 0..<actual {
    rects.push({
      x: out_d[i * 4 + 0],
      y: out_d[i * 4 + 1],
      w: out_d[i * 4 + 2],
      h: out_d[i * 4 + 3],
    })
    positions.push(out_i[2 + i * 2 + 0])
    lengths.push(out_i[2 + i * 2 + 1])
  }
  Ok({
    rects,
    text_positions: positions,
    text_lengths: lengths,
    actual_count: out_i[0],
    needed_count: out_i[1],
  })
}
///|
#borrow(out_i, out_d)
extern "C" fn layout_line_metrics_range_ffi(
  engine : Int64,
  slot : Int32,
  generation : Int32,
  first_line : Int32,
  max_lines : Int32,
  out_i : FixedArray[Int32],
  out_d : FixedArray[Double],
) -> Int32 = "cairn_dwrite_layout_line_metrics_range"

///|
/// Paged visual line metrics (R5). Unlike `layout_line_metrics` (capped at
/// 256 lines), callers can request any 256-line page via `first_line`.
pub fn TextEngine::layout_line_metrics_range(
  self : TextEngine,
  handle : LayoutHandle,
  first_line : Int32,
  max_lines : Int32,
) -> Result[Array[LayoutLineMetric], String] {
  let raw = self.raw.val
  if raw == 0L {
    return Err("layout_line_metrics_range failed: TextEngine is closed")
  }
  if first_line < 0 || max_lines <= 0 || max_lines > 256 {
    return Err("layout_line_metrics_range: range out of bounds")
  }
  let out_i : FixedArray[Int32] = FixedArray::make(2 + max_lines * 4, 0)
  let out_d : FixedArray[Double] = FixedArray::make(max_lines * 2, 0.0)
  let hr = layout_line_metrics_range_ffi(
    raw, handle.slot, handle.generation, first_line, max_lines, out_i, out_d,
  )
  if hr != 0 {
    return Err(hresult_error("layout_line_metrics_range", hr))
  }
  let actual = out_i[0].max(0).min(max_lines)
  let out : Array[LayoutLineMetric] = []
  for i in 0..<actual {
    out.push({
      length: out_i[2 + i * 4 + 0],
      trailing_whitespace_length: out_i[2 + i * 4 + 1],
      newline_length: out_i[2 + i * 4 + 2],
      height: out_d[i * 2 + 0],
      baseline: out_d[i * 2 + 1],
      is_trimmed: out_i[2 + i * 4 + 3] != 0,
    })
  }
  Ok(out)
}
