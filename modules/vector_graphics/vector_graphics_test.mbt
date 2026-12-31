///|
fn expect(cond : Bool, msg : String) -> Unit raise {
  if !cond {
    fail(msg)
  }
}

///|
fn close(a : Double, b : Double, tol : Double) -> Bool {
  (a - b).abs() <= tol
}

///|
test "vector transform identity/translate/rotate/scale/mirror/nested/singular" {
  let idm = VectorTransform::identity()
  let p = idm.apply_point(3.0, -4.0)
  expect((close(p.x, 3.0, 1.0e-12) && close(p.y, -4.0, 1.0e-12)), "identity")

  let tr = VectorTransform::identity().mul(VectorTransform::translate(10.0, 5.0))
  let q = tr.apply_point(1.0, 2.0)
  expect((close(q.x, 11.0, 1.0e-12) && close(q.y, 7.0, 1.0e-12)), "translate")

  let r = VectorTransform::rotate_deg(90.0).apply_point(1.0, 0.0)
  expect((close(r.x, 0.0, 1.0e-9) && close(r.y, 1.0, 1.0e-9)), "rotate90")

  let nested = VectorTransform::scale(2.0, 3.0).mul(VectorTransform::translate(1.0, 1.0))
  let n = nested.apply_point(2.0, 2.0)
  expect((close(n.x, 6.0, 1.0e-12) && close(n.y, 9.0, 1.0e-12)), "nested")

  let m = VectorTransform::scale(-1.0, 1.0).apply_point(4.0, 2.0)
  expect(close(m.x, -4.0, 1.0e-12), "mirror")

  let inv = nested.invert().unwrap()
  let back = inv.apply_point(n.x, n.y)
  expect((close(back.x, 2.0, 1.0e-9) && close(back.y, 2.0, 1.0e-9)), "inverse")

  let singular = VectorTransform::scale(0.0, 1.0)
  expect(singular.is_singular(), "singular detect")
  expect(singular.invert() is None, "singular invert none")
  let scene = VectorScene::new(VectorViewport::new(0.0, 0.0, 10.0, 10.0))
  let path = VectorPath::new()
  path.move_to(0.0, 0.0)
  path.line_to(10.0, 10.0)
  scene.add_shape(path, VectorStyle::stroke_only(ExplicitColor(0xFF000000U), 1.0), singular)
  let diags = scene.validate()
  let mut found = false
  for d in diags {
    if d.code == "singular_transform" {
      found = true
    }
  }
  expect(found, "singular transform diagnostic")
  let flat = scene.flatten(VectorThemeColors::light())
  expect(flat.ops.length() == 0, "singular draws nothing")
}

///|
test "vector path bounds include bezier interior extrema" {
  let quad = VectorPath::new()
  quad.move_to(0.0, 0.0)
  quad.quad_to(5.0, 10.0, 10.0, 0.0)
  let b = quad.geometry_bounds()
  expect((close(b.y, 0.0, 1.0e-9) && close(b.bottom(), 5.0, 1.0e-9)), "quad y bounds")

  let cubic = VectorPath::new()
  cubic.move_to(0.0, 0.0)
  cubic.cubic_to(0.0, 10.0, 10.0, 10.0, 10.0, 0.0)
  let cb = cubic.geometry_bounds()
  expect(close(cb.bottom(), 7.5, 1.0e-6), "cubic y max")

  let tri = VectorPath::new()
  tri.move_to(0.0, 0.0)
  tri.line_to(4.0, 0.0)
  tri.line_to(0.0, 3.0)
  tri.close()
  let tb = tri.geometry_bounds()
  expect((close(tb.w, 4.0, 1.0e-12) && close(tb.h, 3.0, 1.0e-12)), "triangle bounds")

  let arc = VectorPath::new()
  arc.move_to(0.0, 0.0)
  arc.arc_to(5.0, 5.0, 0.0, false, true, 10.0, 0.0)
  let ab = arc.geometry_bounds()
  expect(close(ab.w, 10.0, 1.0e-6), "arc width")
  expect((ab.y <= -4.999 && ab.y >= -5.001), "arc bulge")
}

