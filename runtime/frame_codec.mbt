// Deterministic binary encoding of immutable FrameSnapshot values. Used to
// verify byte-ownership round trips through the native task queue without
// passing any MoonBit GC pointer across threads.

///|
priv suberror FrameDecodeFailure {
  Truncated(String)
  BadMagic
  BadVersion(Int32)
  UnknownOpcode(Int32)
  BadTextLength(Int32)
}

///|
fn push_u8(out : Array[Byte], value : UInt32) -> Unit {
  out.push((value & 0xFFU).to_byte())
}

///|
fn push_u32(out : Array[Byte], value : UInt32) -> Unit {
  push_u8(out, value & 0xFFU)
  push_u8(out, (value >> 8) & 0xFFU)
  push_u8(out, (value >> 16) & 0xFFU)
  push_u8(out, (value >> 24) & 0xFFU)
}

///|
fn push_u64(out : Array[Byte], value : UInt64) -> Unit {
  for b in value.to_le_bytes() {
    out.push(b)
  }
}

///|
fn push_i32(out : Array[Byte], value : Int32) -> Unit {
  push_u32(out, value.reinterpret_as_uint())
}

///|
fn push_i64(out : Array[Byte], value : Int64) -> Unit {
  push_u64(out, value.reinterpret_as_uint64())
}

///|
fn push_f64(out : Array[Byte], value : Double) -> Unit {
  push_u64(out, value.reinterpret_as_uint64())
}

///|
fn push_rect(out : Array[Byte], r : @c.Rect) -> Unit {
  push_f64(out, r.x)
  push_f64(out, r.y)
  push_f64(out, r.w)
  push_f64(out, r.h)
}

///|
fn push_text(out : Array[Byte], text : String) -> Unit {
  let bytes = @utf8.encode(text)
  push_u32(out, bytes.length().reinterpret_as_uint())
  for b in bytes {
    out.push(b)
  }
}

///|
/// Encode a FrameSnapshot (sequence, scale, all draw ops and damage rects)
/// into an owned byte payload. Layout is deterministic and endian-fixed.
pub fn encode_frame_snapshot(frame : @c.FrameSnapshot) -> Bytes {
  let out : Array[Byte] = []
  // Magic "CRNF" and version 1.
  out.push(b'C')
  out.push(b'R')
  out.push(b'N')
  out.push(b'F')
  push_u8(out, 1U)
  push_i64(out, frame.seq)
  push_f64(out, frame.scale)
  push_u32(out, frame.commands.items.length().reinterpret_as_uint())
  for op in frame.commands.items {
    match op {
      @c.DrawOp::Fill(rect, color) => {
        push_u8(out, 1U)
        push_rect(out, rect)
        push_u32(out, color)
      }
      @c.DrawOp::Line(x1, y1, x2, y2, width, color) => {
        push_u8(out, 2U)
        push_f64(out, x1)
        push_f64(out, y1)
        push_f64(out, x2)
        push_f64(out, y2)
        push_f64(out, width)
        push_u32(out, color)
      }
      @c.DrawOp::Text(text, rect, font_size, color) => {
        push_u8(out, 3U)
        push_text(out, text)
        push_rect(out, rect)
        push_f64(out, font_size)
        push_u32(out, color)
      }
      @c.DrawOp::Image(id, rect) => {
        push_u8(out, 4U)
        push_i32(out, id.slot)
        push_i32(out, id.generation)
        push_rect(out, rect)
      }
      @c.DrawOp::PushClip(rect) => {
        push_u8(out, 5U)
        push_rect(out, rect)
      }
      @c.DrawOp::PopClip => push_u8(out, 6U)
      @c.DrawOp::PushOffset(dx, dy) => {
        push_u8(out, 7U)
        push_f64(out, dx)
        push_f64(out, dy)
      }
      @c.DrawOp::PopOffset => push_u8(out, 8U)
    }
  }
  push_u32(out, frame.damage.rects.length().reinterpret_as_uint())
  for rect in frame.damage.rects {
    push_rect(out, rect)
  }
  Bytes::from_array(out[:])
}

///|
priv struct FrameReader {
  data : Array[Byte]
  mut pos : Int32
}

///|
fn FrameReader::new(data : Array[Byte]) -> FrameReader {
  { data, pos: 0 }
}

///|
fn FrameReader::take(self : FrameReader, count : Int32, what : String) -> Array[Byte] raise FrameDecodeFailure {
  if count < 0 || self.pos + count > self.data.length() {
    raise Truncated(what)
  }
  let out : Array[Byte] = []
  for i in 0..<count {
    out.push(self.data[self.pos + i])
  }
  self.pos = self.pos + count
  out
}

///|
fn FrameReader::read_u8(self : FrameReader, what : String) -> UInt32 raise FrameDecodeFailure {
  if self.pos >= self.data.length() {
    raise Truncated(what)
  }
  let b = self.data[self.pos].to_uint()
  self.pos = self.pos + 1
  b
}

///|
fn FrameReader::read_u32(self : FrameReader, what : String) -> UInt32 raise FrameDecodeFailure {
  let bytes = self.take(4, what)
  bytes[0].to_uint() |
  (bytes[1].to_uint() << 8) |
  (bytes[2].to_uint() << 16) |
  (bytes[3].to_uint() << 24)
}

