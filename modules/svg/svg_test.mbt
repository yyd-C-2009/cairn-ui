// R4.3 SVG import and VectorView tests: shapes, paths, transforms, clips,
// defs/use, theme currentColor, security rejection and view interactions.

///|
fn svg_expect(cond : Bool, msg : String) -> Unit raise {
  if !cond {
    fail(msg)
  }
}

///|
fn svg_parse_ok(source : String) -> SvgDocument raise {
  match svg_parse(source, SvgLimits::default()) {
    Err(diags) => {
      let sb = StringBuilder()
      for d in diags {
        sb.write_string(d.to_string() + "; ")
      }
      fail("svg parse failed: " + sb.to_string())
    }
    Ok(doc) => doc
  }
}

///|
test "svg basic shapes and cubic bezier path" {
  let source = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\">" +
    "<rect x=\"5\" y=\"5\" width=\"20\" height=\"10\" fill=\"#ff0000\"/>" +
    "<circle cx=\"50\" cy=\"50\" r=\"10\" fill=\"none\" stroke=\"#00ff00\" stroke-width=\"2\"/>" +
    "<ellipse cx=\"70\" cy=\"20\" rx=\"10\" ry=\"5\" fill=\"blue\"/>" +
    "<line x1=\"0\" y1=\"0\" x2=\"10\" y2=\"10\" stroke=\"#000000\"/>" +
    "<polyline points=\"0,0 5,5 10,0\" fill=\"none\" stroke=\"#000000\"/>" +
    "<polygon points=\"20,20 30,20 25,30\" fill=\"#123456\"/>" +
    "<path d=\"M10 80 C 20 60, 40 60, 50 80 S 80 100, 90 80\" fill=\"none\" stroke=\"#ff00ff\"/>" +
    "</svg>"
  let doc = svg_parse_ok(source)
  let flat = doc.scene.flatten(@vg.VectorThemeColors::light())
  let mut shapes = 0
  let mut first_red = false
  for op in flat.ops {
    match op {
      @vg.FlatShape(_, style, _) => {
        shapes = shapes + 1
        if style.fill is Some(0xFFFF0000U) {
          first_red = true
        }
      }
      _ => ()
    }
  }
  svg_expect(shapes == 7, "expected 7 shapes, got " + shapes.to_string())
  svg_expect(first_red, "explicit red retained")
  svg_expect(doc.scene.view_box.w == 100.0 && doc.scene.view_box.h == 100.0, "viewBox")
  svg_expect(doc.scene.validate_ok(), "scene valid")
}

///|
test "svg transforms, nested groups and clipPath" {
  let source = "<svg viewBox=\"0 0 100 100\">" +
    "<defs><clipPath id=\"cp\"><rect x=\"3\" y=\"3\" width=\"4\" height=\"4\"/></clipPath></defs>" +
    "<g transform=\"translate(10,5)\"><g transform=\"scale(2)\">" +
    "<rect x=\"1\" y=\"1\" width=\"2\" height=\"2\" fill=\"#00ff00\"/>" +
    "</g></g>" +
    "<g clip-path=\"url(#cp)\"><rect x=\"0\" y=\"0\" width=\"10\" height=\"10\" fill=\"#0000ff\"/></g>" +
    "</svg>"
  let doc = svg_parse_ok(source)
  let flat = doc.scene.flatten(@vg.VectorThemeColors::light())
  let mut pushes = 0
  let mut pops = 0
  let mut checked_transform = false
  for op in flat.ops {
    match op {
      @vg.FlatPushClip(_, _) => pushes = pushes + 1
      @vg.FlatPopClip => pops = pops + 1
      @vg.FlatShape(_, style, t) =>
        if style.fill is Some(0xFF00FF00U) {
          let p = t.apply_point(1.0, 1.0)
          svg_expect((p.x - 12.0).abs() < 1.0e-9, "nested transform x")
          svg_expect((p.y - 7.0).abs() < 1.0e-9, "nested transform y")
          checked_transform = true
        }
      _ => ()
    }
  }
  svg_expect(checked_transform, "transformed shape not found")
  svg_expect(pushes == 1 && pops == 1, "clip push/pop balanced")
}

///|
test "svg ring with hole, evenodd fill and hit testing" {
  let source = "<svg viewBox=\"0 0 20 20\"><path fill-rule=\"evenodd\" fill=\"#000000\" " +
    "d=\"M0 0 H20 V20 H0 Z M5 5 H15 V15 H5 Z\"/></svg>"
  let doc = svg_parse_ok(source)
  svg_expect(doc.scene.hit_test(2.0, 2.0), "outer ring hit")
  let flat = doc.scene.flatten(@vg.VectorThemeColors::light())
  let mut found_rule = false
  for g in flat.geometries {
    if g.fill_rule is @vg.EvenOdd {
      found_rule = true
    }
  }
  svg_expect(found_rule, "evenodd fill rule retained")
}

