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
