// High-resolution PNG fallback for report figures when no TeX engine is
// available (or TeX PDF compilation fails). Pure MoonBit rasterizer over the
// parsed ChartDocument plus a minimal PNG (RGB8, stored zlib blocks) encoder.

///|
fn r5_png_abs_d(v : Double) -> Double {
  if v < 0.0 { -v } else { v }
}

///|
fn r5_png_put_px(
  buf : FixedArray[Byte],
  w : Int,
  h : Int,
  x : Int,
  y : Int,
  color : UInt32,
) -> Unit {
  if x < 0 || y < 0 || x >= w || y >= h {
    return
  }
  let i = (y * w + x) * 3
  buf[i] = ((color >> 16) & 0xFFU).to_byte()
  buf[i + 1] = ((color >> 8) & 0xFFU).to_byte()
  buf[i + 2] = (color & 0xFFU).to_byte()
}

///|
fn r5_png_fill_rect(
  buf : FixedArray[Byte],
  w : Int,
  h : Int,
  x0 : Int,
  y0 : Int,
  rw : Int,
  rh : Int,
  color : UInt32,
) -> Unit {
  for y = y0; y < y0 + rh; y = y + 1 {
    for x = x0; x < x0 + rw; x = x + 1 {
      r5_png_put_px(buf, w, h, x, y, color)
    }
  }
}

///|
fn r5_png_draw_line(
  buf : FixedArray[Byte],
  w : Int,
  h : Int,
  x0 : Int,
  y0 : Int,
  x1 : Int,
  y1 : Int,
  thickness : Int,
  color : UInt32,
) -> Unit {
  let dx = x1 - x0
  let dy = y1 - y0
  let steps = if r5_png_abs_d(dx.to_double()) > r5_png_abs_d(dy.to_double()) {
    (if dx < 0 { -dx } else { dx })
  } else {
    (if dy < 0 { -dy } else { dy })
  }
  let n = if steps < 1 { 1 } else { steps }
  let half = (thickness - 1).max(0) / 2
  for i = 0; i <= n; i = i + 1 {
    let t = i.to_double() / n.to_double()
    let x = (x0.to_double() + dx.to_double() * t).round().to_int()
    let y = (y0.to_double() + dy.to_double() * t).round().to_int()
    for oy = -half; oy <= half; oy = oy + 1 {
      for ox = -half; ox <= half; ox = ox + 1 {
        r5_png_put_px(buf, w, h, x + ox, y + oy, color)
      }
    }
  }
}

///|
fn r5_png_draw_dot(
  buf : FixedArray[Byte],
  w : Int,
  h : Int,
  cx : Int,
  cy : Int,
  radius : Int,
  color : UInt32,
) -> Unit {
  let r = radius.max(0)
  for dy = -r; dy <= r; dy = dy + 1 {
    for dx = -r; dx <= r; dx = dx + 1 {
      if dx * dx + dy * dy <= r * r + r / 2 {
        r5_png_put_px(buf, w, h, cx + dx, cy + dy, color)
      }
    }
  }
}

///|
fn r5_png_chart_color(s : @chart_adapter.ChartSeries, idx : Int) -> UInt32 {
  if (s.color >> 24) != 0U && (s.color & 0xFFFFFFU) != 0U {
    s.color
  } else if idx % 4 == 0 {
    0xFF1F6FEBU
  } else if idx % 4 == 1 {
    0xFFD97706U
  } else if idx % 4 == 2 {
    0xFF059669U
  } else {
    0xFF7C3AEDU
  }
}