///|
test "svg defs/use glyph reuse, math formula and currentColor themes" {
  let source = "<svg viewBox=\"0 0 40 20\">" +
    "<defs><path id=\"glyph-x\" d=\"M0 10 h6 v2 h-6 z\"/></defs>" +
    "<use href=\"#glyph-x\" x=\"2\" y=\"2\" fill=\"currentColor\"/>" +
    "<use href=\"#glyph-x\" x=\"12\" y=\"2\" fill=\"currentColor\"/>" +
    "<text x=\"20\" y=\"16\" font-size=\"10\" fill=\"#00aa00\">y=</text>" +
    "</svg>"
  let doc = svg_parse_ok(source)
  let light = @vg.VectorThemeColors::light().with_current(0xFF1F2937U)
  let dark = @vg.VectorThemeColors::dark().with_current(0xFFE6EDF3U)
  let flat_light = doc.scene.flatten(light)
  let flat_dark = doc.scene.flatten(dark)
  let light_fills : Array[UInt32] = []
  let dark_fills : Array[UInt32] = []
  let mut shape_count = 0
  for op in flat_light.ops {
    match op {
      @vg.FlatShape(_, style, _) => {
        shape_count = shape_count + 1
        match style.fill {
          Some(c) => light_fills.push(c)
          None => ()
        }
      }
      _ => ()
    }
  }
  for op in flat_dark.ops {
    match op {
      @vg.FlatShape(_, style, _) =>
        match style.fill {
          Some(c) => dark_fills.push(c)
          None => ()
        }
      _ => ()
    }
  }
  svg_expect(shape_count == 2, "use glyph reuse shapes")
  svg_expect(light_fills[0] == 0xFF1F2937U, "light currentColor")
  svg_expect(dark_fills[0] == 0xFFE6EDF3U, "dark currentColor")
  let mut text_color = 0U
  for op in flat_dark.ops {
    if op is @vg.FlatText(_, c, _) {
      text_color = c
    }
  }
  svg_expect(text_color == 0xFF00AA00U, "explicit text color kept")
  let exported = doc.scene.to_svg(@vg.VectorSvgOptions::default())
  svg_expect(exported.contains("<svg") && exported.contains("<path"), "export vector")
  svg_expect(!exported.contains("<image") && !exported.contains("base64"), "no raster")
}

///|
test "svg rejects scripts, events, external refs, doctype and cycles" {
  let cases : Array[(String, String)] = [
    ("<svg><script>alert(1)</script></svg>", "unsupported_element"),
    ("<svg onload=\"alert(1)\"><rect width=\"1\" height=\"1\"/></svg>", "event_handler"),
    ("<svg><use href=\"http://example.com/a.svg#x\"/></svg>", "external_reference"),
    ("<!DOCTYPE svg [<!ENTITY x SYSTEM \"file:///etc/passwd\">]><svg/>", "unsupported_doctype"),
    ("<svg><use href=\"#missing\"/></svg>", "missing_use_target"),
    ("<svg><defs><g id=\"a\"><use href=\"#b\"/></g><g id=\"b\"><use href=\"#a\"/></g></defs><use href=\"#a\"/></svg>", "use_cycle"),
    ("<svg><style>rect{fill:red}</style></svg>", "unsupported_element"),
    ("<svg><image href=\"file:///x.png\"/></svg>", "unsupported_element"),
    ("<svg><rect width=\"1\" height=\"1\" clip-path=\"url(http://x)\"/></svg>", "external_reference"),
    ("<svg><rect", "invalid_xml"),
  ]
  for (src, code) in cases {
    match svg_parse(src, SvgLimits::default()) {
      Ok(_) => fail("expected error " + code + " for " + src)
      Err(diags) => {
        let mut found = false
        for d in diags {
          if d.code == code {
            found = true
          }
        }
        svg_expect(found, "missing " + code + " for " + src)
      }
    }
  }
  let limits = { ..SvgLimits::default(), max_bytes: 10 }
  match svg_parse("<svg><rect width=\"1\" height=\"1\"/></svg>", limits) {
    Ok(_) => fail("size limit ignored")
    Err(diags) => svg_expect(diags[0].code == "size_limit", "size limit code")
  }
  let cmd_limits = { ..SvgLimits::default(), max_path_commands: 3 }
  let long_path = "<svg><path d=\"M0 0 L1 1 L2 2 L3 3 L4 4\"/></svg>"
  match svg_parse(long_path, cmd_limits) {
    Ok(_) => fail("path command limit ignored")
    Err(diags) => svg_expect(
      diags[0].code == "path_command_limit",
      "path command limit code",
    )
  }
  let deep = "<svg>" + "<g>".repeat(200) + "<rect width=\"1\" height=\"1\"/>" +
    "</g>".repeat(200) + "</svg>"
  let small_depth = { ..SvgLimits::default(), max_depth: 8 }
  match svg_parse(deep, small_depth) {
    Ok(_) => fail("depth limit ignored")
    Err(diags) => svg_expect(diags[0].code == "depth_limit", "depth limit code")
  }
  match svg_parse("not xml", SvgLimits::default()) {
    Ok(_) => fail("malformed accepted")
    Err(_) => ()
  }
}

