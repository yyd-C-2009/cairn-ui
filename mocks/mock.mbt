///|
pub(all) struct Fake {
  width : Double
}

///|
pub impl @c.Measure for Fake with fn measure(self, s, size, limit) {
  {
    width: (s.length().to_double() * self.width).min(limit),
    height: size,
    baseline: size * 0.8,
    lines: 1,
  }
}

///|
pub impl @c.Renderer for Fake with fn render(_, f) {
  Ok({ seq: f.seq, layout_us: 0L, paint_us: 0L, present_us: 0L, })
}

///|
pub impl @c.Layout for Fake with fn layout(_, node, b) {
  { node, bounds: { x: 0.0, y: 0.0, w: b.min_w, h: b.min_h, }, }
}

///|
pub impl @c.Window for Fake with fn poll(_) {
  None
}

///|
pub impl @c.Window for Fake with fn invalidate(_, _) {
  ()
}

///|
pub fn frame() -> @c.FrameSnapshot {
  let r : @c.Rect = { x: 0.0, y: 0.0, w: 80.0, h: 24.0, }
  {
    seq: 1L,
    scale: 1.0,
    commands: { items: [Fill(r, 0xff336699U)], },
    damage: { rects: [r], },
  }
}

///|
test "frame fixture" {
  assert_eq(frame().commands.items.length(), 1)
}