///|
/// Rasterize a chart document into a 1600x960 RGB buffer as a valid PNG file.
pub fn r5_chart_png_bytes(
  doc : @chart_adapter.ChartDocument,
  domain : @chart_adapter.ChartDomain,
  width : Int,
  height : Int,
) -> Bytes {
  let w = width.max(64)
  let h = height.max(64)
  let buf : FixedArray[Byte] = FixedArray::make(w * h * 3, b'\xff')
  let left = (w / 16).max(40)
  let right = (w / 20).max(24)
  let top = (h / 16).max(28)
  let bottom = (h / 10).max(36)
  let plot_w = (w - left - right).max(10)
  let plot_h = (h - top - bottom).max(10)
  let xmin = if domain.xmin.is_finite() { domain.xmin } else { 0.0 }
  let xmax = if domain.xmax.is_finite() && domain.xmax > domain.xmin {
    domain.xmax
  } else {
    xmin + 1.0
  }
  let ymin = if domain.ymin.is_finite() { domain.ymin } else { 0.0 }
  let ymax = if domain.ymax.is_finite() && domain.ymax > domain.ymin {
    domain.ymax
  } else {
    ymin + 1.0
  }
  let map_x = fn(v : Double) -> Int {
    left + ((v - xmin) / (xmax - xmin) * plot_w.to_double()).round().to_int()
  }
  let map_y = fn(v : Double) -> Int {
    top + ((ymax - v) / (ymax - ymin) * plot_h.to_double()).round().to_int()
  }
  r5_png_fill_rect(buf, w, h, 0, 0, w, h, 0xFFFFFFFFU)
  r5_png_fill_rect(buf, w, h, left, top, plot_w, plot_h, 0xFFFAFCFFU)
  for gi = 1; gi < 5; gi = gi + 1 {
    let gx = left + plot_w * gi / 5
    r5_png_draw_line(buf, w, h, gx, top, gx, top + plot_h, 1, 0xFFE5E7EBU)
    let gy = top + plot_h * gi / 5
    r5_png_draw_line(buf, w, h, left, gy, left + plot_w, gy, 1, 0xFFE5E7EBU)
  }
  r5_png_draw_line(buf, w, h, left, top, left, top + plot_h, 2, 0xFF111827U)
  r5_png_draw_line(
    buf, w, h, left, top + plot_h, left + plot_w, top + plot_h, 2, 0xFF111827U,
  )
  for eb in doc.error_bars {
    if eb.x.is_finite() && eb.y.is_finite() {
      let px = map_x(eb.x)
      let py = map_y(eb.y)
      if eb.y_error.is_finite() && eb.y_error > 0.0 {
        let y1 = map_y(eb.y - eb.y_error)
        let y2 = map_y(eb.y + eb.y_error)
        r5_png_draw_line(buf, w, h, px, y1, px, y2, 1, 0xFF6B7280U)
      }
      if eb.x_error.is_finite() && eb.x_error > 0.0 {
        let x1 = map_x(eb.x - eb.x_error)
        let x2 = map_x(eb.x + eb.x_error)
        r5_png_draw_line(buf, w, h, x1, py, x2, py, 1, 0xFF6B7280U)
      }
    }
  }
  match doc.scatter {
    Some(sc) =>
      if !sc.hidden && doc.chart_kind != "plot" {
        let color = r5_png_chart_color(sc, 4)
        for seg in sc.segments {
          for p in seg.points {
            if p.x.is_finite() && p.y.is_finite() {
              r5_png_draw_dot(buf, w, h, map_x(p.x), map_y(p.y), 4, color)
            }
          }
        }
      }
    None => ()
  }
  let mut ci = 0
  for s in doc.series {
    ci = ci + 1
    if s.hidden || s.state != "ok" {
      continue
    }
    let color = r5_png_chart_color(s, ci - 1)
    for seg in s.segments {
      if seg.points.length() >= 2 {
        let mut prev_x = 0
        let mut prev_y = 0
        let mut have_prev = false
        for p in seg.points {
          if !p.x.is_finite() || !p.y.is_finite() {
            have_prev = false
            continue
          }
          let px = map_x(p.x)
          let py = map_y(p.y)
          if have_prev {
            r5_png_draw_line(buf, w, h, prev_x, prev_y, px, py, 3, color)
          }
          prev_x = px
          prev_y = py
          have_prev = true
        }
      }
    }
  }
  r5_png_encode_rgb(buf, w, h)
}

///|
fn r5_png_crc_table() -> FixedArray[UInt32] {
  let table : FixedArray[UInt32] = FixedArray::make(256, 0U)
  for n = 0; n < 256; n = n + 1 {
    let mut c = n.reinterpret_as_uint()
    for k = 0; k < 8; k = k + 1 {
      if (c & 1U) != 0U {
        c = 0xEDB88320U ^ (c >> 1)
      } else {
        c = c >> 1
      }
    }
    table[n] = c
  }
  table
}

///|
fn r5_png_crc_segment(
  out : FixedArray[Byte],
  start : Int,
  len : Int,
  table : FixedArray[UInt32],
) -> UInt32 {
  let mut crc = 0xFFFFFFFFU
  for i = start; i < start + len; i = i + 1 {
    let b = out[i].to_uint()
    crc = table[((crc ^ b) & 0xFFU).to_int()] ^ (crc >> 8)
  }
  crc ^ 0xFFFFFFFFU
}

///|
fn r5_png_write_u32_be(out : FixedArray[Byte], pos : Int, v : UInt32) -> Unit {
  out[pos] = ((v >> 24) & 0xFFU).to_byte()
  out[pos + 1] = ((v >> 16) & 0xFFU).to_byte()
  out[pos + 2] = ((v >> 8) & 0xFFU).to_byte()
  out[pos + 3] = (v & 0xFFU).to_byte()
}