///|
test "vector empty/self-intersecting/hole paths and hit testing" {
  let empty = VectorPath::new()
  expect((empty.is_empty() && empty.geometry_bounds().is_empty()), "empty path")

  let ring = VectorPath::new()
  ring.move_to(0.0, 0.0)
  ring.line_to(20.0, 0.0)
  ring.line_to(20.0, 20.0)
  ring.line_to(0.0, 20.0)
  ring.close()
  ring.move_to(5.0, 5.0)
  ring.line_to(15.0, 5.0)
  ring.line_to(15.0, 15.0)
  ring.line_to(5.0, 15.0)
  ring.close()
  expect(vector_path_contains(ring, EvenOdd, 2.0, 2.0), "ring outer hit")
  expect(!vector_path_contains(ring, EvenOdd, 10.0, 10.0), "ring hole miss")
  expect(vector_path_contains(ring, NonZero, 2.0, 2.0), "ring nonzero outer")

  let bow = VectorPath::new()
  bow.move_to(0.0, 0.0)
  bow.line_to(10.0, 10.0)
  bow.line_to(10.0, 0.0)
  bow.line_to(0.0, 10.0)
  bow.close()
  expect(vector_path_contains(bow, NonZero, 0.5, 1.0), "bowtie lobe")

  let scene = VectorScene::new(VectorViewport::new(0.0, 0.0, 100.0, 100.0))
  let rect = VectorPath::new()
  rect.move_to(0.0, 0.0)
  rect.line_to(30.0, 0.0)
  rect.line_to(30.0, 20.0)
  rect.line_to(0.0, 20.0)
  rect.close()
  scene.add_shape(
    rect,
    VectorStyle::fill_only(ExplicitColor(0xFF112233U)),
    VectorTransform::translate(10.0, 10.0),
  )
  expect(scene.hit_test(15.0, 15.0), "scene fill hit")
  expect(!scene.hit_test(45.0, 15.0), "scene miss")
  expect(!scene.hit_test(0.0 / 0.0, 1.0), "nan hit rejected")
}

///|
test "vector nested clips, grouping, opacity, theme colors and bounds" {
  let path = VectorPath::new()
  path.move_to(0.0, 0.0)
  path.line_to(100.0, 0.0)
  path.line_to(100.0, 100.0)
  path.line_to(0.0, 100.0)
  path.close()

  let clip1 = VectorPath::new()
  clip1.move_to(0.0, 0.0)
  clip1.line_to(50.0, 0.0)
  clip1.line_to(50.0, 50.0)
  clip1.line_to(0.0, 50.0)
  clip1.close()
  let clip2 = VectorPath::new()
  clip2.move_to(25.0, 25.0)
  clip2.line_to(40.0, 25.0)
  clip2.line_to(40.0, 40.0)
  clip2.line_to(25.0, 40.0)
  clip2.close()

  let inner = [
    VectorItem::Shape(
      path,
      VectorStyle::fill_only(ThemeForeground),
      VectorTransform::identity(),
    ),
  ]
  let mid = [
    VectorItem::Group(
      inner,
      VectorTransform::identity(),
      Some(VectorClip::new(clip2, NonZero)),
    ),
  ]
  let scene = VectorScene::new(VectorViewport::new(0.0, 0.0, 100.0, 100.0))
  scene.add(
    VectorItem::Group(
      mid,
      VectorTransform::scale(2.0, 2.0),
      Some(VectorClip::new(clip1, NonZero)),
    ),
  )
  let flat = scene.flatten(VectorThemeColors::dark())
  let mut pushes = 0
  let mut pops = 0
  let mut shapes = 0
  for op in flat.ops {
    match op {
      FlatPushClip(_, _) => pushes = pushes + 1
      FlatPopClip => pops = pops + 1
      FlatShape(_, style, t) => {
        shapes = shapes + 1
        expect(style.fill is Some(0xFFE6EDF3U), "theme foreground fill")
        let p = t.apply_point(1.0, 1.0)
        expect(close(p.x, 2.0, 1.0e-9), "nested transform applied")
      }
      _ => ()
    }
  }
  expect((pushes == 2 && pops == 2 && shapes == 1), "nested clips balanced")
  expect(flat.geometries.length() == 3, "geometries registered")

  let styled = VectorStyle::fill_only(ExplicitColor(0xFFFF0000U))
  let semi = { ..styled, opacity: 0.5 }
  let resolved = semi.fill.unwrap().resolve(VectorThemeColors::light()).unwrap()
  let half = vector_apply_opacity(resolved, 0.5)
  expect(((half >> 24) & 0xFFU).reinterpret_as_int() == 128, "opacity alpha")

  let stroke_scene = VectorScene::new(VectorViewport::new(0.0, 0.0, 10.0, 10.0))
  let line = VectorPath::new()
  line.move_to(0.0, 5.0)
  line.line_to(10.0, 5.0)
  stroke_scene.add_shape(
    line,
    VectorStyle::stroke_only(ExplicitColor(0xFF000000U), 4.0),
    VectorTransform::identity(),
  )
  let gb = stroke_scene.geometry_bounds()
  let ib = stroke_scene.ink_bounds()
  expect(close(gb.h, 0.0, 1.0e-9), "geometry bounds zero height")
  expect(ib.h >= 4.0, "ink bounds include stroke")
}