///|
test "vector view fit modes, zoom at anchor, pan, reset and draw request" {
  let source = "<svg viewBox=\"0 0 100 50\"><rect width=\"100\" height=\"50\" fill=\"#ff0000\"/></svg>"
  let view = match VectorView::from_svg(source, SvgLimits::default()) {
    Err(_) => fail("view parse failed")
    Ok(v) => v
  }
  view.set_viewport(10.0, 20.0, 200.0, 200.0)
  view.set_fit_mode(FitContain)
  let t = view.transform()
  let p0 = t.apply_point(0.0, 0.0)
  svg_expect((p0.x - 10.0).abs() < 1.0e-9, "contain x")
  svg_expect((p0.y - 70.0).abs() < 1.0e-9, "contain y")
  let p1 = t.apply_point(100.0, 50.0)
  svg_expect((p1.x - 210.0).abs() < 1.0e-9, "contain right")
  svg_expect((p1.y - 170.0).abs() < 1.0e-9, "contain bottom")

  view.set_fit_mode(FitCover)
  let tc = view.transform()
  svg_expect((tc.a - 4.0).abs() < 1.0e-9, "cover scale")

  view.set_fit_mode(FitStretch)
  let ts = view.transform()
  svg_expect((ts.a - 2.0).abs() < 1.0e-9 && (ts.d - 4.0).abs() < 1.0e-9, "stretch")

  view.set_fit_mode(OriginalSize)
  let to = view.transform()
  svg_expect((to.a - 1.0).abs() < 1.0e-9, "original scale")

  view.set_fit_mode(FitContain)
  let anchor_x = 110.0
  let anchor_y = 120.0
  let before = match view.view_to_scene(anchor_x, anchor_y) {
    Some(p) => p
    None => fail("inverse transform failed")
  }
  view.zoom_at(2.0, anchor_x, anchor_y)
  let after = match view.view_to_scene(anchor_x, anchor_y) {
    Some(p) => p
    None => fail("inverse transform failed")
  }
  svg_expect((before.0 - after.0).abs() < 1.0e-6, "zoom anchor x")
  svg_expect((before.1 - after.1).abs() < 1.0e-6, "zoom anchor y")
  svg_expect((view.zoom - 2.0).abs() < 1.0e-9, "zoom value")
  let moved = view.transform().apply_point(0.0, 0.0)
  view.pan(15.0, -5.0)
  let panned = view.transform().apply_point(0.0, 0.0)
  svg_expect((panned.x - moved.x - 15.0).abs() < 1.0e-6, "pan x")
  svg_expect((panned.y - moved.y + 5.0).abs() < 1.0e-4, "pan y")
  view.reset_view()
  svg_expect(view.zoom == 1.0 && view.pan_x == 0.0 && view.pan_y == 0.0, "reset")

  svg_expect(view.hit_test(110.0, 120.0), "vector view hit")
  svg_expect(!view.hit_test(5.0, 5.0), "vector view miss")
  let req = view.draw_request(@vg.VectorThemeColors::light())
  svg_expect(req.clip_rect is Some(_), "draw request clipped to viewport")
  let svg_out = view.to_svg(@vg.VectorSvgOptions::default())
  svg_expect(svg_out.contains("<path"), "view export")
}

///|
test "vector view from_file rejects missing files" {
  match VectorView::from_file("no_such_file_xyz.svg", SvgLimits::default()) {
    Ok(_) => fail("missing file accepted")
    Err(diags) => svg_expect(diags[0].code == "file_read", "file_read diagnostic")
  }
}

///|
test "nested SVG places and clips MathJax delimiter extenders" {
  let doc = svg_parse_ok(
    "<svg viewBox=\"0 0 100 100\"><g transform=\"translate(10,90) scale(1,-1)\"><svg x=\"20\" y=\"10\" width=\"10\" height=\"40\" viewBox=\"0 5 10 40\"><rect x=\"2\" y=\"0\" width=\"5\" height=\"60\"/></svg></g></svg>",
  )
  svg_expect(doc.scene.hit_test(34.0, 41.0), "top joint missing")
  svg_expect(doc.scene.hit_test(34.0, 79.0), "bottom joint missing")
  svg_expect(!doc.scene.hit_test(34.0, 38.0), "extends past top")
  svg_expect(!doc.scene.hit_test(34.0, 82.0), "extends past bottom")
}
