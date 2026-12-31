// R3.1.1 D04 pure size/overflow tests. No large texture is allocated: all
// arithmetic boundaries are exercised through pure helpers and synthetic
// CanvasReadback structs, and rejected host creates must not touch native
// counters.

///|
fn r311_bytes(len : Int32) -> Bytes {
  let arr : Array[Byte] = []
  for _ in 0..<len {
    arr.push(b'\x00')
  }
  Bytes::from_array(arr[:])
}

///|
test "r31.1 canvas size: checked multiply boundaries 46340/46341 and 65536^2" {
  match @canvas.canvas_checked_mul_positive(46340, 46340) {
    Ok(v) => if v != 2147395600 { fail("46340^2 wrong: " + v.to_string()) }
    Err(e) => fail("46340^2 should fit Int32: " + e)
  }
  match @canvas.canvas_checked_mul_positive(46341, 46341) {
    Ok(v) => fail("46341^2 overflowed but accepted: " + v.to_string())
    Err(_) => ()
  }
  match @canvas.canvas_checked_mul_positive(65536, 65536) {
    Ok(v) => fail("65536^2 overflowed but accepted: " + v.to_string())
    Err(_) => ()
  }
  match @canvas.canvas_checked_mul_positive(65536, 32768) {
    Ok(v) => fail("65536*32768 (2^31) accepted: " + v.to_string())
    Err(_) => ()
  }
  match @canvas.canvas_checked_mul_positive(65536, 32767) {
    Ok(v) => if v != 2147418112 { fail("65536*32767 wrong: " + v.to_string()) }
    Err(e) => fail("65536*32767 should fit Int32: " + e)
  }
  match @canvas.canvas_checked_mul_positive(-1, 46340) {
    Ok(_) => fail("negative lhs accepted")
    Err(_) => ()
  }
  match @canvas.canvas_checked_mul_positive(46340, -1) {
    Ok(_) => fail("negative rhs accepted")
    Err(_) => ()
  }
  match @canvas.canvas_checked_mul_positive(0, 46340) {
    Ok(_) => fail("zero lhs accepted")
    Err(_) => ()
  }
}

