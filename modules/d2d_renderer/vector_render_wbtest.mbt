// Headless WARP pixel tests for Direct2D vector path rendering, caching,
// nested clip layers and styled baseline text.

///|
fn vg_rect_path(
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> @vg.VectorPath {
  let p = @vg.VectorPath::new()
  p.move_to(x, y)
  p.line_to(x + w, y)
  p.line_to(x + w, y + h)
  p.line_to(x, y + h)
  p.close()
  p
}

///|
test "direct2d vector fill, clip rect, geometry cache and theme recoloring" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 100, 100))
  let scene = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 100.0, 100.0))
  scene.add_shape(
    vg_rect_path(10.0, 10.0, 80.0, 80.0),
    @vg.VectorStyle::fill_only(@vg.ThemeForeground),
    @vg.VectorTransform::identity(),
  )
  let flat_light = scene.flatten(@vg.VectorThemeColors::light())
  let req_light = @vg.VectorDrawRequest::new(
    flat_light,
    @vg.VectorTransform::identity(),
    Some(@vg.VectorBounds::from_rect(20.0, 20.0, 60.0, 60.0)),
  )
  match renderer.render_frame_with_vectors(f(1L, 1.0, []), [req_light]) {
    Ok(_) => ()
    Err(e) => fail("vector render failed: " + e)
  }
  assert_pixel(renderer, 50, 50, 0xFF1F2937U, 2)
  assert_pixel(renderer, 15, 50, 0x00000000U, 0)
  assert_pixel(renderer, 85, 50, 0x00000000U, 0)
  let s1 = renderer.vector_cache_stats()
  assert_eq(s1.uploaded_geometries, 1)
  assert_eq(s1.geometries, 1)
  assert_eq(s1.draws, 1)

  // Same geometry, dark theme: colors change but geometry upload is reused.
  let flat_dark = scene.flatten(@vg.VectorThemeColors::dark())
  let req_dark = @vg.VectorDrawRequest::new(
    flat_dark,
    @vg.VectorTransform::identity(),
    Some(@vg.VectorBounds::from_rect(20.0, 20.0, 60.0, 60.0)),
  )
  match renderer.render_frame_with_vectors(f(2L, 1.0, []), [req_dark]) {
    Ok(_) => ()
    Err(e) => fail("vector render dark failed: " + e)
  }
  assert_pixel(renderer, 50, 50, 0xFFE6EDF3U, 2)
  let s2 = renderer.vector_cache_stats()
  assert_eq(s2.uploaded_geometries, 1)
  assert_eq(s2.draws, 2)

  // DPI scale 2.0: DIP rect maps to 2x device pixels exactly once.
  let r2 = unwrap_renderer(Renderer::new(dev, 200, 200))
  let small_scene = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 100.0, 100.0))
  small_scene.add_shape(
    vg_rect_path(10.0, 10.0, 30.0, 30.0),
    @vg.VectorStyle::fill_only(@vg.ExplicitColor(0xFF3366CCU)),
    @vg.VectorTransform::identity(),
  )
  let req_scale = @vg.VectorDrawRequest::new(
    small_scene.flatten(@vg.VectorThemeColors::light()),
    @vg.VectorTransform::identity(),
    None,
  )
  match r2.render_frame_with_vectors(f(3L, 2.0, []), [req_scale]) {
    Ok(_) => ()
    Err(e) => fail("scaled vector render failed: " + e)
  }
  assert_pixel(r2, 10, 10, 0x00000000U, 0)
  assert_pixel(r2, 40, 40, 0xFF3366CCU, 2)
  assert_pixel(r2, 90, 90, 0x00000000U, 0)

  r2.close()
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "direct2d vector nested clip path, stroke and styled text" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 100, 100))
  let clip = vg_rect_path(30.0, 30.0, 40.0, 40.0)
  let inner = [
    @vg.VectorItem::Shape(
      vg_rect_path(10.0, 10.0, 80.0, 80.0),
      @vg.VectorStyle::fill_only(@vg.ExplicitColor(0xFF00AA00U)),
      @vg.VectorTransform::identity(),
    ),
  ]
  let scene = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 100.0, 100.0))
  scene.add(
    @vg.VectorItem::Group(
      inner,
      @vg.VectorTransform::identity(),
      Some(@vg.VectorClip::new(clip, @vg.NonZero)),
    ),
  )
  // A preceding draw leaves its transform on the D2D context.
  let scaled = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 100.0, 100.0))
  scaled.add_shape(vg_rect_path(0.0, 0.0, 2.0, 2.0), @vg.VectorStyle::fill_only(@vg.ExplicitColor(0xFFFFFFFFU)), @vg.VectorTransform::identity())
  scaled.add(@vg.VectorItem::Group(inner, @vg.VectorTransform::identity(), Some(@vg.VectorClip::new(clip, @vg.NonZero))))
  let scaled_req = @vg.VectorDrawRequest::new(scaled.flatten(@vg.VectorThemeColors::light()), @vg.VectorTransform::identity(), None)
  match renderer.render_frame_with_vectors(f(3L, 2.0, []), [scaled_req]) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_pixel(renderer, 70, 70, 0xFF00AA00U, 2)
  assert_pixel(renderer, 50, 70, 0x00000000U, 0)
  // Dashed stroke shape.
  let line = @vg.VectorPath::new()
  line.move_to(10.0, 90.0)
  line.line_to(90.0, 90.0)
  let mut st = @vg.VectorStyle::stroke_only(@vg.ExplicitColor(0xFF0000FFU), 2.0)
  st = { ..st, stroke_style: { ..st.stroke_style, dash: [4.0, 4.0] } }
  scene.add_shape(line, st, @vg.VectorTransform::identity())
  // Styled text.
  let mut t = @vg.VectorText::new("x", 50.0, 20.0, 16.0)
  t = { ..t, font_family: "Cambria Math", italic: true }
  scene.add_text(t, @vg.ExplicitColor(0xFF000000U), @vg.VectorTransform::identity())

  let req = @vg.VectorDrawRequest::new(
    scene.flatten(@vg.VectorThemeColors::light()),
    @vg.VectorTransform::identity(),
    None,
  )
  match renderer.render_frame_with_vectors(f(4L, 1.0, []), [req]) {
    Ok(_) => ()
    Err(e) => fail("clip/text render failed: " + e)
  }
  assert_pixel(renderer, 50, 50, 0xFF00AA00U, 2)
  assert_pixel(renderer, 20, 50, 0x00000000U, 0)
  assert_pixel(renderer, 80, 50, 0x00000000U, 0)
  let stats = renderer.vector_cache_stats()
  assert_eq(stats.open_layers, 0)
  assert_true(stats.draws >= 2)
  assert_true(stats.stroke_styles >= 1)

  // Any non-transparent text ink in the text region (x 40..64, y 0..30).
  let mut ink = 0
  for y in 0..<30 {
    for x in 40..<64 {
      match renderer.read_pixel(x, y) {
        Ok(p) =>
          if ((p >> 24) & 0xFFU).reinterpret_as_int() > 0 {
            ink = ink + 1
          }
        Err(_) => ()
      }
    }
  }
  assert_true(ink > 0)

  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "direct2d vector rejects non-finite requests and invalid transforms" {
  let fx = fixture_with_bgra()
  let dev = cairn_d2d_fixture_device(fx)
  let renderer = unwrap_renderer(Renderer::new(dev, 32, 32))
  let scene = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 32.0, 32.0))
  scene.add_shape(
    vg_rect_path(0.0, 0.0, 10.0, 10.0),
    @vg.VectorStyle::fill_only(@vg.ExplicitColor(0xFF000000U)),
    @vg.VectorTransform::identity(),
  )
  let flat = scene.flatten(@vg.VectorThemeColors::light())
  let bad_req = @vg.VectorDrawRequest::new(
    flat,
    @vg.VectorTransform::scale(0.0, 1.0),
    None,
  )
  match renderer.render_frame_with_vectors(f(5L, 1.0, []), [bad_req]) {
    Ok(_) => fail("singular transform should be rejected")
    Err(e) => assert_contains(e, "invertible", "singular request")
  }
  let bad_clip = @vg.VectorDrawRequest::new(
    flat,
    @vg.VectorTransform::identity(),
    Some(@vg.VectorBounds::from_rect(0.0 / 0.0, 0.0, 10.0, 10.0)),
  )
  match renderer.render_frame_with_vectors(f(6L, 1.0, []), [bad_clip]) {
    Ok(_) => fail("nan clip should be rejected")
    Err(e) => assert_contains(e, "non-finite", "nan clip")
  }
  renderer.close()
  cairn_d2d_fixture_free(fx)
}

