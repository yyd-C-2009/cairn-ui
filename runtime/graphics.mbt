// Graphics stack composition: window-owned DXGI device + swapchain, Direct2D
// renderer targeting the swapchain back buffer, DirectWrite measure engine,
// and a device-bound texture pool. All GPU resources are created, used and
// released on the single owner thread (the UI/main thread here).

///|
pub(all) struct PresentResult {
  elapsed_us : Int64
  occluded : Bool
}

///|
fn texture_error_to_string(e : @texture_pool.TextureError) -> String {
  match e {
    @texture_pool.TextureError::InvalidConfiguration(s) =>
      "invalid configuration: " + s
    @texture_pool.TextureError::InvalidDescriptor(s) =>
      "invalid descriptor: " + s
    @texture_pool.TextureError::InvalidHandle(id) =>
      "invalid texture handle (slot=\{id.slot}, generation=\{id.generation})"
    @texture_pool.TextureError::NotPinned(id) =>
      "texture not pinned (slot=\{id.slot}, generation=\{id.generation})"
    @texture_pool.TextureError::ResourceInUse(id) =>
      "texture in use (slot=\{id.slot}, generation=\{id.generation})"
    @texture_pool.TextureError::BudgetExceeded(needed, budget) =>
      "budget exceeded: needed=\{needed} budget=\{budget}"
    @texture_pool.TextureError::SlotLimitExceeded(max_slots) =>
      "slot limit exceeded: \{max_slots}"
    @texture_pool.TextureError::ResourcesInUse(count) =>
      "resources in use: \{count}"
    @texture_pool.TextureError::GenerationExhausted(slot) =>
      "generation exhausted at slot \{slot}"
    @texture_pool.TextureError::DeviceError(err) => err.to_string()
    @texture_pool.TextureError::PoolClosed => "texture pool is closed"
  }
}

///|
/// Scan counters for image-resource collection. `dedup_queries` counts one
/// hash-key query per Image op and `key_insertions` counts one per distinct
/// (slot, generation) id, so both grow linearly with the command list.
priv struct ImageIdScanStats {
  mut commands_scanned : Int32
  mut image_ops : Int32
  mut dedup_queries : Int32
  mut key_insertions : Int32
}

///|
/// Collect image ResourceIds in first-appearance order in O(commands).
/// The hash key is the full (slot, generation) pair, so a slot reused with a
/// new generation is kept as a distinct resource instead of being merged.
fn collect_image_ids_with_stats(
  commands : @c.DisplayList,
) -> (Array[@c.ResourceId], ImageIdScanStats) {
  let ids : Array[@c.ResourceId] = []
  let seen : Map[(Int32, Int32), Unit] = Map([])
  let stats : ImageIdScanStats = {
    commands_scanned: 0,
    image_ops: 0,
    dedup_queries: 0,
    key_insertions: 0,
  }
  for op in commands.items {
    stats.commands_scanned = stats.commands_scanned + 1
    match op {
      Image(id, _) => {
        stats.image_ops = stats.image_ops + 1
        let key = (id.slot, id.generation)
        stats.dedup_queries = stats.dedup_queries + 1
        if !seen.contains(key) {
          seen.set(key, ())
          stats.key_insertions = stats.key_insertions + 1
          ids.push(id)
        }
      }
      _ => ()
    }
  }
  (ids, stats)
}

///|
fn collect_image_ids(commands : @c.DisplayList) -> Array[@c.ResourceId] {
  let (ids, _) = collect_image_ids_with_stats(commands)
  ids
}

///|
priv struct PinnedImage {
  id : @c.ResourceId
}

///|
priv struct InjectedFault {
  category : RecoveryCategory
  stage : String
  remaining : Int32
}