///|
fn r5_png_encode_rgb(
  pixels : FixedArray[Byte],
  w : Int,
  h : Int,
) -> Bytes {
  let raw_len = h * (1 + w * 3)
  let raw : FixedArray[Byte] = FixedArray::make(raw_len, b'\x00')
  let mut ri = 0
  for y = 0; y < h; y = y + 1 {
    raw[ri] = b'\x00'
    ri = ri + 1
    let row_off = y * w * 3
    for x = 0; x < w * 3; x = x + 1 {
      raw[ri] = pixels[row_off + x]
      ri = ri + 1
    }
  }
  let blocks = (raw_len + 65534) / 65535
  let zlen = 2 + raw_len + blocks * 5 + 4
  let total = 8 + (12 + 13) + (12 + zlen) + 12
  let out : FixedArray[Byte] = FixedArray::make(total, b'\x00')
  let mut p = 0
  out[p] = b'\x89'; p = p + 1
  out[p] = b'P'; p = p + 1
  out[p] = b'N'; p = p + 1
  out[p] = b'G'; p = p + 1
  out[p] = b'\x0D'; p = p + 1
  out[p] = b'\x0A'; p = p + 1
  out[p] = b'\x1A'; p = p + 1
  out[p] = b'\x0A'; p = p + 1
  let table = r5_png_crc_table()
  let ihdr_start = p
  r5_png_write_u32_be(out, p, 13U); p = p + 4
  out[p] = b'I'; p = p + 1
  out[p] = b'H'; p = p + 1
  out[p] = b'D'; p = p + 1
  out[p] = b'R'; p = p + 1
  r5_png_write_u32_be(out, p, w.reinterpret_as_uint()); p = p + 4
  r5_png_write_u32_be(out, p, h.reinterpret_as_uint()); p = p + 4
  out[p] = b'\x08'; p = p + 1
  out[p] = b'\x02'; p = p + 1
  out[p] = b'\x00'; p = p + 1
  out[p] = b'\x00'; p = p + 1
  out[p] = b'\x00'; p = p + 1
  let ihdr_crc = r5_png_crc_segment(out, ihdr_start + 4, 4 + 13, table)
  r5_png_write_u32_be(out, p, ihdr_crc); p = p + 4
  let idat_start = p
  r5_png_write_u32_be(out, p, zlen.reinterpret_as_uint()); p = p + 4
  out[p] = b'I'; p = p + 1
  out[p] = b'D'; p = p + 1
  out[p] = b'A'; p = p + 1
  out[p] = b'T'; p = p + 1
  out[p] = b'\x78'; p = p + 1
  out[p] = b'\x01'; p = p + 1
  let mut adler_a : UInt32 = 1U
  let mut adler_b : UInt32 = 0U
  let mut offset = 0
  while offset < raw_len {
    let chunk = (raw_len - offset).min(65535)
    let last = offset + chunk >= raw_len
    out[p] = if last { b'\x01' } else { b'\x00' }
    p = p + 1
    out[p] = (chunk & 0xFF).to_byte()
    p = p + 1
    out[p] = ((chunk >> 8) & 0xFF).to_byte()
    p = p + 1
    let nlen = chunk ^ 0xFFFF
    out[p] = (nlen & 0xFF).to_byte()
    p = p + 1
    out[p] = ((nlen >> 8) & 0xFF).to_byte()
    p = p + 1
    for i = 0; i < chunk; i = i + 1 {
      let b = raw[offset + i]
      out[p] = b
      p = p + 1
      adler_a = (adler_a + b.to_uint()) % 65521U
      adler_b = (adler_b + adler_a) % 65521U
    }
    offset = offset + chunk
  }
  let adler = (adler_b << 16) | adler_a
  r5_png_write_u32_be(out, p, adler); p = p + 4
  let idat_len = 4 + zlen
  let idat_crc = r5_png_crc_segment(out, idat_start + 4, idat_len, table)
  r5_png_write_u32_be(out, p, idat_crc); p = p + 4
  r5_png_write_u32_be(out, p, 0U); p = p + 4
  out[p] = b'I'; p = p + 1
  out[p] = b'E'; p = p + 1
  out[p] = b'N'; p = p + 1
  out[p] = b'D'; p = p + 1
  let iend_crc = r5_png_crc_segment(out, p - 4, 4, table)
  r5_png_write_u32_be(out, p, iend_crc); p = p + 4
  Bytes::from_array(out[:])
}