///|
fn FrameReader::read_u64(self : FrameReader, what : String) -> UInt64 raise FrameDecodeFailure {
  let bytes = self.take(8, what)
  let mut v : UInt64 = 0UL
  for i in 0..<8 {
    v = v | (bytes[i].to_uint64() << (8 * i))
  }
  v
}

///|
fn FrameReader::read_i32(self : FrameReader, what : String) -> Int32 raise FrameDecodeFailure {
  self.read_u32(what).reinterpret_as_int()
}

///|
fn FrameReader::read_i64(self : FrameReader, what : String) -> Int64 raise FrameDecodeFailure {
  self.read_u64(what).reinterpret_as_int64()
}

///|
fn FrameReader::read_f64(self : FrameReader, what : String) -> Double raise FrameDecodeFailure {
  self.read_u64(what).reinterpret_as_double()
}

///|
fn FrameReader::read_rect(self : FrameReader, what : String) -> @c.Rect raise FrameDecodeFailure {
  let x = self.read_f64(what)
  let y = self.read_f64(what)
  let w = self.read_f64(what)
  let h = self.read_f64(what)
  { x, y, w, h }
}

///|
fn FrameReader::read_text(self : FrameReader, what : String) -> String raise FrameDecodeFailure {
  let len = self.read_u32(what).reinterpret_as_int()
  if len < 0 {
    raise BadTextLength(len)
  }
  let bytes = Bytes::from_array(self.take(len, what)[:])
  @utf8.decode_lossy(bytes)
}

///|
fn decode_frame_impl(bytes : Bytes) -> @c.FrameSnapshot raise FrameDecodeFailure {
  let reader = FrameReader::new(bytes.to_array())
  let magic = reader.take(4, "magic")
  if magic[0] != b'C' || magic[1] != b'R' || magic[2] != b'N' || magic[3] != b'F' {
    raise BadMagic
  }
  let version = reader.read_u8("version").reinterpret_as_int()
  if version != 1 {
    raise BadVersion(version)
  }
  let seq = reader.read_i64("seq")
  let scale = reader.read_f64("scale")
  let op_count = reader.read_u32("op_count").reinterpret_as_int()
  if op_count < 0 || op_count > 1000000 {
    raise Truncated("op_count")
  }
  let items : Array[@c.DrawOp] = []
  for _ in 0..<op_count {
    let code = reader.read_u8("opcode").reinterpret_as_int()
    match code {
      1 => {
        let rect = reader.read_rect("Fill.rect")
        let color = reader.read_u32("Fill.color")
        items.push(@c.DrawOp::Fill(rect, color))
      }
      2 => {
        let x1 = reader.read_f64("Line.x1")
        let y1 = reader.read_f64("Line.y1")
        let x2 = reader.read_f64("Line.x2")
        let y2 = reader.read_f64("Line.y2")
        let width = reader.read_f64("Line.width")
        let color = reader.read_u32("Line.color")
        items.push(@c.DrawOp::Line(x1, y1, x2, y2, width, color))
      }
      3 => {
        let text = reader.read_text("Text.value")
        let rect = reader.read_rect("Text.rect")
        let font_size = reader.read_f64("Text.size")
        let color = reader.read_u32("Text.color")
        items.push(@c.DrawOp::Text(text, rect, font_size, color))
      }
      4 => {
        let slot = reader.read_i32("Image.slot")
        let generation = reader.read_i32("Image.generation")
        let rect = reader.read_rect("Image.rect")
        items.push(@c.DrawOp::Image({ slot, generation, }, rect))
      }
      5 => {
        let rect = reader.read_rect("PushClip.rect")
        items.push(@c.DrawOp::PushClip(rect))
      }
      6 => items.push(@c.DrawOp::PopClip)
      7 => {
        let dx = reader.read_f64("PushOffset.dx")
        let dy = reader.read_f64("PushOffset.dy")
        items.push(@c.DrawOp::PushOffset(dx, dy))
      }
      8 => items.push(@c.DrawOp::PopOffset)
      other => raise UnknownOpcode(other)
    }
  }
  let damage_count = reader.read_u32("damage_count").reinterpret_as_int()
  if damage_count < 0 || damage_count > 1000000 {
    raise Truncated("damage_count")
  }
  let rects : Array[@c.Rect] = []
  for _ in 0..<damage_count {
    rects.push(reader.read_rect("damage.rect"))
  }
  if reader.pos != reader.data.length() {
    raise Truncated("trailing bytes")
  }
  {
    seq,
    scale,
    commands: { items, },
    damage: { rects, },
  }
}

///|
/// Decode a payload produced by `encode_frame_snapshot`. Truncated input,
/// wrong magic/version, unknown opcodes and trailing bytes return explicit
/// errors instead of partially decoded data.
pub fn decode_frame_snapshot(bytes : Bytes) -> Result[@c.FrameSnapshot, String] {
  let result : Result[@c.FrameSnapshot, String] = try {
    Ok(decode_frame_impl(bytes))
  } catch {
    Truncated(what) => Err("truncated frame at " + what)
    BadMagic => Err("invalid frame magic")
    BadVersion(v) => Err("unsupported frame version " + v.to_string())
    UnknownOpcode(op) => Err("unknown draw op code " + op.to_string())
    BadTextLength(len) => Err("invalid text byte length " + len.to_string())
  }
  result
}