///|
/// Owns the per-window graphics stack. `device` is the DXGI device/swapchain,
/// `renderer` the Direct2D target and presentation bridge, `text` the
/// DirectWrite measure engine, and `gpu`/`pool` the texture backend and pool.
#warnings("-pub_struct_all_private")
pub struct GraphicsStack {
  priv device : @dxgi_device.Device
  priv mut renderer : @d2d_renderer.Renderer
  priv text : @directwrite.TextEngine
  priv mut gpu : @texture_pool.D3D11Device
  priv pool : @texture_pool.TexturePool[@texture_pool.D3D11Device]
  priv mut width_px : Int32
  priv mut height_px : Int32
  priv mut gpu_live : Bool
  priv mut closed : Bool
  priv mut frames_rendered : Int64
  priv mut recoveries : Int32
  priv injected_faults : Array[InjectedFault]
}

///|
pub fn GraphicsStack::create(
  hwnd : UInt64,
  width_px : Int32,
  height_px : Int32,
  force_warp : Bool,
) -> Result[GraphicsStack, String] {
  if width_px <= 0 || height_px <= 0 {
    return Err(
      "GraphicsStack::create: dimensions must be positive (got \{width_px}x\{height_px})",
    )
  }
  let options = if force_warp {
    {
      ..@dxgi_device.DeviceOptions::new(width_px, height_px),
      hwnd,
      force_warp: true,
      allow_warp_fallback: false,
    }
  } else {
    { ..@dxgi_device.DeviceOptions::new(width_px, height_px), hwnd }
  }
  let device = match @dxgi_device.create_device(options) {
    Err(e) => return Err("device create failed: " + e.to_string())
    Ok(d) => d
  }
  let text = match @directwrite.TextEngine::new() {
    Err(e) => {
      device.dispose()
      return Err("TextEngine::new failed: " + e)
    }
    Ok(t) => t
  }
  let dev_ptr = device.borrowed_device_ptr()
  let sc_ptr = device.borrowed_swapchain_ptr()
  let renderer = match
    @d2d_renderer.Renderer::new_for_swapchain(
      dev_ptr,
      sc_ptr,
      width_px,
      height_px,
    ) {
    Err(e) => {
      text.close()
      device.dispose()
      return Err("Renderer::new_for_swapchain failed: " + e)
    }
    Ok(r) => r
  }
  let gpu = match @texture_pool.D3D11Device::from_borrowed(dev_ptr) {
    Err(e) => {
      renderer.close()
      text.close()
      device.dispose()
      return Err("Texture device wrap failed: " + e.to_string())
    }
    Ok(g) => g
  }
  let config = match @texture_pool.PoolConfig::new(64L * 1024L * 1024L, 32) {
    Err(e) => {
      ignore(gpu.release_owned())
      renderer.close()
      text.close()
      device.dispose()
      return Err("PoolConfig::new failed: " + texture_error_to_string(e))
    }
    Ok(c) => c
  }
  let pool = match @texture_pool.TexturePool::new(gpu, config) {
    Err(e) => {
      ignore(gpu.release_owned())
      renderer.close()
      text.close()
      device.dispose()
      return Err("TexturePool::new failed: " + texture_error_to_string(e))
    }
    Ok(p) => p
  }
  Ok({
    device,
    renderer,
    text,
    gpu,
    pool,
    width_px,
    height_px,
    gpu_live: true,
    closed: false,
    frames_rendered: 0L,
    recoveries: 0,
    injected_faults: [],
  })
}

///|
pub fn GraphicsStack::device_info(self : GraphicsStack) -> @dxgi_device.DeviceInfo {
  self.device.info()
}

///|
pub fn GraphicsStack::is_warp(self : GraphicsStack) -> Bool {
  self.device.is_warp()
}

///|
pub fn GraphicsStack::width_px(self : GraphicsStack) -> Int32 {
  self.width_px
}

///|
pub fn GraphicsStack::height_px(self : GraphicsStack) -> Int32 {
  self.height_px
}

///|
pub fn GraphicsStack::is_closed(self : GraphicsStack) -> Bool {
  self.closed
}

///|
pub fn GraphicsStack::frames_rendered(self : GraphicsStack) -> Int64 {
  self.frames_rendered
}

///|
pub fn GraphicsStack::recovery_count(self : GraphicsStack) -> Int32 {
  self.recoveries
}