///|
test "r31.1 canvas size: packed bytes, device limit and negatives" {
  // Packed width*4*height boundary: 23170^2*4 = 2147395600 fits;
  // 23171^2*4 = 2147580964 overflows Int32.
  match @canvas.canvas_gpu_packed_size_bytes(23170, 23170) {
    Ok(v) => if v != 2147395600 { fail("23170^2*4 wrong: " + v.to_string()) }
    Err(e) => fail("23170^2*4 should fit: " + e)
  }
  match @canvas.canvas_gpu_packed_size_bytes(23171, 23171) {
    Ok(v) => fail("23171^2*4 overflow accepted: " + v.to_string())
    Err(_) => ()
  }
  match @canvas.canvas_gpu_packed_size_bytes(46340, 46340) {
    Ok(v) => fail("46340^2*4 overflow accepted: " + v.to_string())
    Err(_) => ()
  }
  match @canvas.canvas_gpu_packed_size_bytes(46341, 46341) {
    Ok(v) => fail("46341^2*4 overflow accepted: " + v.to_string())
    Err(_) => ()
  }
  match @canvas.canvas_gpu_packed_size_bytes(65536, 65536) {
    Ok(v) => fail("65536^2*4 overflow accepted: " + v.to_string())
    Err(_) => ()
  }
  match @canvas.canvas_gpu_packed_size_bytes(65536, 8192) {
    Ok(v) => fail("65536*8192*4 (2^31) accepted: " + v.to_string())
    Err(_) => ()
  }
  match @canvas.canvas_gpu_packed_size_bytes(65536, 8191) {
    Ok(v) => if v != 2147221504 { fail("65536*8191*4 wrong: " + v.to_string()) }
    Err(e) => fail("65536*8191*4 should fit: " + e)
  }
  match @canvas.canvas_gpu_packed_size_bytes(-3, 2) {
    Ok(_) => fail("negative width packed size accepted")
    Err(_) => ()
  }
  match @canvas.canvas_gpu_packed_size_bytes(3, -2) {
    Ok(_) => fail("negative height packed size accepted")
    Err(_) => ()
  }
  // Host dimensions: positive, device limit 16384, checked row/total bytes.
  if @canvas.CANVAS_GPU_MAX_DIMENSION != 16384 {
    fail("unexpected device max dimension")
  }
  match @canvas.canvas_gpu_validate_dimensions(16384, 16384) {
    Ok(_) => ()
    Err(e) => fail("16384x16384 should pass pure validation: " + e)
  }
  match @canvas.canvas_gpu_validate_dimensions(0, 13) {
    Ok(_) => fail("zero width accepted")
    Err(e) =>
      if !e.contains("positive") {
        fail("zero width error unexpected: " + e)
      }
  }
  match @canvas.canvas_gpu_validate_dimensions(13, -1) {
    Ok(_) => fail("negative height accepted")
    Err(e) =>
      if !e.contains("positive") {
        fail("negative height error unexpected: " + e)
      }
  }
  match @canvas.canvas_gpu_validate_dimensions(16385, 1) {
    Ok(_) => fail("width above device limit accepted")
    Err(e) =>
      if !e.contains("limit") {
        fail("width limit error unexpected: " + e)
      }
  }
  match @canvas.canvas_gpu_validate_dimensions(1, 16385) {
    Ok(_) => fail("height above device limit accepted")
    Err(e) =>
      if !e.contains("limit") {
        fail("height limit error unexpected: " + e)
      }
  }
  match @canvas.canvas_gpu_validate_dimensions(65536, 65536) {
    Ok(_) => fail("65536^2 accepted by host dimensions")
    Err(e) => if !e.contains("limit") { fail("65536^2 error unexpected: " + e) }
  }
  match @canvas.canvas_gpu_validate_dimensions(46341, 46341) {
    Ok(_) => fail("46341^2 accepted by host dimensions")
    Err(_) => ()
  }
}

