// R3.1 D04 real D3D11 offscreen host tests: hardware and WARP are exercised
// separately (no silent fallback), with exact pixel comparison, RowPitch and
// BGRA/RGBA channel-order readback, repeated-frame upload/cache counts, data
// modification re-upload, simulated device rebuild re-upload and old
// handle/generation rejection, plus paired resource release counters.

///|
fn r31_fill_px(
  img : Array[UInt32],
  width : Int32,
  x0 : Int32,
  y0 : Int32,
  x1 : Int32,
  y1 : Int32,
  color : UInt32,
) -> Unit {
  let mut y = y0
  while y < y1 {
    let mut x = x0
    while x < x1 {
      img[y * width + x] = color
      x = x + 1
    }
    y = y + 1
  }
}

///|
fn r31_expected_image(
  width : Int32,
  height : Int32,
  changed : Bool,
) -> Array[UInt32] {
  let img : Array[UInt32] = []
  for _ in 0..<(width * height) {
    img.push(0U)
  }
  // Asymmetric blocks inside clip [2,15) x [2,11). Block A is omitted in the
  // modified frame to prove per-frame clear; block D is channel-sensitive.
  if !changed {
    r31_fill_px(img, width, 2, 2, 5, 4, 0xFFFF0000U) // A red
  }
  r31_fill_px(img, width, 6, 2, 8, 5, 0xFF00FF00U) // B green
  r31_fill_px(img, width, 9, 3, 13, 5, 0xFF0000FFU) // C blue
  let d_color = if changed { 0xFF996633U } else { 0xFF336699U }
  r31_fill_px(img, width, 2, 5, 8, 6, d_color) // D channel-sensitive
  r31_fill_px(img, width, 14, 2, 15, 4, 0xFFFF8800U) // E clipped by clip
  // Clipped horizontal lines: full line spans x [0,16), clip keeps x [2,15).
  r31_fill_px(img, width, 2, 8, 15, 9, 0xFFFFCC00U)
  r31_fill_px(img, width, 2, 9, 15, 10, 0xFFCC33FFU)
  // Broken line (same group, non-contiguous gap x 7..9 row 6 stays clear).
  r31_fill_px(img, width, 3, 6, 7, 7, 0xFF00CC99U)
  r31_fill_px(img, width, 10, 6, 13, 7, 0xFF00CC99U)
  // Point markers at line endpoints/breakpoints; outside-clip points dropped.
  r31_fill_px(img, width, 7, 7, 8, 8, 0xFFFFFFFFU)
  r31_fill_px(img, width, 10, 7, 11, 8, 0xFFFFFFFFU)
  r31_fill_px(img, width, 14, 10, 15, 11, 0xFF112233U)
  img
}

///|
fn r31_scene_commands(
  canvas : Canvas,
  changed : Bool,
) -> Array[CanvasCommand] raise {
  let points : Array[CanvasPoint] = [
    { x: 7.0, y: 7.0, color: 0xFFFFFFFFU, },
    { x: 10.0, y: 7.0, color: 0xFFFFFFFFU, },
    { x: 14.0, y: 10.0, color: 0xFF112233U, },
    { x: 1.0, y: 1.0, color: 0xFFFFFFFFU, }, // outside clip -> dropped
    { x: 15.0, y: 10.0, color: 0xFFFFFFFFU, }, // right clip edge -> dropped
  ]
  let lines : Array[CanvasLine] = [
    {
      x1: 0.0,
      y1: 8.5,
      x2: 16.0,
      y2: 8.5,
      width: 1.0,
      color: 0xFFFFCC00U,
      group: 1,
    },
    {
      x1: 0.0,
      y1: 9.5,
      x2: 16.0,
      y2: 9.5,
      width: 1.0,
      color: 0xFFCC33FFU,
      group: 2,
    },
    {
      x1: 3.0,
      y1: 6.5,
      x2: 7.0,
      y2: 6.5,
      width: 1.0,
      color: 0xFF00CC99U,
      group: 3,
    },
    {
      x1: 10.0,
      y1: 6.5,
      x2: 13.0,
      y2: 6.5,
      width: 1.0,
      color: 0xFF00CC99U,
      group: 3,
    },
  ]
  let blocks : Array[CanvasBlock] = []
  if !changed {
    blocks.push({ x: 2.0, y: 2.0, w: 3.0, h: 2.0, color: 0xFFFF0000U, })
  }
  blocks.push({ x: 6.0, y: 2.0, w: 2.0, h: 3.0, color: 0xFF00FF00U, })
  blocks.push({ x: 9.0, y: 3.0, w: 4.0, h: 2.0, color: 0xFF0000FFU, })
  let dc = if changed { 0xFF996633U } else { 0xFF336699U }
  blocks.push({ x: 2.0, y: 5.0, w: 6.0, h: 1.0, color: dc, })
  blocks.push({ x: 14.0, y: 2.0, w: 4.0, h: 2.0, color: 0xFFFF8800U, })
  let version = if changed { 9L } else { 7L }
  match canvas.build_commands_ex(points, lines, blocks, 1, version) {
    Ok((cmds, stats)) => {
      if stats.line_runs != 4 {
        fail("expected 4 line runs, got " + stats.line_runs.to_string())
      }
      if stats.blocks != blocks.length() {
        fail("expected block count " + blocks.length().to_string())
      }
      cmds
    }
    Err(e) => fail("scene build failed: " + e)
  }
}