///|
pub fn GraphicsStack::measure_text(
  self : GraphicsStack,
  text : String,
  font_size : Double,
  max_width : Double,
) -> Result[@c.TextLayout, String] {
  if self.closed {
    return Err("GraphicsStack::measure_text: graphics stack is closed")
  }
  self.text.try_measure(text, font_size, max_width)
}

///|
pub fn GraphicsStack::create_texture(
  self : GraphicsStack,
  width : Int32,
  height : Int32,
  format : @texture_pool.TextureFormat,
  pixels : Bytes,
) -> Result[@c.ResourceId, String] {
  if self.closed || !self.gpu_live {
    return Err("GraphicsStack::create_texture: graphics stack is closed")
  }
  let desc = match @texture_pool.TextureDesc::new(width, height, format) {
    Err(e) => return Err(texture_error_to_string(e))
    Ok(d) => d
  }
  match desc.byte_size() {
    Err(e) => return Err(texture_error_to_string(e))
    Ok(expected) =>
      if pixels.length().to_int64() != expected {
        return Err(
          "GraphicsStack::create_texture: pixel length \{pixels.length()} does not match \{expected}",
        )
      }
  }
  let id = match self.pool.create(desc) {
    Err(e) => return Err(texture_error_to_string(e))
    Ok(id) => id
  }
  match self.pool.upload(id, pixels) {
    Err(e) => {
      ignore(self.pool.release(id))
      return Err(texture_error_to_string(e))
    }
    Ok(_) => ()
  }
  Ok(id)
}

///|
pub fn GraphicsStack::release_texture(
  self : GraphicsStack,
  id : @c.ResourceId,
) -> Result[Unit, String] {
  if self.closed {
    return Err("GraphicsStack::release_texture: graphics stack is closed")
  }
  match self.pool.release(id) {
    Err(e) => Err(texture_error_to_string(e))
    Ok(_) => Ok(())
  }
}

///|
pub fn GraphicsStack::is_texture_valid(
  self : GraphicsStack,
  id : @c.ResourceId,
) -> Bool {
  !self.closed && self.pool.is_valid(id)
}

///|
pub fn GraphicsStack::pool_live_count(self : GraphicsStack) -> Int32 {
  self.pool.live_count()
}

///|
fn GraphicsStack::unpin_images(
  self : GraphicsStack,
  pinned : Array[PinnedImage],
) -> Unit {
  for p in pinned {
    ignore(self.pool.unpin(p.id))
  }
}

///|
fn GraphicsStack::release_gpu(self : GraphicsStack) -> Unit {
  self.renderer.close()
  if self.gpu_live {
    if !self.pool.is_closed() {
      ignore(self.pool.close())
    }
    ignore(self.gpu.release_owned())
    self.gpu_live = false
  }
}

///|
/// Render a snapshot into the offscreen target, bind/pin all Image
/// ResourceIds it references, then copy the finished target to the swapchain
/// back buffer (GPU-to-GPU). Image resources are unpinned right after the
/// render call so the pool can still evict them later.
pub fn GraphicsStack::render_to_backbuffer(
  self : GraphicsStack,
  frame : @c.FrameSnapshot,
  layout_us : Int64,
) -> Result[@c.RenderStats, String] {
  if self.closed || !self.gpu_live {
    return Err("GraphicsStack::render: graphics stack is closed")
  }
  let ids = collect_image_ids(frame.commands)
  self.renderer.clear_images()
  let pinned : Array[PinnedImage] = []
  let mut failure : String? = None
  for id in ids {
    match failure {
      Some(_) => ()
      None =>
        match self.pool.pin(id) {
          Err(e) => failure = Some(texture_error_to_string(e))
          Ok(handle) =>
            match self.renderer.bind_image(id, handle) {
              Err(e) => {
                ignore(self.pool.unpin(id))
                failure = Some(e)
              }
              Ok(_) => pinned.push({ id, })
            }
        }
    }
  }
  match failure {
    Some(e) => {
      self.unpin_images(pinned)
      self.renderer.clear_images()
      return Err(e)
    }
    None => ()
  }
  let result : Result[@c.RenderStats, String] = match
    self.renderer.render_frame(frame) {
    Err(e) => Err(e)
    Ok(stats) => {
      let blit_start = @task_queue.monotonic_time_us()
      match self.renderer.blit_to_backbuffer() {
        Err(e) => Err(e)
        Ok(_) => {
          let blit_end = @task_queue.monotonic_time_us()
          let blit_us = if blit_end >= blit_start { blit_end - blit_start } else { 0L }
          Ok({
            seq: stats.seq,
            layout_us,
            paint_us: stats.paint_us + blit_us,
            present_us: 0L,
          })
        }
      }
    }
  }
  self.unpin_images(pinned)
  self.renderer.clear_images()
  match result {
    Err(e) => Err(e)
    Ok(stats) => {
      self.frames_rendered = self.frames_rendered + 1L
      Ok(stats)
    }
  }
}