///|
test "translated chart keeps the status bar and modal in frame coordinates" {
  let fx = fixture_with_bgra()
  let renderer = unwrap_renderer(Renderer::new(cairn_d2d_fixture_device(fx), 200, 200))
  let scene = @vg.VectorScene::new(@vg.VectorViewport::new(0.0, 0.0, 100.0, 100.0))
  scene.add_shape(vg_rect_path(0.0, 0.0, 80.0, 80.0), @vg.VectorStyle::fill_only(@vg.ExplicitColor(0xFF00AA00U)), @vg.VectorTransform::identity())
  let req = @vg.VectorDrawRequest::new(scene.flatten(@vg.VectorThemeColors::light()), @vg.VectorTransform::translate(10.0, 40.0), None)
  let frame = f(1L, 2.0, [
    PushClip(r(0.0, 0.0, 100.0, 90.0)), PopClip,
    Fill(r(0.0, 90.0, 100.0, 10.0), 0xFF336699U),
    Fill(r(20.0, 10.0, 60.0, 50.0), 0xFFCC8800U),
  ])
  match renderer.render_frame_with_vectors(frame, [{ ..req, before_op: Some(1) }]) {
    Err(e) => fail(e)
    Ok(_) => ()
  }
  assert_pixel(renderer, 100, 190, 0xFF336699U, 1)
  assert_pixel(renderer, 100, 30, 0xFFCC8800U, 1)
  assert_pixel(renderer, 100, 100, 0xFFCC8800U, 1)
  assert_pixel(renderer, 100, 150, 0xFF00AA00U, 1)
  renderer.close()
  cairn_d2d_fixture_free(fx)
}