///|
test "r31.1 canvas readback: geometry rejects short buffer, negatives, overflow and over-limit" {
  // Padded synthetic readback: width 3*4=12 data bytes, RowPitch 20, height 2.
  match @canvas.canvas_gpu_validate_readback(3, 2, 20, 40) {
    Ok(required) =>
      if required != 40 {
        fail("required bytes wrong: " + required.to_string())
      }
    Err(e) => fail("valid padded geometry rejected: " + e)
  }
  match @canvas.canvas_gpu_validate_readback(17, 13, 68, 884) {
    Ok(required) =>
      if required != 884 {
        fail("17x13 required bytes wrong: " + required.to_string())
      }
    Err(e) => fail("valid 17x13 geometry rejected: " + e)
  }
  match @canvas.canvas_gpu_validate_readback(3, 2, 20, 39) {
    Ok(_) => fail("short buffer accepted")
    Err(e) =>
      if !e.contains("short") {
        fail("short buffer error unexpected: " + e)
      }
  }
  match @canvas.canvas_gpu_validate_readback(3, 2, 20, 0) {
    Ok(_) => fail("zero buffer accepted")
    Err(_) => ()
  }
  match @canvas.canvas_gpu_validate_readback(3, 2, 20, -1) {
    Ok(_) => fail("negative buffer length accepted")
    Err(_) => ()
  }
  match @canvas.canvas_gpu_validate_readback(3, 2, 11, 40) {
    Ok(_) => fail("row pitch below width*4 accepted")
    Err(e) =>
      if !e.contains("too small") {
        fail("small row pitch error unexpected: " + e)
      }
  }
  match @canvas.canvas_gpu_validate_readback(3, 2, 0, 40) {
    Ok(_) => fail("zero row pitch accepted")
    Err(_) => ()
  }
  match @canvas.canvas_gpu_validate_readback(3, 2, -20, 40) {
    Ok(_) => fail("negative row pitch accepted")
    Err(_) => ()
  }
  match @canvas.canvas_gpu_validate_readback(-3, 2, 20, 40) {
    Ok(_) => fail("negative width accepted")
    Err(_) => ()
  }
  match @canvas.canvas_gpu_validate_readback(3, -2, 20, 40) {
    Ok(_) => fail("negative height accepted")
    Err(_) => ()
  }
  // Over-limit dimensions are rejected before any byte product.
  match @canvas.canvas_gpu_validate_readback(65536, 65536, 262144, 1024) {
    Ok(_) => fail("65536^2 readback accepted")
    Err(e) =>
      if !e.contains("limit") {
        fail("65536^2 readback error unexpected: " + e)
      }
  }
  match @canvas.canvas_gpu_validate_readback(46340, 46340, 185360, 1024) {
    Ok(_) => fail("46340^2 readback accepted")
    Err(e) =>
      if !e.contains("limit") {
        fail("46340^2 readback error unexpected: " + e)
      }
  }
  // Division upper bound on RowPitch*height: pitch 2147483647 with height
  // 16384 would overflow Int32; must fail via bytes_len/height before multiply.
  match @canvas.canvas_gpu_validate_readback(1, 16384, 2147483647, 2147483647) {
    Ok(_) => fail("overflowing row_pitch*height accepted")
    Err(e) =>
      if !e.contains("short") {
        fail("row_pitch overflow error unexpected: " + e)
      }
  }
  // Exact bound where RowPitch*height reaches near INT32_MAX stays representable.
  match @canvas.canvas_gpu_validate_readback(1, 2, 1073741823, 2147483646) {
    Ok(required) =>
      if required != 2147483646 {
        fail("exact bound required wrong: " + required.to_string())
      }
    Err(e) => fail("exact representable bound rejected: " + e)
  }
  match @canvas.canvas_gpu_validate_readback(1, 2, 1073741824, 2147483647) {
    Ok(_) => fail("one-past bound accepted")
    Err(_) => ()
  }
}

///|
test "r31.1 canvas readback: checked pixel entry vs legacy unchecked offset" {
  let bytes = r311_bytes(40)
  let ok_rb : @canvas.CanvasReadback = {
    width: 3,
    height: 2,
    row_pitch: 20,
    format: @canvas.CanvasGpuFormat::Bgra8,
    bytes,
  }
  match ok_rb.validate() {
    Ok(_) => ()
    Err(e) => fail("valid synthetic readback rejected: " + e)
  }
  match ok_rb.pixel_offset_checked(2, 1) {
    Ok(off) =>
      if off != 28 {
        fail("checked padded offset wrong: " + off.to_string())
      }
    Err(e) => fail("checked padded offset failed: " + e)
  }
  if ok_rb.pixel_offset(2, 1) != 28 {
    fail("legacy padded offset changed")
  }
  // Negative and out-of-bounds pixels fail in the checked entry.
  match ok_rb.pixel_offset_checked(-1, 0) {
    Ok(_) => fail("negative x accepted")
    Err(_) => ()
  }
  match ok_rb.pixel_offset_checked(0, -1) {
    Ok(_) => fail("negative y accepted")
    Err(_) => ()
  }
  match ok_rb.pixel_offset_checked(3, 0) {
    Ok(_) => fail("x==width accepted")
    Err(_) => ()
  }
  match ok_rb.pixel_offset_checked(0, 2) {
    Ok(_) => fail("y==height accepted")
    Err(_) => ()
  }
  // Short buffer: checked validate/pixel_argb/pixel_offset_checked reject,
  // while legacy pixel_offset still computes the raw offset without a buffer
  // check (documented legacy failure behavior).
  let short_rb : @canvas.CanvasReadback = {
    width: 3,
    height: 2,
    row_pitch: 20,
    format: @canvas.CanvasGpuFormat::Rgba8,
    bytes: r311_bytes(39),
  }
  match short_rb.validate() {
    Ok(_) => fail("short readback validated")
    Err(_) => ()
  }
  match short_rb.pixel_argb(0, 0) {
    Ok(_) => fail("short readback decode accepted")
    Err(_) => ()
  }
  match short_rb.pixel_offset_checked(2, 1) {
    Ok(_) => fail("short readback checked offset accepted")
    Err(_) => ()
  }
  if short_rb.pixel_offset(2, 1) != 28 {
    fail("legacy pixel_offset unexpectedly validates buffer")
  }
  // Over-limit/overflowing geometry constructed synthetically with a tiny
  // buffer is rejected without allocation.
  let huge_rb : @canvas.CanvasReadback = {
    width: 65536,
    height: 65536,
    row_pitch: 262144,
    format: @canvas.CanvasGpuFormat::Bgra8,
    bytes: r311_bytes(16),
  }
  match huge_rb.validate() {
    Ok(_) => fail("huge synthetic readback validated")
    Err(_) => ()
  }
  match huge_rb.pixel_offset_checked(1, 1) {
    Ok(_) => fail("huge synthetic readback checked offset accepted")
    Err(_) => ()
  }
  let neg_rb : @canvas.CanvasReadback = {
    width: -3,
    height: 2,
    row_pitch: 20,
    format: @canvas.CanvasGpuFormat::Bgra8,
    bytes: r311_bytes(40),
  }
  match neg_rb.validate() {
    Ok(_) => fail("negative width readback validated")
    Err(_) => ()
  }
  let neg_pitch_rb : @canvas.CanvasReadback = {
    width: 3,
    height: 2,
    row_pitch: -20,
    format: @canvas.CanvasGpuFormat::Bgra8,
    bytes: r311_bytes(40),
  }
  match neg_pitch_rb.validate() {
    Ok(_) => fail("negative pitch readback validated")
    Err(_) => ()
  }
}