///|
/// Present the current swapchain back buffer once and measure elapsed time.
pub fn GraphicsStack::present(
  self : GraphicsStack,
  sync_interval : Int32,
) -> Result[PresentResult, String] {
  if self.closed {
    return Err("GraphicsStack::present: graphics stack is closed")
  }
  let started = @task_queue.monotonic_time_us()
  match self.device.present(sync_interval=sync_interval) {
    Err(e) => Err("present failed: " + e.to_string())
    Ok(outcome) => {
      let finished = @task_queue.monotonic_time_us()
      let elapsed_us = if finished >= started { finished - started } else { 0L }
      Ok({ elapsed_us, occluded: outcome.occluded, })
    }
  }
}

///|
/// Render, copy to the back buffer, then present exactly once. The returned
/// RenderStats has layout_us from the caller, paint_us including the GPU copy,
/// and present_us covering the Present call.
pub fn GraphicsStack::render_and_present(
  self : GraphicsStack,
  frame : @c.FrameSnapshot,
  layout_us : Int64,
  sync_interval : Int32,
) -> Result[@c.RenderStats, String] {
  match self.render_to_backbuffer(frame, layout_us) {
    Err(e) => Err(e)
    Ok(stats) =>
      match self.present(sync_interval) {
        Err(e) => Err(e)
        Ok(present) =>
          Ok({
            seq: stats.seq,
            layout_us: stats.layout_us,
            paint_us: stats.paint_us,
            present_us: present.elapsed_us,
          })
      }
  }
}

///|
/// Resize the swapchain and the renderer's offscreen target. No persistent
/// back-buffer reference is held by the renderer between frames.
pub fn GraphicsStack::resize(
  self : GraphicsStack,
  width_px : Int32,
  height_px : Int32,
) -> Result[Unit, String] {
  if self.closed {
    return Err("GraphicsStack::resize: graphics stack is closed")
  }
  if width_px <= 0 || height_px <= 0 {
    return Err(
      "GraphicsStack::resize: dimensions must be positive (got \{width_px}x\{height_px})",
    )
  }
  match self.device.resize(width_px, height_px) {
    Err(e) => return Err("swapchain resize failed: " + e.to_string())
    Ok(_) => ()
  }
  match self.renderer.resize(width_px, height_px) {
    Err(e) => return Err("renderer resize failed: " + e)
    Ok(_) => ()
  }
  self.width_px = width_px
  self.height_px = height_px
  Ok(())
}