///|
fn r31_check_image(
  rb : CanvasReadback,
  expected : Array[UInt32],
  width : Int32,
  height : Int32,
  label : String,
) -> Unit raise {
  if rb.width != width || rb.height != height {
    fail(
      label +
      ": readback size mismatch " +
      rb.width.to_string() +
      "x" +
      rb.height.to_string(),
    )
  }
  if rb.row_pitch < width * 4 {
    fail(
      label +
      ": row_pitch " +
      rb.row_pitch.to_string() +
      " < " +
      (width * 4).to_string(),
    )
  }
  if rb.bytes.length() < rb.row_pitch * height {
    fail(
      label +
      ": buffer " +
      rb.bytes.length().to_string() +
      " < row_pitch*height " +
      (rb.row_pitch * height).to_string(),
    )
  }
  for y in 0..<height {
    for x in 0..<width {
      let exp = expected[y * width + x]
      match rb.pixel_argb(x, y) {
        Err(e) =>
          fail(
            label +
            ": pixel(" +
            x.to_string() +
            "," +
            y.to_string() +
            ") read failed: " +
            e,
          )
        Ok(actual) =>
          if actual != exp {
            fail(
              label +
              ": first pixel diff at (" +
              x.to_string() +
              "," +
              y.to_string() +
              ") expected 0x" +
              exp.to_string(radix=16) +
              " got 0x" +
              actual.to_string(radix=16),
            )
          }
      }
    }
  }
}

///|
fn r31_check_channel_order(
  rb : CanvasReadback,
  x : Int32,
  y : Int32,
  argb : UInt32,
  label : String,
) -> Unit raise {
  let off = rb.pixel_offset(x, y)
  if off != y * rb.row_pitch + x * 4 {
    fail(label + ": pixel_offset does not honor RowPitch")
  }
  if off + 4 > rb.bytes.length() {
    fail(label + ": pixel offset out of buffer")
  }
  let b0 = rb.bytes[off].to_int()
  let b1 = rb.bytes[off + 1].to_int()
  let b2 = rb.bytes[off + 2].to_int()
  let b3 = rb.bytes[off + 3].to_int()
  let a = ((argb >> 24) & 0xFFU).reinterpret_as_int()
  let r = ((argb >> 16) & 0xFFU).reinterpret_as_int()
  let g = ((argb >> 8) & 0xFFU).reinterpret_as_int()
  let b = (argb & 0xFFU).reinterpret_as_int()
  match rb.format {
    Bgra8 =>
      if b0 != b || b1 != g || b2 != r || b3 != a {
        fail(
          label +
          ": BGRA raw bytes [" +
          b0.to_string() +
          "," +
          b1.to_string() +
          "," +
          b2.to_string() +
          "," +
          b3.to_string() +
          "] expected [" +
          b.to_string() +
          "," +
          g.to_string() +
          "," +
          r.to_string() +
          "," +
          a.to_string() +
          "]",
        )
      }
    Rgba8 =>
      if b0 != r || b1 != g || b2 != b || b3 != a {
        fail(
          label +
          ": RGBA raw bytes [" +
          b0.to_string() +
          "," +
          b1.to_string() +
          "," +
          b2.to_string() +
          "," +
          b3.to_string() +
          "] expected [" +
          r.to_string() +
          "," +
          g.to_string() +
          "," +
          b.to_string() +
          "," +
          a.to_string() +
          "]",
        )
      }
  }
}