///|
test "r31.1 canvas gpu: over-limit create rejected before native allocation" {
  let live_hosts0 = @canvas.canvas_native_live_hosts()
  let live_devices0 = @canvas.canvas_native_live_devices()
  let live_textures0 = @canvas.canvas_native_live_textures()
  let live_buffers0 = @canvas.canvas_native_live_buffers()
  let created_tex0 = @canvas.canvas_native_created_textures()
  let destroyed_tex0 = @canvas.canvas_native_destroyed_textures()
  let created_buf0 = @canvas.canvas_native_created_buffers()
  let destroyed_buf0 = @canvas.canvas_native_destroyed_buffers()
  let cases : Array[(Int32, Int32)] = [
    (65536, 65536),
    (46341, 46341),
    (16385, 1),
    (1, 16385),
  ]
  for c in cases {
    let (w, h) = c
    match
      @canvas.CanvasGpuHost::create(
        @canvas.CanvasGpuKind::Hardware,
        w,
        h,
        @canvas.CanvasGpuFormat::Bgra8,
      ) {
      Ok(host) => {
        host.close()
        fail("over-limit host accepted: " + w.to_string() + "x" + h.to_string())
      }
      Err(e) =>
        if !e.contains("limit") {
          fail(
            "over-limit create error unexpected for " +
            w.to_string() +
            "x" +
            h.to_string() +
            ": " +
            e,
          )
        }
    }
  }
  if @canvas.canvas_native_live_hosts() != live_hosts0 ||
    @canvas.canvas_native_live_devices() != live_devices0 ||
    @canvas.canvas_native_live_textures() != live_textures0 ||
    @canvas.canvas_native_live_buffers() != live_buffers0 ||
    @canvas.canvas_native_created_textures() != created_tex0 ||
    @canvas.canvas_native_destroyed_textures() != destroyed_tex0 ||
    @canvas.canvas_native_created_buffers() != created_buf0 ||
    @canvas.canvas_native_destroyed_buffers() != destroyed_buf0 {
    fail("over-limit create touched native allocation counters")
  }
}