///|
/// Release GPU resources on the lost device, recover the DXGI device and
/// recreate the renderer/pool on the new device. Pool generations restart, so
/// any old ResourceId is rejected instead of resurrecting a stale handle.
pub fn GraphicsStack::rebuild_after_loss(
  self : GraphicsStack,
) -> Result[@dxgi_device.DeviceInfo, String] {
  if self.closed || !self.gpu_live {
    return Err("GraphicsStack::rebuild_after_loss: graphics stack is closed")
  }
  match self.device.device_status() {
    @dxgi_device.DeviceStatus::Ready =>
      Err("GraphicsStack::rebuild_after_loss: device is healthy")
    @dxgi_device.DeviceStatus::Disposed =>
      Err("GraphicsStack::rebuild_after_loss: device is disposed")
    @dxgi_device.DeviceStatus::Lost(_) => {
      // Release the renderer first so no swap-chain or device refs remain
      // when the DXGI device releases its old native device during recovery.
      self.renderer.close()
      let info = match self.device.recover() {
        Err(e) => return Err("device recover failed: " + e.to_string())
        Ok(@dxgi_device.RecoveryOutcome::NotNeeded) =>
          return Err("device recover returned NotNeeded after loss")
        Ok(@dxgi_device.RecoveryOutcome::Recovered(info)) => info
      }
      // Recovery recreates the swapchain with the original creation dimensions;
      // restore the current (possibly resized) target dimensions before
      // creating the new renderer.
      match self.device.resize(self.width_px, self.height_px) {
        Err(e) => return Err("post-recovery swapchain resize failed: " + e.to_string())
        Ok(_) => ()
      }
      let dev_ptr = self.device.borrowed_device_ptr()
      let sc_ptr = self.device.borrowed_swapchain_ptr()
      let new_gpu = match @texture_pool.D3D11Device::from_borrowed(dev_ptr) {
        Err(e) => return Err("new texture device wrap failed: " + e.to_string())
        Ok(g) => g
      }
      let new_renderer = match
        @d2d_renderer.Renderer::new_for_swapchain(
          dev_ptr,
          sc_ptr,
          self.width_px,
          self.height_px,
        ) {
        Err(e) => {
          ignore(new_gpu.release_owned())
          return Err("new renderer create failed: " + e)
        }
        Ok(r) => r
      }
      // Rebind the existing pool so slot generations advance and every old
      // ResourceId is rejected instead of matching a recreated slot.
      match self.pool.rebind_device(new_gpu) {
        Err(e) => {
          new_renderer.close()
          ignore(new_gpu.release_owned())
          return Err("texture pool rebind failed: " + texture_error_to_string(e))
        }
        Ok(_) => ()
      }
      if self.gpu_live {
        ignore(self.gpu.release_owned())
      }
      self.gpu = new_gpu
      self.renderer = new_renderer
      self.gpu_live = true
      self.recoveries = self.recoveries + 1
      Ok(info)
    }
  }
}

///|
pub fn GraphicsStack::read_offscreen_pixel(
  self : GraphicsStack,
  x : Int32,
  y : Int32,
) -> Result[UInt32, String] {
  if self.closed {
    return Err("GraphicsStack::read_offscreen_pixel: graphics stack is closed")
  }
  self.renderer.read_pixel(x, y)
}

///|
pub fn GraphicsStack::read_backbuffer_pixel(
  self : GraphicsStack,
  x : Int32,
  y : Int32,
) -> Result[UInt32, String] {
  if self.closed {
    return Err("GraphicsStack::read_backbuffer_pixel: graphics stack is closed")
  }
  self.renderer.read_backbuffer_pixel(x, y)
}

///|
/// Release all graphics resources. Call before destroying the owning window.
pub fn GraphicsStack::close(self : GraphicsStack) -> Unit {
  if self.closed {
    return
  }
  self.release_gpu()
  self.renderer.close()
  self.text.close()
  self.device.dispose()
  self.closed = true
}

///|
/// Trait-object view of the DirectWrite engine for scene/layout text measure.
pub fn GraphicsStack::as_measure(self : GraphicsStack) -> &@c.Measure {
  self.text
}

///|
/// Test-only hook to mark the owning DXGI device lost (controlled rebuild).
pub fn GraphicsStack::inject_loss_for_test(self : GraphicsStack) -> Unit {
  if !self.closed {
    self.device.inject_loss_for_test()
  }
}

///|
pub fn GraphicsStack::is_device_lost(self : GraphicsStack) -> Bool {
  match self.device.device_status() {
    @dxgi_device.DeviceStatus::Lost(_) => true
    _ => false
  }
}

///|
#derive(Eq, Debug)
pub(all) enum RecoveryCategory {
  TargetRebuild
  DeviceRemoved
  DeviceReset
  Ordinary
}