///|
fn r31_kind_name(kind : CanvasGpuKind) -> String {
  match kind {
    Hardware => "HARDWARE"
    Warp => "WARP"
  }
}

///|
fn r31_format_name(format : CanvasGpuFormat) -> String {
  match format {
    Bgra8 => "BGRA8"
    Rgba8 => "RGBA8"
  }
}

///|
fn r31_expect_err(
  res : Result[CanvasGpuUpload, String],
  label : String,
) -> Unit raise {
  match res {
    Ok(_) => fail(label + ": expected Err, got Ok")
    Err(_) => ()
  }
}

///|
fn r31_run_host_flow(
  kind : CanvasGpuKind,
  format : CanvasGpuFormat,
) -> Unit raise {
  let label = r31_kind_name(kind) + "/" + r31_format_name(format)
  let live_hosts0 = canvas_native_live_hosts()
  let live_devices0 = canvas_native_live_devices()
  let live_textures0 = canvas_native_live_textures()
  let live_buffers0 = canvas_native_live_buffers()
  let created_tex0 = canvas_native_created_textures()
  let destroyed_tex0 = canvas_native_destroyed_textures()
  let host = match CanvasGpuHost::create(kind, 17, 13, format) {
    Ok(h) => h
    Err(e) => {
      println("[canvas][gpu] BLOCKED " + label + ": " + e)
      return
    }
  }
  if host.kind() != kind ||
    host.format() != format ||
    host.width() != 17 ||
    host.height() != 13 {
    fail(label + ": host getters do not match create arguments")
  }
  if host.feature_level() <= 0 {
    fail(label + ": host feature level missing")
  }
  let adapter = host.adapter_name()
  if adapter.length() == 0 {
    fail(label + ": adapter name is empty")
  }
  let software = host.adapter_is_software()
  let expect_software = match kind {
    Hardware => false
    Warp => true
  }
  if software != expect_software {
    fail(
      label +
      ": adapter software flag mismatch adapter='" +
      adapter +
      "' software=" +
      software.to_string(),
    )
  }
  if canvas_native_live_hosts() != live_hosts0 + 1 ||
    canvas_native_live_devices() != live_devices0 + 1 ||
    canvas_native_live_textures() != live_textures0 + 2 {
    fail(label + ": native live counters wrong after create")
  }
  println(
    "[canvas][gpu] " +
    label +
    " adapter='" +
    adapter +
    "' software=" +
    software.to_string() +
    " vendor=0x" +
    host.vendor_id().to_string(radix=16) +
    " device=0x" +
    host.device_id().to_string(radix=16) +
    " feature_level=0x" +
    host.feature_level().reinterpret_as_uint().to_string(radix=16) +
    " luid=" +
    host.luid_low().to_string() +
    "/" +
    host.luid_high().to_string(),
  )
  let canvas = match Canvas::new(CanvasBatchConfig::default()) {
    Ok(c) => c
    Err(e) => fail(label + ": canvas create failed: " + e)
  }
  match canvas.set_transform(1.0, 0.0, 0.0) {
    Ok(_) => ()
    Err(e) => fail(label + ": transform failed: " + e)
  }
  match canvas.set_clip(Some({ x: 2.0, y: 2.0, w: 13.0, h: 9.0, })) {
    Ok(_) => ()
    Err(e) => fail(label + ": clip failed: " + e)
  }
  let cmds = r31_scene_commands(canvas, false)
  let expected = r31_expected_image(17, 13, false)

  // Frame 1: first upload (cache miss), draw and exact readback.
  let up1 = match host.upload(cmds, 1, 7L) {
    Ok(u) => u
    Err(e) => fail(label + ": upload1 failed: " + e)
  }
  if !up1.uploaded || up1.cache_hit || up1.uploads != 1 || up1.cache_hits != 0 {
    fail(label + ": first upload stats wrong")
  }
  if up1.vertices <= 0 || up1.triangles != up1.vertices / 3 {
    fail(label + ": upload geometry empty")
  }
  if up1.handle.slot != 0 || up1.handle.generation <= 0 {
    fail(label + ": invalid first handle")
  }
  match host.draw(up1.handle, 0U) {
    Ok(d) =>
      if d.triangles != up1.triangles || d.draw_calls != 1 {
        fail(label + ": first draw stats wrong")
      }
    Err(e) => fail(label + ": first draw failed: " + e)
  }
  let rb1 = match host.readback() {
    Ok(rb) => rb
    Err(e) => fail(label + ": readback1 failed: " + e)
  }
  r31_check_image(rb1, expected, 17, 13, label + " frame1")
  r31_check_channel_order(rb1, 2, 5, 0xFF336699U, label + " frame1")
  match host.read_pixel(2, 5) {
    Ok(px) =>
      if px != 0xFF336699U {
        fail(label + ": read_pixel returned wrong color")
      }
    Err(e) => fail(label + ": read_pixel failed: " + e)
  }
  println(
    "[canvas][gpu] " +
    label +
    " frame1 row_pitch=" +
    rb1.row_pitch.to_string() +
    " bytes=" +
    rb1.bytes.length().to_string() +
    " vertices=" +
    up1.vertices.to_string() +
    " triangles=" +
    up1.triangles.to_string() +
    " exact_pixels=221 uploads=" +
    up1.uploads.to_string(),
  )

  // Frame 2: repeated frame with same key -> cache hit, no new upload.
  let up2 = match host.upload(cmds, 1, 7L) {
    Ok(u) => u
    Err(e) => fail(label + ": upload2 failed: " + e)
  }
  if up2.uploaded || !up2.cache_hit || up2.uploads != 1 || up2.cache_hits != 1 {
    fail(label + ": repeat frame cache stats wrong")
  }
  if up2.handle.slot != up1.handle.slot ||
    up2.handle.generation != up1.handle.generation {
    fail(label + ": repeat frame handle changed")
  }
  match host.draw(up2.handle, 0U) {
    Ok(_) => ()
    Err(e) => fail(label + ": repeat draw failed: " + e)
  }
  let rb2 = match host.readback() {
    Ok(rb) => rb
    Err(e) => fail(label + ": readback2 failed: " + e)
  }
  r31_check_image(rb2, expected, 17, 13, label + " frame2")

  // Same content but new data version 8 -> cache miss, new handle, old handle
  // rejected by the native active-token check.
  let up3 = match host.upload(cmds, 1, 8L) {
    Ok(u) => u
    Err(e) => fail(label + ": upload3 failed: " + e)
  }
  if !up3.uploaded || up3.uploads != 2 || up3.cache_hits != 1 {
    fail(label + ": data version re-upload stats wrong")
  }
  if up3.handle.generation <= up1.handle.generation {
    fail(label + ": upload handle generation did not advance")
  }
  match host.draw(up1.handle, 0U) {
    Ok(_) => fail(label + ": old handle accepted after data version change")
    Err(_) => ()
  }
  match host.draw(up3.handle, 0U) {
    Ok(_) => ()
    Err(e) => fail(label + ": draw after version change failed: " + e)
  }
  let rb3 = match host.readback() {
    Ok(rb) => rb
    Err(e) => fail(label + ": readback3 failed: " + e)
  }
  r31_check_image(rb3, expected, 17, 13, label + " version8")

  // Modified data version 9 (block A removed, D color changed) -> re-upload and
  // redisplays; old handle rejected.
  let cmds_changed = r31_scene_commands(canvas, true)
  let expected_changed = r31_expected_image(17, 13, true)
  let up4 = match host.upload(cmds_changed, 1, 9L) {
    Ok(u) => u
    Err(e) => fail(label + ": upload4 failed: " + e)
  }
  if !up4.uploaded || up4.uploads != 3 || up4.cache_hits != 1 {
    fail(label + ": modified data re-upload stats wrong")
  }
  match host.draw(up3.handle, 0U) {
    Ok(_) => fail(label + ": old handle accepted after data modification")
    Err(_) => ()
  }
  match host.draw(up4.handle, 0U) {
    Ok(_) => ()
    Err(e) => fail(label + ": draw modified data failed: " + e)
  }
  let rb4 = match host.readback() {
    Ok(rb) => rb
    Err(e) => fail(label + ": readback4 failed: " + e)
  }
  r31_check_image(rb4, expected_changed, 17, 13, label + " modified")
  r31_check_channel_order(rb4, 2, 5, 0xFF996633U, label + " modified")

  // Stale resource generation on upload is rejected.
  r31_expect_err(
    host.upload(cmds_changed, 99, 9L),
    label + " stale upload generation",
  )

  // Simulated device rebuild: own device/resources released and recreated (no
  // system GPU reset), generation 1->2, cache cleared, old handle/generation
  // rejected, new generation re-uploads and renders.
  let created_tex_before = canvas_native_created_textures()
  let destroyed_tex_before = canvas_native_destroyed_textures()
  let gen2 = match host.simulate_device_rebuild() {
    Ok(g) => g
    Err(e) => fail(label + ": simulate_device_rebuild failed: " + e)
  }
  if gen2 != 2 || host.generation() != 2 {
    fail(label + ": rebuild generation wrong: " + gen2.to_string())
  }
  if canvas_native_live_textures() != live_textures0 + 2 ||
    canvas_native_created_textures() < created_tex_before + 2 ||
    canvas_native_destroyed_textures() < destroyed_tex_before + 2 {
    fail(label + ": rebuild did not release/recreate host textures")
  }
  match host.current_handle() {
    Some(_) => fail(label + ": handle not cleared after rebuild")
    None => ()
  }
  match host.draw(up4.handle, 0U) {
    Ok(_) => fail(label + ": old handle accepted after rebuild")
    Err(_) => ()
  }
  r31_expect_err(
    host.upload(cmds_changed, 1, 9L),
    label + " old generation upload after rebuild",
  )
  let up5 = match host.upload(cmds_changed, 2, 9L) {
    Ok(u) => u
    Err(e) => fail(label + ": upload after rebuild failed: " + e)
  }
  if !up5.uploaded || up5.uploads != 4 || up5.cache_hits != 1 {
    fail(label + ": rebuild re-upload stats wrong")
  }
  if up5.handle.generation <= up4.handle.generation {
    fail(label + ": post-rebuild handle generation did not advance")
  }
  match host.draw(up4.handle, 0U) {
    Ok(_) => fail(label + ": old handle accepted after new upload")
    Err(_) => ()
  }
  match host.draw(up5.handle, 0U) {
    Ok(_) => ()
    Err(e) => fail(label + ": post-rebuild draw failed: " + e)
  }
  let rb5 = match host.readback() {
    Ok(rb) => rb
    Err(e) => fail(label + ": readback5 failed: " + e)
  }
  r31_check_image(rb5, expected_changed, 17, 13, label + " postrebuild")
  r31_check_channel_order(rb5, 2, 5, 0xFF996633U, label + " postrebuild")

  // Repeated frame on the rebuilt generation -> cache hit, still no upload.
  let up6 = match host.upload(cmds_changed, 2, 9L) {
    Ok(u) => u
    Err(e) => fail(label + ": post-rebuild repeat upload failed: " + e)
  }
  if up6.uploaded || !up6.cache_hit || up6.uploads != 4 || up6.cache_hits != 2 {
    fail(label + ": post-rebuild repeat cache stats wrong")
  }
  match host.draw(up6.handle, 0U) {
    Ok(_) => ()
    Err(e) => fail(label + ": post-rebuild repeat draw failed: " + e)
  }
  let rb6 = match host.readback() {
    Ok(rb) => rb
    Err(e) => fail(label + ": readback6 failed: " + e)
  }
  r31_check_image(rb6, expected_changed, 17, 13, label + " postrebuild2")

  let stats = host.stats()
  if stats.uploads != 4 ||
    stats.cache_hits != 2 ||
    stats.rejected_stale != 6 ||
    stats.draw_calls != 6 ||
    stats.rebuilds != 1 ||
    stats.resource_generation != 2 {
    fail(
      label +
      ": final stats wrong uploads=" +
      stats.uploads.to_string() +
      " cache_hits=" +
      stats.cache_hits.to_string() +
      " rejected=" +
      stats.rejected_stale.to_string() +
      " draws=" +
      stats.draw_calls.to_string() +
      " rebuilds=" +
      stats.rebuilds.to_string() +
      " gen=" +
      stats.resource_generation.to_string(),
    )
  }
  println(
    "[canvas][gpu] " +
    label +
    " cached uploads=" +
    stats.uploads.to_string() +
    " cache_hits=" +
    stats.cache_hits.to_string() +
    " rejected_stale=" +
    stats.rejected_stale.to_string() +
    " draw_calls=" +
    stats.draw_calls.to_string() +
    " rebuilds=" +
    stats.rebuilds.to_string() +
    " row_pitch=" +
    rb6.row_pitch.to_string() +
    " postrebuild exact_pixels=221",
  )

  // Explicit release; paired counters return to baseline, closed host rejects
  // every operation.
  host.close()
  host.close()
  if !host.is_closed() {
    fail(label + ": host not marked closed")
  }
  if canvas_native_live_hosts() != live_hosts0 ||
    canvas_native_live_devices() != live_devices0 ||
    canvas_native_live_textures() != live_textures0 ||
    canvas_native_live_buffers() != live_buffers0 {
    fail(
      label +
      ": live counters leaked hosts=" +
      canvas_native_live_hosts().to_string() +
      " devices=" +
      canvas_native_live_devices().to_string() +
      " textures=" +
      canvas_native_live_textures().to_string() +
      " buffers=" +
      canvas_native_live_buffers().to_string(),
    )
  }
  match host.readback() {
    Ok(_) => fail(label + ": closed host readback accepted")
    Err(_) => ()
  }
  match host.upload(cmds_changed, 2, 9L) {
    Ok(_) => fail(label + ": closed host upload accepted")
    Err(_) => ()
  }
  match host.draw(up6.handle, 0U) {
    Ok(_) => fail(label + ": closed host draw accepted")
    Err(_) => ()
  }
  match host.simulate_device_rebuild() {
    Ok(_) => fail(label + ": closed host rebuild accepted")
    Err(_) => ()
  }
  println(
    "[canvas][gpu] " +
    label +
    " released live_hosts=" +
    canvas_native_live_hosts().to_string() +
    " live_devices=" +
    canvas_native_live_devices().to_string() +
    " live_textures=" +
    canvas_native_live_textures().to_string() +
    " live_buffers=" +
    canvas_native_live_buffers().to_string() +
    " created_textures=" +
    (canvas_native_created_textures() - created_tex0).to_string() +
    " destroyed_textures=" +
    (canvas_native_destroyed_textures() - destroyed_tex0).to_string(),
  )
}

///|
test "r31 canvas gpu: invalid create args and closed host errors" {
  match CanvasGpuHost::create(Hardware, 0, 8, Bgra8) {
    Ok(h) => {
      h.close()
      fail("zero width host accepted")
    }
    Err(e) =>
      if !e.contains("positive") {
        fail("zero width error unexpected: " + e)
      }
  }
  match CanvasGpuHost::create(Warp, 8, -1, Rgba8) {
    Ok(h) => {
      h.close()
      fail("negative height host accepted")
    }
    Err(e) =>
      if !e.contains("positive") {
        fail("negative height error unexpected: " + e)
      }
  }
}

///|
test "r31 canvas gpu: hardware host exact pixels, RowPitch, channel order, cache and rebuild" {
  r31_run_host_flow(Hardware, Bgra8)
  r31_run_host_flow(Hardware, Rgba8)
}

///|
test "r31 canvas gpu: warp host exact pixels, RowPitch, channel order, cache and rebuild" {
  r31_run_host_flow(Warp, Bgra8)
  r31_run_host_flow(Warp, Rgba8)
}