///|
test "vector extreme coordinates, NaN rejection and SVG export" {
  let far = VectorPath::new()
  far.move_to(-1.0e9, -1.0e9)
  far.line_to(1.0e9, 1.0e9)
  let fb = far.geometry_bounds()
  expect(fb.w >= 2.0e9 - 1.0, "huge bounds finite")

  let tiny = VectorPath::new()
  tiny.move_to(0.0, 0.0)
  tiny.cubic_to(1.0e-6, 1.0e-6, 2.0e-6, -1.0e-6, 3.0e-6, 0.0)
  expect(tiny.geometry_bounds().w > 0.0, "tiny bounds")

  let bad = VectorPath::new()
  bad.move_to(0.0 / 0.0, 1.0)
  bad.line_to(1.0, 1.0)
  let scene = VectorScene::new(VectorViewport::new(0.0, 0.0, 10.0, 10.0))
  scene.add_shape(
    bad,
    VectorStyle::stroke_only(ExplicitColor(0xFF000000U), 1.0),
    VectorTransform::identity(),
  )
  let diags = scene.validate()
  let mut has_nan = false
  for d in diags {
    if d.code == "non_finite_coordinate" {
      has_nan = true
    }
  }
  expect((has_nan && !scene.validate_ok()), "nan rejected")

  let inf = VectorTransform::translate(1.0 / 0.0, 0.0)
  expect(!inf.is_finite(), "inf transform rejected")

  let p1 = VectorPath::new()
  p1.move_to(1.0, 2.0)
  p1.line_to(3.0, 4.0)
  let p2 = VectorPath::new()
  p2.move_to(1.0, 2.0)
  p2.line_to(3.0, 4.0)
  expect(vector_path_key(p1, NonZero) == vector_path_key(p2, NonZero), "key stable")
  expect(vector_path_key(p1, NonZero) != vector_path_key(p2, EvenOdd), "key rule")

  let svg_scene = VectorScene::new(VectorViewport::new(0.0, 0.0, 40.0, 20.0))
  let r = VectorPath::new()
  r.move_to(0.0, 0.0)
  r.line_to(20.0, 0.0)
  r.line_to(20.0, 10.0)
  r.line_to(0.0, 10.0)
  r.close()
  svg_scene.add_shape(
    r,
    VectorStyle::fill_only(ExplicitColor(0xFF3366CCU)),
    VectorTransform::identity(),
  )
  let t = VectorText::new("y=", 24.0, 12.0, 12.0)
  svg_scene.add_text(t, CurrentColor, VectorTransform::identity())
  let out = svg_scene.to_svg(VectorSvgOptions::default())
  expect((out.contains("<svg") && out.contains("viewBox=\"0 0 40 20\"")), "svg header")
  expect(
    (out.contains("<path") && !out.contains("<image") && !out.contains("base64")),
    "vector only",
  )
  expect((out.contains("currentColor") && out.contains("y=")), "text/currentColor")
}