///|
pub(all) struct GraphicsError {
  category : RecoveryCategory
  stage : String
  hresult : Int32
  detail : String
}

///|
fn recovery_category_name(c : RecoveryCategory) -> String {
  match c {
    TargetRebuild => "target_rebuild"
    DeviceRemoved => "device_removed"
    DeviceReset => "device_reset"
    Ordinary => "ordinary"
  }
}

///|
pub fn GraphicsError::to_string(self : GraphicsError) -> String {
  "\{self.stage} [\{recovery_category_name(self.category)}] HRESULT=0x\{self.hresult.reinterpret_as_uint().to_string(radix=16)}: \{self.detail}"
}

///|
pub fn GraphicsError::is_recoverable(self : GraphicsError) -> Bool {
  match self.category {
    TargetRebuild | DeviceRemoved | DeviceReset => true
    Ordinary => false
  }
}

///|
fn classify_hresult(hresult : Int32, stage : String, target : Bool, detail : String) -> GraphicsError {
  let category = if hresult == @dxgi_device.HRESULT_DXGI_ERROR_DEVICE_REMOVED {
    DeviceRemoved
  } else if hresult == @dxgi_device.HRESULT_DXGI_ERROR_DEVICE_RESET {
    DeviceReset
  } else if target {
    TargetRebuild
  } else {
    Ordinary
  }
  { category, stage, hresult, detail }
}

///|
fn classify_gpu_error(stage : String, err : @dxgi_device.GpuError, target : Bool) -> GraphicsError {
  classify_hresult(err.hresult, stage, target, err.detail)
}

///|
fn classify_renderer_error(
  stage : String,
  err : @d2d_renderer.RendererError,
  target : Bool,
) -> GraphicsError {
  // Renderer phases 9..13/28 are offscreen target/swapchain target creation or
  // copy; they are target-rebuild candidates unless an HRESULT says lost/reset.
  let phase_target = err.phase == 9 || err.phase == 10 || err.phase == 11 ||
    err.phase == 13 || err.phase == 28 || err.phase == 29
  classify_hresult(err.hresult, stage, target || phase_target, err.detail)
}

///|
/// Controlled fault injection for R2.1 recovery tests. Faults fire at the next
/// real render/present or resize call, never by calling rebuild directly.
pub fn GraphicsStack::inject_fault_for_test(
  self : GraphicsStack,
  category : RecoveryCategory,
  stage : String,
  count : Int32,
) -> Unit {
  self.injected_faults.push({ category, stage, remaining: count.max(1) })
}

///|
fn GraphicsStack::take_injected_fault(
  self : GraphicsStack,
  want_resize : Bool,
) -> GraphicsError? {
  for i in 0..<self.injected_faults.length() {
    let f = self.injected_faults[i]
    let is_resize = f.stage == "resize"
    if f.remaining > 0 && is_resize == want_resize {
      self.injected_faults[i] = { ..f, remaining: f.remaining - 1 }
      // Device-loss categories must really put the DXGI device into lost
      // state so the shared recovery path is exercised end-to-end.
      match f.category {
        DeviceRemoved | DeviceReset => self.device.inject_loss_for_test()
        _ => ()
      }
      let hr = match f.category {
        DeviceRemoved => @dxgi_device.HRESULT_DXGI_ERROR_DEVICE_REMOVED
        DeviceReset => @dxgi_device.HRESULT_DXGI_ERROR_DEVICE_RESET
        TargetRebuild => -2147467259
        Ordinary => -2147467259
      }
      return Some({
        category: f.category,
        stage: f.stage,
        hresult: hr,
        detail: "controlled injected graphics fault",
      })
    }
  }
  None
}

///|
pub fn GraphicsStack::render_to_backbuffer_detailed(
  self : GraphicsStack,
  frame : @c.FrameSnapshot,
  layout_us : Int64,
) -> Result[@c.RenderStats, GraphicsError] {
  self.render_to_backbuffer_with_vectors_detailed(frame, [], layout_us)
}

///|
/// Render a snapshot plus reusable vector scenes (math/SVG/chart) through the
/// same Direct2D device/context. Vector geometry is cached by content key.
pub fn GraphicsStack::render_to_backbuffer_with_vectors_detailed(
  self : GraphicsStack,
  frame : @c.FrameSnapshot,
  vectors : Array[@vg.VectorDrawRequest],
  layout_us : Int64,
) -> Result[@c.RenderStats, GraphicsError] {
  if self.closed || !self.gpu_live {
    return Err({
      category: Ordinary,
      stage: "render",
      hresult: 0,
      detail: "graphics stack is closed",
    })
  }
  match self.take_injected_fault(false) {
    Some(err) => return Err(err)
    None => ()
  }
  let ids = collect_image_ids(frame.commands)
  self.renderer.clear_images()
  let pinned : Array[PinnedImage] = []
  let mut failure : GraphicsError? = None
  for id in ids {
    match failure {
      Some(_) => ()
      None =>
        match self.pool.pin(id) {
          Err(e) => failure = Some({
            category: Ordinary,
            stage: "bind_image",
            hresult: 0,
            detail: texture_error_to_string(e),
          })
          Ok(handle) =>
            match self.renderer.bind_image(id, handle) {
              Err(e) => {
                ignore(self.pool.unpin(id))
                failure = Some({
                  category: Ordinary,
                  stage: "bind_image",
                  hresult: 0,
                  detail: e,
                })
              }
              Ok(_) => pinned.push({ id, })
            }
        }
    }
  }
  match failure {
    Some(e) => {
      self.unpin_images(pinned)
      self.renderer.clear_images()
      return Err(e)
    }
    None => ()
  }
  let result : Result[@c.RenderStats, GraphicsError] = match
    self.renderer.render_frame_with_vectors_typed(frame, vectors) {
    Err(e) =>
      Err(classify_renderer_error("draw", e, false))
    Ok(stats) =>
      match self.renderer.blit_to_backbuffer_typed() {
        Err(e) =>
          Err(classify_renderer_error("copy", e, false))
        Ok(_) => {
          let blit_us = 0L
          ignore(blit_us)
          Ok({
            seq: stats.seq,
            layout_us,
            paint_us: stats.paint_us,
            present_us: 0L,
          })
        }
      }
  }
  self.unpin_images(pinned)
  self.renderer.clear_images()
  match result {
    Err(e) => Err(e)
    Ok(stats) => {
      self.frames_rendered = self.frames_rendered + 1L
      Ok(stats)
    }
  }
}

///|
pub fn GraphicsStack::present_detailed(
  self : GraphicsStack,
  sync_interval : Int32,
) -> Result[PresentResult, GraphicsError] {
  if self.closed {
    return Err({
      category: Ordinary,
      stage: "present",
      hresult: 0,
      detail: "graphics stack is closed",
    })
  }
  let started = @task_queue.monotonic_time_us()
  match self.device.present(sync_interval=sync_interval) {
    Err(e) => Err(classify_gpu_error("present", e, false))
    Ok(outcome) => {
      let finished = @task_queue.monotonic_time_us()
      let elapsed_us = if finished >= started { finished - started } else { 0L }
      Ok({ elapsed_us, occluded: outcome.occluded, })
    }
  }
}

///|
pub fn GraphicsStack::render_and_present_detailed(
  self : GraphicsStack,
  frame : @c.FrameSnapshot,
  layout_us : Int64,
  sync_interval : Int32,
) -> Result[@c.RenderStats, GraphicsError] {
  match self.render_to_backbuffer_detailed(frame, layout_us) {
    Err(e) => Err(e)
    Ok(stats) =>
      match self.present_detailed(sync_interval) {
        Err(e) => Err(e)
        Ok(present) =>
          Ok({
            seq: stats.seq,
            layout_us: stats.layout_us,
            paint_us: stats.paint_us,
            present_us: present.elapsed_us,
          })
      }
  }
}

///|
pub fn GraphicsStack::resize_detailed(
  self : GraphicsStack,
  width_px : Int32,
  height_px : Int32,
) -> Result[Unit, GraphicsError] {
  if self.closed {
    return Err({
      category: Ordinary,
      stage: "resize",
      hresult: 0,
      detail: "graphics stack is closed",
    })
  }
  if width_px <= 0 || height_px <= 0 {
    return Err({
      category: Ordinary,
      stage: "resize",
      hresult: -2147024809,
      detail: "dimensions must be positive",
    })
  }
  match self.take_injected_fault(true) {
    Some(err) => return Err(err)
    None => ()
  }
  match self.device.resize(width_px, height_px) {
    Err(e) => return Err(classify_gpu_error("resize_swapchain", e, false))
    Ok(_) => ()
  }
  match self.renderer.resize_typed(width_px, height_px) {
    Err(e) => return Err(classify_renderer_error("resize_target", e, true))
    Ok(_) => ()
  }
  self.width_px = width_px
  self.height_px = height_px
  Ok(())
}

///|
/// Shared production/test rebuild path for device loss at the current target
/// size. Recreates device/swapchain/renderer and rebinds the pool so old
/// ResourceIds are rejected.
pub fn GraphicsStack::rebuild_for_target(
  self : GraphicsStack,
  width_px : Int32,
  height_px : Int32,
) -> Result[@dxgi_device.DeviceInfo, String] {
  if width_px <= 0 || height_px <= 0 {
    return Err("rebuild target dimensions must be positive")
  }
  if self.closed || !self.gpu_live {
    return Err("graphics stack is closed")
  }
  match self.device.device_status() {
    @dxgi_device.DeviceStatus::Lost(_) => ()
    @dxgi_device.DeviceStatus::Ready =>
      return Err("rebuild_for_target: device is healthy")
    @dxgi_device.DeviceStatus::Disposed =>
      return Err("rebuild_for_target: device is disposed")
  }
  self.width_px = width_px
  self.height_px = height_px
  self.rebuild_after_loss()
}

///|
/// Target-only rebuild for renderer offscreen target errors without losing the
/// DXGI device: closes renderer (releases target refs), creates a new renderer
/// against current swapchain/size and keeps the existing device/pool.
pub fn GraphicsStack::rebuild_target(
  self : GraphicsStack,
  width_px : Int32,
  height_px : Int32,
) -> Result[@dxgi_device.DeviceInfo, String] {
  if self.closed || !self.gpu_live {
    return Err("graphics stack is closed")
  }
  if width_px <= 0 || height_px <= 0 {
    return Err("target rebuild dimensions must be positive")
  }
  self.renderer.close()
  self.width_px = width_px
  self.height_px = height_px
  let dev_ptr = self.device.borrowed_device_ptr()
  let sc_ptr = self.device.borrowed_swapchain_ptr()
  match self.device.resize(width_px, height_px) {
    Err(e) => return Err("target swapchain resize failed: " + e.to_string())
    Ok(_) => ()
  }
  let new_renderer = match
    @d2d_renderer.Renderer::new_for_swapchain(dev_ptr, sc_ptr, width_px, height_px) {
    Err(e) => return Err("target renderer create failed: " + e)
    Ok(r) => r
  }
  self.renderer = new_renderer
  self.recoveries = self.recoveries + 1
  Ok(self.device.info())
}
///|
/// Borrowed IDXGISwapChain1 pointer for read-only presentation feedback
/// queries (DXGI frame statistics). Valid only while the stack is alive.
pub fn GraphicsStack::borrowed_swapchain_ptr(self : GraphicsStack) -> UInt64 {
  self.device.borrowed_swapchain_ptr()
}

///|
/// Borrowed ID3D11Device* owned by this graphics stack (same device used by
/// D2D renderer, blit and texture pool). Valid only while the stack is alive.
pub fn GraphicsStack::borrowed_id3d11_device_ptr(self : GraphicsStack) -> UInt64 {
  self.device.borrowed_device_ptr()
}

///|
/// Shared DirectWrite engine handle (copy shares the same native engine) for
/// R4 editor/hit-test wiring.
pub fn GraphicsStack::r4_text_engine(self : GraphicsStack) -> @directwrite.TextEngine {
  self.text
}
